package storage

import (
	"bytes"
	"context"
	"database/sql"
	"errors"
	"strings"
	"time"

	"private-messenger/server/internal/domain"
)

type CreateMLSMessageInput struct {
	ConversationID     string
	SenderAccountID    string
	SenderDeviceID     string
	RecipientDeviceID  string
	RevocationDeviceID string
	Kind               string
	Payload            []byte
	IdempotencyKey     string
}

func (s *Store) CreateMLSMessage(ctx context.Context, input CreateMLSMessageInput) (domain.MLSMessage, bool, error) {
	input.ConversationID = strings.TrimSpace(input.ConversationID)
	input.RecipientDeviceID = strings.TrimSpace(input.RecipientDeviceID)
	input.RevocationDeviceID = strings.TrimSpace(input.RevocationDeviceID)
	input.Kind = strings.TrimSpace(input.Kind)
	input.IdempotencyKey = strings.TrimSpace(input.IdempotencyKey)
	if input.ConversationID == "" || input.SenderAccountID == "" || input.SenderDeviceID == "" ||
		(input.Kind != "welcome" && input.Kind != "commit") || len(input.Payload) == 0 || len(input.Payload) > MaxMLSHandshake ||
		input.IdempotencyKey == "" || len(input.IdempotencyKey) > 128 ||
		(input.Kind == "welcome" && input.RecipientDeviceID == "") || input.RecipientDeviceID == input.SenderDeviceID ||
		(input.RevocationDeviceID != "" && (input.Kind != "commit" || input.RecipientDeviceID != "")) {
		return domain.MLSMessage{}, false, ErrInvalidInput
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return domain.MLSMessage{}, false, err
	}
	defer tx.Rollback()

	var member bool
	if err := tx.QueryRowContext(ctx, `SELECT EXISTS(
		SELECT 1 FROM memberships m JOIN devices d ON d.account_id = m.account_id
		WHERE m.conversation_id = ? AND m.account_id = ? AND d.id = ? AND d.revoked_at IS NULL
	)`, input.ConversationID, input.SenderAccountID, input.SenderDeviceID).Scan(&member); err != nil {
		return domain.MLSMessage{}, false, err
	}
	if !member {
		return domain.MLSMessage{}, false, ErrNotMember
	}
	// Rostered groups change only through commit bundles (card I51).
	if _, rostered, err := mlsGroupEpoch(ctx, tx, input.ConversationID); err != nil {
		return domain.MLSMessage{}, false, err
	} else if rostered {
		return domain.MLSMessage{}, false, ErrMLSBundleRequired
	}

	existing, err := scanMLSMessage(tx.QueryRowContext(ctx, `
		SELECT id, conversation_id, sender_account_id, sender_device_id, recipient_device_id, revocation_device_id,
		       kind, payload, idempotency_key, sync_event_id, created_at
		FROM conversation_mls_messages WHERE sender_device_id = ? AND idempotency_key = ?`,
		input.SenderDeviceID, input.IdempotencyKey))
	if err == nil {
		if existing.ConversationID != input.ConversationID || existing.Kind != input.Kind ||
			existing.RecipientDeviceID != input.RecipientDeviceID || existing.RevocationDeviceID != input.RevocationDeviceID ||
			!bytes.Equal(existing.Payload, input.Payload) {
			return domain.MLSMessage{}, false, ErrIdempotencyConflict
		}
		return existing, true, tx.Commit()
	}
	if !errors.Is(err, sql.ErrNoRows) {
		return domain.MLSMessage{}, false, err
	}
	// This route only drains messages an older app queued for a group that
	// is already legacy (docs/crypto.md, "K0 R2 review"). It must not write a
	// conversation's first MLS message: that would make a group that does
	// not exist yet legacy and refuse its creator's first bundle
	// (ErrMLSGroupLegacy) for as long as the junk message is retained.
	if legacy, err := mlsHasLegacyHistory(ctx, tx, input.ConversationID); err != nil {
		return domain.MLSMessage{}, false, err
	} else if !legacy {
		return domain.MLSMessage{}, false, ErrMLSBundleRequired
	}
	if input.RevocationDeviceID != "" {
		allowed, err := mlsRevocationCommitAllowed(ctx, tx, input.ConversationID, input.RevocationDeviceID, input.SenderDeviceID)
		if err != nil {
			return domain.MLSMessage{}, false, err
		}
		if !allowed {
			return domain.MLSMessage{}, false, ErrForbidden
		}
	}

	id, eventID, createdAt, err := insertLegacyMLSMessage(ctx, tx, input)
	if err != nil {
		return domain.MLSMessage{}, false, err
	}
	var completedEventID int64
	if input.RevocationDeviceID != "" {
		if _, err := tx.ExecContext(ctx, `UPDATE mls_revocations SET state = 'commit_submitted', commit_message_id = ?
			WHERE conversation_id = ? AND revoked_device_id = ? AND state = 'pending'`,
			id, input.ConversationID, input.RevocationDeviceID); err != nil {
			return domain.MLSMessage{}, false, err
		}
		if _, err := tx.ExecContext(ctx, `UPDATE mls_revocation_required_devices SET confirmed_at = ?
			WHERE conversation_id = ? AND revoked_device_id = ? AND device_id = ?`,
			formatTime(createdAt), input.ConversationID, input.RevocationDeviceID, input.SenderDeviceID); err != nil {
			return domain.MLSMessage{}, false, err
		}
		var err error
		completedEventID, err = completeMLSRevocationIfConfirmed(ctx, tx, input.ConversationID, input.RevocationDeviceID, createdAt)
		if err != nil {
			return domain.MLSMessage{}, false, err
		}
	}
	if err := tx.Commit(); err != nil {
		return domain.MLSMessage{}, false, err
	}
	return domain.MLSMessage{
		ID: id, ConversationID: input.ConversationID, SenderAccountID: input.SenderAccountID,
		SenderDeviceID: input.SenderDeviceID, RecipientDeviceID: input.RecipientDeviceID,
		RevocationDeviceID: input.RevocationDeviceID,
		Kind:               input.Kind, Payload: input.Payload, IdempotencyKey: input.IdempotencyKey,
		SyncEventID: eventID, CreatedAt: createdAt, RevocationCompletedEventID: completedEventID,
	}, false, nil
}

// insertLegacyMLSMessage writes one checked single-message-route message and its
// sync event. CreateMLSMessage calls it after every guard; tests call it
// directly to seed the first message of a legacy group, as a server from
// before the legacy-only rule stored it (the evidence triggers of migration
// 0096 run the same way).
func insertLegacyMLSMessage(ctx context.Context, tx *sql.Tx, input CreateMLSMessageInput) (string, int64, time.Time, error) {
	var recipientAccountID *string
	if input.RecipientDeviceID != "" {
		var accountID string
		err := tx.QueryRowContext(ctx, `
			SELECT d.account_id FROM devices d
			JOIN memberships m ON m.account_id = d.account_id
			WHERE d.id = ? AND d.revoked_at IS NULL AND m.conversation_id = ?`,
			input.RecipientDeviceID, input.ConversationID).Scan(&accountID)
		if errors.Is(err, sql.ErrNoRows) {
			return "", 0, time.Time{}, ErrForbidden
		}
		if err != nil {
			return "", 0, time.Time{}, err
		}
		recipientAccountID = &accountID
	}

	id, err := domain.NewID("mls")
	if err != nil {
		return "", 0, time.Time{}, err
	}
	createdAt := time.Now().UTC()
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO conversation_mls_messages(
			id, conversation_id, sender_account_id, sender_device_id, recipient_device_id,
			kind, payload, idempotency_key, created_at, revocation_device_id
		) VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
		id, input.ConversationID, input.SenderAccountID, input.SenderDeviceID,
		nullableEmptyString(input.RecipientDeviceID), input.Kind, input.Payload,
		input.IdempotencyKey, formatTime(createdAt), nullableEmptyString(input.RevocationDeviceID)); err != nil {
		return "", 0, time.Time{}, err
	}
	eventID, err := insertSyncEvent(ctx, tx, "mls.message.created", recipientAccountID,
		input.ConversationID, map[string]string{"mls_message_id": id, "kind": input.Kind}, formatTime(createdAt))
	if err != nil {
		return "", 0, time.Time{}, err
	}
	if _, err := tx.ExecContext(ctx, `UPDATE conversation_mls_messages SET sync_event_id = ? WHERE id = ?`, eventID, id); err != nil {
		return "", 0, time.Time{}, err
	}
	return id, eventID, createdAt, nil
}

func (s *Store) MLSMessage(ctx context.Context, id, accountID, deviceID string) (domain.MLSMessage, error) {
	message, err := scanMLSMessage(s.db.QueryRowContext(ctx, `
		SELECT mm.id, mm.conversation_id, mm.sender_account_id, mm.sender_device_id,
		       mm.recipient_device_id, mm.revocation_device_id, mm.kind, mm.payload, mm.idempotency_key,
		       mm.sync_event_id, mm.created_at
		FROM conversation_mls_messages mm
		JOIN memberships m ON m.conversation_id = mm.conversation_id AND m.account_id = ?
		WHERE mm.id = ? AND (mm.recipient_device_id = ? OR (mm.recipient_device_id IS NULL AND `+mlsJoinFilterMessage+`))`,
		accountID, id, deviceID, deviceID))
	if errors.Is(err, sql.ErrNoRows) {
		return domain.MLSMessage{}, ErrNotFound
	}
	return message, err
}

// MLSMessagePageBytes bounds the payload bytes of one page of MLS messages
// (D146): at most one 16 MiB commit or Welcome, so a page as JSON stays
// inside the app's 24 MiB reply cap and the server never holds 200 of them
// at once. A page always holds at least one message.
const MLSMessagePageBytes = MaxMLSHandshake

func (s *Store) ListMLSMessages(ctx context.Context, accountID, deviceID string, afterEventID int64, limit int) ([]domain.MLSMessage, error) {
	messages, _, err := s.ListMLSMessagesPage(ctx, accountID, deviceID, afterEventID, limit)
	return messages, err
}

// ListMLSMessagesPage is ListMLSMessages that also reports whether the page
// stopped at MLSMessagePageBytes with messages left before limit.
func (s *Store) ListMLSMessagesPage(ctx context.Context, accountID, deviceID string, afterEventID int64, limit int) ([]domain.MLSMessage, bool, error) {
	if limit <= 0 || limit > 200 {
		limit = 100
	}
	rows, err := s.db.QueryContext(ctx, `
		SELECT mm.id, mm.conversation_id, mm.sender_account_id, mm.sender_device_id,
		       mm.recipient_device_id, mm.revocation_device_id, mm.kind, mm.payload, mm.idempotency_key,
		       mm.sync_event_id, mm.created_at
		FROM conversation_mls_messages mm
		JOIN memberships m ON m.conversation_id = mm.conversation_id AND m.account_id = ?
		WHERE mm.sync_event_id > ? AND (mm.recipient_device_id = ? OR (mm.recipient_device_id IS NULL AND `+mlsJoinFilterMessage+`))
		ORDER BY mm.sync_event_id LIMIT ?`, accountID, afterEventID, deviceID, deviceID, limit)
	if err != nil {
		return nil, false, err
	}
	defer rows.Close()
	result := make([]domain.MLSMessage, 0)
	total := 0
	for rows.Next() {
		message, err := scanMLSMessage(rows)
		if err != nil {
			return nil, false, err
		}
		if len(result) > 0 && total+len(message.Payload) > MLSMessagePageBytes {
			return result, true, nil
		}
		total += len(message.Payload)
		result = append(result, message)
	}
	return result, false, rows.Err()
}

type mlsMessageScanner interface {
	Scan(...any) error
}

func scanMLSMessage(scanner mlsMessageScanner) (domain.MLSMessage, error) {
	var message domain.MLSMessage
	var recipient sql.NullString
	var revocation sql.NullString
	var createdAt string
	err := scanner.Scan(&message.ID, &message.ConversationID, &message.SenderAccountID,
		&message.SenderDeviceID, &recipient, &revocation, &message.Kind, &message.Payload,
		&message.IdempotencyKey, &message.SyncEventID, &createdAt)
	if err != nil {
		return domain.MLSMessage{}, err
	}
	message.RecipientDeviceID = recipient.String
	message.RevocationDeviceID = revocation.String
	message.CreatedAt = parseTime(createdAt)
	return message, nil
}

// completeMLSRevocationIfConfirmed completes a revocation whose commit was
// submitted once every required device confirmed it. It is the one place a
// revocation becomes completed, so it is also the one place that records the
// mls.revocation.completed event: it returns that event's id when this call
// made the transition, and zero when nothing changed. The transition happens
// only from commit_submitted, which makes the event at most once per
// revocation.
func completeMLSRevocationIfConfirmed(ctx context.Context, tx *sql.Tx, conversationID, revokedDeviceID string, now time.Time) (int64, error) {
	var remaining int
	if err := tx.QueryRowContext(ctx, `SELECT COUNT(*) FROM mls_revocation_required_devices
		WHERE conversation_id = ? AND revoked_device_id = ? AND confirmed_at IS NULL`,
		conversationID, revokedDeviceID).Scan(&remaining); err != nil {
		return 0, err
	}
	if remaining != 0 {
		return 0, nil
	}
	result, err := tx.ExecContext(ctx, `UPDATE mls_revocations SET state = 'completed', completed_at = ?
		WHERE conversation_id = ? AND revoked_device_id = ? AND state = 'commit_submitted'`,
		formatTime(now), conversationID, revokedDeviceID)
	if err != nil {
		return 0, err
	}
	changed, err := result.RowsAffected()
	if err != nil {
		return 0, err
	}
	if changed != 1 {
		return 0, nil
	}
	return insertSyncEvent(ctx, tx, "mls.revocation.completed", nil,
		conversationID, map[string]string{"device_id": revokedDeviceID}, formatTime(now))
}
