package httpapi

import (
	"errors"
	"net/http"
	"strconv"

	"private-messenger/server/internal/domain"
	"private-messenger/server/internal/storage"
)

// Scoped sync routes (C1, docs/designs/C1-sync-isolation.md). They sit beside
// the legacy GET /api/v1/sync/events and are registered only when the
// operator leaves ScopedSync on (the default; PRIVATE_MESSENGER_SCOPED_SYNC=0
// turns it off). The app uses the conversation route to pause one failing
// conversation (C1-P1). The
// handlers only parse, call the storage reads and shape the envelope.

const (
	syncScopeAccount      = "account"
	syncScopeConversation = "conversation"
)

func (a *API) registerScopedSyncRoutes(mux *http.ServeMux) {
	if !a.ScopedSync {
		return
	}
	mux.HandleFunc("GET /api/v1/sync/account-events", a.withAuth(a.accountSyncEvents))
	mux.HandleFunc("GET /api/v1/conversations/{id}/sync-events", a.withAuth(a.conversationSyncEvents))
}

func (a *API) accountSyncEvents(w http.ResponseWriter, r *http.Request, principal domain.Principal) {
	after, limit := syncPageParams(r)
	page, err := a.Store.ListAccountSyncPage(r.Context(), principal.AccountID, principal.DeviceID, after, limit)
	a.writeScopedSync(w, r, principal, syncScopeAccount, principal.AccountID, page, false, err)
}

func (a *API) conversationSyncEvents(w http.ResponseWriter, r *http.Request, principal domain.Principal) {
	after, limit := syncPageParams(r)
	// Always bounded (D92, D134): ?scan=bounded is accepted and ignored.
	conversationID := r.PathValue("id")
	page, err := a.Store.ListConversationSyncPageWith(r.Context(), principal.AccountID, principal.DeviceID, conversationID, after, limit, storage.SyncReadOptions{Bounded: true, Sealed: a.noteSealedReader(r, principal)})
	a.writeScopedSync(w, r, principal, syncScopeConversation, conversationID, page, true, err)
}

func syncPageParams(r *http.Request) (int64, int) {
	after, _ := strconv.ParseInt(r.URL.Query().Get("after"), 10, 64)
	limit, _ := strconv.Atoi(r.URL.Query().Get("limit"))
	return after, limit
}

// writeScopedSync writes the stream envelope. A 200 carries the sync epoch
// only (D134). A 409 also carries the account's bounds, as in the legacy
// stream, so a client must not read them as this scope's progress or floor;
// the expiry decision itself is made per scope in storage. A 409 pauses only this scope: the account scope keeps the
// device-wide device_recovery_required (missing account events stay a
// device-wide condition), a conversation scope answers
// conversation_recovery_required so a client never relinks the whole device
// over one paused conversation.
func (a *API) writeScopedSync(w http.ResponseWriter, r *http.Request, principal domain.Principal, scope, scopeID string, page storage.SyncPage, bounded bool, err error) {
	expired := errors.Is(err, storage.ErrSyncCursorExpired)
	if err != nil && !expired {
		if errors.Is(err, storage.ErrForbidden) || errors.Is(err, storage.ErrNotMember) {
			handleStorageError(w, err)
			return
		}
		writeError(w, http.StatusInternalServerError, "sync_events_failed")
		return
	}
	if expired {
		epoch, oldest, latest, boundsErr := a.Store.SyncBounds(r.Context(), principal.AccountID)
		if boundsErr != nil {
			writeError(w, http.StatusInternalServerError, "sync_events_failed")
			return
		}
		body := map[string]interface{}{"scope": scope, "scope_id": scopeID, "sync_epoch": epoch, "oldest_event_id": oldest, "latest_event_id": latest}
		body["error"] = "device_recovery_required"
		if scope == syncScopeConversation {
			body["error"] = "conversation_recovery_required"
			// Where this stream is served again: nothing up to here is kept.
			// An older app does not read it.
			if page.PrunedThrough > 0 {
				body["pruned_through"] = page.PrunedThrough
			}
		}
		writeJSON(w, http.StatusConflict, body)
		return
	}
	epoch, epochErr := a.Store.SyncEpoch(r.Context())
	if epochErr != nil {
		writeError(w, http.StatusInternalServerError, "sync_events_failed")
		return
	}
	body := map[string]interface{}{"scope": scope, "scope_id": scopeID, "sync_epoch": epoch}
	events := page.Events
	if events == nil {
		events = []domain.SyncEvent{}
	}
	body["events"] = events
	// The position the server scanned to, hidden rows included, and whether
	// the scan budget cut the page short (D92, C1 bounds). A client may move
	// its cursor to scanned_through after applying the events, and keeps
	// paging while scan_truncated. The conversation route always sends them
	// (D134); the account stream sends neither: it does filter other devices'
	// events, but its cursor is the event id and it is not scan-budgeted.
	if bounded {
		body["scanned_through"] = page.ScannedThrough
		body["scan_truncated"] = page.Truncated
	}
	candidates := a.deliveryCandidates(r.Context(), principal.AccountID, events)
	writeJSON(w, http.StatusOK, body)
	a.recordDeliveredAsync(principal.AccountID, candidates)
}
