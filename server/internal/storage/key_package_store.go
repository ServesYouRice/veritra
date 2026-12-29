package storage

import (
	"bytes"
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"time"

	"private-messenger/server/internal/domain"
	"private-messenger/server/internal/mlswire"
)

// ErrKeyPackageClaimLimit means the account may not claim another key package
// of a device now (keyPackageClaimAllowed).
var ErrKeyPackageClaimLimit = errors.New("too many key packages of a device were claimed today")

// KeyPackageClaimWindow is the span over which claims on one device count
// against the KeyPackageClaims limits.
const KeyPackageClaimWindow = 24 * time.Hour

// keyPackageClaimAllowed reports whether requesterAccountID may claim one
// more key package of targetDeviceID. Claims within the window count, by
// every device of an account. The account's first claims, up to its share,
// need only its own limit. For more, all accounts but the device's own
// together must be below the total (D100), and the device's supply must not
// be low.
// An account's claims on its own devices are not limited: they cannot take
// anything from anyone else, and adding a new device to all of an account's
// groups takes one claim per group.
func (s *Store) keyPackageClaimAllowed(ctx context.Context, q queryRower, targetDeviceID, targetAccountID, requesterAccountID string, now time.Time) (bool, error) {
	if targetAccountID == requesterAccountID {
		return true, nil
	}
	var claimed, total int
	if err := q.QueryRowContext(ctx, `
		SELECT COUNT(CASE WHEN claimer.account_id = ? THEN 1 END), COUNT(*)
		FROM device_key_packages kp
		JOIN devices claimer ON claimer.id = kp.claimed_by_device_id
		WHERE kp.device_id = ? AND kp.claimed_at IS NOT NULL AND kp.claimed_at > ?
		  AND claimer.account_id <> ?`,
		requesterAccountID, targetDeviceID, formatTime(now.Add(-KeyPackageClaimWindow)), targetAccountID).Scan(&claimed, &total); err != nil {
		return false, err
	}
	if claimed >= s.limits.KeyPackageClaimsPerTarget {
		return false, nil
	}
	if claimed < s.limits.KeyPackageClaimsShare {
		return true, nil
	}
	if total >= s.limits.KeyPackageClaimsTotal {
		return false, nil
	}
	low, err := s.keyPackageSupplyLow(ctx, q, targetDeviceID, now)
	return !low, err
}

func unclaimedKeyPackageCount(ctx context.Context, q queryRower, deviceID string, now time.Time) (int, error) {
	var count int
	err := q.QueryRowContext(ctx, `SELECT COUNT(*) FROM device_key_packages WHERE device_id = ? AND claimed_at IS NULL AND expires_at > ?`, deviceID, formatTime(now)).Scan(&count)
	return count, err
}

func (s *Store) keyPackageSupplyLow(ctx context.Context, q queryRower, deviceID string, now time.Time) (bool, error) {
	count, err := unclaimedKeyPackageCount(ctx, q, deviceID, now)
	return count <= s.limits.KeyPackageSupplyLow, err
}

// KeyPackageSupplyLow reports whether deviceID should publish more key
// packages: Limits.KeyPackageSupplyLow or fewer are unclaimed and unexpired.
func (s *Store) KeyPackageSupplyLow(ctx context.Context, deviceID string) (bool, error) {
	return s.keyPackageSupplyLow(ctx, s.db, deviceID, time.Now().UTC())
}

// AccountsWithLowKeyPackages returns the accounts, each once, of those of
// deviceIDs whose supply is low.
func (s *Store) AccountsWithLowKeyPackages(ctx context.Context, deviceIDs []string) ([]string, error) {
	if len(deviceIDs) == 0 {
		return nil, nil
	}
	ids, err := json.Marshal(deviceIDs)
	if err != nil {
		return nil, err
	}
	rows, err := s.db.QueryContext(ctx, `SELECT DISTINCT d.account_id FROM devices d
		WHERE d.id IN (SELECT value FROM json_each(?1)) AND d.revoked_at IS NULL
		  AND (SELECT COUNT(*) FROM device_key_packages kp
		    WHERE kp.device_id = d.id AND kp.claimed_at IS NULL AND kp.expires_at > ?2) <= ?3
		ORDER BY d.account_id`, string(ids), formatTime(time.Now().UTC()), s.limits.KeyPackageSupplyLow)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var accounts []string
	for rows.Next() {
		var account string
		if err := rows.Scan(&account); err != nil {
			return nil, err
		}
		accounts = append(accounts, account)
	}
	return accounts, rows.Err()
}

// ErrKeyPackageNotListed means a key package's leaf signature key is not the
// key the device's account's signed device list names for that device (the
// L1 key-package gate, bug-hunt Q-1, owner 2026-11-08).
var ErrKeyPackageNotListed = errors.New("key package signing key is not on the account's device list")

// keyPackageMatchesList is the L1 key-package gate: for an account with a
// signed device list, a key package of deviceID must carry, as its leaf
// signature key, the key the list's head names for that device. An account
// with no list (from before L1) is unchanged. Like the other honest-server
// gates, clients do not rely on it: they stage every add with the key their
// own pin lists, and Rust refuses another.
func keyPackageMatchesList(ctx context.Context, q queryRower, accountID, deviceID string, keyPackage []byte) (bool, error) {
	var hasList bool
	if err := q.QueryRowContext(ctx, `SELECT EXISTS(SELECT 1 FROM device_list_versions WHERE account_id = ?)`, accountID).Scan(&hasList); err != nil {
		return false, err
	}
	if !hasList {
		return true, nil
	}
	var listed []byte
	err := q.QueryRowContext(ctx, `SELECT signing_key FROM device_list_devices WHERE account_id = ? AND device_id = ? AND removed_version IS NULL`, accountID, deviceID).Scan(&listed)
	if errors.Is(err, sql.ErrNoRows) {
		return false, nil
	}
	if err != nil {
		return false, err
	}
	leaf, err := mlswire.LeafSignatureKey(keyPackage)
	if err != nil {
		return false, nil
	}
	return bytes.Equal(leaf, listed), nil
}

// claimListedKeyPackage takes the oldest unclaimed, unexpired key package
// of deviceID that passes the L1 gate. A package that fails it can never be
// handed out and is deleted. sql.ErrNoRows when none is left.
func claimListedKeyPackage(ctx context.Context, tx *sql.Tx, accountID, deviceID string, claimedAt time.Time) (domain.DeviceKeyPackage, string, string, error) {
	for {
		var item domain.DeviceKeyPackage
		var createdAt, expiresAt string
		err := tx.QueryRowContext(ctx, `
			SELECT id, key_package, ciphersuite, created_at, expires_at
			FROM device_key_packages
			WHERE device_id = ? AND claimed_at IS NULL AND expires_at > ?
			ORDER BY created_at, id
			LIMIT 1`, deviceID, formatTime(claimedAt)).Scan(&item.ID, &item.KeyPackage, &item.Ciphersuite, &createdAt, &expiresAt)
		if err != nil {
			return item, "", "", err
		}
		ok, err := keyPackageMatchesList(ctx, tx, accountID, deviceID, item.KeyPackage)
		if err != nil {
			return item, "", "", err
		}
		if ok {
			return item, createdAt, expiresAt, nil
		}
		if _, err := tx.ExecContext(ctx, `DELETE FROM device_key_packages WHERE id = ?`, item.ID); err != nil {
			return item, "", "", err
		}
	}
}

// dropUnlistedKeyPackages deletes deviceID's unclaimed key packages that
// fail the L1 gate. Nothing for an account with no list.
func dropUnlistedKeyPackages(ctx context.Context, tx *sql.Tx, accountID, deviceID string) error {
	rows, err := tx.QueryContext(ctx, `SELECT id, key_package FROM device_key_packages WHERE device_id = ? AND claimed_at IS NULL`, deviceID)
	if err != nil {
		return err
	}
	type stored struct {
		id         string
		keyPackage []byte
	}
	var all []stored
	for rows.Next() {
		var item stored
		if err := rows.Scan(&item.id, &item.keyPackage); err != nil {
			rows.Close()
			return err
		}
		all = append(all, item)
	}
	if err := rows.Close(); err != nil {
		return err
	}
	for _, item := range all {
		ok, err := keyPackageMatchesList(ctx, tx, accountID, deviceID, item.keyPackage)
		if err != nil {
			return err
		}
		if !ok {
			if _, err := tx.ExecContext(ctx, `DELETE FROM device_key_packages WHERE id = ?`, item.id); err != nil {
				return err
			}
		}
	}
	return nil
}

type NewDeviceKeyPackage struct {
	KeyPackage  []byte
	Ciphersuite string
	ExpiresAt   time.Time
}

const openMLSCiphersuite = "MLS_256_MLKEM1024_AES256GCM_SHA512_MLDSA87"

func insertInitialDeviceKeyPackage(ctx context.Context, tx *sql.Tx, deviceID string, keyPackage []byte, createdAt string) error {
	id, err := domain.NewID("kp")
	if err != nil {
		return err
	}
	created := parseTime(createdAt)
	_, err = tx.ExecContext(ctx, `INSERT INTO device_key_packages(id, device_id, key_package, ciphersuite, created_at, expires_at) VALUES(?, ?, ?, ?, ?, ?)`, id, deviceID, keyPackage, openMLSCiphersuite, createdAt, formatTime(created.Add(30*24*time.Hour)))
	return err
}

func (s *Store) PublishDeviceKeyPackages(ctx context.Context, deviceID string, packages []NewDeviceKeyPackage) ([]domain.DeviceKeyPackage, error) {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return nil, err
	}
	defer tx.Rollback()
	var active bool
	if err := tx.QueryRowContext(ctx, `SELECT EXISTS(SELECT 1 FROM devices WHERE id = ? AND revoked_at IS NULL)`, deviceID).Scan(&active); err != nil {
		return nil, err
	}
	if !active {
		return nil, ErrForbidden
	}
	var accountID string
	if err := tx.QueryRowContext(ctx, `SELECT account_id FROM devices WHERE id = ?`, deviceID).Scan(&accountID); err != nil {
		return nil, err
	}
	for _, input := range packages {
		ok, err := keyPackageMatchesList(ctx, tx, accountID, deviceID, input.KeyPackage)
		if err != nil {
			return nil, err
		}
		if !ok {
			return nil, ErrKeyPackageNotListed
		}
	}
	// Stored packages the gate would never hand out (published before the
	// list) do not take up the device's quota.
	if err := dropUnlistedKeyPackages(ctx, tx, accountID, deviceID); err != nil {
		return nil, err
	}
	available, err := unclaimedKeyPackageCount(ctx, tx, deviceID, time.Now().UTC())
	if err != nil {
		return nil, err
	}
	if available+len(packages) > 50 {
		return nil, ErrStorageQuota
	}
	createdAt := time.Now().UTC()
	result := make([]domain.DeviceKeyPackage, 0, len(packages))
	for _, input := range packages {
		id, err := domain.NewID("kp")
		if err != nil {
			return nil, err
		}
		if _, err := tx.ExecContext(ctx, `INSERT INTO device_key_packages(id, device_id, key_package, ciphersuite, created_at, expires_at) VALUES(?, ?, ?, ?, ?, ?)`, id, deviceID, input.KeyPackage, input.Ciphersuite, formatTime(createdAt), formatTime(input.ExpiresAt)); err != nil {
			return nil, err
		}
		result = append(result, domain.DeviceKeyPackage{ID: id, DeviceID: deviceID, KeyPackage: input.KeyPackage, Ciphersuite: input.Ciphersuite, CreatedAt: createdAt, ExpiresAt: input.ExpiresAt})
	}
	if err := tx.Commit(); err != nil {
		return nil, err
	}
	return result, nil
}
