package storage

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"strings"
	"time"

	"private-messenger/server/internal/domain"
)

// C4 leave notice (docs/crypto.md, "C4 app wiring", member_leave). A
// governing member's app sends its own member_leave before it asks to leave.
// Posting rules must not stop it: a moderator in an admins-only group, a
// voter in an announcement channel or a timed-out member must still be able
// to leave with its proof. The server cannot read the payload type, so the
// app marks the envelope in the clear metadata and the server exempts a
// marked envelope from C2, the C5 timeout and slow mode, within limits that
// keep the mark from being a way around them:
//
//   - only in a record group (kind "group" outside a community, or a
//     community's shared conversation);
//   - no attachments, replies, threads or franking commitment: a leave proof
//     carries none, so nothing a reader would see rides along;
//   - at most LeaveNoticesPerInterval marked envelopes per sender account
//     and membership per LeaveNoticeInterval. One leave sends two: the
//     member_leave and, from crypto ABI 24, the member_leave_signed that
//     carries the leave statement a committer puts in the commit ("C4 leave
//     proof in the commit"). The limit admits two leaves an hour, so a leave
//     that did not go through (and was voided) can be tried again at once.
//
// A notice also lets its device's next self-update in that conversation
// pass the self-update interval once (leaveVoidExempt, mls_group_store.go):
// the void of a cancelled leave.
//
// Receiving apps drop a marked envelope whose payload is not a member_leave
// or member_leave_signed (or a hidden type they do not know), so a marked
// post shows nothing to anyone.

// EnvelopeLeaveNoticeKey marks an envelope as a C4 leave notice. Its value is
// the JSON literal true; any other value is refused.
const EnvelopeLeaveNoticeKey = "c4_leave"

// LeaveNoticeInterval bounds marked envelopes per sender and membership.
const LeaveNoticeInterval = time.Hour

// LeaveNoticesPerInterval is how many marked envelopes one interval admits:
// two leaves (a cancelled one and its retry), two envelopes each.
const LeaveNoticesPerInterval = 4

// ErrLeaveNoticeLimited answers a leave notice over the limit.
var ErrLeaveNoticeLimited = errors.New("leave notice limited")

// LeaveNoticeLimitedError carries the wait until the next notice is allowed.
type LeaveNoticeLimitedError struct{ Wait time.Duration }

func (e LeaveNoticeLimitedError) Error() string { return ErrLeaveNoticeLimited.Error() }

func (e LeaveNoticeLimitedError) Unwrap() error { return ErrLeaveNoticeLimited }

// metadataLeaveNotice reports whether metadata carries the leave mark. A mark
// with another value than true, or metadata naming a key twice, is refused
// (ErrInvalidChannelRoute): the stored row must say what admission checked.
func metadataLeaveNotice(metadata json.RawMessage) (bool, error) {
	fields, ok := metadataFields(metadata)
	if !ok {
		return false, nil
	}
	raw, marked := fields[EnvelopeLeaveNoticeKey]
	if !marked {
		return false, nil
	}
	if strings.TrimSpace(string(raw)) != "true" || metadataRepeatsKey(metadata) {
		return false, ErrInvalidChannelRoute
	}
	return true, nil
}

// checkLeaveNoticeTx admits a marked envelope, or refuses it.
func checkLeaveNoticeTx(ctx context.Context, tx *sql.Tx, envelope domain.MessageEnvelope, attachments int, now time.Time) error {
	// An expiry is allowed: a disappearing group's own timer may set one, and
	// retention bounds it after this check as for any envelope.
	if attachments > 0 || len(envelope.FrankCommit) > 0 ||
		(envelope.ReplyToID != nil && strings.TrimSpace(*envelope.ReplyToID) != "") ||
		(envelope.ThreadRootID != nil && strings.TrimSpace(*envelope.ThreadRootID) != "") {
		return ErrInvalidInput
	}
	var kind string
	var community sql.NullString
	if err := tx.QueryRowContext(ctx, `SELECT kind, community_id FROM conversations WHERE id = ?`, envelope.ConversationID).Scan(&kind, &community); err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			return ErrNotFound
		}
		return err
	}
	shared, err := isSharedConversation(ctx, tx, envelope.ConversationID)
	if err != nil {
		return err
	}
	if !shared && (kind != "group" || community.Valid) {
		return ErrInvalidInput
	}
	var joined string
	if err := tx.QueryRowContext(ctx, `SELECT created_at FROM memberships WHERE conversation_id = ? AND account_id = ?`, envelope.ConversationID, envelope.SenderAccountID).Scan(&joined); err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			return ErrNotMember
		}
		return err
	}
	since := now.Add(-LeaveNoticeInterval)
	if start := parseTime(joined); start.After(since) {
		since = start
	}
	var count int
	var oldest sql.NullString
	if err := tx.QueryRowContext(ctx, `SELECT COUNT(*), MIN(created_at) FROM message_envelopes WHERE conversation_id = ? AND sender_account_id = ? AND json_extract(crypto_metadata_json, '$.c4_leave') = 1 AND created_at >= ?`, envelope.ConversationID, envelope.SenderAccountID, formatTime(since)).Scan(&count, &oldest); err != nil {
		return err
	}
	if count >= LeaveNoticesPerInterval && oldest.Valid {
		// Room opens when the oldest notice in the window leaves it.
		wait := parseTime(oldest.String).Add(LeaveNoticeInterval).Sub(now)
		if wait < time.Second {
			wait = time.Second
		}
		return LeaveNoticeLimitedError{Wait: wait}
	}
	return nil
}

// ErrLeaveNoticeStale refuses a leave whose notice no longer proves it.
var ErrLeaveNoticeStale = errors.New("leave notice stale")

// LeaveNotice names the member_leave a device sent before it asks to leave:
// the envelope's own idempotency key. The zero value names none (an app that
// sends no proof, or an older one), and the leave is not checked.
type LeaveNotice struct {
	DeviceID       string
	IdempotencyKey string
}

// checkLeaveNoticeFreshTx refuses a leave when another commit of the leaving
// account entered the group after its notice. Members drop an account's leave
// proof when one of its own leaves commits after the proof arrived (that is
// how a cancelled leave is voided), so a commit of the account's other device
// in that moment would leave the members unable to accept its removal. The
// check runs in the transaction that ends the membership: a later commit of
// the account is refused, since it is no longer a member. The app then sends
// its notice again and repeats the leave.
//
// A notice the server does not hold, or one that is no leave notice of this
// device in this conversation, is stale too: nothing shows that the members
// have a proof.
func checkLeaveNoticeFreshTx(ctx context.Context, tx *sql.Tx, conversationID, accountID string, notice LeaveNotice) error {
	if notice.IdempotencyKey == "" {
		return nil
	}
	var messageID string
	err := tx.QueryRowContext(ctx, `SELECT id FROM message_envelopes
		WHERE sender_device_id = ? AND idempotency_key = ? AND conversation_id = ? AND sender_account_id = ?
		  AND json_extract(crypto_metadata_json, '$.c4_leave') = 1`,
		notice.DeviceID, notice.IdempotencyKey, conversationID, accountID).Scan(&messageID)
	if errors.Is(err, sql.ErrNoRows) {
		return ErrLeaveNoticeStale
	}
	if err != nil {
		return err
	}
	// Event ids are the order every member applies them in. Only the events
	// after the account's own last commit are read.
	var fresh bool
	if err := tx.QueryRowContext(ctx, `SELECT EXISTS(SELECT 1 FROM sync_events
		WHERE conversation_id = ?1 AND event_type = 'message.envelope.created'
		  AND id > COALESCE((SELECT MAX(sync_event_id) FROM conversation_mls_messages
			WHERE conversation_id = ?1 AND sender_account_id = ?2 AND kind = 'commit'), 0)
		  AND json_extract(payload_json, '$.message_id') = ?3)`,
		conversationID, accountID, messageID).Scan(&fresh); err != nil {
		return err
	}
	if !fresh {
		return ErrLeaveNoticeStale
	}
	return nil
}
