package httpapi

import (
	"crypto/rand"
	"errors"
	"net/http"
	"strings"
	"time"

	"private-messenger/server/internal/auth"
	"private-messenger/server/internal/devicelist"
	"private-messenger/server/internal/domain"
	"private-messenger/server/internal/realtime"
	"private-messenger/server/internal/serviceauth"
	"private-messenger/server/internal/storage"
)

// M6 service accounts (docs/sdk.md §5, docs/operations.md "Service
// accounts"). The owner or an admin creates a one-use enrollment code; the
// bot enrols an ordinary MLS device with it and gets no token; it then signs
// in by signing a server challenge with its credential key and receives a
// 15-minute token limited to the scopes it asked for (domain.AuthorizeRoute).
// Nothing here reads or stores message content, and nothing here logs a
// code, challenge, signature, token or request body.
func (a *API) registerServiceAccountRoutes(mux *http.ServeMux) {
	mux.HandleFunc("POST /api/v1/service-accounts", a.withRecentAuth(a.createServiceAccount))
	mux.HandleFunc("GET /api/v1/service-accounts", a.withAuth(a.listServiceAccounts))
	mux.HandleFunc("DELETE /api/v1/service-accounts/enrollment-codes/{code_id}", a.withRecentAuth(a.cancelServiceEnrollment))
	mux.HandleFunc("PATCH /api/v1/service-accounts/{id}/status", a.withRecentAuth(a.setServiceAccountStatus))
	mux.HandleFunc("DELETE /api/v1/service-accounts/{id}/devices/{device_id}", a.withRecentAuth(a.revokeServiceDevice))
	mux.HandleFunc("POST /api/v1/service-accounts/{id}/retire", a.withRecentAuth(a.retireServiceAccount))
	mux.HandleFunc("POST /api/v1/service/enrollment", a.reserveServiceEnrollment)
	mux.HandleFunc("POST /api/v1/service/register", a.registerService)
	mux.HandleFunc("POST /api/v1/service/auth/challenge", a.serviceChallenge)
	mux.HandleFunc("POST /api/v1/service/auth/token", a.serviceToken)
}

// minServiceEnrollmentSeconds is the shortest code lifetime a caller may ask for.
const minServiceEnrollmentSeconds = 60

func (a *API) createServiceAccount(w http.ResponseWriter, r *http.Request, principal domain.Principal) {
	// The answer carries a one-use enrollment code: no cache may keep it.
	w.Header().Set("Cache-Control", "no-store")
	if principal.Kind != domain.AccountKindPerson || !domain.CanManageInvites(principal.Role) {
		writeError(w, http.StatusForbidden, "forbidden")
		return
	}
	var req struct {
		Username         string `json:"username"`
		ExpiresInSeconds *int64 `json:"expires_in_seconds,omitempty"`
	}
	if !decodeJSON(w, r, &req) {
		return
	}
	if !validUsername(req.Username) {
		writeError(w, http.StatusBadRequest, "invalid_username")
		return
	}
	lifetime := storage.ServiceEnrollmentDefaultLifetime
	if req.ExpiresInSeconds != nil {
		seconds := *req.ExpiresInSeconds
		if seconds < minServiceEnrollmentSeconds || seconds > int64(storage.ServiceEnrollmentMaxLifetime/time.Second) {
			writeError(w, http.StatusBadRequest, "invalid_expiry")
			return
		}
		lifetime = time.Duration(seconds) * time.Second
	}
	code, err := a.Store.CreateServiceEnrollmentCode(r.Context(), principal.AccountID, req.Username, lifetime)
	switch {
	case errors.Is(err, storage.ErrUsernameTaken):
		writeError(w, http.StatusConflict, "username_taken")
		return
	case err != nil:
		handleStorageError(w, err)
		return
	}
	a.recordAuditEvent(r.Context(), &principal.AccountID, "service_account.enrollment_created",
		map[string]string{"owner_account_id": principal.AccountID, "enrollment_id": code.ID})
	writeJSON(w, http.StatusCreated, map[string]interface{}{"enrollment_code": code.Code, "expires_at": code.ExpiresAt})
}

func (a *API) listServiceAccounts(w http.ResponseWriter, r *http.Request, principal domain.Principal) {
	if principal.Kind != domain.AccountKindPerson {
		writeError(w, http.StatusForbidden, "forbidden")
		return
	}
	list, err := a.Store.ListServiceAccounts(r.Context(), principal.AccountID, domain.CanManageInvites(principal.Role))
	if err != nil {
		handleStorageError(w, err)
		return
	}
	w.Header().Set("Cache-Control", "no-store")
	writeJSON(w, http.StatusOK, list)
}

// cancelServiceEnrollment ends an enrollment code nobody used yet, for its
// creator or an instance owner or admin. Anyone else gets the same 404 as
// for an id that is no open code.
func (a *API) cancelServiceEnrollment(w http.ResponseWriter, r *http.Request, principal domain.Principal) {
	if principal.Kind != domain.AccountKindPerson {
		writeError(w, http.StatusForbidden, "forbidden")
		return
	}
	if err := a.Store.CancelServiceEnrollmentCode(r.Context(), principal.AccountID, domain.CanManageInvites(principal.Role), r.PathValue("code_id")); err != nil {
		handleStorageError(w, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

// serviceAccountManaged loads the service account in the path and checks
// that principal may manage it: its owner, or an instance owner or admin.
// It writes the refusal itself. Only a person gets that far (403
// otherwise, whatever the id). A person who is neither its owner nor an
// instance owner or admin gets the same 404 for someone else's service
// account as for an id that is none, so the route does not say which ids
// are service accounts.
func (a *API) serviceAccountManaged(w http.ResponseWriter, r *http.Request, principal domain.Principal) (storage.ServiceAccountRecord, bool) {
	if principal.Kind != domain.AccountKindPerson {
		writeError(w, http.StatusForbidden, "forbidden")
		return storage.ServiceAccountRecord{}, false
	}
	record, err := a.Store.ServiceAccount(r.Context(), r.PathValue("id"))
	if err != nil && !errors.Is(err, storage.ErrNotFound) {
		handleStorageError(w, err)
		return storage.ServiceAccountRecord{}, false
	}
	if err != nil || (principal.AccountID != record.OwnerAccountID && !domain.CanManageInvites(principal.Role)) {
		handleStorageError(w, storage.ErrNotFound)
		return storage.ServiceAccountRecord{}, false
	}
	return record, true
}

// revokeServiceDevice revokes one device of a service account the way
// DELETE /api/v1/devices/{id} revokes the caller's own: the device is
// marked revoked, its sessions and challenges go, its MLS removals are
// queued, and its sockets close. Revoking it again answers 204 too and
// announces and logs nothing.
func (a *API) revokeServiceDevice(w http.ResponseWriter, r *http.Request, principal domain.Principal) {
	record, ok := a.serviceAccountManaged(w, r, principal)
	if !ok {
		return
	}
	deviceID := strings.TrimSpace(r.PathValue("device_id"))
	if deviceID == "" {
		writeError(w, http.StatusBadRequest, "invalid_device_id")
		return
	}
	revoked, already, err := a.Store.RevokeServiceDevice(r.Context(), record.ID, deviceID)
	if err != nil {
		handleStorageError(w, err)
		return
	}
	if !already {
		a.announceServiceDeviceRevoked(r, principal.AccountID, revoked)
	}
	w.WriteHeader(http.StatusNoContent)
}

// retireServiceAccount ends a service account for good. The body holds the
// list version its owner key signed (change 8): the server cannot make one,
// and once a client has seen it that client approves no device of the bot
// again, whatever the server serves. The bot's live devices are revoked with
// it. Sending the same version again answers 204 too.
func (a *API) retireServiceAccount(w http.ResponseWriter, r *http.Request, principal domain.Principal) {
	record, ok := a.serviceAccountManaged(w, r, principal)
	if !ok {
		return
	}
	var req struct {
		DeviceList []byte `json:"device_list"`
	}
	if !decodeJSON(w, r, &req) {
		return
	}
	if len(req.DeviceList) == 0 {
		writeError(w, http.StatusBadRequest, "device_list_required")
		return
	}
	retired, err := a.Store.RetireServiceAccount(r.Context(), record.ID, req.DeviceList)
	if err != nil {
		handleStorageError(w, err)
		return
	}
	for _, revoked := range retired.Revoked {
		a.announceServiceDeviceRevoked(r, principal.AccountID, revoked)
	}
	a.publishDeviceListEvent(r, record.ID, retired.DeviceList, devicelist.ChangeRetire)
	if retired.DeviceList != nil {
		a.recordAuditEvent(r.Context(), &principal.AccountID, "service_account.retired", map[string]string{"account_id": record.ID})
	}
	w.WriteHeader(http.StatusNoContent)
}

// announceServiceDeviceRevoked publishes a committed revocation of a service
// account's device, closes its sockets and writes the audit rows.
func (a *API) announceServiceDeviceRevoked(r *http.Request, actorAccountID string, revoked storage.AccountDeviceRevocation) {
	a.publishCommittedEvent(r.Context(), []string{revoked.AccountID}, realtime.Event{Version: "v1", Type: "device.revoked", ID: revoked.EventID,
		Payload: map[string]string{"device_id": revoked.DeviceID}, CreatedAt: time.Now().UTC()})
	a.publishRevocationsPending(r.Context(), revoked.AccountID, revoked.DeviceID, revoked.MLSRevocations)
	a.Hub.DisconnectDevice(revoked.AccountID, revoked.DeviceID)
	a.recordAuditEvent(r.Context(), &actorAccountID, "device.revoked", map[string]string{"device_id": revoked.DeviceID})
	a.recordAuditEvent(r.Context(), &actorAccountID, "service_account.revoked", map[string]string{"account_id": revoked.AccountID, "device_id": revoked.DeviceID})
}

// setServiceAccountStatus suspends ("suspended") or reactivates ("active")
// a whole service account. A suspension ends every token of it at once.
func (a *API) setServiceAccountStatus(w http.ResponseWriter, r *http.Request, principal domain.Principal) {
	record, ok := a.serviceAccountManaged(w, r, principal)
	if !ok {
		return
	}
	var req struct {
		Status string `json:"status"`
	}
	if !decodeJSON(w, r, &req) {
		return
	}
	if req.Status != "active" && req.Status != "suspended" {
		writeError(w, http.StatusBadRequest, "invalid_status")
		return
	}
	audit := storage.AuditEvent{Type: "service_account.status_updated", Metadata: map[string]string{"account_id": record.ID, "status": req.Status}}
	if err := a.Store.SetServiceAccountStatus(r.Context(), record.ID, req.Status, audit, principal.AccountID); err != nil {
		handleStorageError(w, err)
		return
	}
	if req.Status == "suspended" {
		a.Hub.DisconnectAccount(record.ID)
	}
	writeJSON(w, http.StatusOK, map[string]string{"account_id": record.ID, "status": req.Status})
}

func (a *API) reserveServiceEnrollment(w http.ResponseWriter, r *http.Request) {
	var req struct {
		EnrollmentCode string `json:"enrollment_code"`
	}
	if !decodeJSON(w, r, &req) {
		return
	}
	reservation, err := a.Store.ReserveServiceEnrollment(r.Context(), req.EnrollmentCode)
	if errors.Is(err, storage.ErrServiceEnrollmentInvalid) {
		writeError(w, http.StatusBadRequest, "invalid_enrollment_code")
		return
	}
	if err != nil {
		writeError(w, http.StatusInternalServerError, "enrollment_reservation_failed")
		return
	}
	writeJSON(w, http.StatusCreated, enrollmentReservationResponse(reservation))
}

type serviceRegisterRequest struct {
	EnrollmentCode          string `json:"enrollment_code"`
	EnrollmentReservationID string `json:"enrollment_reservation_id"`
	DeviceName              string `json:"device_name"`
	DeviceKeyPackage        []byte `json:"device_key_package"`
	SigningKey              []byte `json:"signing_key"`
	ChallengeSignature      []byte `json:"challenge_signature"`
	DeviceList              []byte `json:"device_list,omitempty"`
}

// registerService enrols the service account and its first device. It
// checks the same enrollment proof as /register, and answers with the
// account and device only: no token, no device secret, no password.
func (a *API) registerService(w http.ResponseWriter, r *http.Request) {
	var req serviceRegisterRequest
	if !decodeJSON(w, r, &req) {
		return
	}
	if len(req.DeviceKeyPackage) == 0 {
		writeError(w, http.StatusBadRequest, "device_key_package_required")
		return
	}
	if !validDisplayName(req.DeviceName) {
		writeError(w, http.StatusBadRequest, "invalid_device_name")
		return
	}
	if isReservedNonProductionKeyPackage(req.DeviceKeyPackage) {
		writeError(w, http.StatusBadRequest, "non_production_device_key_package")
		return
	}
	if !validDeviceKeyPackage(req.DeviceKeyPackage) {
		writeError(w, http.StatusBadRequest, "invalid_device_key_package")
		return
	}
	if !checkDeviceListField(w, req.DeviceList) {
		return
	}
	reservation, ok := a.verifyEnrollment(
		r, req.EnrollmentReservationID, "service", req.SigningKey, req.DeviceKeyPackage, req.ChallengeSignature,
	)
	if !ok {
		writeError(w, http.StatusBadRequest, "invalid_enrollment")
		return
	}
	created, err := a.Store.RegisterServiceAccount(r.Context(), storage.RegisterServiceInput{
		EnrollmentReservationID: reservation.ID,
		EnrollmentCode:          req.EnrollmentCode,
		DeviceName:              req.DeviceName,
		KeyPackage:              req.DeviceKeyPackage,
		SigningKey:              req.SigningKey,
		DeviceList:              req.DeviceList,
	})
	switch {
	case errors.Is(err, storage.ErrServiceEnrollmentInvalid):
		writeError(w, http.StatusBadRequest, "invalid_enrollment_code")
		return
	case errors.Is(err, storage.ErrEnrollmentInvalid):
		writeError(w, http.StatusBadRequest, "invalid_enrollment")
		return
	case errors.Is(err, storage.ErrInvalidDeviceList):
		writeError(w, http.StatusBadRequest, "invalid_device_list")
		return
	case errors.Is(err, storage.ErrUsernameTaken):
		writeError(w, http.StatusConflict, "username_taken")
		return
	case err != nil:
		writeError(w, http.StatusInternalServerError, "service_register_failed")
		return
	}
	owner := created.Account.OwnerAccountID
	a.recordAuditEvent(r.Context(), &owner, "service_account.created",
		map[string]string{"account_id": created.Account.ID, "owner_account_id": owner, "device_id": created.Device.ID})
	writeJSON(w, http.StatusCreated, map[string]interface{}{"account": created.Account, "device": created.Device})
}

// serviceChallenge issues a sign-in challenge for a service device. A device
// id that is not an active device of an active service account, or one that
// has had ServiceChallengeIssuesPerMinute challenges in the last minute, gets
// the same 201 with a random challenge that is never stored, so it can never
// be redeemed and the answer does not say which devices exist. The store
// runs the same transaction for both (IssueServiceChallenge).
func (a *API) serviceChallenge(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Cache-Control", "no-store")
	var req struct {
		DeviceID string `json:"device_id"`
	}
	if !decodeJSON(w, r, &req) {
		return
	}
	deviceID := strings.TrimSpace(req.DeviceID)
	if deviceID == "" || len(deviceID) > serviceauth.MaxIDBytes {
		writeError(w, http.StatusBadRequest, "invalid_device_id")
		return
	}
	challenge, err := a.Store.IssueServiceChallenge(r.Context(), deviceID)
	if errors.Is(err, storage.ErrNotFound) {
		challenge, err = decoyServiceChallenge()
	}
	if err != nil {
		if !requestCancelled(r) {
			a.warn("service_challenge_failed", "err", err)
		}
		w.Header().Set("Retry-After", "1")
		writeError(w, http.StatusServiceUnavailable, "service_challenge_unavailable")
		return
	}
	writeJSON(w, http.StatusCreated, map[string]interface{}{
		"challenge_id": challenge.ID, "challenge": challenge.Challenge, "expires_at": challenge.ExpiresAt,
	})
}

func decoyServiceChallenge() (storage.ServiceChallenge, error) {
	id, err := domain.NewID("svcch")
	if err != nil {
		return storage.ServiceChallenge{}, err
	}
	challenge := make([]byte, storage.ServiceChallengeBytes)
	if _, err := rand.Read(challenge); err != nil {
		return storage.ServiceChallenge{}, err
	}
	return storage.ServiceChallenge{ID: id, Challenge: challenge, ExpiresAt: time.Now().UTC().Add(storage.ServiceChallengeLifetime)}, nil
}

// serviceToken redeems a challenge: one use, unexpired, for that device,
// signed by the device's stored credential key over its own account and
// device ids. Every credential failure is the same 401 invalid_credentials.
func (a *API) serviceToken(w http.ResponseWriter, r *http.Request) {
	// The answer carries a bearer token: no cache may keep it.
	w.Header().Set("Cache-Control", "no-store")
	var req struct {
		ChallengeID string   `json:"challenge_id"`
		DeviceID    string   `json:"device_id"`
		Signature   []byte   `json:"signature"`
		Scopes      []string `json:"scopes"`
	}
	if !decodeJSON(w, r, &req) {
		return
	}
	scopes, err := domain.ParseScopes(req.Scopes)
	if err != nil {
		writeError(w, http.StatusBadRequest, "invalid_scope")
		return
	}
	proof, err := a.Store.ConsumeServiceChallenge(r.Context(), req.ChallengeID, req.DeviceID)
	if err != nil {
		a.refuseServiceToken(w, r, err)
		return
	}
	if err := serviceauth.Verify(proof.SigningKey, proof.Challenge, proof.AccountID, proof.DeviceID, req.Signature); err != nil {
		writeError(w, http.StatusUnauthorized, "invalid_credentials")
		return
	}
	token, tokenHash, err := auth.NewToken()
	if err != nil {
		writeError(w, http.StatusInternalServerError, "token_create_failed")
		return
	}
	expiresAt, err := a.Store.CreateServiceSession(r.Context(), tokenHash, proof.AccountID, proof.DeviceID, scopes)
	if err != nil {
		a.refuseServiceToken(w, r, err)
		return
	}
	a.recordAuditEvent(r.Context(), &proof.AccountID, "service_account.token_issued",
		map[string]string{"account_id": proof.AccountID, "device_id": proof.DeviceID, "scopes": domain.ScopesColumn(scopes)})
	writeJSON(w, http.StatusCreated, map[string]interface{}{"token": token, "expires_at": expiresAt, "scopes": scopes})
}

// refuseServiceToken answers a failed token step: a credential verdict is
// 401 invalid_credentials, anything else a transient 503.
func (a *API) refuseServiceToken(w http.ResponseWriter, r *http.Request, err error) {
	if errors.Is(err, storage.ErrUnauthorized) {
		writeError(w, http.StatusUnauthorized, "invalid_credentials")
		return
	}
	if !requestCancelled(r) {
		a.warn("service_token_failed", "err", err)
	}
	w.Header().Set("Retry-After", "1")
	writeError(w, http.StatusServiceUnavailable, "service_token_unavailable")
}
