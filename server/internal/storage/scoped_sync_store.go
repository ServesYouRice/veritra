package storage

import (
	"context"
	"database/sql"
	"errors"
	"fmt"

	"private-messenger/server/internal/domain"
)

// Scoped sync reads (C1 prerequisite, docs/designs/C1-sync-isolation.md).
// They are read-only and no client uses them yet: the legacy global
// ListSyncEvents is unchanged. Each stream has its own cursor, so a failure
// in one conversation never has to hold back another.
//
// Visibility reuses the legacy predicate (syncEventVisibleTo), so the scoped
// reads cannot disagree with the global one about what a device may see.

// ListAccountSyncEvents returns the account's own events that name no
// conversation, for this device or every device, after afterID. Account
// events that carry a conversation ID (a Welcome) belong to that
// conversation's stream, not here.
func (s *Store) ListAccountSyncEvents(ctx context.Context, accountID, deviceID string, afterID int64, limit int) ([]domain.SyncEvent, error) {
	page, err := s.ListAccountSyncPage(ctx, accountID, deviceID, afterID, limit)
	return page.Events, err
}

// SyncPage is one page of a scoped stream. ScannedThrough is the highest id
// the server examined for this page, hidden rows included, and never below
// the cursor: a client may move its cursor there once the page's events are
// applied, so a hidden run is crossed once. Truncated says the scan budget
// stopped the page before the end of the stream, so more may follow even when
// Events is short or empty.
type SyncPage struct {
	Events         []domain.SyncEvent
	ScannedThrough int64
	Truncated      bool
	// PrunedThrough comes with ErrSyncCursorExpired on a conversation
	// stream: the last pruned event the cursor had not reached. The stream
	// is served again from there. 0 when it is not known (a cursor from
	// before the prune marks).
	PrunedThrough int64
}

// scopedSyncScanBudget caps the candidate rows one conversation request
// examines, so a long hidden run costs a bounded read per request.
var scopedSyncScanBudget = 2000

// ListAccountSyncPage is ListAccountSyncEvents with the scan position. The
// account scope has no hidden rows, so ScannedThrough is the last event
// returned (or the cursor for an empty page).
func (s *Store) ListAccountSyncPage(ctx context.Context, accountID, deviceID string, afterID int64, limit int) (SyncPage, error) {
	if limit <= 0 || limit > 200 {
		limit = 100
	}
	rows, err := s.db.QueryContext(ctx, `SELECT se.id, se.event_type, se.account_id, se.conversation_id, se.payload_json, se.created_at
		FROM sync_events se
		WHERE se.account_id = ?1 AND se.conversation_id IS NULL AND se.id > ?2
		  AND (se.device_id IS NULL OR se.device_id = ?3)
		ORDER BY se.id ASC LIMIT ?4`, accountID, afterID, deviceID, limit)
	if err != nil {
		return SyncPage{}, err
	}
	events, err := scanSyncEventRows(rows)
	if err != nil {
		return SyncPage{}, err
	}
	if afterID > 0 {
		expired, _, err := s.scopedSyncCursorExpired(ctx, accountID, deviceID, "", afterID)
		if err != nil {
			return SyncPage{}, err
		}
		if expired {
			return SyncPage{}, ErrSyncCursorExpired
		}
	}
	through := afterID
	if n := len(events); n > 0 {
		through = events[n-1].ID
	}
	return SyncPage{Events: events, ScannedThrough: through}, nil
}

// ListConversationSyncEvents returns one conversation's events after afterID
// that the device may see: shared events under the legacy visibility rules
// and the account's own events for this conversation (the Welcome). It
// returns ErrForbidden for a non-member and ErrSyncCursorExpired when
// retention pruned an event of this scope the device could have been sent.
func (s *Store) ListConversationSyncEvents(ctx context.Context, accountID, deviceID, conversationID string, afterID int64, limit int) ([]domain.SyncEvent, error) {
	page, err := s.ListConversationSyncPage(ctx, accountID, deviceID, conversationID, afterID, limit, false)
	return page.Events, err
}

// ListConversationSyncPage is ListConversationSyncEvents with the scan
// position. Only when bounded does a scan budget apply (the route always
// asks for it since D134); otherwise the scan is unbounded (C1 bounds, D92). Rows the device cannot see
// stay hidden (the MLS join filter only grows, dead envelopes stay dead), or
// are block-hidden, which D92 lets the cursor pass: an unblock does not
// replay them through sync.
func (s *Store) ListConversationSyncPage(ctx context.Context, accountID, deviceID, conversationID string, afterID int64, limit int, bounded bool) (SyncPage, error) {
	return s.ListConversationSyncPageWith(ctx, accountID, deviceID, conversationID, afterID, limit, SyncReadOptions{Bounded: bounded})
}

// ListConversationSyncPageWith is ListConversationSyncPage with every
// opt-in: sealed posts (L2-3) only for a device that reads them.
func (s *Store) ListConversationSyncPageWith(ctx context.Context, accountID, deviceID, conversationID string, afterID int64, limit int, opts SyncReadOptions) (SyncPage, error) {
	bounded := opts.Bounded
	visible := syncEventVisibleTo
	if opts.Sealed {
		visible = syncEventVisibleToSealed
	}
	if limit <= 0 || limit > 200 {
		limit = 100
	}
	member, err := s.IsConversationMember(ctx, conversationID, accountID)
	if err != nil {
		return SyncPage{}, err
	}
	if !member {
		return SyncPage{}, ErrForbidden
	}
	// Hidden events do not count towards the page, as in the legacy merge,
	// so the query has no LIMIT and the loop stops after limit visible rows.
	rows, err := s.db.QueryContext(ctx, `SELECT CASE WHEN se.account_id IS NOT NULL THEN 1 ELSE (`+visible+`) END,
		se.id, se.event_type, se.account_id, se.conversation_id,
		CASE WHEN se.account_id IS NOT NULL OR (`+visible+`) THEN se.payload_json ELSE '' END, se.created_at
		FROM sync_events se
		WHERE se.conversation_id = ?4 AND se.id > ?2
		  AND (+se.account_id IS NULL OR (se.account_id = ?1 AND (se.device_id IS NULL OR se.device_id = ?3)))
		ORDER BY se.id ASC`, accountID, afterID, deviceID, conversationID)
	if err != nil {
		return SyncPage{}, err
	}
	defer rows.Close()
	var events []domain.SyncEvent
	candidate := &syncCandidateScanner{rows: rows}
	last := afterID
	scanned := 0
	truncated := false
	for len(events) < limit && rows.Next() {
		if bounded && scanned >= scopedSyncScanBudget {
			// A candidate exists beyond the budget: stop before it.
			truncated = true
			break
		}
		scanned++
		event, err := scanSyncEvent(candidate)
		if err != nil {
			return SyncPage{}, err
		}
		if event.ID <= last {
			return SyncPage{}, fmt.Errorf("scoped sync emitted event %d after %d", event.ID, last)
		}
		last = event.ID
		if candidate.visible {
			events = append(events, event)
		}
	}
	if err := rows.Err(); err != nil {
		return SyncPage{}, err
	}
	rows.Close()
	if afterID > 0 {
		expired, prunedThrough, err := s.scopedSyncCursorExpired(ctx, accountID, deviceID, conversationID, afterID)
		if err != nil {
			return SyncPage{}, err
		}
		if expired {
			return SyncPage{PrunedThrough: prunedThrough}, ErrSyncCursorExpired
		}
	}
	if err := s.attachSyncBodies(ctx, s.db, events); err != nil {
		return SyncPage{}, err
	}
	return SyncPage{Events: events, ScannedThrough: last, Truncated: truncated}, nil
}

func scanSyncEventRows(rows *sql.Rows) ([]domain.SyncEvent, error) {
	defer rows.Close()
	var events []domain.SyncEvent
	for rows.Next() {
		event, err := scanSyncEvent(rows)
		if err != nil {
			return nil, err
		}
		events = append(events, event)
	}
	return events, rows.Err()
}

// scopedSyncCursorExpired is syncCursorExpired narrowed to one scope: the
// account scope (conversationID "") counts only the account's prune marks;
// a conversation scope counts that conversation's marks, worded as in
// syncPruneMarksExpiredQuery, plus the account marks, because those marks
// do not say which conversation a pruned Welcome belonged to (conservative:
// it can pause a conversation, never skip a gap). A cursor below the legacy
// watermark, from before the marks existed, uses the legacy global test.
// The second result is the event to go on from, or 0: the highest mark that
// made the cursor expired, but never past the end of the device's own time in
// the group when the pruned event was one that only devices in the group are
// sent: the number of such an event from while the device was out would tell
// it something about that time. Going on from the end of its window misses
// nothing of them. Events that every member is sent, in the group or not
// (roster_filtered 0), are named as they are.
func (s *Store) scopedSyncCursorExpired(ctx context.Context, accountID, deviceID, conversationID string, afterID int64) (bool, int64, error) {
	var legacyThrough, prunedThrough int64
	err := s.db.QueryRowContext(ctx, `SELECT legacy_through, pruned_through FROM sync_prune_state WHERE id = 1`).Scan(&legacyThrough, &prunedThrough)
	known := err == nil
	if err != nil && !errors.Is(err, sql.ErrNoRows) {
		return false, 0, err
	}
	if known && afterID >= prunedThrough {
		return false, 0, nil
	}
	var marked int64
	if err := s.db.QueryRowContext(ctx, `SELECT COALESCE(MAX(reach), 0) FROM (
		  SELECT pruned_through AS reach FROM sync_prune_account_marks
		  WHERE account_id = ?1 AND device_id IN ('', ?3) AND pruned_through > ?2
		  UNION ALL
		  SELECT CASE
		    WHEN k.roster_filtered = 0
		      OR NOT EXISTS (SELECT 1 FROM conversation_mls_groups jg WHERE jg.conversation_id = k.conversation_id)
		    THEN k.pruned_through
		    ELSE MAX(
		      COALESCE((SELECT MIN(k.pruned_through, COALESCE(jd.removed_after_event_id, k.pruned_through))
		        FROM conversation_mls_devices jd
		        WHERE jd.conversation_id = k.conversation_id AND jd.device_id = ?3
		          AND k.pruned_through > jd.joined_after_event_id
		          AND (jd.removed_after_event_id IS NULL
		            OR (jd.removed_after_event_id > ?2 AND jd.removed_after_event_id > jd.joined_after_event_id))), 0),
		      COALESCE((SELECT MAX(MIN(k.pruned_through, pd.removed_after_event_id))
		        FROM conversation_mls_past_devices pd
		        WHERE pd.conversation_id = k.conversation_id AND pd.device_id = ?3
		          AND k.pruned_through > pd.joined_after_event_id AND pd.removed_after_event_id > ?2), 0))
		    END
		  FROM sync_prune_conversation_marks k
		  WHERE ?4 <> '' AND k.conversation_id = ?4 AND k.pruned_through > ?2
		)`, accountID, afterID, deviceID, conversationID).Scan(&marked); err != nil {
		return false, 0, err
	}
	if marked > 0 || (known && afterID >= legacyThrough) {
		return marked > 0, marked, nil
	}
	// A cursor that names a row of this scope is not behind a pruned
	// prefix, whether or not the device may see that row: this is how the
	// scanned-through position, which can point at a hidden row, is accepted.
	// The legacy test below would call a hidden-row cursor expired when no
	// visible row precedes it.
	var inScope bool
	if conversationID == "" {
		err = s.db.QueryRowContext(ctx, `SELECT EXISTS (SELECT 1 FROM sync_events se
			WHERE se.id = ?1 AND se.account_id = ?2 AND se.conversation_id IS NULL)`, afterID, accountID).Scan(&inScope)
	} else {
		err = s.db.QueryRowContext(ctx, `SELECT EXISTS (SELECT 1 FROM sync_events se
			WHERE se.id = ?1 AND se.conversation_id = ?3
			  AND (+se.account_id IS NULL OR (se.account_id = ?2 AND (se.device_id IS NULL OR se.device_id = ?4))))`,
			afterID, accountID, conversationID, deviceID).Scan(&inScope)
	}
	if err != nil {
		return false, 0, err
	}
	if inScope {
		return false, 0, nil
	}
	var expired bool
	if err := s.db.QueryRowContext(ctx, legacySyncCursorExpiredQuery, accountID, afterID).Scan(&expired); err != nil {
		return false, 0, err
	}
	return expired, 0, nil
}
