package httpapi

import (
	"context"
	"errors"
	"io"
	"math"
	"net/http"
	"strconv"
	"strings"
	"time"

	"private-messenger/server/internal/domain"
	"private-messenger/server/internal/realtime"
	"private-messenger/server/internal/storage"
)

func (a *API) createMLSMessage(w http.ResponseWriter, r *http.Request, principal domain.Principal) {
	if principal.DeviceID == "" {
		writeError(w, http.StatusBadRequest, "device_session_required")
		return
	}
	conversationID := strings.TrimSpace(r.PathValue("id"))
	var request struct {
		Kind               string `json:"kind"`
		RecipientDeviceID  string `json:"recipient_device_id,omitempty"`
		RevocationDeviceID string `json:"revocation_device_id,omitempty"`
		Payload            []byte `json:"payload"`
		IdempotencyKey     string `json:"idempotency_key"`
	}
	raw, err := io.ReadAll(http.MaxBytesReader(w, r.Body, maxMLSMessageBody))
	if err != nil || !decodeRawJSON(w, raw, &request) {
		if err != nil {
			writeError(w, http.StatusBadRequest, "invalid_body")
		}
		return
	}
	message, duplicate, err := a.Store.CreateMLSMessage(r.Context(), storage.CreateMLSMessageInput{
		ConversationID: conversationID, SenderAccountID: principal.AccountID,
		SenderDeviceID: principal.DeviceID, RecipientDeviceID: request.RecipientDeviceID,
		RevocationDeviceID: request.RevocationDeviceID,
		Kind:               request.Kind, Payload: request.Payload, IdempotencyKey: request.IdempotencyKey,
	})
	if err != nil {
		handleStorageError(w, err)
		return
	}
	if !duplicate {
		members, err := a.Store.ListConversationMembers(r.Context(), conversationID, principal.AccountID)
		if err == nil {
			accounts := make([]string, 0, len(members))
			for _, member := range members {
				accounts = append(accounts, member.AccountID)
			}
			a.publishCommittedEvent(r.Context(), accounts, realtime.Event{
				Version: "v1", Type: "mls.message.created", ID: message.SyncEventID,
				ConversationID: message.ConversationID,
				Payload:        map[string]string{"mls_message_id": message.ID, "kind": message.Kind},
				CreatedAt:      message.CreatedAt,
			})
		}
		a.publishRevocationCompleted(r.Context(), conversationID, principal.AccountID, message.RevocationDeviceID, message.RevocationCompletedEventID)
	}
	status := http.StatusCreated
	if duplicate {
		status = http.StatusOK
	}
	writeJSON(w, status, map[string]any{"mls_message": message})
}

func (a *API) listMLSRevocations(w http.ResponseWriter, r *http.Request, principal domain.Principal) {
	if principal.DeviceID == "" {
		writeError(w, http.StatusBadRequest, "device_session_required")
		return
	}
	items, err := a.Store.ListMLSRevocations(r.Context(), principal.AccountID, principal.DeviceID)
	if err != nil {
		handleStorageError(w, err)
		return
	}
	// key_packages_low: this device should publish more key packages. Every
	// catch-up reads this route, so the hint needs no request of its own.
	low, err := a.Store.KeyPackageSupplyLow(r.Context(), principal.DeviceID)
	if err != nil {
		handleStorageError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"mls_revocations": items, "key_packages_low": low})
}

func (a *API) confirmMLSRevocation(w http.ResponseWriter, r *http.Request, principal domain.Principal) {
	if principal.DeviceID == "" {
		writeError(w, http.StatusBadRequest, "device_session_required")
		return
	}
	conversationID := strings.TrimSpace(r.PathValue("id"))
	revokedDeviceID := strings.TrimSpace(r.PathValue("device_id"))
	eventID, err := a.Store.ConfirmMLSRevocation(r.Context(), conversationID, revokedDeviceID, principal.AccountID, principal.DeviceID)
	if err != nil {
		handleStorageError(w, err)
		return
	}
	a.publishRevocationCompleted(r.Context(), conversationID, principal.AccountID, revokedDeviceID, eventID)
	w.WriteHeader(http.StatusNoContent)
}

// publishRevocationCompleted announces the mls.revocation.completed event a
// commit or a confirmation recorded (eventID > 0) to the conversation's
// members, however the revocation reached completed.
func (a *API) publishRevocationCompleted(ctx context.Context, conversationID, requesterAccountID, revokedDeviceID string, eventID int64) {
	if eventID <= 0 {
		return
	}
	members, err := a.Store.ListConversationMembers(ctx, conversationID, requesterAccountID)
	if err != nil {
		return
	}
	accounts := make([]string, 0, len(members))
	for _, member := range members {
		accounts = append(accounts, member.AccountID)
	}
	a.publishCommittedEvent(ctx, accounts, realtime.Event{Version: "v1", Type: "mls.revocation.completed", ID: eventID,
		ConversationID: conversationID, Payload: map[string]string{"device_id": revokedDeviceID}, CreatedAt: time.Now().UTC()})
}

// publishRevocationsPending announces live the mls.revocation.pending events
// a device revocation recorded, each to its conversation's members: the
// same accounts and payload the durable event reaches through sync. Without
// it a coordinator on another account learns of the revocation only at its
// next catch-up for some other reason, and until its commit lands, messages
// in the group are still encrypted to the revoked device's leaf.
func (a *API) publishRevocationsPending(ctx context.Context, accountID, revokedDeviceID string, queued []storage.QueuedMLSRevocation) {
	for _, item := range queued {
		a.publishCommittedEvent(ctx, a.conversationMemberIDs(ctx, item.ConversationID), realtime.Event{Version: "v1", Type: "mls.revocation.pending", ID: item.EventID,
			ConversationID: item.ConversationID, Payload: map[string]string{"device_id": revokedDeviceID, "account_id": accountID}, CreatedAt: time.Now().UTC()})
	}
}

// AnnounceRevokedDevices announces live what a committed transaction revoked
// away from the device route (a deleted owner's bots, or the retention sweep
// ending a device link nobody finished) as that route does, and closes the
// devices' sockets.
func (a *API) AnnounceRevokedDevices(ctx context.Context, devices []storage.AccountDeviceRevocation) {
	for _, revoked := range devices {
		a.publishCommittedEvent(ctx, []string{revoked.AccountID}, realtime.Event{Version: "v1", Type: "device.revoked", ID: revoked.EventID,
			Payload: map[string]string{"device_id": revoked.DeviceID}, CreatedAt: time.Now().UTC()})
		a.publishRevocationsPending(ctx, revoked.AccountID, revoked.DeviceID, revoked.MLSRevocations)
		a.Hub.DisconnectDevice(revoked.AccountID, revoked.DeviceID)
	}
}

func (a *API) getMLSMessage(w http.ResponseWriter, r *http.Request, principal domain.Principal) {
	if principal.DeviceID == "" {
		writeError(w, http.StatusBadRequest, "device_session_required")
		return
	}
	message, err := a.Store.MLSMessage(r.Context(), strings.TrimSpace(r.PathValue("id")), principal.AccountID, principal.DeviceID)
	if err != nil {
		handleStorageError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"mls_message": message})
}

func (a *API) listMLSMessages(w http.ResponseWriter, r *http.Request, principal domain.Principal) {
	if principal.DeviceID == "" {
		writeError(w, http.StatusBadRequest, "device_session_required")
		return
	}
	after, _ := strconv.ParseInt(r.URL.Query().Get("after"), 10, 64)
	limit, _ := strconv.Atoi(r.URL.Query().Get("limit"))
	if after < 0 {
		writeError(w, http.StatusBadRequest, "invalid_cursor")
		return
	}
	messages, more, err := a.Store.ListMLSMessagesPage(r.Context(), principal.AccountID, principal.DeviceID, after, limit)
	if err != nil {
		handleStorageError(w, err)
		return
	}
	// more: the page stopped at storage.MLSMessagePageBytes before limit;
	// ask again after its last sync_event_id (D146).
	writeJSON(w, http.StatusOK, map[string]any{
		"mls_messages": messages,
		"more":         more,
		"server_time":  time.Now().UTC(),
	})
}

// createMLSCommitBundle accepts one commit with its Welcomes and roster
// change, only when it was built on the group's current epoch (card I51).
func (a *API) createMLSCommitBundle(w http.ResponseWriter, r *http.Request, principal domain.Principal) {
	if principal.DeviceID == "" {
		writeError(w, http.StatusBadRequest, "device_session_required")
		return
	}
	conversationID := strings.TrimSpace(r.PathValue("id"))
	var request struct {
		Epoch              *int64                 `json:"epoch"`
		IdempotencyKey     string                 `json:"idempotency_key"`
		Commit             []byte                 `json:"commit,omitempty"`
		Welcome            []byte                 `json:"welcome,omitempty"`
		Added              []storage.MLSDeviceRef `json:"added,omitempty"`
		Removed            []storage.MLSDeviceRef `json:"removed,omitempty"`
		RevocationDeviceID string                 `json:"revocation_device_id,omitempty"`
		RoleChange         bool                   `json:"role_change,omitempty"`
	}
	raw, err := io.ReadAll(http.MaxBytesReader(w, r.Body, maxMLSCommitBundleBody))
	if err != nil || !decodeRawJSON(w, raw, &request) {
		if err != nil {
			writeError(w, http.StatusBadRequest, "invalid_body")
		}
		return
	}
	if request.Epoch == nil {
		writeError(w, http.StatusBadRequest, "invalid_input")
		return
	}
	result, err := a.Store.CreateMLSCommitBundle(r.Context(), storage.MLSCommitBundleInput{
		ConversationID: conversationID, SenderAccountID: principal.AccountID,
		SenderDeviceID: principal.DeviceID, Epoch: *request.Epoch,
		IdempotencyKey: request.IdempotencyKey, Commit: request.Commit, Welcome: request.Welcome,
		Added: request.Added, Removed: request.Removed, RevocationDeviceID: request.RevocationDeviceID,
		RoleChange: request.RoleChange,
	})
	if errors.Is(err, storage.ErrMLSEpochConflict) {
		epoch, _, epochErr := a.Store.MLSGroupEpoch(r.Context(), conversationID)
		if epochErr != nil {
			writeError(w, http.StatusInternalServerError, "storage_error")
			return
		}
		writeJSON(w, http.StatusConflict, map[string]any{"error": "mls_epoch_conflict", "epoch": epoch})
		return
	}
	if wait, limited := storage.MLSSelfUpdateRetryAfter(err); limited {
		// One update-only commit per device and conversation per interval.
		w.Header().Set("Retry-After", strconv.Itoa(int(math.Max(1, math.Ceil(wait.Seconds())))))
		writeError(w, http.StatusTooManyRequests, "mls_self_update_limit")
		return
	}
	if err != nil {
		handleStorageError(w, err)
		return
	}
	if !result.Duplicate && result.Commit != nil {
		members, err := a.Store.ListConversationMembers(r.Context(), conversationID, principal.AccountID)
		if err == nil {
			accounts := make([]string, 0, len(members))
			for _, member := range members {
				accounts = append(accounts, member.AccountID)
			}
			a.publishCommittedEvent(r.Context(), accounts, realtime.Event{
				Version: "v1", Type: "mls.message.created", ID: result.Commit.SyncEventID,
				ConversationID: conversationID,
				Payload:        map[string]string{"mls_message_id": result.Commit.ID, "kind": "commit"},
				CreatedAt:      result.Commit.CreatedAt,
			})
		}
		for _, welcome := range result.Welcomes {
			var accountID string
			for _, added := range request.Added {
				if added.DeviceID == welcome.RecipientDeviceID {
					accountID = added.AccountID
				}
			}
			a.publishCommittedEvent(r.Context(), []string{accountID}, realtime.Event{
				Version: "v1", Type: "mls.message.created", ID: welcome.SyncEventID,
				ConversationID: conversationID,
				Payload:        map[string]string{"mls_message_id": welcome.ID, "kind": "welcome"},
				CreatedAt:      welcome.CreatedAt,
			})
		}
		a.publishRevocationCompleted(r.Context(), conversationID, principal.AccountID, request.RevocationDeviceID, result.RevocationCompletedEventID)
	}
	status := http.StatusCreated
	if result.Duplicate {
		status = http.StatusOK
	}
	response := map[string]any{"epoch": result.Epoch}
	if result.Commit != nil {
		response["mls_message"] = result.Commit
	}
	writeJSON(w, status, response)
}

// listMLSPendingChanges tells a group device which devices its groups
// should add or remove. It carries only account and device IDs.
func (a *API) listMLSPendingChanges(w http.ResponseWriter, r *http.Request, principal domain.Principal) {
	if principal.DeviceID == "" {
		writeError(w, http.StatusBadRequest, "device_session_required")
		return
	}
	changes, cut, err := a.Store.ListMLSPendingChangesRead(r.Context(), principal.AccountID, principal.DeviceID)
	if err != nil {
		handleStorageError(w, err)
		return
	}
	// list_truncated: the whole read hit its overall cap, so conversations
	// may be missing from it. An item's own truncated flag alone (one
	// conversation over its per-group cap) does not mean that.
	writeJSON(w, http.StatusOK, map[string]any{"pending_changes": changes, "list_truncated": cut})
}
