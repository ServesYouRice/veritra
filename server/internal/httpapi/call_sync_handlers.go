package httpapi

import (
	"crypto/hmac"
	"crypto/sha1"
	"encoding/base64"
	"encoding/json"
	"errors"
	"net/http"
	"strconv"
	"strings"
	"time"

	"private-messenger/server/internal/domain"
	"private-messenger/server/internal/realtime"
	"private-messenger/server/internal/storage"
)

func (a *API) callConfig(w http.ResponseWriter, _ *http.Request, principal domain.Principal) {
	if len(a.TURNURLs) == 0 || a.TURNSharedSecret == "" {
		writeJSON(w, http.StatusOK, map[string]any{"enabled": false, "ice_servers": []any{}})
		return
	}
	expires := time.Now().UTC().Add(10 * time.Minute)
	username := strconv.FormatInt(expires.Unix(), 10) + ":" + principal.AccountID
	mac := hmac.New(sha1.New, []byte(a.TURNSharedSecret))
	_, _ = mac.Write([]byte(username))
	credential := base64.StdEncoding.EncodeToString(mac.Sum(nil))
	writeJSON(w, http.StatusOK, map[string]any{"enabled": true, "ice_servers": []any{
		map[string]any{"urls": a.TURNURLs, "username": username, "credential": credential},
	}, "expires_at": expires})
}

func (a *API) createCall(w http.ResponseWriter, r *http.Request, principal domain.Principal) {
	var req struct {
		ConversationID string          `json:"conversation_id"`
		Metadata       json.RawMessage `json:"metadata,omitempty"`
	}
	if !decodeJSON(w, r, &req) {
		return
	}
	if !validCallMetadata(req.Metadata) || callMetadataSenderDevice(req.Metadata) != principal.DeviceID {
		writeError(w, http.StatusBadRequest, "invalid_call_metadata")
		return
	}
	call, eventID, err := a.Store.CreateCallSessionWithSyncEvent(r.Context(), req.ConversationID, principal.AccountID, req.Metadata)
	if err != nil {
		handleStorageError(w, err)
		return
	}
	members := a.conversationRecipientsForSender(r.Context(), req.ConversationID, principal.AccountID)
	a.publishCommittedEvent(r.Context(), members, realtime.Event{Version: "v1", Type: "call.signaling", ID: eventID, ConversationID: req.ConversationID, Payload: call, CreatedAt: time.Now().UTC()})
	writeJSON(w, http.StatusCreated, call)
}

func (a *API) listCalls(w http.ResponseWriter, r *http.Request, principal domain.Principal) {
	conversationID := strings.TrimSpace(r.URL.Query().Get("conversation_id"))
	if conversationID == "" {
		writeError(w, http.StatusBadRequest, "conversation_id_required")
		return
	}
	calls, err := a.Store.ListCallSessions(r.Context(), conversationID, principal.AccountID, 100)
	if err != nil {
		handleStorageError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]interface{}{"calls": calls})
}

func (a *API) callSubroute(w http.ResponseWriter, r *http.Request, principal domain.Principal) {
	parts := strings.Split(strings.Trim(strings.TrimPrefix(r.URL.Path, "/api/v1/calls/"), "/"), "/")
	if len(parts) != 2 || parts[0] == "" || parts[1] != "state" || r.Method != http.MethodPost {
		writeError(w, http.StatusNotFound, "not_found")
		return
	}
	var req struct {
		State           string          `json:"state"`
		ExpectedVersion int64           `json:"expected_version"`
		Metadata        json.RawMessage `json:"metadata,omitempty"`
	}
	if !decodeJSON(w, r, &req) {
		return
	}
	if req.ExpectedVersion <= 0 {
		writeError(w, http.StatusBadRequest, "invalid_call_version")
		return
	}
	if len(req.Metadata) > 0 && (!validCallMetadata(req.Metadata) || callMetadataSenderDevice(req.Metadata) != principal.DeviceID) {
		writeError(w, http.StatusBadRequest, "invalid_call_metadata")
		return
	}
	call, eventID, err := a.Store.TransitionCallSessionWithSyncEvent(r.Context(), parts[0], principal.AccountID, req.ExpectedVersion, req.State, req.Metadata)
	if err != nil {
		handleStorageError(w, err)
		return
	}
	members := a.conversationRecipientsForSender(r.Context(), call.ConversationID, principal.AccountID)
	a.publishCommittedEvent(r.Context(), members, realtime.Event{Version: "v1", Type: "call.state", ID: eventID, ConversationID: call.ConversationID, Payload: call, CreatedAt: time.Now().UTC()})
	writeJSON(w, http.StatusOK, call)
}

func callMetadataSenderDevice(raw json.RawMessage) string {
	var value struct {
		SenderDeviceID string `json:"sender_device_id"`
	}
	if json.Unmarshal(raw, &value) != nil {
		return ""
	}
	return value.SenderDeviceID
}

func validCallMetadata(raw json.RawMessage) bool {
	if len(raw) == 0 {
		return true
	}
	if len(raw) > 64<<10 || containsPlaintextMessageKey(raw) {
		return false
	}
	var fields map[string]json.RawMessage
	if err := json.Unmarshal(raw, &fields); err != nil || len(fields) != 5 {
		return false
	}
	for _, name := range []string{"version", "ciphertext", "protocol", "sender_device_id", "action_id"} {
		if _, ok := fields[name]; !ok {
			return false
		}
	}
	var envelope struct {
		Version        int    `json:"version"`
		Ciphertext     []byte `json:"ciphertext"`
		Protocol       string `json:"protocol"`
		SenderDeviceID string `json:"sender_device_id"`
		ActionID       string `json:"action_id"`
	}
	if err := json.Unmarshal(raw, &envelope); err != nil {
		return false
	}
	return envelope.Version == 1 &&
		len(envelope.Ciphertext) > 0 &&
		len(envelope.Ciphertext) <= 48<<10 &&
		envelope.Protocol == "mls10-openmls-v1" &&
		len(envelope.SenderDeviceID) > 0 && len(envelope.SenderDeviceID) <= 128 &&
		len(envelope.ActionID) > 0 && len(envelope.ActionID) <= 128
}

func (a *API) syncEvents(w http.ResponseWriter, r *http.Request, principal domain.Principal) {
	after, _ := strconv.ParseInt(r.URL.Query().Get("after"), 10, 64)
	limit, _ := strconv.Atoi(r.URL.Query().Get("limit"))
	// The scan budget and the scan position always apply (D92, D134,
	// TASK-209): a request without ?scan=bounded is served the same bounded
	// page, so no caller can start an unbounded scan of the hidden tail.
	sealed := a.noteSealedReader(r, principal)
	page, err := a.Store.ListSyncPageWith(r.Context(), principal.AccountID, principal.DeviceID, after, limit, storage.SyncReadOptions{Bounded: true, Sealed: sealed})
	if err != nil {
		if errors.Is(err, storage.ErrSyncCursorExpired) {
			epoch, oldest, latest, boundsErr := a.Store.SyncBounds(r.Context(), principal.AccountID)
			if boundsErr != nil {
				writeError(w, http.StatusInternalServerError, "sync_events_failed")
				return
			}
			// The events after this cursor are gone, so an MLS device cannot
			// catch up by jumping ahead: it must be linked again or restored
			// from a backup (I33).
			writeJSON(w, http.StatusConflict, map[string]interface{}{"error": "device_recovery_required", "sync_epoch": epoch, "oldest_event_id": oldest, "latest_event_id": latest})
			return
		}
		writeError(w, http.StatusInternalServerError, "sync_events_failed")
		return
	}
	events := page.Events
	if events == nil {
		events = []domain.SyncEvent{}
	}
	// The bounds walk each conversation's edges, which costs a hidden run's
	// length per page. A client reads them from a 409 only, so a 200 carries
	// the epoch alone.
	epoch, err := a.Store.SyncEpoch(r.Context())
	if err != nil {
		writeError(w, http.StatusInternalServerError, "sync_events_failed")
		return
	}
	body := map[string]interface{}{
		"events":          events,
		"sync_epoch":      epoch,
		"scanned_through": page.ScannedThrough,
		"scan_truncated":  page.Truncated,
	}
	// Only reads here; a delivery that has to be written happens after the
	// response, off this goroutine.
	candidates := a.deliveryCandidates(r.Context(), principal.AccountID, events)
	writeJSON(w, http.StatusOK, body)
	a.recordDeliveredAsync(principal.AccountID, candidates)
}

// syncReadsSealed is the L2-3 opt-in (?sealed=1): the app reads
// message.sealed.created. An app from before sealed sender stops sync at an
// unknown message.* event (fail closed), so it is never sent one; it misses
// sealed posts instead, which the issuance gate (sealedEligible) keeps from
// happening while one of its devices is a member. The opt-in is the same
// whether or not the switch is on, and records nothing.
func syncReadsSealed(r *http.Request) bool {
	return r.URL.Query().Get("sealed") == "1"
}

// noteSealedReader returns the request's sealed opt-in and, while the
// switch is on, records the device as one that reads sealed events (once
// per device and process; the issuance gate reads it). A failed write only
// delays issuance, so it is logged and the read goes on.
func (a *API) noteSealedReader(r *http.Request, principal domain.Principal) bool {
	if !syncReadsSealed(r) {
		return false
	}
	if a.SealedSender && principal.DeviceID != "" {
		if _, done := a.sealedReaders.Load(principal.DeviceID); !done {
			if err := a.Store.NoteSealedCapableDevice(r.Context(), principal.DeviceID); err != nil {
				a.warn("sealed_reader_note_failed", "err", err)
			} else {
				a.sealedReaders.Store(principal.DeviceID, struct{}{})
			}
		}
	}
	return true
}

func (a *API) searchMetadata(w http.ResponseWriter, r *http.Request, principal domain.Principal) {
	limit, _ := strconv.Atoi(r.URL.Query().Get("limit"))
	offset, _ := strconv.Atoi(r.URL.Query().Get("offset"))
	results, err := a.Store.SearchMetadata(r.Context(), principal.AccountID, r.URL.Query().Get("q"), limit, offset)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "search_failed")
		return
	}
	normalizedLimit := normalizeLimit(limit, 20, 50)
	normalizedOffset := normalizeOffset(offset)
	response := map[string]interface{}{
		"results": results,
		"limit":   normalizedLimit,
		"offset":  normalizedOffset,
	}
	if len(results) == normalizedLimit {
		response["next_offset"] = normalizedOffset + len(results)
	}
	writeJSON(w, http.StatusOK, response)
}

func (a *API) exportAccount(w http.ResponseWriter, r *http.Request, principal domain.Principal) {
	limit := normalizeLimit(messageQueryLimit(r), 1000, 5000)
	before := strings.TrimSpace(r.URL.Query().Get("before"))
	export, err := a.Store.ExportAccount(r.Context(), principal.AccountID, storage.ExportAccountOptions{Limit: limit, BeforeID: before})
	if err != nil {
		handleStorageError(w, err)
		return
	}
	if err := a.Store.RecordAuditEvent(r.Context(), &principal.AccountID, "account.exported", map[string]string{
		"schema_version": export.ManifestVersion,
		"scope":          "account",
	}); err != nil {
		a.warn("account_export_audit_failed", "err", err)
		writeError(w, http.StatusInternalServerError, "export_audit_failed")
		return
	}
	response := map[string]interface{}{
		"manifest_version": export.ManifestVersion,
		"account":          export.Account,
		"devices":          export.Devices,
		"conversations":    export.Conversations,
		"messages":         export.Messages,
		"categories":       export.Categories,
		"limit":            limit,
	}
	// Passkeys: name and times only, never key material.
	passkeys, err := a.Store.ListPasskeys(r.Context(), principal.AccountID)
	if err != nil {
		handleStorageError(w, err)
		return
	}
	exported := make([]map[string]interface{}, 0, len(passkeys))
	for _, c := range passkeys {
		exported = append(exported, passkeyJSON(c))
	}
	response["passkeys"] = exported
	// Surface truncation explicitly so the client knows there may be more.
	if len(export.Messages) == limit && len(export.Messages) > 0 {
		response["next_before"] = export.Messages[len(export.Messages)-1].ID
	}
	writeJSON(w, http.StatusOK, response)
}

func (a *API) deleteAccount(w http.ResponseWriter, r *http.Request, principal domain.Principal) {
	deletion, err := a.Store.DeleteAccountWithOwnedServices(r.Context(), principal.AccountID)
	if err != nil {
		handleStorageError(w, err)
		return
	}
	for _, storageKey := range deletion.StorageKeys {
		a.completeQueuedBlobDeletion(r.Context(), storageKey)
	}
	a.Hub.DisconnectAccount(principal.AccountID)
	// The bots the account owned were revoked and suspended in the same
	// transaction (M6); announce those revocations as a device revocation
	// does and close the bots' sockets.
	for _, revoked := range deletion.ServiceRevocations {
		a.publishCommittedEvent(r.Context(), []string{revoked.AccountID}, realtime.Event{Version: "v1", Type: "device.revoked", ID: revoked.EventID,
			Payload: map[string]string{"device_id": revoked.DeviceID}, CreatedAt: time.Now().UTC()})
		a.publishRevocationsPending(r.Context(), revoked.AccountID, revoked.DeviceID, revoked.MLSRevocations)
		a.Hub.DisconnectDevice(revoked.AccountID, revoked.DeviceID)
	}
	for _, serviceAccountID := range deletion.ServiceAccountIDs {
		a.Hub.DisconnectAccount(serviceAccountID)
	}
	a.recordAuditEvent(r.Context(), &principal.AccountID, "account.deleted", nil)
	w.WriteHeader(http.StatusNoContent)
}

func (a *API) syncWebSocket(w http.ResponseWriter, r *http.Request) {
	principal, ok := a.authenticate(w, r)
	if !ok {
		return
	}
	remoteIP := a.clientIP(r)
	if a.beforeWebSocketRegister != nil {
		a.beforeWebSocketRegister()
	}
	client, err := a.Hub.Register(principal.AccountID, principal.DeviceID, remoteIP)
	if err != nil {
		w.Header().Set("Retry-After", "60")
		writeError(w, http.StatusTooManyRequests, "realtime_connection_limit")
		return
	}
	// Revocation deletes the session and then disconnects the device's
	// registered sockets, so a handshake that registered after that
	// disconnect would keep its subscription. Re-reading the session now,
	// after registration, closes the window: either the disconnect saw this
	// registration or this read sees the deleted session.
	if err := a.recheckSession(r, principal); err != nil {
		a.Hub.Unregister(client)
		a.refuseSessionLookup(w, r, err)
		return
	}
	_ = realtime.ServeWebSocket(w, r, client, principal.ExpiresAt, func() { a.Hub.Unregister(client) })
}

// recheckSession re-reads the request's session and returns
// storage.ErrUnauthorized unless it still belongs to principal. Any other
// error is a storage failure, not a verdict on the session.
func (a *API) recheckSession(r *http.Request, principal domain.Principal) error {
	tokenHash, ok := bearerTokenHash(r)
	if !ok {
		return storage.ErrUnauthorized
	}
	current, err := a.Store.PrincipalByTokenHash(r.Context(), tokenHash)
	if err != nil {
		return err
	}
	if current.AccountID != principal.AccountID || current.DeviceID != principal.DeviceID {
		return storage.ErrUnauthorized
	}
	return nil
}

type authedHandler func(http.ResponseWriter, *http.Request, domain.Principal)
