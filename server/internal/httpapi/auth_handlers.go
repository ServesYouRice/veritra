package httpapi

import (
	"context"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/binary"
	"errors"
	"net"
	"net/http"
	"strconv"
	"strings"
	"time"

	"private-messenger/server/internal/auth"
	"private-messenger/server/internal/devicelist"
	"private-messenger/server/internal/devicesig"
	"private-messenger/server/internal/domain"
	"private-messenger/server/internal/realtime"
	"private-messenger/server/internal/storage"
	"private-messenger/server/websetup"
)

func (a *API) health(w http.ResponseWriter, r *http.Request) {
	if err := a.Store.CheckReady(r.Context()); err != nil {
		writeError(w, http.StatusServiceUnavailable, "storage_unavailable")
		return
	}
	if err := a.Blobs.Check(r.Context()); err != nil {
		writeError(w, http.StatusServiceUnavailable, "blob_storage_unavailable")
		return
	}
	writeJSON(w, http.StatusOK, map[string]string{"status": "ok"})
}

func (a *API) readiness(w http.ResponseWriter, r *http.Request) {
	if a.Ready != nil && !a.Ready() {
		writeError(w, http.StatusServiceUnavailable, "server_draining")
		return
	}
	a.health(w, r)
}

func (a *API) liveness(w http.ResponseWriter, _ *http.Request) {
	writeJSON(w, http.StatusOK, map[string]string{"status": "alive"})
}

func (a *API) setupPage(w http.ResponseWriter, r *http.Request) {
	page, err := websetup.FS.ReadFile("index.html")
	if err != nil {
		writeError(w, http.StatusInternalServerError, "setup_ui_unavailable")
		return
	}
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	_, _ = w.Write(page)
}

func (a *API) setupStatus(w http.ResponseWriter, r *http.Request) {
	required, err := a.Store.SetupRequired(r.Context())
	if err != nil {
		writeError(w, http.StatusInternalServerError, "setup_status_failed")
		return
	}
	// account_recovery says whether a lost account can be recovered here, so
	// the app can tell the person setting the server up. Anyone can already
	// see it from the recovery routes' 503.
	response := map[string]interface{}{"setup_required": required, "max_attachment_bytes": a.maxAttachmentBytes(), "account_recovery": a.recoveryConfigured()}
	if !required {
		name, err := a.Store.InstanceName(r.Context())
		if err != nil {
			writeError(w, http.StatusInternalServerError, "setup_status_failed")
			return
		}
		response["instance_name"] = name
	} else if strings.TrimSpace(a.DefaultInstanceName) != "" {
		response["instance_name"] = strings.TrimSpace(a.DefaultInstanceName)
	}
	if a.Passkeys != nil {
		response["passkeys"] = a.passkeySetupStatus()
	}
	// C7: apps send community messages in two parts exactly while this is
	// on. It names a server setting, not any channel's history mode.
	if a.C7History {
		response["c7_history"] = true
	}
	// L2-3: apps fetch tokens and may send sealed exactly while this is on.
	if a.SealedSender {
		response["sealed_sender"] = true
	}
	writeJSON(w, http.StatusOK, response)
}

type ownerRequest struct {
	EnrollmentReservationID string  `json:"enrollment_reservation_id"`
	InstanceName            string  `json:"instance_name"`
	Username                string  `json:"username"`
	Email                   *string `json:"email,omitempty"`
	Password                string  `json:"password"`
	DeviceName              string  `json:"device_name"`
	DeviceKeyPackage        []byte  `json:"device_key_package"`
	SigningKey              []byte  `json:"signing_key"`
	ChallengeSignature      []byte  `json:"challenge_signature"`
	DeviceList              []byte  `json:"device_list,omitempty"`
}

func (a *API) reserveOwnerEnrollment(w http.ResponseWriter, r *http.Request) {
	if !a.setupAuthorized(r) {
		writeError(w, http.StatusForbidden, "setup_authorization_required")
		return
	}
	reservation, err := a.Store.ReserveOwnerEnrollment(r.Context())
	if errors.Is(err, storage.ErrAlreadySetup) {
		writeError(w, http.StatusConflict, "already_setup")
		return
	}
	if err != nil {
		writeError(w, http.StatusInternalServerError, "enrollment_reservation_failed")
		return
	}
	writeJSON(w, http.StatusCreated, enrollmentReservationResponse(reservation))
}

func (a *API) createOwner(w http.ResponseWriter, r *http.Request) {
	if !a.setupAuthorized(r) {
		writeError(w, http.StatusForbidden, "setup_authorization_required")
		return
	}
	var req ownerRequest
	if !decodeJSON(w, r, &req) {
		return
	}
	if strings.TrimSpace(req.InstanceName) == "" {
		req.InstanceName = a.DefaultInstanceName
	}
	if !validDisplayName(req.InstanceName) || !validUsername(req.Username) || !validOptionalEmail(req.Email) {
		writeError(w, http.StatusBadRequest, "invalid_identity")
		return
	}
	// The policy check is cheap; the hash itself waits until the enrollment
	// proof holds, so an anonymous caller without one cannot spend a
	// password-hashing slot.
	if err := auth.ValidatePassword(req.Password); err != nil {
		writePasswordHashFailure(w, err)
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
		r, req.EnrollmentReservationID, "owner", req.SigningKey, req.DeviceKeyPackage, req.ChallengeSignature,
	)
	if !ok {
		writeError(w, http.StatusBadRequest, "invalid_enrollment")
		return
	}
	passwordHash, err := hashNewPassword(r.Context(), auth.Anonymous, req.Password)
	if err != nil {
		writePasswordHashFailure(w, err)
		return
	}
	token, tokenHash, err := auth.NewToken()
	if err != nil {
		writeError(w, http.StatusInternalServerError, "token_create_failed")
		return
	}
	deviceSecret, deviceAuthHash, err := auth.NewToken()
	if err != nil {
		writeError(w, http.StatusInternalServerError, "device_secret_create_failed")
		return
	}
	created, err := a.Store.CreateOwner(r.Context(), storage.CreateOwnerInput{
		EnrollmentReservationID: reservation.ID,
		DeviceList:              req.DeviceList,
		InstanceName:            req.InstanceName,
		Username:                req.Username,
		Email:                   req.Email,
		PasswordHash:            passwordHash,
		DeviceName:              req.DeviceName,
		KeyPackage:              req.DeviceKeyPackage,
		SigningKey:              req.SigningKey,
		DeviceAuthHash:          deviceAuthHash,
		SessionHash:             tokenHash,
	})
	if err != nil {
		if errors.Is(err, storage.ErrAlreadySetup) {
			writeError(w, http.StatusConflict, "already_setup")
			return
		}
		if errors.Is(err, storage.ErrEnrollmentInvalid) {
			writeError(w, http.StatusBadRequest, "invalid_enrollment")
			return
		}
		if errors.Is(err, storage.ErrInvalidDeviceList) {
			writeError(w, http.StatusBadRequest, "invalid_device_list")
			return
		}
		writeError(w, http.StatusInternalServerError, "owner_create_failed")
		return
	}
	a.recordAuditEvent(r.Context(), &created.Account.ID, "owner.created", map[string]string{"device_id": created.Device.ID})
	writeJSON(w, http.StatusCreated, map[string]interface{}{"account": created.Account, "device": created.Device, "token": token, "device_secret": deviceSecret})
}

// hashNewPassword hashes the password of a new account. Tests replace it to
// see whether an enrollment request reached the hasher.
var hashNewPassword = auth.HashPasswordContext

func (a *API) setupAuthorized(r *http.Request) bool {
	if a.SetupToken != "" {
		provided := r.Header.Get("X-Veritra-Setup-Token")
		providedSum := sha256.Sum256([]byte(provided))
		expectedSum := sha256.Sum256([]byte(a.SetupToken))
		return subtle.ConstantTimeCompare(providedSum[:], expectedSum[:]) == 1
	}
	ip := net.ParseIP(a.clientIP(r))
	return ip != nil && ip.IsLoopback()
}

// writePasswordHashFailure maps a password hashing or verification error. A
// policy violation is the client's; a busy or cancelled hasher is transient
// and never counts as a credential failure.
func writePasswordHashFailure(w http.ResponseWriter, err error) {
	switch {
	case errors.Is(err, auth.ErrWeakPassword), errors.Is(err, auth.ErrPasswordTooLong):
		writeError(w, http.StatusBadRequest, "weak_password")
	case errors.Is(err, auth.ErrPasswordHashingBusy), errors.Is(err, context.Canceled), errors.Is(err, context.DeadlineExceeded):
		w.Header().Set("Retry-After", "1")
		writeError(w, http.StatusServiceUnavailable, "password_hashing_busy")
	default:
		writeError(w, http.StatusInternalServerError, "password_hash_failed")
	}
}

// sessionRotationHeader opts a reauthentication into token rotation. Clients
// that send it receive {"token": ...} and must switch to it; others keep the
// 204 response and their token, so older clients and servers interoperate.
const sessionRotationHeader = "X-Veritra-Rotate-Session"

type loginRequest struct {
	Username     string `json:"username"`
	Password     string `json:"password"`
	DeviceID     string `json:"device_id,omitempty"`
	DeviceSecret string `json:"device_secret"`
}

func (a *API) login(w http.ResponseWriter, r *http.Request) {
	var req loginRequest
	if !decodeJSON(w, r, &req) {
		return
	}
	if strings.TrimSpace(req.DeviceID) == "" {
		writeError(w, http.StatusBadRequest, "device_id_required")
		return
	}
	sourceKey, accountDeviceKey := a.loginBackoffKeys(r, req.Username, req.DeviceID)
	if retryAfter := a.LoginBackoff.RetryAfterAny(loginBackoffNow(), sourceKey); retryAfter > 0 {
		writeRetryError(w, "login_backoff", retryAfter)
		return
	}
	record, lookupErr := a.Store.LoginRecord(r.Context(), req.Username, req.DeviceID)
	// Always verify — against a dummy when the lookup failed — with the same
	// work as a real account, so response time does not leak whether the
	// username exists.
	var storedHash string
	if lookupErr == nil {
		storedHash = record.PasswordHash
	}
	passwords := a.passwordService()
	check, err := passwords.Verify(r.Context(), auth.Anonymous, storedHash, req.Password)
	if err != nil {
		writePasswordHashFailure(w, err)
		return
	}
	deviceOK := lookupErr == nil && record.DeviceAuthHash != "" && subtle.ConstantTimeCompare([]byte(auth.HashToken(req.DeviceSecret)), []byte(record.DeviceAuthHash)) == 1
	// The cross-source budget for this account and device applies only to a
	// caller that presented the device's secret. Anyone else is limited by
	// the source key alone, so a third party cannot lock the owner out by
	// failing logins for a known username. Nothing below branches on whether
	// the password was right unless the device secret was, so a caller
	// without the secret learns nothing about the password.
	if deviceOK {
		if retryAfter := a.LoginBackoff.RetryAfterAny(loginBackoffNow(), accountDeviceKey); retryAfter > 0 {
			writeRetryError(w, "login_backoff", retryAfter)
			return
		}
	}
	if lookupErr != nil || !check.OK || !deviceOK {
		failedKeys := []string{sourceKey}
		if deviceOK {
			failedKeys = append(failedKeys, accountDeviceKey)
		}
		if retryAfter := a.LoginBackoff.FailedAny(loginBackoffNow(), failedKeys...); retryAfter > 0 {
			writeRetryError(w, "login_backoff", retryAfter)
			return
		}
		writeError(w, http.StatusUnauthorized, "invalid_credentials")
		return
	}
	token, tokenHash, err := auth.NewToken()
	if err != nil {
		writeError(w, http.StatusInternalServerError, "token_create_failed")
		return
	}
	// The session is stored only while the password hash is still the one
	// verified above, so a password change committed meanwhile (which
	// deletes the account's sessions) cannot be outlived by this login. It
	// goes before the rehash, which changes the stored hash.
	if loginBeforeSessionHook != nil {
		loginBeforeSessionHook()
	}
	err = a.Store.CreateLoginSession(r.Context(), tokenHash, record.AccountID, record.DeviceID, record.PasswordHash)
	if errors.Is(err, storage.ErrUnauthorized) {
		// A concurrent login on this account may have just rehashed the
		// same password (a legacy hash or changed Argon2 parameters). Check
		// the password once against the hash now stored and try once more;
		// a real password change fails that check and still wins. Every
		// credential was already checked, so this reveals nothing new and
		// does not count towards the backoff.
		current, lookupErr := a.Store.LoginRecord(r.Context(), req.Username, req.DeviceID)
		if lookupErr == nil && current.AccountID == record.AccountID && current.PasswordHash != "" && current.PasswordHash != record.PasswordHash {
			recheck, verifyErr := passwords.Verify(r.Context(), auth.Anonymous, current.PasswordHash, req.Password)
			if verifyErr != nil {
				writePasswordHashFailure(w, verifyErr)
				return
			}
			if recheck.OK {
				record, check = current, recheck
				err = a.Store.CreateLoginSession(r.Context(), tokenHash, record.AccountID, record.DeviceID, record.PasswordHash)
			}
		}
	}
	if err != nil {
		if errors.Is(err, storage.ErrUnauthorized) {
			writeError(w, http.StatusUnauthorized, "invalid_credentials")
			return
		}
		writeError(w, http.StatusInternalServerError, "session_create_failed")
		return
	}
	// Only now, with every credential checked, may a legacy hash migrate.
	passwords.Upgrade(r.Context(), record.AccountID, record.PasswordHash, req.Password, check)
	a.LoginBackoff.SucceededAny(sourceKey, accountDeviceKey)
	a.recordAuditEvent(r.Context(), &record.AccountID, "session.login", map[string]string{"device_id": record.DeviceID})
	writeJSON(w, http.StatusOK, map[string]interface{}{"token": token, "account_id": record.AccountID, "device_id": record.DeviceID, "role": record.Role})
}

// loginBeforeSessionHook, when set by a test, runs between a login's password
// check and its session insert, where a concurrent rehash can land.
var loginBeforeSessionHook func()

func writeRetryError(w http.ResponseWriter, code string, retryAfter time.Duration) {
	seconds := int(retryAfter.Round(time.Second) / time.Second)
	if seconds < 1 {
		seconds = 1
	}
	if seconds > 60 {
		seconds = 60
	}
	w.Header().Set("Retry-After", strconv.Itoa(seconds))
	writeError(w, http.StatusTooManyRequests, code)
}

type registerRequest struct {
	EnrollmentReservationID string  `json:"enrollment_reservation_id"`
	InviteCode              string  `json:"invite_code"`
	Username                string  `json:"username"`
	Email                   *string `json:"email,omitempty"`
	Password                string  `json:"password"`
	DeviceName              string  `json:"device_name"`
	DeviceKeyPackage        []byte  `json:"device_key_package"`
	SigningKey              []byte  `json:"signing_key"`
	ChallengeSignature      []byte  `json:"challenge_signature"`
	DeviceList              []byte  `json:"device_list,omitempty"`
}

func (a *API) reserveRegistrationEnrollment(w http.ResponseWriter, r *http.Request) {
	var req struct {
		InviteCode string `json:"invite_code"`
	}
	if !decodeJSON(w, r, &req) {
		return
	}
	reservation, err := a.Store.ReserveRegistrationEnrollment(r.Context(), req.InviteCode)
	if errors.Is(err, storage.ErrInviteInvalid) {
		writeError(w, http.StatusBadRequest, "invalid_invite")
		return
	}
	if err != nil {
		writeError(w, http.StatusInternalServerError, "enrollment_reservation_failed")
		return
	}
	writeJSON(w, http.StatusCreated, enrollmentReservationResponse(reservation))
}

func (a *API) register(w http.ResponseWriter, r *http.Request) {
	var req registerRequest
	if !decodeJSON(w, r, &req) {
		return
	}
	if !validUsername(req.Username) || !validOptionalEmail(req.Email) {
		writeError(w, http.StatusBadRequest, "invalid_identity")
		return
	}
	// The policy check is cheap; the hash itself waits until the enrollment
	// proof holds, so an anonymous caller without one cannot spend a
	// password-hashing slot.
	if err := auth.ValidatePassword(req.Password); err != nil {
		writePasswordHashFailure(w, err)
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
		r, req.EnrollmentReservationID, "register", req.SigningKey, req.DeviceKeyPackage, req.ChallengeSignature,
	)
	if !ok {
		writeError(w, http.StatusBadRequest, "invalid_enrollment")
		return
	}
	passwordHash, err := hashNewPassword(r.Context(), auth.Anonymous, req.Password)
	if err != nil {
		writePasswordHashFailure(w, err)
		return
	}
	token, tokenHash, err := auth.NewToken()
	if err != nil {
		writeError(w, http.StatusInternalServerError, "token_create_failed")
		return
	}
	deviceSecret, deviceAuthHash, err := auth.NewToken()
	if err != nil {
		writeError(w, http.StatusInternalServerError, "device_secret_create_failed")
		return
	}
	created, err := a.Store.RegisterWithInvite(r.Context(), storage.RegisterInput{
		EnrollmentReservationID: reservation.ID,
		InviteCode:              req.InviteCode,
		DeviceList:              req.DeviceList,
		Username:                req.Username,
		Email:                   req.Email,
		PasswordHash:            passwordHash,
		DeviceName:              req.DeviceName,
		KeyPackage:              req.DeviceKeyPackage,
		SigningKey:              req.SigningKey,
		DeviceAuthHash:          deviceAuthHash,
		SessionHash:             tokenHash,
	})
	if err != nil {
		if errors.Is(err, storage.ErrInviteInvalid) {
			writeError(w, http.StatusBadRequest, "invalid_invite")
			return
		}
		if errors.Is(err, storage.ErrEnrollmentInvalid) {
			writeError(w, http.StatusBadRequest, "invalid_enrollment")
			return
		}
		if errors.Is(err, storage.ErrInvalidDeviceList) {
			writeError(w, http.StatusBadRequest, "invalid_device_list")
			return
		}
		writeError(w, http.StatusInternalServerError, "register_failed")
		return
	}
	a.recordAuditEvent(r.Context(), &created.Account.ID, "account.registered", map[string]string{"device_id": created.Device.ID})
	writeJSON(w, http.StatusCreated, map[string]interface{}{"account": created.Account, "device": created.Device, "token": token, "device_secret": deviceSecret})
}

func enrollmentReservationResponse(reservation storage.EnrollmentReservation) map[string]interface{} {
	response := map[string]interface{}{
		"id":         reservation.ID,
		"account_id": reservation.AccountID,
		"device_id":  reservation.DeviceID,
		"challenge":  reservation.Challenge,
		"expires_at": reservation.ExpiresAt,
	}
	if reservation.ProtocolVersion != "" {
		response["protocol_version"] = reservation.ProtocolVersion
		response["link_nonce"] = reservation.LinkNonce
		response["existing_device_id"] = reservation.ExistingDeviceID
		response["existing_signing_key"] = reservation.ExistingSigningKey
	}
	if len(reservation.SourceCommitment) != 0 {
		response["source_commitment"] = reservation.SourceCommitment
	}
	return response
}

func (a *API) verifyEnrollment(
	r *http.Request,
	reservationID string,
	kind string,
	signingKey []byte,
	keyPackage []byte,
	signature []byte,
) (storage.EnrollmentReservation, bool) {
	if len(signingKey) != devicesig.PublicKeySize || len(signature) != devicesig.SignatureSize {
		return storage.EnrollmentReservation{}, false
	}
	reservation, err := a.Store.EnrollmentReservation(r.Context(), reservationID)
	if err != nil || reservation.Kind != kind {
		return storage.EnrollmentReservation{}, false
	}
	proof := enrollmentProofMessage(reservation.Challenge, signingKey, keyPackage)
	if !devicesig.Verify(signingKey, proof, signature) {
		return storage.EnrollmentReservation{}, false
	}
	return reservation, true
}

func enrollmentProofMessage(challenge, signingKey, keyPackage []byte) []byte {
	keyPackageHash := sha256.Sum256(keyPackage)
	proof := []byte("veritra-enrollment-proof-v1")
	var challengeLength [2]byte
	binary.BigEndian.PutUint16(challengeLength[:], uint16(len(challenge)))
	proof = append(proof, challengeLength[:]...)
	proof = append(proof, challenge...)
	proof = append(proof, signingKey...)
	proof = append(proof, keyPackageHash[:]...)
	return proof
}

type inviteRequest struct {
	MaxUses   int        `json:"max_uses"`
	ExpiresAt *time.Time `json:"expires_at,omitempty"`
}

func (a *API) createInvite(w http.ResponseWriter, r *http.Request, principal domain.Principal) {
	if !domain.CanManageInvites(principal.Role) {
		writeError(w, http.StatusForbidden, "forbidden")
		return
	}
	var req inviteRequest
	if !decodeJSON(w, r, &req) {
		return
	}
	if req.ExpiresAt != nil {
		now := time.Now().UTC()
		if !req.ExpiresAt.After(now) {
			writeError(w, http.StatusBadRequest, "invalid_expires_at")
			return
		}
		if req.ExpiresAt.Sub(now) > 90*24*time.Hour {
			writeError(w, http.StatusBadRequest, "expires_at_too_far")
			return
		}
	}
	if req.ExpiresAt == nil {
		defaultExpiry := time.Now().UTC().Add(7 * 24 * time.Hour)
		req.ExpiresAt = &defaultExpiry
	}
	if req.MaxUses < 0 || req.MaxUses > 10000 {
		writeError(w, http.StatusBadRequest, "invalid_max_uses")
		return
	}
	invite, err := a.Store.CreateInvite(r.Context(), principal.AccountID, req.MaxUses, req.ExpiresAt)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "invite_create_failed")
		return
	}
	a.recordAuditEvent(r.Context(), &principal.AccountID, "invite.created", map[string]interface{}{"invite_id": invite.ID, "max_uses": invite.MaxUses})
	writeJSON(w, http.StatusCreated, invite)
}

func (a *API) revokeInvite(w http.ResponseWriter, r *http.Request, principal domain.Principal) {
	if !domain.CanManageInvites(principal.Role) {
		writeError(w, http.StatusForbidden, "forbidden")
		return
	}
	inviteID := strings.TrimSpace(r.PathValue("id"))
	if inviteID == "" {
		writeError(w, http.StatusBadRequest, "invalid_invite_id")
		return
	}
	if err := a.Store.RevokeInvite(r.Context(), principal.AccountID, inviteID); err != nil {
		handleStorageError(w, err)
		return
	}
	a.recordAuditEvent(r.Context(), &principal.AccountID, "invite.revoked", map[string]string{"invite_id": inviteID})
	w.WriteHeader(http.StatusNoContent)
}

func (a *API) listInvites(w http.ResponseWriter, r *http.Request, principal domain.Principal) {
	if !domain.CanManageInvites(principal.Role) {
		writeError(w, http.StatusForbidden, "forbidden")
		return
	}
	invites, err := a.Store.ListInvites(r.Context(), principal.AccountID)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "invites_list_failed")
		return
	}
	writeJSON(w, http.StatusOK, map[string]interface{}{"invites": invites})
}

func (a *API) listDevices(w http.ResponseWriter, r *http.Request, principal domain.Principal) {
	limit, _ := strconv.Atoi(r.URL.Query().Get("limit"))
	if limit <= 0 || limit > 200 {
		limit = 100
	}
	devices, err := a.Store.ListDevicesPage(r.Context(), principal.AccountID, limit, strings.TrimSpace(r.URL.Query().Get("after")))
	if err != nil {
		writeError(w, http.StatusInternalServerError, "devices_list_failed")
		return
	}
	writeJSON(w, http.StatusOK, map[string]interface{}{"devices": devices})
}

type createDeviceLinkRequest struct {
	Code             string `json:"code"`
	ExpiresInSeconds int64  `json:"expires_in_seconds,omitempty"`
}

func (a *API) createDeviceLink(w http.ResponseWriter, r *http.Request, principal domain.Principal) {
	if principal.DeviceID == "" {
		writeError(w, http.StatusBadRequest, "device_session_required")
		return
	}
	var req createDeviceLinkRequest
	if !decodeOptionalJSON(w, r, &req) {
		return
	}
	link, err := a.Store.CreateDeviceLink(r.Context(), principal.AccountID, principal.DeviceID, time.Duration(req.ExpiresInSeconds)*time.Second, req.Code)
	if err != nil {
		handleStorageError(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, map[string]interface{}{"device_link": deviceLinkPayload(link)})
}

type claimDeviceLinkRequest struct {
	EnrollmentReservationID string `json:"enrollment_reservation_id"`
	Code                    string `json:"code"`
	DeviceName              string `json:"device_name"`
	DeviceKeyPackage        []byte `json:"device_key_package"`
	SigningKey              []byte `json:"signing_key,omitempty"`
	ChallengeSignature      []byte `json:"challenge_signature"`
	TranscriptHash          []byte `json:"transcript_hash"`
	ClaimTag                []byte `json:"claim_tag"`
}

func (a *API) reserveDeviceLinkEnrollment(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Code string `json:"code"`
	}
	if !decodeJSON(w, r, &req) {
		return
	}
	reservation, err := a.Store.ReserveDeviceLinkEnrollment(r.Context(), req.Code)
	if errors.Is(err, storage.ErrDeviceLinkInvalid) {
		writeError(w, http.StatusBadRequest, "invalid_device_link")
		return
	}
	if err != nil {
		writeError(w, http.StatusInternalServerError, "enrollment_reservation_failed")
		return
	}
	writeJSON(w, http.StatusCreated, enrollmentReservationResponse(reservation))
}

func (a *API) claimDeviceLink(w http.ResponseWriter, r *http.Request) {
	var req claimDeviceLinkRequest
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
	if len(req.SigningKey) != devicesig.PublicKeySize || len(req.ChallengeSignature) != devicesig.SignatureSize || len(req.TranscriptHash) != sha256.Size || len(req.ClaimTag) != sha256.Size {
		writeError(w, http.StatusBadRequest, "invalid_enrollment")
		return
	}
	reservation, err := a.Store.DeviceLinkEnrollment(
		r.Context(), req.Code, req.EnrollmentReservationID,
	)
	if err != nil || !devicesig.Verify(
		req.SigningKey,
		enrollmentProofMessage(reservation.Challenge, req.SigningKey, req.DeviceKeyPackage),
		req.ChallengeSignature,
	) {
		writeError(w, http.StatusBadRequest, "invalid_enrollment")
		return
	}
	claimToken, claimTokenHash, err := auth.NewToken()
	if err != nil {
		writeError(w, http.StatusInternalServerError, "claim_token_create_failed")
		return
	}
	deviceSecret, deviceAuthHash, err := auth.NewToken()
	if err != nil {
		writeError(w, http.StatusInternalServerError, "device_secret_create_failed")
		return
	}
	link, err := a.Store.ClaimDeviceLink(r.Context(), req.Code, req.DeviceName, req.DeviceKeyPackage, req.SigningKey, req.TranscriptHash, req.ClaimTag, claimTokenHash, deviceAuthHash)
	if err != nil {
		if errors.Is(err, storage.ErrDeviceLinkInvalid) {
			writeError(w, http.StatusBadRequest, "invalid_device_link")
			return
		}
		writeError(w, http.StatusInternalServerError, "device_link_claim_failed")
		return
	}
	writeJSON(w, http.StatusAccepted, map[string]interface{}{"device_link": deviceLinkPayload(link), "claim_token": claimToken, "device_secret": deviceSecret})
}

func (a *API) deviceLinkSubroute(w http.ResponseWriter, r *http.Request) {
	parts := deviceLinkPathParts(r.URL.Path)
	if len(parts) == 1 && parts[0] != "" && r.Method == http.MethodGet {
		principal, ok := a.authenticate(w, r)
		if !ok {
			return
		}
		link, err := a.Store.DeviceLinkForAccount(r.Context(), parts[0], principal.AccountID)
		if err != nil {
			handleStorageError(w, err)
			return
		}
		writeJSON(w, http.StatusOK, map[string]interface{}{"device_link": deviceLinkPayload(link)})
		return
	}
	if len(parts) != 2 {
		writeError(w, http.StatusNotFound, "not_found")
		return
	}
	linkID := parts[0]
	switch {
	case parts[1] == "approve" && r.Method == http.MethodPost:
		principal, ok := a.authenticate(w, r)
		if !ok {
			return
		}
		// The approval is signed into the device list by the approving device.
		if principal.DeviceID == "" {
			writeError(w, http.StatusBadRequest, "device_session_required")
			return
		}
		if !recentlyAuthenticated(principal) {
			writeError(w, http.StatusForbidden, "recent_auth_required")
			return
		}
		var req struct {
			TranscriptHash []byte `json:"transcript_hash"`
			ApprovalTag    []byte `json:"approval_tag"`
			DeviceList     []byte `json:"device_list,omitempty"`
		}
		if !decodeJSON(w, r, &req) {
			return
		}
		if len(req.TranscriptHash) != sha256.Size || len(req.ApprovalTag) != sha256.Size {
			writeError(w, http.StatusBadRequest, "transcript_hash_required")
			return
		}
		if !checkDeviceListField(w, req.DeviceList) {
			return
		}
		link, device, eventID, notices, listResult, err := a.Store.ApproveDeviceLinkWithDeviceList(r.Context(), linkID, principal.AccountID, principal.DeviceID, req.TranscriptHash, req.ApprovalTag, req.DeviceList)
		if err != nil {
			switch {
			case errors.Is(err, storage.ErrDeviceLinkVerificationFailed):
				writeError(w, http.StatusBadRequest, "transcript_mismatch")
			case errors.Is(err, storage.ErrDeviceLinkInvalid):
				writeError(w, http.StatusBadRequest, "invalid_device_link")
			default:
				handleStorageError(w, err)
			}
			return
		}
		payload := map[string]interface{}{"device": device, "device_link_id": link.ID}
		a.publishCommittedEvent(r.Context(), []string{principal.AccountID}, realtime.Event{Version: "v1", Type: "device.updated", ID: eventID, Payload: payload, CreatedAt: time.Now().UTC()})
		a.publishDeviceListEvent(r, principal.AccountID, listResult, devicelist.ChangeAdd)
		a.publishMemberLinkNotices(r.Context(), notices)
		a.recordAuditEvent(r.Context(), &principal.AccountID, "device_link.approved", map[string]string{"link_id": link.ID, "device_id": device.ID})
		writeJSON(w, http.StatusOK, map[string]interface{}{"device_link": deviceLinkPayload(link), "device": device})
	case parts[1] == "claim-status" && r.Method == http.MethodGet:
		// The claim token is sent via header to keep it out of access logs.
		claimToken := strings.TrimSpace(r.Header.Get("X-Veritra-Claim-Token"))
		if claimToken == "" {
			writeError(w, http.StatusBadRequest, "claim_token_required")
			return
		}
		sessionToken, sessionTokenHash, err := auth.NewToken()
		if err != nil {
			writeError(w, http.StatusInternalServerError, "token_create_failed")
			return
		}
		linked, err := a.Store.ConsumeApprovedDeviceLink(r.Context(), linkID, auth.HashToken(claimToken), sessionTokenHash, time.Time{})
		if err != nil {
			switch {
			case errors.Is(err, storage.ErrDeviceLinkNotReady):
				writeJSON(w, http.StatusAccepted, map[string]string{"state": "pending_approval"})
			case errors.Is(err, storage.ErrDeviceLinkInvalid):
				writeError(w, http.StatusBadRequest, "invalid_device_link")
			default:
				writeError(w, http.StatusInternalServerError, "device_link_status_failed")
			}
			return
		}
		// The transcript and tag come from the transaction that consumed the
		// link, so a committed session token is always delivered.
		writeJSON(w, http.StatusOK, map[string]interface{}{"account": linked.Account, "device": linked.Device, "token": sessionToken, "transcript_hash": linked.TranscriptHash, "approval_tag": linked.ApprovalTag})
	default:
		writeError(w, http.StatusNotFound, "not_found")
	}
}

// createCommunityRequest takes no name: a non-empty one is refused (C3). The
// field stays only so an older app's name is refused, not silently dropped.
type createCommunityRequest struct {
	Name string `json:"name"`
}

func (a *API) logout(w http.ResponseWriter, r *http.Request, principal domain.Principal) {
	token := bearerToken(r)
	if token == "" {
		writeError(w, http.StatusUnauthorized, "unauthorized")
		return
	}
	if err := a.Store.DeleteSession(r.Context(), auth.HashToken(token)); err != nil {
		handleStorageError(w, err)
		return
	}
	a.Hub.DisconnectDevice(principal.AccountID, principal.DeviceID)
	a.recordAuditEvent(r.Context(), &principal.AccountID, "session.logout", map[string]string{"device_id": principal.DeviceID})
	w.WriteHeader(http.StatusNoContent)
}

func (a *API) reauthenticate(w http.ResponseWriter, r *http.Request, principal domain.Principal) {
	var req struct {
		Password     string `json:"password"`
		DeviceSecret string `json:"device_secret"`
	}
	if !decodeJSON(w, r, &req) {
		return
	}
	backoffKeys := a.reauthenticationBackoffKeys(r, principal)
	if retryAfter := a.LoginBackoff.RetryAfterAny(loginBackoffNow(), backoffKeys...); retryAfter > 0 {
		writeRetryError(w, "reauth_backoff", retryAfter)
		return
	}
	passwordHash, deviceAuthHash, err := a.Store.ReauthenticationRecord(r.Context(), principal.AccountID, principal.DeviceID)
	if err != nil && !errors.Is(err, storage.ErrUnauthorized) {
		// A storage failure says nothing about the password: answer it as
		// transient and do not count it towards the reauth backoff.
		a.refuseSessionLookup(w, r, err)
		return
	}
	passwords := a.passwordService()
	check, verifyErr := passwords.Verify(r.Context(), auth.SignedIn, passwordHash, req.Password)
	if verifyErr != nil {
		writePasswordHashFailure(w, verifyErr)
		return
	}
	deviceOK := err == nil && deviceAuthHash != "" && subtle.ConstantTimeCompare([]byte(auth.HashToken(req.DeviceSecret)), []byte(deviceAuthHash)) == 1
	if err != nil || !check.OK || !deviceOK {
		if retryAfter := a.LoginBackoff.FailedAny(loginBackoffNow(), backoffKeys...); retryAfter > 0 {
			writeRetryError(w, "reauth_backoff", retryAfter)
			return
		}
		writeError(w, http.StatusUnauthorized, "invalid_credentials")
		return
	}
	passwords.Upgrade(r.Context(), principal.AccountID, passwordHash, req.Password, check)
	token := bearerToken(r)
	if token == "" {
		writeError(w, http.StatusUnauthorized, "unauthorized")
		return
	}
	if r.Header.Get(sessionRotationHeader) == "1" {
		a.rotateReauthenticatedSession(w, r, principal, token, backoffKeys)
		return
	}
	if err := a.Store.MarkSessionRecentlyAuthenticated(r.Context(), auth.HashToken(token)); err != nil {
		// Only a session that is gone is a 401; the app ends its session
		// on one. A storage failure is transient (refuseSessionLookup).
		a.refuseSessionLookup(w, r, err)
		return
	}
	a.LoginBackoff.SucceededAny(backoffKeys...)
	a.recordAuditEvent(r.Context(), &principal.AccountID, "session.reauthenticated", map[string]string{"device_id": principal.DeviceID})
	w.WriteHeader(http.StatusNoContent)
}

// rotateReauthenticatedSession issues a new token for a session whose holder
// just proved password and device secret (storage.RotateSession has the
// rules). The device's realtime sockets are closed, because they were opened
// with the old token; the client reconnects with the new one.
func (a *API) rotateReauthenticatedSession(w http.ResponseWriter, r *http.Request, principal domain.Principal, presentedToken string, backoffKeys []string) {
	token, tokenHash, err := auth.NewToken()
	if err != nil {
		writeError(w, http.StatusInternalServerError, "token_create_failed")
		return
	}
	if err := a.Store.RotateSession(r.Context(), auth.HashToken(presentedToken), tokenHash); err != nil {
		if errors.Is(err, storage.ErrUnauthorized) {
			writeError(w, http.StatusUnauthorized, "unauthorized")
			return
		}
		writeError(w, http.StatusInternalServerError, "session_rotate_failed")
		return
	}
	a.LoginBackoff.SucceededAny(backoffKeys...)
	a.Hub.DisconnectDevice(principal.AccountID, principal.DeviceID)
	a.recordAuditEvent(r.Context(), &principal.AccountID, "session.reauthenticated", map[string]string{"device_id": principal.DeviceID, "token_rotated": "true"})
	writeJSON(w, http.StatusOK, map[string]string{"token": token})
}

// loginBackoffKeys returns the two budgets a login attempt can count against.
// The source key (client address, device, username) takes every failure. The
// account-device key (username and device, from any source) is checked and
// counted only for requests that presented that device's valid secret.
func (a *API) loginBackoffKeys(r *http.Request, username, deviceID string) (source, accountDevice string) {
	user := strings.ToLower(strings.TrimSpace(username))
	device := strings.TrimSpace(deviceID)
	return "login-source-device\x00" + a.clientIP(r) + "\x00" + device + "\x00" + user,
		"login-account-device\x00" + user + "\x00" + device
}

func (a *API) reauthenticationBackoffKeys(r *http.Request, principal domain.Principal) []string {
	return []string{
		"reauth-session\x00" + auth.HashToken(bearerToken(r)),
		"reauth-account-device\x00" + principal.AccountID + "\x00" + principal.DeviceID,
		"reauth-source-account-device\x00" + a.clientIP(r) + "\x00" + principal.AccountID + "\x00" + principal.DeviceID,
	}
}

func (a *API) changePassword(w http.ResponseWriter, r *http.Request, principal domain.Principal) {
	var req struct {
		NewPassword string `json:"new_password"`
	}
	if !decodeJSON(w, r, &req) {
		return
	}
	// A new password equal to the current one changes nothing, yet the
	// client would report the account secured again (K0 forced follow-up
	// after recovery, D79). Refuse it against the stored hash.
	currentHash, _, err := a.Store.ReauthenticationRecord(r.Context(), principal.AccountID, principal.DeviceID)
	if err != nil {
		handleStorageError(w, err)
		return
	}
	same, err := a.passwordService().Verify(r.Context(), auth.SignedIn, currentHash, req.NewPassword)
	if err != nil {
		writePasswordHashFailure(w, err)
		return
	}
	if same.OK {
		writeError(w, http.StatusBadRequest, "password_unchanged")
		return
	}
	hash, err := auth.HashPasswordContext(r.Context(), auth.SignedIn, req.NewPassword)
	if err != nil {
		writePasswordHashFailure(w, err)
		return
	}
	token := bearerToken(r)
	if token == "" {
		writeError(w, http.StatusUnauthorized, "unauthorized")
		return
	}
	if err := a.Store.ChangePassword(r.Context(), principal.AccountID, auth.HashToken(token), hash); err != nil {
		handleStorageError(w, err)
		return
	}
	a.disconnectAccountForRevocation(principal)
	a.recordAuditEvent(r.Context(), &principal.AccountID, "account.password_changed", map[string]string{"device_id": principal.DeviceID})
	w.WriteHeader(http.StatusNoContent)
}

// disconnectAccountForRevocation closes every realtime socket of the account
// after other sessions and the caller's rotated-out token were revoked. The
// caller's own device is included because a socket there may have been opened
// with the rotated-out token; the client reconnects with its current token.
func (a *API) disconnectAccountForRevocation(principal domain.Principal) {
	a.Hub.DisconnectAccountExceptDevice(principal.AccountID, principal.DeviceID)
	a.Hub.DisconnectDevice(principal.AccountID, principal.DeviceID)
}

// logoutAll revokes every session for the account except the caller's current
// one, letting a user sign out other (possibly lost) devices without locking
// themselves out of the device making the request.
func (a *API) logoutAll(w http.ResponseWriter, r *http.Request, principal domain.Principal) {
	keep := ""
	if token := bearerToken(r); token != "" {
		keep = auth.HashToken(token)
	}
	if _, err := a.Store.DeleteAccountSessionsExcept(r.Context(), principal.AccountID, keep); err != nil {
		handleStorageError(w, err)
		return
	}
	a.disconnectAccountForRevocation(principal)
	a.recordAuditEvent(r.Context(), &principal.AccountID, "session.logout_others", map[string]string{"device_id": principal.DeviceID})
	w.WriteHeader(http.StatusNoContent)
}

// revokeDevice marks one of the caller's devices revoked and drops its sessions.
// Auth rejects the revoked device on its next request.
func (a *API) revokeDevice(w http.ResponseWriter, r *http.Request, principal domain.Principal) {
	deviceID := strings.TrimSpace(r.PathValue("id"))
	if deviceID == "" {
		writeError(w, http.StatusBadRequest, "invalid_device_id")
		return
	}
	// The optional body carries the change-3 version the caller signed. A
	// revocation with none is still taken (an old client, or a device the
	// list cannot be signed for): a listed device repairs the list later.
	var req struct {
		DeviceList []byte `json:"device_list,omitempty"`
	}
	if !decodeOptionalJSON(w, r, &req) || !checkDeviceListField(w, req.DeviceList) {
		return
	}
	// A version has to be signed by the calling device.
	if len(req.DeviceList) != 0 && principal.DeviceID == "" {
		writeError(w, http.StatusBadRequest, "device_session_required")
		return
	}
	revoked, err := a.Store.RevokeDeviceWithDeviceList(r.Context(), principal.AccountID, principal.DeviceID, deviceID, req.DeviceList)
	if err != nil {
		handleStorageError(w, err)
		return
	}
	a.announceDeviceRevoked(r, principal.AccountID, deviceID, revoked)
	w.WriteHeader(http.StatusNoContent)
}

// announceDeviceRevoked publishes live what a committed revocation of one of
// the account's own devices wrote, ends the device's connections and records
// it.
func (a *API) announceDeviceRevoked(r *http.Request, accountID, deviceID string, revoked storage.DeviceRevocation) {
	payload := map[string]string{"device_id": deviceID}
	a.publishCommittedEvent(r.Context(), []string{accountID}, realtime.Event{Version: "v1", Type: "device.revoked", ID: revoked.EventID, Payload: payload, CreatedAt: time.Now().UTC()})
	a.publishDeviceListEvent(r, accountID, revoked.DeviceList, devicelist.ChangeRemove)
	a.publishRevocationsPending(r.Context(), accountID, deviceID, revoked.MLSRevocations)
	a.Hub.DisconnectDevice(accountID, deviceID)
	a.recordAuditEvent(r.Context(), &accountID, "device.revoked", map[string]string{"device_id": deviceID})
}
