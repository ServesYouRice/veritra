package httpapi

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"strconv"
	"strings"
	"time"

	"private-messenger/server/internal/domain"
	"private-messenger/server/internal/franking"
	"private-messenger/server/internal/messaging"
	"private-messenger/server/internal/realtime"
	"private-messenger/server/internal/storage"
)

func (a *API) createCommunity(w http.ResponseWriter, r *http.Request, principal domain.Principal) {
	var req createCommunityRequest
	if !decodeJSON(w, r, &req) {
		return
	}
	if refusePlaintextName(w, req.Name) {
		return
	}
	community, err := a.Store.CreateCommunity(r.Context(), principal.AccountID)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "community_create_failed")
		return
	}
	writeJSON(w, http.StatusCreated, community)
}

func (a *API) listCommunities(w http.ResponseWriter, r *http.Request, principal domain.Principal) {
	communities, err := a.Store.ListCommunities(r.Context(), principal.AccountID)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "communities_list_failed")
		return
	}
	writeJSON(w, http.StatusOK, map[string]interface{}{"communities": communities})
}

func (a *API) communitySubroute(w http.ResponseWriter, r *http.Request, principal domain.Principal) {
	parts := strings.Split(strings.TrimPrefix(r.URL.Path, "/api/v1/communities/"), "/")
	if a.membershipTargetRoute(w, r, principal, domain.InviteTargetCommunity, parts) {
		return
	}
	if len(parts) == 3 && parts[1] == "members" && r.Method == http.MethodDelete {
		a.removeCommunityMember(w, r, principal, parts[0], parts[2])
		return
	}
	if a.moderationRoute(w, r, principal, parts) {
		return
	}
	if len(parts) == 2 && parts[1] == "members" && r.Method == http.MethodGet {
		members, err := a.Store.ListCommunityMembers(r.Context(), parts[0], principal.AccountID)
		if err != nil {
			handleStorageError(w, err)
			return
		}
		writeJSON(w, http.StatusOK, map[string]interface{}{"members": members})
		return
	}
	if len(parts) == 2 && parts[1] == "members" && r.Method == http.MethodPost {
		var req struct {
			AccountID string `json:"account_id"`
			Role      string `json:"role"`
		}
		if !decodeJSON(w, r, &req) {
			return
		}
		if req.Role == "" {
			req.Role = domain.RoleMember
		}
		if strings.TrimSpace(req.AccountID) == "" || !domain.ValidRole(req.Role) {
			writeError(w, http.StatusBadRequest, "invalid_member")
			return
		}
		if _, err := a.Store.ManageCommunityMember(r.Context(), parts[0], principal.AccountID, req.AccountID, req.Role); err != nil {
			handleStorageError(w, err)
			return
		}
		a.recordAuditEvent(r.Context(), &principal.AccountID, "community.member.updated", map[string]string{"community_id": parts[0], "role": req.Role})
		writeJSON(w, http.StatusOK, map[string]string{"status": "ok"})
		return
	}
	if len(parts) == 2 && parts[1] == "channels" && r.Method == http.MethodGet {
		channels, err := a.Store.ListChannels(r.Context(), parts[0], principal.AccountID)
		if err != nil {
			handleStorageError(w, err)
			return
		}
		writeJSON(w, http.StatusOK, map[string]interface{}{"channels": channels})
		return
	}
	if len(parts) == 2 && parts[1] == "channels" && r.Method == http.MethodPost {
		var req struct {
			Name string `json:"name"`
			Kind string `json:"kind"`
		}
		if !decodeJSON(w, r, &req) {
			return
		}
		if refusePlaintextName(w, req.Name) {
			return
		}
		// Empty means private in a legacy community and open in one with the
		// shared-group layout; the store decides, and refuses open elsewhere.
		if req.Kind != "" && req.Kind != "private" && req.Kind != "announcement" && req.Kind != "open" {
			writeError(w, http.StatusBadRequest, "invalid_channel_kind")
			return
		}
		channel, conversation, skipped, err := a.Store.CreateChannelSkippingFullMembers(r.Context(), parts[0], req.Kind, principal.AccountID)
		if err != nil {
			handleStorageError(w, err)
			return
		}
		// D134: skipped_members counts community members left out because they
		// are at the conversation limit; it names none of them.
		writeJSON(w, http.StatusCreated, map[string]interface{}{"channel": channel, "conversation": conversation, "skipped_members": skipped})
		return
	}
	writeError(w, http.StatusNotFound, "not_found")
}

// refusePlaintextName answers 400 plaintext_name_refused for a non-empty
// community or channel name (C3, docs/designs/C3-private-channels-and-info.md,
// "Migration from today"): the server keeps IDs only. Reports whether it did.
func refusePlaintextName(w http.ResponseWriter, name string) bool {
	if strings.TrimSpace(name) == "" {
		return false
	}
	writeError(w, http.StatusBadRequest, "plaintext_name_refused")
	return true
}

type createConversationRequest struct {
	Kind             string   `json:"kind"`
	Title            *string  `json:"title,omitempty"`
	CommunityID      *string  `json:"community_id,omitempty"`
	ChannelID        *string  `json:"channel_id,omitempty"`
	RetentionSeconds *int64   `json:"retention_seconds,omitempty"`
	MemberAccountIDs []string `json:"member_account_ids,omitempty"`
}

func (a *API) createConversation(w http.ResponseWriter, r *http.Request, principal domain.Principal) {
	var req createConversationRequest
	if !decodeJSON(w, r, &req) {
		return
	}
	if req.Kind != "dm" && req.Kind != "group" && req.Kind != "community_channel" {
		writeError(w, http.StatusBadRequest, "invalid_conversation_kind")
		return
	}
	if !validRetention(req.RetentionSeconds) {
		writeError(w, http.StatusBadRequest, "invalid_retention_seconds")
		return
	}
	// A community channel's title is its encrypted info record (C3).
	if req.Kind == "community_channel" && req.Title != nil && refusePlaintextName(w, *req.Title) {
		return
	}
	conversation, created, err := a.Store.CreateOrGetConversation(r.Context(), storage.CreateConversationInput{
		Kind:             req.Kind,
		Title:            req.Title,
		CommunityID:      req.CommunityID,
		ChannelID:        req.ChannelID,
		CreatedBy:        principal.AccountID,
		RetentionSeconds: req.RetentionSeconds,
		MemberAccountIDs: req.MemberAccountIDs,
	})
	if err != nil {
		// Surfaces ErrForbidden (community/channel mismatch or non-member) as
		// 403 and ErrNotFound (unknown channel) as 404 instead of a blanket 500.
		handleStorageError(w, err)
		return
	}
	// A DM pair has one conversation: asking again returns it with 200, not
	// 201, so the client joins its MLS group through a Welcome instead of
	// building a second one (D67). The body is the same either way.
	status := http.StatusCreated
	if !created {
		status = http.StatusOK
	}
	writeJSON(w, status, conversation)
}

func (a *API) listConversations(w http.ResponseWriter, r *http.Request, principal domain.Principal) {
	limit, _ := strconv.Atoi(r.URL.Query().Get("limit"))
	if limit <= 0 || limit > 200 {
		limit = 100
	}
	// `before` is the last conversation id of the previous page. A client that
	// also sends that row's activity time as `before_activity` (its
	// last_message_at, or created_at when it has none) gets a boundary that
	// later activity cannot move; without it the boundary is recomputed from
	// the conversation's current activity, as older clients expect. An id the
	// account is not in answers an empty page, as before.
	cursor := storage.ConversationCursor{BeforeID: strings.TrimSpace(r.URL.Query().Get("before"))}
	if raw := strings.TrimSpace(r.URL.Query().Get("before_activity")); raw != "" {
		activity, err := time.Parse(time.RFC3339Nano, raw)
		if err != nil || cursor.BeforeID == "" {
			writeError(w, http.StatusBadRequest, "invalid_cursor")
			return
		}
		cursor.BeforeActivity = activity
	}
	conversations, err := a.Store.ListConversationsPageFrom(r.Context(), principal.AccountID, limit, cursor)
	if err != nil {
		if errors.Is(err, storage.ErrInvalidInput) {
			// A cursor the store cannot use, from a client that sent the
			// activity time without the conversation id.
			writeError(w, http.StatusBadRequest, "invalid_cursor")
			return
		}
		writeError(w, http.StatusInternalServerError, "conversations_list_failed")
		return
	}
	writeJSON(w, http.StatusOK, map[string]interface{}{"conversations": conversations})
}

func (a *API) conversationSubroute(w http.ResponseWriter, r *http.Request, principal domain.Principal) {
	parts := strings.Split(strings.TrimPrefix(r.URL.Path, "/api/v1/conversations/"), "/")
	if a.membershipTargetRoute(w, r, principal, domain.InviteTargetGroup, parts) {
		return
	}
	if len(parts) == 3 && parts[1] == "members" && r.Method == http.MethodDelete {
		conversationID := parts[0]
		targetAccountID := strings.TrimSpace(parts[2])
		if targetAccountID == "me" {
			targetAccountID = principal.AccountID
		}
		if !domain.ValidID("acct", targetAccountID) {
			writeError(w, http.StatusBadRequest, "invalid_account_id")
			return
		}
		notice, ok := leaveNoticeFromRequest(w, r, principal, targetAccountID)
		if !ok {
			return
		}
		var events storage.MembershipRemovalEvents
		var err error
		if targetAccountID == principal.AccountID {
			events, err = a.Store.LeaveConversation(r.Context(), conversationID, principal.AccountID, notice)
		} else {
			events, err = a.Store.RemoveConversationMember(r.Context(), conversationID, principal.AccountID, targetAccountID)
		}
		if err != nil {
			handleStorageError(w, err)
			return
		}
		eventType := "membership.removed"
		if targetAccountID == principal.AccountID {
			eventType = "membership.left"
		}
		payload := map[string]string{"conversation_id": conversationID, "account_id": targetAccountID, "mls_coordination": "pending"}
		a.publishCommittedEvent(r.Context(), a.conversationMemberIDs(r.Context(), conversationID), realtime.Event{Version: "v1", Type: eventType, ID: events.RemainingMembersEventID, ConversationID: conversationID, Payload: payload, CreatedAt: time.Now().UTC()})
		a.publishCommittedEvent(r.Context(), []string{targetAccountID}, realtime.Event{Version: "v1", Type: eventType, ID: events.RemovedMemberEventID, ConversationID: conversationID, Payload: payload, CreatedAt: time.Now().UTC()})
		a.recordAuditEvent(r.Context(), &principal.AccountID, "conversation.member.removed", map[string]string{"conversation_id": conversationID})
		// event_id is the removed member's own sync event (the leaver's
		// membership.left for a leave). Welcomes are stored only for member
		// devices, in the transaction that adds them, so a Welcome with a
		// lower id predates this removal and a higher one is a real re-add.
		writeJSON(w, http.StatusOK, map[string]interface{}{"status": "membership_removed", "mls_coordination": "pending", "event_id": events.RemovedMemberEventID})
		return
	}
	if len(parts) != 2 {
		writeError(w, http.StatusNotFound, "not_found")
		return
	}
	conversationID := parts[0]
	switch {
	case (parts[1] == "history" || parts[1] == "former-member-keys" || parts[1] == "history-sync") && r.Method == http.MethodGet && !a.C7History:
		writeError(w, http.StatusNotFound, "not_found")
	case parts[1] == "history-sync" && r.Method == http.MethodGet:
		// C7 (owner answer Q3): a member's check before a fallback
		// history_sync, which it never receives itself.
		if principal.DeviceID == "" {
			writeError(w, http.StatusBadRequest, "device_session_required")
			return
		}
		forEpoch, err := strconv.ParseInt(strings.TrimSpace(r.URL.Query().Get("for_epoch")), 10, 64)
		if err != nil || forEpoch < 0 {
			writeError(w, http.StatusBadRequest, "invalid_for_epoch")
			return
		}
		delivered, err := a.Store.HistorySyncDelivered(r.Context(), principal.AccountID, principal.DeviceID, conversationID, forEpoch)
		if err != nil {
			handleStorageError(w, err)
			return
		}
		writeJSON(w, http.StatusOK, map[string]interface{}{"delivered": delivered})
	case parts[1] == "history" && r.Method == http.MethodGet:
		// C7: the only route that serves pre-join sealed bodies.
		if principal.DeviceID == "" {
			writeError(w, http.StatusBadRequest, "device_session_required")
			return
		}
		query := r.URL.Query()
		bodies, err := a.Store.ListHistoryBodies(r.Context(), principal.AccountID, principal.DeviceID, conversationID,
			strings.TrimSpace(query.Get("channel_id")), strings.TrimSpace(query.Get("before")), messageQueryLimit(r))
		if err != nil {
			handleStorageError(w, err)
			return
		}
		writeJSON(w, http.StatusOK, map[string]interface{}{"history": bodies})
	case parts[1] == "former-member-keys" && r.Method == http.MethodGet:
		// C7: one bulk call at join, in every mode.
		if principal.DeviceID == "" {
			writeError(w, http.StatusBadRequest, "device_session_required")
			return
		}
		keys, err := a.Store.ListFormerMemberKeys(r.Context(), principal.AccountID, principal.DeviceID, conversationID)
		if err != nil {
			handleStorageError(w, err)
			return
		}
		writeJSON(w, http.StatusOK, map[string]interface{}{"devices": keys})
	case parts[1] == "members" && r.Method == http.MethodGet:
		members, err := a.Store.ListConversationMembers(r.Context(), conversationID, principal.AccountID)
		if err != nil {
			handleStorageError(w, err)
			return
		}
		writeJSON(w, http.StatusOK, map[string]interface{}{"members": members})
	case parts[1] == "members" && r.Method == http.MethodPost:
		var req struct {
			AccountID string `json:"account_id"`
			Role      string `json:"role"`
		}
		if !decodeJSON(w, r, &req) {
			return
		}
		if req.AccountID == "" {
			writeError(w, http.StatusBadRequest, "account_id_required")
			return
		}
		if req.Role == "" {
			req.Role = domain.RoleMember
		}
		if !domain.ValidRole(req.Role) {
			writeError(w, http.StatusBadRequest, "invalid_role")
			return
		}
		// The stored role can differ from the requested one: a member joining a
		// legacy channel late takes its community role (D134).
		eventID, role, err := a.Store.ManageConversationMemberRole(r.Context(), conversationID, principal.AccountID, req.AccountID, req.Role)
		if err != nil {
			handleStorageError(w, err)
			return
		}
		payload := map[string]string{"conversation_id": conversationID, "account_id": req.AccountID, "role": role, "mls_coordination": "pending"}
		a.publishCommittedEvent(r.Context(), a.conversationMemberIDs(r.Context(), conversationID), realtime.Event{Version: "v1", Type: "membership.updated", ID: eventID, ConversationID: conversationID, Payload: payload, CreatedAt: time.Now().UTC()})
		a.recordAuditEvent(r.Context(), &principal.AccountID, "conversation.member.added", map[string]string{"conversation_id": conversationID, "role": role})
		writeJSON(w, http.StatusOK, map[string]string{"status": "membership_updated", "mls_coordination": "pending"})
	case parts[1] == "messages" && r.Method == http.MethodGet:
		limit := normalizeLimit(messageQueryLimit(r), 100, 200)
		before := strings.TrimSpace(r.URL.Query().Get("before"))
		after := strings.TrimSpace(r.URL.Query().Get("after"))
		if before != "" && after != "" {
			writeError(w, http.StatusBadRequest, "before_and_after_exclusive")
			return
		}
		messages, err := a.Store.ListMessages(r.Context(), conversationID, principal.AccountID, storage.ListMessagesOptions{
			Limit:    limit,
			BeforeID: before,
			AfterID:  after,
		})
		if err != nil {
			handleStorageError(w, err)
			return
		}
		response := map[string]interface{}{"messages": messages, "limit": limit}
		// Hint that more older messages may exist; clients can re-query with
		// before=<next_before> to page backward.
		if len(messages) == limit && len(messages) > 0 {
			oldest := messages[len(messages)-1]
			response["next_before"] = oldest.ID
		}
		writeJSON(w, http.StatusOK, response)
	case parts[1] == "typing" && r.Method == http.MethodPost:
		isMember, err := a.Store.IsConversationMember(r.Context(), conversationID, principal.AccountID)
		if err != nil {
			writeError(w, http.StatusInternalServerError, "typing_publish_failed")
			return
		}
		if !isMember {
			writeError(w, http.StatusForbidden, "forbidden")
			return
		}
		// No typing line in channels or past ReceiptMaxMembers members; the
		// signal is dropped without fan-out.
		if applies, err := a.Store.ReceiptsApply(r.Context(), conversationID); err != nil {
			writeError(w, http.StatusInternalServerError, "typing_publish_failed")
			return
		} else if !applies {
			w.WriteHeader(http.StatusNoContent)
			return
		}
		if !a.allowTyping(principal.AccountID, conversationID, time.Now()) {
			w.Header().Set("Retry-After", "1")
			writeError(w, http.StatusTooManyRequests, "typing_rate_limited")
			return
		}
		// D48: a block hides typing in both directions.
		members, err := a.Store.ReceiptRecipients(r.Context(), conversationID, principal.AccountID)
		if err != nil {
			writeError(w, http.StatusInternalServerError, "typing_publish_failed")
			return
		}
		a.Hub.Publish(members, realtime.Event{Version: "v1", Type: "typing.updated", ConversationID: conversationID, Payload: map[string]string{"account_id": principal.AccountID}, CreatedAt: time.Now().UTC()})
		w.WriteHeader(http.StatusNoContent)
	case parts[1] == "notifications" && r.Method == http.MethodGet:
		mute, err := a.Store.ConversationNotificationMute(r.Context(), conversationID, principal.AccountID)
		if err != nil {
			handleStorageError(w, err)
			return
		}
		writeJSON(w, http.StatusOK, mute)
	case parts[1] == "notifications" && (r.Method == http.MethodPut || r.Method == http.MethodPatch):
		var req struct {
			Muted *bool `json:"muted"`
			// MutedUntil ends the mute by itself; omit it to mute without an end.
			MutedUntil *time.Time `json:"muted_until"`
			// MutedForSeconds counts from the server's clock, so a device
			// with a wrong clock still mutes for the length it asked. It wins
			// over MutedUntil.
			MutedForSeconds *int64 `json:"muted_for_seconds"`
		}
		if !decodeJSON(w, r, &req) {
			return
		}
		if req.Muted == nil {
			writeError(w, http.StatusBadRequest, "muted_required")
			return
		}
		var until *time.Time
		if *req.Muted && req.MutedForSeconds != nil {
			if *req.MutedForSeconds <= 0 || *req.MutedForSeconds > int64(storage.MaxMuteDuration/time.Second) {
				writeError(w, http.StatusBadRequest, "muted_until_invalid")
				return
			}
			end := time.Now().UTC().Add(time.Duration(*req.MutedForSeconds) * time.Second).Truncate(time.Second)
			until = &end
		} else if *req.Muted && req.MutedUntil != nil {
			end := req.MutedUntil.UTC().Truncate(time.Second)
			until = &end
		}
		if err := a.Store.SetConversationNotificationMute(r.Context(), conversationID, principal.AccountID, *req.Muted, until); err != nil {
			if errors.Is(err, storage.ErrInvalidInput) {
				writeError(w, http.StatusBadRequest, "muted_until_invalid")
				return
			}
			handleStorageError(w, err)
			return
		}
		writeJSON(w, http.StatusOK, domain.NotificationMute{Muted: *req.Muted, Until: until})
	case parts[1] == "read-receipts" && r.Method == http.MethodGet:
		receipts, err := a.Store.ConversationReceipts(r.Context(), conversationID, principal.AccountID)
		if err != nil {
			handleStorageError(w, err)
			return
		}
		writeJSON(w, http.StatusOK, map[string]interface{}{"receipts": receipts})
	case parts[1] == "read-receipts" && r.Method == http.MethodPost:
		var req struct {
			MessageID string `json:"message_id"`
			// Private keeps the cursor for the caller's own unread count:
			// nothing is announced and no other member can see it.
			Private bool `json:"private"`
		}
		if !decodeJSON(w, r, &req) {
			return
		}
		if req.MessageID == "" {
			writeError(w, http.StatusBadRequest, "message_id_required")
			return
		}
		if req.Private {
			if err := a.Store.MarkReadPrivate(r.Context(), conversationID, principal.AccountID, req.MessageID); err != nil {
				handleStorageError(w, err)
				return
			}
			w.WriteHeader(http.StatusNoContent)
			return
		}
		eventID, err := a.Store.MarkReadWithSyncEvent(r.Context(), conversationID, principal.AccountID, req.MessageID)
		if err != nil {
			handleStorageError(w, err)
			return
		}
		if eventID == 0 {
			// The account keeps read receipts off: the cursor moved for its
			// own unread count and nothing is announced.
			w.WriteHeader(http.StatusNoContent)
			return
		}
		payload := map[string]string{"account_id": principal.AccountID, "message_id": req.MessageID}
		// D48: a block hides read receipts in both directions. The reader's
		// own devices still get it.
		members := a.receiptRecipientsWithSelf(r.Context(), conversationID, principal.AccountID)
		a.publishCommittedEvent(r.Context(), members, realtime.Event{Version: "v1", Type: "read_receipt.updated", ID: eventID, ConversationID: conversationID, Payload: payload, CreatedAt: time.Now().UTC()})
		w.WriteHeader(http.StatusNoContent)
	case parts[1] == "retention" && (r.Method == http.MethodPut || r.Method == http.MethodPatch):
		var req struct {
			RetentionSeconds *int64 `json:"retention_seconds"`
		}
		if !decodeJSON(w, r, &req) {
			return
		}
		if !validRetention(req.RetentionSeconds) {
			writeError(w, http.StatusBadRequest, "invalid_retention_seconds")
			return
		}
		conversation, eventID, err := a.Store.UpdateConversationRetentionWithSyncEvent(r.Context(), conversationID, principal.AccountID, req.RetentionSeconds)
		if err != nil {
			handleStorageError(w, err)
			return
		}
		retentionMeta := map[string]interface{}{"conversation_id": conversationID}
		if req.RetentionSeconds != nil {
			retentionMeta["retention_seconds"] = *req.RetentionSeconds
		}
		a.recordAuditEvent(r.Context(), &principal.AccountID, "conversation.retention.updated", retentionMeta)
		members := a.conversationMemberIDs(r.Context(), conversationID)
		a.publishCommittedEvent(r.Context(), members, realtime.Event{Version: "v1", Type: "retention.updated", ID: eventID, ConversationID: conversationID, Payload: conversation, CreatedAt: time.Now().UTC()})
		writeJSON(w, http.StatusOK, conversation)
	case parts[1] == "posting-policy" && (r.Method == http.MethodPut || r.Method == http.MethodPatch):
		var req struct {
			Policy string `json:"policy"`
		}
		if !decodeJSON(w, r, &req) {
			return
		}
		if req.Policy != storage.PostingPolicyEveryone && req.Policy != storage.PostingPolicyAdmins {
			writeError(w, http.StatusBadRequest, "invalid_posting_policy")
			return
		}
		conversation, eventID, err := a.Store.SetConversationPostingPolicy(r.Context(), conversationID, principal.AccountID, req.Policy)
		if err != nil {
			if errors.Is(err, storage.ErrInvalidInput) {
				writeError(w, http.StatusBadRequest, "posting_policy_not_supported")
				return
			}
			handleStorageError(w, err)
			return
		}
		a.recordAuditEvent(r.Context(), &principal.AccountID, "conversation.posting_policy.updated", map[string]interface{}{"conversation_id": conversationID, "policy": req.Policy})
		members := a.conversationMemberIDs(r.Context(), conversationID)
		a.publishCommittedEvent(r.Context(), members, realtime.Event{Version: "v1", Type: "conversation.posting_policy.updated", ID: eventID, ConversationID: conversationID, Payload: conversation, CreatedAt: time.Now().UTC()})
		writeJSON(w, http.StatusOK, conversation)
	default:
		writeError(w, http.StatusNotFound, "not_found")
	}
}

func (a *API) allowTyping(accountID, conversationID string, now time.Time) bool {
	return a.typing.allow(accountID+"\x00"+conversationID, now)
}

type messageEnvelopeRequest struct {
	ConversationID string          `json:"conversation_id"`
	IdempotencyKey string          `json:"idempotency_key"`
	Ciphertext     []byte          `json:"ciphertext"`
	CryptoProtocol string          `json:"crypto_protocol"`
	CryptoMetadata json.RawMessage `json:"crypto_metadata,omitempty"`
	// FrankCommit is the C6 franking commitment: a top-level field, exactly
	// 32 bytes when present, stored write-once in its own column. The server
	// can neither compute nor check it.
	FrankCommit []byte `json:"frank_commit,omitempty"`
	// SealedBody is the C7 sealed body: required in community conversations
	// while C7 is on, refused elsewhere; the storage layer checks its size.
	SealedBody     []byte          `json:"sealed_body,omitempty"`
	AttachmentRefs json.RawMessage `json:"attachment_refs,omitempty"`
	ReplyToID      *string         `json:"reply_to_id,omitempty"`
	ThreadRootID   *string         `json:"thread_root_id,omitempty"`
	ExpiresAt      *time.Time      `json:"expires_at,omitempty"`
}

const productionMessageCryptoProtocol = "mls10-openmls-v1"

func (a *API) createMessageEnvelope(w http.ResponseWriter, r *http.Request, principal domain.Principal) {
	raw, ok := readLimitedJSON(w, r)
	if !ok {
		return
	}
	if containsPlaintextMessageKey(raw) {
		writeError(w, http.StatusBadRequest, "plaintext_message_fields_forbidden")
		return
	}
	var req messageEnvelopeRequest
	if !decodeRawJSON(w, raw, &req) {
		return
	}
	if principal.DeviceID == "" {
		writeError(w, http.StatusBadRequest, "device_session_required")
		return
	}
	if req.ConversationID == "" || req.IdempotencyKey == "" || len(req.Ciphertext) == 0 || req.CryptoProtocol != productionMessageCryptoProtocol {
		writeError(w, http.StatusBadRequest, "invalid_encrypted_envelope")
		return
	}
	if len(req.IdempotencyKey) > 128 || len(req.CryptoProtocol) > 64 {
		writeError(w, http.StatusBadRequest, "invalid_encrypted_envelope")
		return
	}
	if req.ExpiresAt != nil && !req.ExpiresAt.After(time.Now().UTC()) {
		writeError(w, http.StatusBadRequest, "invalid_expires_at")
		return
	}
	if len(req.FrankCommit) != 0 && len(req.FrankCommit) != franking.CommitSize {
		writeError(w, http.StatusBadRequest, "invalid_frank_commit")
		return
	}
	result, err := a.messageService().Create(r.Context(), domain.MessageEnvelope{
		ConversationID:  req.ConversationID,
		SenderAccountID: principal.AccountID,
		SenderDeviceID:  principal.DeviceID,
		IdempotencyKey:  req.IdempotencyKey,
		Ciphertext:      req.Ciphertext,
		CryptoProtocol:  req.CryptoProtocol,
		CryptoMetadata:  req.CryptoMetadata,
		FrankCommit:     req.FrankCommit,
		SealedBody:      req.SealedBody,
		AttachmentRefs:  req.AttachmentRefs,
		ReplyToID:       req.ReplyToID,
		ThreadRootID:    req.ThreadRootID,
		ExpiresAt:       req.ExpiresAt,
	})
	if err != nil {
		handleStorageError(w, err)
		return
	}
	if !result.Duplicate {
		a.publishSyncAvailable(r.Context(), result.Recipients, result.EventID)
	}
	status := http.StatusCreated
	if result.Duplicate {
		status = http.StatusOK
	}
	writeJSON(w, status, result.Envelope)
}

func (a *API) messageService() *messaging.Service {
	if a.Messages != nil {
		return a.Messages
	}
	return messaging.New(a.Store)
}

type encryptedMessageMutationRequest struct {
	Ciphertext     []byte          `json:"ciphertext"`
	CryptoProtocol string          `json:"crypto_protocol"`
	CryptoMetadata json.RawMessage `json:"crypto_metadata,omitempty"`
}

func (a *API) messageSubroute(w http.ResponseWriter, r *http.Request, principal domain.Principal) {
	parts := strings.Split(strings.TrimPrefix(r.URL.Path, "/api/v1/messages/"), "/")
	if len(parts) == 1 && parts[0] != "" && r.Method == http.MethodGet {
		envelope, err := a.Store.MessageForAccount(r.Context(), parts[0], principal.AccountID)
		if errors.Is(err, storage.ErrNotFound) {
			// L2-3: a sealed envelope has its own table and no sender. It
			// is served (and its expiry proven) whether or not the switch
			// is on now, as long as one was stored.
			sealed, sealedErr := a.Store.SealedMessageForAccount(r.Context(), parts[0], principal.AccountID)
			if sealedErr == nil {
				writeJSON(w, http.StatusOK, sealed)
				return
			}
			if !errors.Is(sealedErr, storage.ErrNotFound) {
				err = sealedErr
			}
		}
		if err != nil {
			handleStorageError(w, err)
			return
		}
		writeJSON(w, http.StatusOK, envelope)
		return
	}
	if len(parts) != 2 {
		writeError(w, http.StatusNotFound, "not_found")
		return
	}
	messageID := parts[0]
	switch {
	case parts[1] == "history-hide" && r.Method == http.MethodPost:
		// C7: an author's or moderator's delete reaches the history route.
		if _, err := a.Store.HideHistoryMessage(r.Context(), messageID, principal.AccountID); err != nil {
			handleStorageError(w, err)
			return
		}
		writeJSON(w, http.StatusOK, map[string]string{"status": "history_hidden"})
	case parts[1] == "edit" && r.Method == http.MethodPost:
		req, ok := decodeEncryptedMutation(w, r)
		if !ok {
			return
		}
		envelope, eventID, err := a.Store.UpdateMessageEnvelopeWithSyncEvent(r.Context(), messageID, principal.AccountID, req.Ciphertext, req.CryptoProtocol, req.CryptoMetadata)
		if err != nil {
			handleStorageError(w, err)
			return
		}
		a.publishMessageEvent(r, eventID, envelope)
		writeJSON(w, http.StatusOK, envelope)
	case parts[1] == "delete" && r.Method == http.MethodPost:
		req, ok := decodeEncryptedMutation(w, r)
		if !ok {
			return
		}
		envelope, eventID, err := a.Store.DeleteMessageEnvelopeWithSyncEvent(r.Context(), messageID, principal.AccountID, req.Ciphertext, req.CryptoProtocol, req.CryptoMetadata)
		if err != nil {
			handleStorageError(w, err)
			return
		}
		a.publishMessageEvent(r, eventID, envelope)
		writeJSON(w, http.StatusOK, envelope)
	case parts[1] == "reactions" && r.Method == http.MethodGet:
		reactions, err := a.Store.ListReactions(r.Context(), messageID, principal.AccountID)
		if err != nil {
			handleStorageError(w, err)
			return
		}
		writeJSON(w, http.StatusOK, map[string]interface{}{"reactions": reactions})
	case parts[1] == "reactions" && r.Method == http.MethodDelete:
		conversationID, eventID, err := a.Store.DeleteReactionWithSyncEvent(r.Context(), messageID, principal.AccountID)
		if err != nil {
			handleStorageError(w, err)
			return
		}
		payload := map[string]string{"message_id": messageID, "account_id": principal.AccountID}
		members := a.conversationRecipientsForSender(r.Context(), conversationID, principal.AccountID)
		a.publishCommittedEvent(r.Context(), members, realtime.Event{Version: "v1", Type: "reaction.deleted", ID: eventID, ConversationID: conversationID, Payload: payload, CreatedAt: time.Now().UTC()})
		w.WriteHeader(http.StatusNoContent)
	case parts[1] == "reactions" && r.Method == http.MethodPost:
		raw, ok := readLimitedJSON(w, r)
		if !ok {
			return
		}
		if containsPlaintextMessageKey(raw) {
			writeError(w, http.StatusBadRequest, "plaintext_message_fields_forbidden")
			return
		}
		var req struct {
			ReactionCiphertext []byte `json:"reaction_ciphertext"`
			CryptoProtocol     string `json:"crypto_protocol"`
		}
		if !decodeRawJSON(w, raw, &req) {
			return
		}
		if len(req.ReactionCiphertext) == 0 || req.CryptoProtocol != productionMessageCryptoProtocol {
			writeError(w, http.StatusBadRequest, "reaction_ciphertext_required")
			return
		}
		conversationID, eventID, err := a.Store.CreateReactionWithSyncEvent(r.Context(), messageID, principal.AccountID, req.ReactionCiphertext)
		if err != nil {
			handleStorageError(w, err)
			return
		}
		payload := map[string]string{"message_id": messageID, "account_id": principal.AccountID}
		members := a.conversationRecipientsForSender(r.Context(), conversationID, principal.AccountID)
		a.publishCommittedEvent(r.Context(), members, realtime.Event{Version: "v1", Type: "reaction.created", ID: eventID, ConversationID: conversationID, Payload: payload, CreatedAt: time.Now().UTC()})
		w.WriteHeader(http.StatusNoContent)
	default:
		writeError(w, http.StatusNotFound, "not_found")
	}
}

func decodeEncryptedMutation(w http.ResponseWriter, r *http.Request) (encryptedMessageMutationRequest, bool) {
	raw, ok := readLimitedJSON(w, r)
	if !ok {
		return encryptedMessageMutationRequest{}, false
	}
	if containsPlaintextMessageKey(raw) {
		writeError(w, http.StatusBadRequest, "plaintext_message_fields_forbidden")
		return encryptedMessageMutationRequest{}, false
	}
	var req encryptedMessageMutationRequest
	if !decodeRawJSON(w, raw, &req) {
		return encryptedMessageMutationRequest{}, false
	}
	if len(req.Ciphertext) == 0 || req.CryptoProtocol != productionMessageCryptoProtocol {
		writeError(w, http.StatusBadRequest, "invalid_encrypted_marker")
		return encryptedMessageMutationRequest{}, false
	}
	return req, true
}

func (a *API) publishMessageEvent(r *http.Request, eventID int64, envelope domain.MessageEnvelope) {
	members := a.conversationRecipientsForSender(r.Context(), envelope.ConversationID, envelope.SenderAccountID)
	a.publishSyncAvailable(r.Context(), members, eventID)
}

// realtimeSyncAvailable is the type of the realtime frame for a message
// event.
const realtimeSyncAvailable = "sync.available"

// publishSyncAvailable tells accountIDs' live sockets that sync has
// something new, after the message event eventID is committed. The frame
// is the same for a new, an edited and a deleted message and for a C7
// targeted history_sync: no event id, conversation id or envelope. A device
// reads the event from sync, which applies the join filter and C7's
// targeting (I51), so the socket never hands a device a body or ciphertext
// that sync would withhold, nor tells it which conversation changed or how.
func (a *API) publishSyncAvailable(ctx context.Context, accountIDs []string, eventID int64) {
	if eventID <= 0 {
		a.warn("realtime_event_without_commit", "event_type", realtimeSyncAvailable)
		return
	}
	countRecipients(ctx, len(accountIDs))
	a.Hub.Publish(accountIDs, realtime.Event{Version: "v1", Type: realtimeSyncAvailable, CreatedAt: time.Now().UTC()})
}

func (a *API) publishCommittedEvent(ctx context.Context, accountIDs []string, event realtime.Event) {
	if event.ID <= 0 {
		a.warn("realtime_event_without_commit", "event_type", event.Type)
		return
	}
	countRecipients(ctx, len(accountIDs))
	a.Hub.Publish(accountIDs, event)
}

func (a *API) conversationMemberIDs(ctx context.Context, conversationID string) []string {
	members, err := a.Store.ListConversationMemberIDs(ctx, conversationID)
	if err != nil {
		a.warn("conversation_member_list_failed", "conversation_id", conversationID, "err", err)
		return nil
	}
	return members
}

func (a *API) conversationRecipientsForSender(ctx context.Context, conversationID, senderAccountID string) []string {
	members, err := a.Store.ConversationRecipientsForSender(ctx, conversationID, senderAccountID)
	if err != nil {
		a.warn("conversation_recipient_list_failed", "conversation_id", conversationID, "err", err)
		return nil
	}
	return members
}

// receiptRecipientsWithSelf lists who is told about a receipt of accountID:
// the members not in a block with it, in either direction, and accountID
// itself (its other devices).
func (a *API) receiptRecipientsWithSelf(ctx context.Context, conversationID, accountID string) []string {
	members, err := a.Store.ReceiptRecipients(ctx, conversationID, accountID)
	if err != nil {
		a.warn("conversation_recipient_list_failed", "conversation_id", conversationID, "err", err)
		return nil
	}
	return append(members, accountID)
}

func (a *API) recordAuditEvent(ctx context.Context, actorAccountID *string, eventType string, metadata interface{}) {
	if err := a.Store.RecordAuditEvent(ctx, actorAccountID, eventType, metadata); err != nil {
		a.warn("audit_event_record_failed", "event_type", eventType, "err", err)
	}
}

func (a *API) warn(message string, args ...interface{}) {
	if a.Log != nil {
		a.Log.Warn(message, args...)
	}
}
