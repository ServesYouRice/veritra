package storage

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"time"

	_ "modernc.org/sqlite"

	"private-messenger/server/internal/domain"
)

func (s *Store) ExportAccount(ctx context.Context, accountID string, opts ExportAccountOptions) (domain.AccountExport, error) {
	account, err := s.accountByID(ctx, accountID)
	if err != nil {
		return domain.AccountExport{}, err
	}
	devices, err := s.ListDevices(ctx, accountID)
	if err != nil {
		return domain.AccountExport{}, err
	}
	conversations, err := s.ListConversations(ctx, accountID)
	if err != nil {
		return domain.AccountExport{}, err
	}
	limit := opts.Limit
	if limit <= 0 || limit > 5000 {
		limit = 1000
	}
	messages, err := s.listVisibleMessagesForExport(ctx, accountID, opts.BeforeID, limit)
	if err != nil {
		return domain.AccountExport{}, err
	}
	// Only messages are paged. The associated-data categories are exported once,
	// with the first page: reading them again for every message page repeated
	// every category query and every row, and an export put together from
	// its pages would hold each row once per page. Later pages carry the key
	// with no categories in it.
	categories := map[string][]json.RawMessage{}
	if opts.BeforeID == "" {
		categories, err = s.exportAssociatedData(ctx, accountID)
		if err != nil {
			return domain.AccountExport{}, err
		}
	}
	return domain.AccountExport{ManifestVersion: "v2", Account: account, Devices: devices, Conversations: conversations, Messages: messages, Categories: categories}, nil
}

func (s *Store) exportAssociatedData(ctx context.Context, accountID string) (map[string][]json.RawMessage, error) {
	queries := map[string]string{
		"memberships":              `SELECT json_object('community_id', community_id, 'conversation_id', conversation_id, 'role', role, 'created_at', created_at) FROM memberships WHERE account_id = ? ORDER BY created_at, id`,
		"invites":                  `SELECT json_object('id', id, 'max_uses', max_uses, 'uses', uses, 'expires_at', expires_at, 'created_at', created_at, 'revoked_at', revoked_at) FROM invites WHERE created_by = ? ORDER BY created_at, id`,
		"membership_invites":       `SELECT json_object('id', id, 'community_id', community_id, 'conversation_id', conversation_id, 'max_uses', max_uses, 'uses', uses, 'expires_at', expires_at, 'created_at', created_at, 'revoked_at', revoked_at) FROM membership_invites WHERE created_by = ? ORDER BY created_at, id`,
		"join_requests":            `SELECT json_object('id', id, 'community_id', community_id, 'conversation_id', conversation_id, 'status', status, 'created_at', created_at, 'decided_at', decided_at) FROM membership_join_requests WHERE account_id = ? ORDER BY created_at, id`,
		"attachments":              `SELECT json_object('id', id, 'conversation_id', conversation_id, 'ciphertext_sha256', ciphertext_sha256, 'size_bytes', size_bytes, 'crypto_metadata', json(crypto_metadata_json), 'created_at', created_at) FROM attachment_envelopes WHERE owner_account_id = ? ORDER BY created_at, id`,
		"reactions":                `SELECT json_object('id', id, 'message_id', message_id, 'ciphertext_hex', hex(reaction_ciphertext), 'created_at', created_at) FROM reactions WHERE account_id = ? ORDER BY created_at, id`,
		"read_receipts":            `SELECT json_object('conversation_id', conversation_id, 'message_id', message_id, 'read_at', read_at, 'shared_message_id', shared_message_id) FROM read_receipts WHERE account_id = ? ORDER BY read_at, conversation_id`,
		"delivery_receipts":        `SELECT json_object('conversation_id', conversation_id, 'message_id', message_id) FROM delivery_receipts WHERE account_id = ? ORDER BY conversation_id`,
		"receipt_preferences":      `SELECT json_object('send_read_receipts', json(CASE WHEN send_read_receipts = 1 THEN 'true' ELSE 'false' END)) FROM accounts WHERE id = ?`,
		"push_subscriptions":       `SELECT json_object('id', id, 'device_id', device_id, 'provider', provider, 'endpoint', endpoint, 'public_key', public_key, 'created_at', created_at, 'disabled_at', disabled_at) FROM push_subscriptions WHERE account_id = ? ORDER BY created_at, id`,
		"backups":                  `SELECT json_object('id', id, 'device_id', device_id, 'ciphertext_sha256', ciphertext_sha256, 'size_bytes', size_bytes, 'key_derivation_metadata', json(key_derivation_metadata_json), 'created_at', created_at) FROM backup_blobs WHERE account_id = ? ORDER BY created_at, id`,
		"calls":                    `SELECT json_object('id', id, 'conversation_id', conversation_id, 'invited_account_id', invited_account_id, 'state', state, 'version', version, 'metadata', json(metadata_json), 'created_at', created_at, 'ended_at', ended_at, 'expires_at', expires_at) FROM call_sessions WHERE created_by = ? ORDER BY created_at, id`,
		"device_key_packages":      `SELECT json_object('id', kp.id, 'device_id', kp.device_id, 'key_package_hex', hex(kp.key_package), 'ciphersuite', kp.ciphersuite, 'created_at', kp.created_at, 'expires_at', kp.expires_at, 'claimed_at', kp.claimed_at, 'claimed_by_device_id', kp.claimed_by_device_id) FROM device_key_packages kp JOIN devices d ON d.id = kp.device_id WHERE d.account_id = ? ORDER BY kp.created_at, kp.id`,
		"encrypted_profile":        `SELECT json_object('kind', subject_kind, 'id', subject_id, 'version', version, 'key_id', key_id, 'ciphertext_hex', hex(ciphertext), 'updated_at', updated_at) FROM encrypted_profiles WHERE subject_kind = 'account' AND subject_id = ?`,
		"account_blocks":           `SELECT json_object('account_id', blocked_account_id, 'created_at', created_at) FROM account_blocks WHERE blocker_account_id = ? ORDER BY created_at, blocked_account_id`,
		"notification_preferences": `SELECT json_object('conversation_id', conversation_id, 'muted', json(muted), 'muted_until', muted_until, 'updated_at', updated_at) FROM conversation_notification_preferences WHERE account_id = ? ORDER BY conversation_id`,
	}
	categories := make(map[string][]json.RawMessage, len(queries))
	for name, query := range queries {
		rows, err := s.db.QueryContext(ctx, query, accountID)
		if err != nil {
			return nil, err
		}
		items := make([]json.RawMessage, 0)
		for rows.Next() {
			var raw string
			if err := rows.Scan(&raw); err != nil {
				rows.Close()
				return nil, err
			}
			items = append(items, json.RawMessage(raw))
		}
		// Next also stops on a step error or a cancelled context. Only Err
		// reports it, because Close on the already-closed Rows returns nil.
		if err := rows.Err(); err != nil {
			rows.Close()
			return nil, err
		}
		if err := rows.Close(); err != nil {
			return nil, err
		}
		categories[name] = items
	}
	return categories, nil
}

func (s *Store) DeleteAccount(ctx context.Context, accountID string) error {
	_, err := s.DeleteAccountData(ctx, accountID)
	return err
}

// DeleteAccountData is DeleteAccountWithOwnedServices for a caller that
// needs only the storage keys. The owned service accounts are ended all the
// same; only their live announcements and socket closes are left out.
func (s *Store) DeleteAccountData(ctx context.Context, accountID string) ([]string, error) {
	deletion, err := s.DeleteAccountWithOwnedServices(ctx, accountID)
	if err != nil {
		return nil, err
	}
	return deletion.StorageKeys, nil
}

// DeleteAccountWithOwnedServices scrubs account-controlled metadata while
// retaining only pseudonymous IDs required by shared ciphertext history and
// audit integrity. In the same transaction it ends every service account
// the account owns (M6): each of their live devices is revoked as a device
// revocation revokes it, and each account is suspended. Returned storage
// keys must be deleted from the blob store after commit; the returned
// service revocations must then be announced and the service accounts'
// sockets closed.
func (s *Store) DeleteAccountWithOwnedServices(ctx context.Context, accountID string) (AccountDeletion, error) {
	now := nowString()
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return AccountDeletion{}, err
	}
	defer tx.Rollback()
	var role string
	if err := tx.QueryRowContext(ctx, `SELECT role FROM accounts WHERE id = ? AND deleted_at IS NULL`, accountID).Scan(&role); err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			return AccountDeletion{}, ErrNotFound
		}
		return AccountDeletion{}, err
	}
	if role == domain.RoleOwner {
		var activeOwners int
		if err := tx.QueryRowContext(ctx, `SELECT COUNT(*) FROM accounts WHERE role = 'owner' AND deleted_at IS NULL`).Scan(&activeOwners); err != nil {
			return AccountDeletion{}, err
		}
		if activeOwners <= 1 {
			return AccountDeletion{}, ErrLastOwner
		}
	}
	blobRows, err := tx.QueryContext(ctx, `
		SELECT storage_key FROM attachment_envelopes WHERE owner_account_id = ?
		UNION ALL
		SELECT storage_key FROM backup_blobs WHERE account_id = ?`, accountID, accountID)
	if err != nil {
		return AccountDeletion{}, err
	}
	var storageKeys []string
	for blobRows.Next() {
		var key string
		if err := blobRows.Scan(&key); err != nil {
			blobRows.Close()
			return AccountDeletion{}, err
		}
		storageKeys = append(storageKeys, key)
	}
	// An iteration failure must abort the deletion: continuing would commit
	// the account scrub with blobs missing from the cleanup queue.
	if err := blobRows.Err(); err != nil {
		blobRows.Close()
		return AccountDeletion{}, err
	}
	if err := blobRows.Close(); err != nil {
		return AccountDeletion{}, err
	}
	if err := retireHistoryForLinks(ctx, tx, `account_id=?`, accountID); err != nil {
		return AccountDeletion{}, err
	}
	for _, storageKey := range storageKeys {
		if err := enqueueBlobDeletion(ctx, tx, storageKey); err != nil {
			return AccountDeletion{}, err
		}
	}
	if _, err := tx.ExecContext(ctx, `UPDATE invites SET revoked_at = COALESCE(revoked_at, ?) WHERE created_by = ?`, now, accountID); err != nil {
		return AccountDeletion{}, err
	}
	// Their membership invitations stop working, their pending requests with
	// them, and their own requests go.
	if err := revokeInviteTx(ctx, tx, `created_by = ?`, now, accountID); err != nil {
		return AccountDeletion{}, err
	}
	if _, err := tx.ExecContext(ctx, `DELETE FROM membership_join_requests WHERE account_id = ?`, accountID); err != nil {
		return AccountDeletion{}, err
	}
	if _, err := tx.ExecContext(ctx, `DELETE FROM sessions WHERE account_id = ?`, accountID); err != nil {
		return AccountDeletion{}, err
	}
	if err := deleteAccountPasskeysTx(ctx, tx, accountID); err != nil {
		return AccountDeletion{}, err
	}
	deviceIDs, err := accountDeviceIDs(ctx, tx, accountID)
	if err != nil {
		return AccountDeletion{}, err
	}
	if _, err := tx.ExecContext(ctx, `UPDATE devices SET name = 'Deleted device', key_package = X'', signing_key = NULL, auth_secret_hash = NULL, revoked_at = COALESCE(revoked_at, ?) WHERE account_id = ?`, now, accountID); err != nil {
		return AccountDeletion{}, err
	}
	// The service accounts it owns end with it (M6). Their live devices are
	// marked revoked here, with the owner's, so that none of them is asked
	// to confirm a removal queued below; the rest of their revocations runs
	// after the owner's.
	owned, err := ownedServiceAccountsTx(ctx, tx, accountID)
	if err != nil {
		return AccountDeletion{}, err
	}
	if err := markOwnedServiceDevicesRevokedTx(ctx, tx, accountID, now); err != nil {
		return AccountDeletion{}, err
	}
	// The devices leave every MLS group the way a revoked device does: the
	// remaining members commit their removal. Every device is revoked first,
	// so none of them coordinates or has to confirm another's removal, and
	// the memberships are dropped only afterwards, since groups without a
	// recorded roster are found through them.
	var ownRevocations []AccountDeviceRevocation
	for _, deviceID := range deviceIDs {
		queued, err := queueMLSRevocations(ctx, tx, accountID, deviceID, now)
		if err != nil {
			return AccountDeletion{}, err
		}
		ownRevocations = append(ownRevocations, AccountDeviceRevocation{AccountID: accountID, DeviceID: deviceID, MLSRevocations: queued})
		// A device that will never confirm another device's revocation
		// stops it waiting.
		if err := releaseMLSRevocationConfirmations(ctx, tx, deviceID, parseTime(now)); err != nil {
			return AccountDeletion{}, err
		}
	}
	serviceRevocations, err := revokeOwnedServiceAccountsTx(ctx, tx, accountID, owned, now)
	if err != nil {
		return AccountDeletion{}, err
	}
	// Call metadata carries session descriptions the account produced. The
	// pseudonymous ids stay for the other participant's call history; open
	// calls end the way a normal hang-up ends them.
	callExpiry := formatTime(time.Now().UTC().Add(7 * 24 * time.Hour))
	if _, err := tx.ExecContext(ctx, `UPDATE call_sessions SET state = 'ended', ended_at = ?, expires_at = ?, version = version + 1 WHERE created_by = ? AND state NOT IN ('rejected', 'missed', 'ended')`, now, callExpiry, accountID); err != nil {
		return AccountDeletion{}, err
	}
	if _, err := tx.ExecContext(ctx, `UPDATE call_sessions SET metadata_json = '{}' WHERE created_by = ?`, accountID); err != nil {
		return AccountDeletion{}, err
	}
	for _, query := range []string{
		`DELETE FROM conversation_notification_preferences WHERE account_id = ?`,
		`DELETE FROM account_blocks WHERE blocker_account_id = ?`,
		`DELETE FROM device_key_packages WHERE device_id IN (SELECT id FROM devices WHERE account_id = ?)`,
		`DELETE FROM memberships WHERE account_id = ?`,
		`DELETE FROM reactions WHERE account_id = ?`,
		`DELETE FROM read_receipts WHERE account_id = ?`,
		`DELETE FROM delivery_receipts WHERE account_id = ?`,
		`DELETE FROM push_subscriptions WHERE account_id = ?`,
		`DELETE FROM device_links WHERE account_id = ?`,
		`DELETE FROM device_links_v3 WHERE account_id = ?`,
		`DELETE FROM attachment_envelopes WHERE owner_account_id = ?`,
		`DELETE FROM backup_blobs WHERE account_id = ?`,
		`DELETE FROM account_recovery_keys WHERE account_id = ?`,
		`DELETE FROM encrypted_profiles WHERE subject_kind = 'account' AND subject_id = ?`,
		`DELETE FROM account_recovery_requests WHERE account_id = ?`,
		// A deleted account never rejoins; its remembered C5 timeouts go.
		`DELETE FROM member_timeouts WHERE account_id = ?`,
		// A deleted account's approved-device list goes with it (L1-2). The
		// account row stays as a deleted marker, so the cascade does not run.
		`DELETE FROM device_list_devices WHERE account_id = ?`,
		`DELETE FROM device_list_versions WHERE account_id = ?`,
		// A deleted owner's report key must not keep receiving reports.
		`DELETE FROM report_inbox_keys WHERE set_by_account_id = ?`,
		// Nor may the copies sealed to it stay: only that owner could open them.
		`DELETE FROM reports WHERE inbox_kind = 'instance_owner' AND inbox_id = ?`,
	} {
		if _, err := tx.ExecContext(ctx, query, accountID); err != nil {
			return AccountDeletion{}, err
		}
	}
	// C4: a deleted account never asks again and can never be made owner, so
	// its succession asks and the asks naming it go. A group or community it
	// owned keeps no owner row (its membership went above); its roles stay
	// in each group's record, where a removed owner is never pruned. The
	// server's row follows the record's later win through the succession
	// rule, which treats a scope with no owner as already quiet: a deleted
	// owner can never be active again (succession_store.go).
	if _, err := tx.ExecContext(ctx, `DELETE FROM owner_succession_requests WHERE account_id = ? OR candidate_account_id = ?`, accountID, accountID); err != nil {
		return AccountDeletion{}, err
	}
	result, err := tx.ExecContext(ctx, `UPDATE accounts SET username = 'deleted_' || replace(id, '_', ''), email = NULL, password_hash = '!', status = 'deleted', deleted_at = COALESCE(deleted_at, ?) WHERE id = ?`, now, accountID)
	if err != nil {
		return AccountDeletion{}, err
	}
	rows, err := result.RowsAffected()
	if err != nil {
		return AccountDeletion{}, err
	}
	if rows == 0 {
		return AccountDeletion{}, ErrNotFound
	}
	if err := tx.Commit(); err != nil {
		return AccountDeletion{}, err
	}
	deletion := AccountDeletion{StorageKeys: storageKeys, OwnRevocations: ownRevocations, ServiceRevocations: serviceRevocations}
	for _, account := range owned {
		deletion.ServiceAccountIDs = append(deletion.ServiceAccountIDs, account.id)
	}
	return deletion, nil
}

// accountDeviceIDs lists every device of the account, revoked ones included.
func accountDeviceIDs(ctx context.Context, tx *sql.Tx, accountID string) ([]string, error) {
	rows, err := tx.QueryContext(ctx, `SELECT id FROM devices WHERE account_id = ? ORDER BY id`, accountID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var ids []string
	for rows.Next() {
		var id string
		if err := rows.Scan(&id); err != nil {
			return nil, err
		}
		ids = append(ids, id)
	}
	return ids, rows.Err()
}

func (s *Store) accountByID(ctx context.Context, accountID string) (domain.Account, error) {
	var account domain.Account
	var email, deleted sql.NullString
	var created string
	err := s.db.QueryRowContext(ctx, `SELECT id, username, email, role, status, created_at, deleted_at FROM accounts WHERE id = ?`, accountID).Scan(&account.ID, &account.Username, &email, &account.Role, &account.Status, &created, &deleted)
	if err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			return domain.Account{}, ErrNotFound
		}
		return domain.Account{}, err
	}
	account.Email = stringPtr(email)
	account.CreatedAt = parseTime(created)
	account.DeletedAt = parseOptionalTime(deleted)
	return account, nil
}

func (s *Store) listVisibleMessagesForExport(ctx context.Context, accountID, beforeID string, limit int) ([]domain.MessageEnvelope, error) {
	const cols = `me.id, me.conversation_id, me.sender_account_id, me.sender_device_id, me.idempotency_key, me.ciphertext, me.crypto_protocol, me.crypto_metadata_json, me.frank_commit, me.attachment_refs_json, me.reply_to_id, me.thread_root_id, me.created_at, me.edited_at, me.deleted_at, me.expires_at`
	var rows *sql.Rows
	var err error
	if beforeID != "" {
		var cursorAt string
		err = s.db.QueryRowContext(ctx, `
			SELECT me.created_at FROM message_envelopes me
			JOIN memberships m ON m.conversation_id = me.conversation_id
			WHERE m.account_id = ? AND me.id = ? AND (me.expires_at IS NULL OR me.expires_at > ?)`, accountID, beforeID, nowString()).Scan(&cursorAt)
		if err != nil {
			if errors.Is(err, sql.ErrNoRows) {
				return nil, ErrNotFound
			}
			return nil, err
		}
		rows, err = s.db.QueryContext(ctx, `
			SELECT `+cols+`
			FROM message_envelopes me
			JOIN memberships m ON m.conversation_id = me.conversation_id
			WHERE m.account_id = ?
			  AND (me.expires_at IS NULL OR me.expires_at > ?)
			  AND (me.created_at < ? OR (me.created_at = ? AND me.id < ?))
			ORDER BY me.created_at DESC, me.id DESC
			LIMIT ?`, accountID, nowString(), cursorAt, cursorAt, beforeID, limit)
	} else {
		rows, err = s.db.QueryContext(ctx, `
			SELECT `+cols+`
			FROM message_envelopes me
			JOIN memberships m ON m.conversation_id = me.conversation_id
			WHERE m.account_id = ?
			  AND (me.expires_at IS NULL OR me.expires_at > ?)
			ORDER BY me.created_at DESC, me.id DESC
			LIMIT ?`, accountID, nowString(), limit)
	}
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var messages []domain.MessageEnvelope
	for rows.Next() {
		msg, err := scanMessage(rows)
		if err != nil {
			return nil, err
		}
		messages = append(messages, msg)
	}
	return messages, rows.Err()
}

type scanner interface {
	Scan(dest ...interface{}) error
}
