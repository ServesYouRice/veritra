package storage

import (
	"context"
	"database/sql"
)

// What happens to a person's service accounts (M6) when the person goes.
// Deletion ends them for good, in the deletion's own transaction; a
// suspension only stops their tokens resolving (liveServiceDevice and
// PrincipalByTokenHash require an active owner), and the caller closes
// their sockets.

// ServiceDeviceRevocation is one device of a service account that its
// owner's deletion revoked: the device.revoked event and the per-group MLS
// revocations it queued, for the caller to announce after the commit.
type ServiceDeviceRevocation struct {
	AccountID      string
	DeviceID       string
	EventID        int64
	MLSRevocations []QueuedMLSRevocation
}

// AccountDeletion is what DeleteAccountWithOwnedServices committed: the blob
// storage keys to delete, the service accounts the account owned (each now
// suspended, every socket of which the caller must close) and the devices
// of theirs it revoked.
type AccountDeletion struct {
	StorageKeys        []string
	ServiceAccountIDs  []string
	ServiceRevocations []ServiceDeviceRevocation
}

// ownedServiceAccount is a service account an owner holds, with the devices
// that were live before the owner's deletion began.
type ownedServiceAccount struct {
	id          string
	liveDevices []string
}

// ownedServiceAccountsTx lists the service accounts ownerAccountID owns that
// are not deleted, suspended ones included, with their live devices.
func ownedServiceAccountsTx(ctx context.Context, tx *sql.Tx, ownerAccountID string) ([]ownedServiceAccount, error) {
	rows, err := tx.QueryContext(ctx, `SELECT a.id, d.id FROM accounts a
		LEFT JOIN devices d ON d.account_id = a.id AND d.revoked_at IS NULL
		WHERE a.owner_account_id = ? AND a.kind = 'service' AND a.deleted_at IS NULL
		ORDER BY a.id, d.id`, ownerAccountID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var owned []ownedServiceAccount
	for rows.Next() {
		var accountID string
		var deviceID sql.NullString
		if err := rows.Scan(&accountID, &deviceID); err != nil {
			return nil, err
		}
		if len(owned) == 0 || owned[len(owned)-1].id != accountID {
			owned = append(owned, ownedServiceAccount{id: accountID})
		}
		if deviceID.Valid {
			last := &owned[len(owned)-1]
			last.liveDevices = append(last.liveDevices, deviceID.String)
		}
	}
	return owned, rows.Err()
}

// markOwnedServiceDevicesRevokedTx marks every live device of the service
// accounts ownerAccountID owns revoked. The deletion runs it before it
// queues any MLS revocation, as it does for the owner's own devices, so no
// bot device is asked to confirm a removal it will never confirm;
// revokeOwnedServiceAccountsTx then runs the rest of each revocation.
func markOwnedServiceDevicesRevokedTx(ctx context.Context, tx *sql.Tx, ownerAccountID, now string) error {
	_, err := tx.ExecContext(ctx, `UPDATE devices SET revoked_at = ? WHERE revoked_at IS NULL AND account_id IN (
		SELECT id FROM accounts WHERE owner_account_id = ? AND kind = 'service' AND deleted_at IS NULL)`, now, ownerAccountID)
	return err
}

// revokeOwnedServiceAccountsTx ends the service accounts a deleted owner
// held, in the deletion's transaction. Each device that was live is revoked
// as DELETE /api/v1/service-accounts/{id}/devices/{device_id} revokes it
// (sessions and challenges gone, device.revoked event, MLS revocations
// queued per group, confirmations it owed released); each account is
// suspended with every session and challenge gone; and the owner's unused
// enrollment codes go. Audit rows carry ids only. The caller announces the
// returned revocations and closes the accounts' sockets after the commit.
func revokeOwnedServiceAccountsTx(ctx context.Context, tx *sql.Tx, ownerAccountID string, owned []ownedServiceAccount, now string) ([]ServiceDeviceRevocation, error) {
	var revoked []ServiceDeviceRevocation
	for _, account := range owned {
		for _, deviceID := range account.liveDevices {
			eventID, queued, err := revokeDeviceQueuedTx(ctx, tx, account.id, deviceID, "device.revoked", now)
			if err != nil {
				return nil, err
			}
			revoked = append(revoked, ServiceDeviceRevocation{AccountID: account.id, DeviceID: deviceID, EventID: eventID, MLSRevocations: queued})
			if err := insertAuditEvent(ctx, tx, &ownerAccountID, "device.revoked", map[string]string{"device_id": deviceID}); err != nil {
				return nil, err
			}
			if err := insertAuditEvent(ctx, tx, &ownerAccountID, "service_account.revoked", map[string]string{"account_id": account.id, "device_id": deviceID}); err != nil {
				return nil, err
			}
		}
		if _, err := tx.ExecContext(ctx, `UPDATE accounts SET status = 'suspended' WHERE id = ? AND kind = 'service'`, account.id); err != nil {
			return nil, err
		}
		if _, err := tx.ExecContext(ctx, `DELETE FROM sessions WHERE account_id = ?`, account.id); err != nil {
			return nil, err
		}
		if _, err := tx.ExecContext(ctx, `DELETE FROM service_auth_challenges WHERE device_id IN (SELECT id FROM devices WHERE account_id = ?)`, account.id); err != nil {
			return nil, err
		}
		if err := insertAuditEvent(ctx, tx, &ownerAccountID, "service_account.revoked", map[string]string{"account_id": account.id, "owner_account_id": ownerAccountID}); err != nil {
			return nil, err
		}
	}
	// A code the owner made can no longer enrol anyone
	// (requireServiceManagerTx); it stops holding its username now.
	if _, err := tx.ExecContext(ctx, `DELETE FROM service_enrollment_codes WHERE owner_account_id = ? AND consumed_at IS NULL`, ownerAccountID); err != nil {
		return nil, err
	}
	return revoked, nil
}

// serviceAccountIDsOwnedByTx lists the ids of the service accounts
// ownerAccountID owns that are not deleted.
func serviceAccountIDsOwnedByTx(ctx context.Context, tx *sql.Tx, ownerAccountID string) ([]string, error) {
	rows, err := tx.QueryContext(ctx, `SELECT id FROM accounts WHERE owner_account_id = ? AND kind = 'service' AND deleted_at IS NULL ORDER BY id`, ownerAccountID)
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
