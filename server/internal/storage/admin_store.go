package storage

import (
	"context"
	"database/sql"
	"errors"

	"private-messenger/server/internal/domain"
)

func (s *Store) ListAdminAccounts(ctx context.Context, limit int, afterID string) ([]domain.AdminAccount, error) {
	if limit <= 0 || limit > 200 {
		limit = 100
	}
	rows, err := s.db.QueryContext(ctx, `
		SELECT a.id, a.username, a.role, a.status, a.created_at, a.kind,
		       (SELECT COUNT(*) FROM devices d WHERE d.account_id = a.id AND d.revoked_at IS NULL),
		       (SELECT COUNT(*) FROM attachment_envelopes ae WHERE ae.owner_account_id = a.id),
		       (SELECT COUNT(*) FROM backup_blobs bb WHERE bb.account_id = a.id),
		       COALESCE((SELECT size_bytes FROM blob_usage_accounts WHERE account_id = a.id), 0)
		FROM accounts a
		WHERE a.deleted_at IS NULL AND (? = '' OR a.id > ?)
		ORDER BY a.id LIMIT ?`, afterID, afterID, limit)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	accounts := make([]domain.AdminAccount, 0)
	for rows.Next() {
		var account domain.AdminAccount
		var created, kind string
		if err := rows.Scan(&account.ID, &account.Username, &account.Role, &account.Status, &created, &kind, &account.DeviceCount, &account.AttachmentCount, &account.BackupCount, &account.StorageBytes); err != nil {
			return nil, err
		}
		account.Kind = memberKindLabel(kind)
		account.CreatedAt = parseTime(created)
		accounts = append(accounts, account)
	}
	return accounts, rows.Err()
}

// SetAccountStatus suspends or reactivates an account and records audit in
// the same transaction. It returns the ids of the service accounts the
// target owns (M6): their tokens stop resolving while their owner is
// suspended (PrincipalByTokenHash), and on a suspension the caller closes
// their sockets too.
func (s *Store) SetAccountStatus(ctx context.Context, actorAccountID, targetAccountID, status string, audit AuditEvent) ([]string, error) {
	if status != "active" && status != "suspended" {
		return nil, ErrInvalidInput
	}
	if actorAccountID == targetAccountID {
		return nil, ErrForbidden
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return nil, err
	}
	defer tx.Rollback()
	var actorRole, targetRole string
	if err := tx.QueryRowContext(ctx, `SELECT role FROM accounts WHERE id = ? AND status = 'active' AND deleted_at IS NULL`, actorAccountID).Scan(&actorRole); err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			return nil, ErrForbidden
		}
		return nil, err
	}
	if err := tx.QueryRowContext(ctx, `SELECT role FROM accounts WHERE id = ? AND deleted_at IS NULL`, targetAccountID).Scan(&targetRole); err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			return nil, ErrNotFound
		}
		return nil, err
	}
	if !domain.CanManageInvites(actorRole) || domain.RoleRank(actorRole) <= domain.RoleRank(targetRole) {
		return nil, ErrForbidden
	}
	if _, err := tx.ExecContext(ctx, `UPDATE accounts SET status = ? WHERE id = ?`, status, targetAccountID); err != nil {
		return nil, err
	}
	if status == "suspended" {
		if _, err := tx.ExecContext(ctx, `DELETE FROM sessions WHERE account_id = ?`, targetAccountID); err != nil {
			return nil, err
		}
		if _, err := tx.ExecContext(ctx, `UPDATE push_subscriptions SET disabled_at = COALESCE(disabled_at, ?) WHERE account_id = ?`, nowString(), targetAccountID); err != nil {
			return nil, err
		}
	}
	if err := insertAuditEvent(ctx, tx, &actorAccountID, audit.Type, audit.Metadata); err != nil {
		return nil, err
	}
	owned, err := serviceAccountIDsOwnedByTx(ctx, tx, targetAccountID)
	if err != nil {
		return nil, err
	}
	if err := tx.Commit(); err != nil {
		return nil, err
	}
	return owned, nil
}

// AdminRevokeInvite revokes any invite and records audit in the same
// transaction, so a revocation is never persisted without its audit row.
func (s *Store) AdminRevokeInvite(ctx context.Context, actorAccountID, inviteID string, audit AuditEvent) error {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	result, err := tx.ExecContext(ctx, `UPDATE invites SET revoked_at = ? WHERE id = ? AND revoked_at IS NULL`, nowString(), inviteID)
	if err != nil {
		return err
	}
	if rows, _ := result.RowsAffected(); rows == 0 {
		return ErrNotFound
	}
	if err := insertAuditEvent(ctx, tx, &actorAccountID, audit.Type, audit.Metadata); err != nil {
		return err
	}
	return tx.Commit()
}

// ListAdminAuditEvents pages the audit log. Oldest first continues after
// afterID; newest first (newestFirst) continues below beforeID, where zero
// starts at the newest event.
func (s *Store) ListAdminAuditEvents(ctx context.Context, afterID, beforeID int64, newestFirst bool, limit int) ([]domain.AdminAuditEvent, error) {
	if limit <= 0 || limit > 200 {
		limit = 100
	}
	query := `SELECT id, actor_account_id, event_type, metadata_json, created_at FROM audit_events WHERE id > ? ORDER BY id LIMIT ?`
	args := []interface{}{afterID, limit}
	if newestFirst {
		query = `SELECT id, actor_account_id, event_type, metadata_json, created_at FROM audit_events WHERE (? <= 0 OR id < ?) ORDER BY id DESC LIMIT ?`
		args = []interface{}{beforeID, beforeID, limit}
	}
	rows, err := s.db.QueryContext(ctx, query, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	events := make([]domain.AdminAuditEvent, 0)
	for rows.Next() {
		var event domain.AdminAuditEvent
		var actor sql.NullString
		var metadata, created string
		if err := rows.Scan(&event.ID, &actor, &event.EventType, &metadata, &created); err != nil {
			return nil, err
		}
		if actor.Valid {
			event.ActorAccountID = &actor.String
		}
		event.Metadata = []byte(metadata)
		event.CreatedAt = parseTime(created)
		events = append(events, event)
	}
	return events, rows.Err()
}
