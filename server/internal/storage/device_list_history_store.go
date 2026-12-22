package storage

import (
	"bytes"
	"context"
	"database/sql"
	"errors"

	"private-messenger/server/internal/devicelist"
)

// After a restore from an older backup the server holds older device lists,
// while the accounts' devices pinned newer ones. A device sends the versions
// the server lost again, exactly as they were signed
// (docs/designs/L1-approved-device-list.md, "After a server restore").

// DeviceListHistoryMax is the most versions one upload carries.
const DeviceListHistoryMax = DeviceListPageMax

var (
	// ErrDeviceListHistoryRefused is a genuine next part of the list that this
	// server cannot stand behind: its newest version would name a device the
	// server does not know, or a recovery key the server has no record of.
	ErrDeviceListHistoryRefused = errors.New("device list history refused")
	// ErrDeviceListHistoryNeedsAuth is a next part that takes a device off the
	// list which is still signed in here, or names a new one. Only a person who
	// just typed the password may do that, as on DELETE /devices/{id} and at a
	// link approval.
	ErrDeviceListHistoryNeedsAuth = errors.New("device list history needs recent authentication")
)

// DeviceListHistoryResult is what RestoreDeviceListHistory committed.
type DeviceListHistoryResult struct {
	// Version is the account's head now.
	Version uint64
	// List is the newest version stored, nil when the server had them all.
	List   *DeviceListResult
	Change devicelist.Change
	// Revoked are the devices the stored versions took off the list that were
	// still live here, revoked in the same transaction.
	Revoked []RevokedDevice
}

// RevokedDevice is one device a history upload revoked.
type RevokedDevice struct {
	DeviceID string
	DeviceRevocation
}

// RestoreDeviceListHistory stores versions of the account's list that the
// server lost. raws are consecutive versions, oldest first. A version the
// server still has must be the same one (else a DeviceListConflictError) and is
// skipped, so an upload can be repeated, and two devices can send at once.
// Every later one must be the valid next step: signed by a device the version
// before it lists, whichever device sends it.
//
// The server cannot tell an old version from one signed just now, so this
// route never does what another route asks more for. Only additions, removals
// and franking keys are stored. The server stops at a recovery key change, a
// recovery version or a genesis: those belong to records it keeps beside the
// list, which went back with the restore. Of the rest it stores the longest
// run whose newest version it can stand behind (historyStandingTx).
// recentAuth says whether the caller just typed the password.
func (s *Store) RestoreDeviceListHistory(ctx context.Context, accountID, callerDeviceID string, raws [][]byte, recentAuth bool) (DeviceListHistoryResult, error) {
	if callerDeviceID == "" {
		return DeviceListHistoryResult{}, ErrForbidden
	}
	if len(raws) == 0 || len(raws) > DeviceListHistoryMax {
		return DeviceListHistoryResult{}, ErrInvalidDeviceList
	}
	statements := make([]devicelist.Statement, 0, len(raws))
	for i, raw := range raws {
		statement, err := devicelist.Parse(raw)
		if err != nil || statement.Body.AccountID != accountID {
			return DeviceListHistoryResult{}, ErrInvalidDeviceList
		}
		if i > 0 && statement.Body.Version != statements[i-1].Body.Version+1 {
			return DeviceListHistoryResult{}, ErrInvalidDeviceList
		}
		statements = append(statements, statement)
	}
	now := nowString()
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return DeviceListHistoryResult{}, err
	}
	defer tx.Rollback()
	head, err := deviceListHeadTx(ctx, tx, accountID)
	if err != nil {
		return DeviceListHistoryResult{}, err
	}
	if head == nil {
		// No list at all: nothing here ties the upload to this account's past.
		return DeviceListHistoryResult{}, DeviceListConflictError{}
	}
	for len(statements) > 0 && statements[0].Body.Version <= head.version {
		same, err := sameStoredVersionTx(ctx, tx, accountID, statements[0])
		if err != nil {
			return DeviceListHistoryResult{}, err
		}
		if !same {
			return DeviceListHistoryResult{}, DeviceListConflictError{HeadVersion: head.version}
		}
		statements = statements[1:]
	}
	if len(statements) == 0 {
		return DeviceListHistoryResult{Version: head.version}, nil
	}

	seen, err := deviceListHistoryTx(ctx, tx, accountID)
	if err != nil {
		return DeviceListHistoryResult{}, err
	}
	var (
		stored    int      // how many statements to store
		off       []string // the devices they take off the list
		revoke    []string // those of them that are still live here
		adds      bool     // whether one of them so far names a new device
		needsAuth bool
	)
	prev := &head.statement
	for i := range statements {
		next := &statements[i]
		if err := devicelist.CheckStep(accountID, seen.history(prev), *next); err != nil {
			if errors.Is(err, devicelist.ErrVersionGap) || errors.Is(err, devicelist.ErrPrevHash) {
				return DeviceListHistoryResult{}, DeviceListConflictError{HeadVersion: head.version}
			}
			return DeviceListHistoryResult{}, ErrInvalidDeviceList
		}
		if change := next.Body.Change; change != devicelist.ChangeAdd && change != devicelist.ChangeRemove && change != devicelist.ChangeFrankKey {
			break
		}
		adds = adds || next.Body.Change == devicelist.ChangeAdd
		off = append(off, devicelist.Removed(prev.Body, next.Body)...)
		seen.add(next.Body)
		prev = next
		standing, live, err := historyStandingTx(ctx, tx, accountID, callerDeviceID, head.statement.Body, next.Body, off)
		if err != nil {
			return DeviceListHistoryResult{}, err
		}
		if !standing {
			continue
		}
		if (adds || len(live) > 0) && !recentAuth {
			needsAuth = true
			continue
		}
		stored, revoke = i+1, live
	}
	if stored == 0 {
		if needsAuth {
			return DeviceListHistoryResult{}, ErrDeviceListHistoryNeedsAuth
		}
		return DeviceListHistoryResult{}, ErrDeviceListHistoryRefused
	}

	var result DeviceListHistoryResult
	for _, deviceID := range revoke {
		eventID, queued, err := revokeDeviceQueuedTx(ctx, tx, accountID, deviceID, "device.revoked", now)
		if err != nil {
			return DeviceListHistoryResult{}, err
		}
		result.Revoked = append(result.Revoked, RevokedDevice{DeviceID: deviceID, DeviceRevocation: DeviceRevocation{EventID: eventID, MLSRevocations: queued}})
	}
	prevBody := head.statement.Body
	for _, statement := range statements[:stored] {
		if err := writeDeviceListVersionTx(ctx, tx, accountID, prevBody, statement, now); err != nil {
			return DeviceListHistoryResult{}, err
		}
		prevBody = statement.Body
	}
	result.Version, result.Change = prevBody.Version, prevBody.Change
	eventID, err := insertSyncEvent(ctx, tx, DeviceListEventType, &accountID, "", map[string]uint64{"version": result.Version}, now)
	if err != nil {
		return DeviceListHistoryResult{}, err
	}
	result.List = &DeviceListResult{Version: result.Version, EventID: eventID}
	if err := tx.Commit(); err != nil {
		return DeviceListHistoryResult{}, err
	}
	return result, nil
}

// sameStoredVersionTx reports whether the server holds exactly this version.
func sameStoredVersionTx(ctx context.Context, q rowQuerier, accountID string, statement devicelist.Statement) (bool, error) {
	var hash []byte
	err := q.QueryRowContext(ctx, `SELECT list_hash FROM device_list_versions WHERE account_id = ? AND version = ?`, accountID, int64(statement.Body.Version)).Scan(&hash)
	if errors.Is(err, sql.ErrNoRows) {
		return false, nil
	}
	return bytes.Equal(hash, statement.Hash()), err
}

// historyStandingTx reports whether the server can stand behind newest as the
// account's head: head lists every device on it already, since only a device
// link puts one on the list (the server lost the row of one linked after the
// backup); each exists here, is live and has that key, as on every other
// upload; the caller is one of them; and every device in off (taken off since
// head) can be signed out. live are those of off that still are signed in here.
// A device both added and removed since the backup has no row and needs
// nothing; one that head lists always has one.
func historyStandingTx(ctx context.Context, tx *sql.Tx, accountID, callerDeviceID string, head, newest devicelist.Body, off []string) (standing bool, live []string, err error) {
	if _, listed := newest.Find(callerDeviceID); !listed {
		return false, nil, nil
	}
	if len(devicelist.Added(head, newest)) > 0 {
		return false, nil, nil
	}
	if standing, err = listedDevicesLiveTx(ctx, tx, accountID, newest.Entries); err != nil || !standing {
		return false, nil, err
	}
	for _, deviceID := range off {
		var revoked bool
		err := tx.QueryRowContext(ctx, `SELECT revoked_at IS NOT NULL FROM devices WHERE id = ? AND account_id = ?`, deviceID, accountID).Scan(&revoked)
		if errors.Is(err, sql.ErrNoRows) {
			if _, listed := head.Find(deviceID); listed {
				return false, nil, nil
			}
			continue
		}
		if err != nil {
			return false, nil, err
		}
		if !revoked {
			live = append(live, deviceID)
		}
	}
	return true, live, nil
}
