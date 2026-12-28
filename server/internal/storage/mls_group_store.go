package storage

import (
	"bytes"
	"context"
	"database/sql"
	"errors"
	"sort"
	"strings"
	"time"

	"private-messenger/server/internal/admission"
	"private-messenger/server/internal/config"
	"private-messenger/server/internal/domain"
)

// Card I51: MLS group membership after creation.
//
// The server cannot read commits. It orders them by epoch instead: a commit
// is accepted only when it was built on the group's current epoch, and the
// commit, its Welcomes and the roster change are stored in one transaction.
// A device whose commit loses the race drops its staged commit and retries,
// so no device merges a commit that the others never see.

var (
	// ErrMLSEpochConflict means another commit was accepted first.
	ErrMLSEpochConflict = errors.New("mls commit is not based on the current epoch")
	// ErrMLSGroupLegacy means the group predates roster tracking and cannot
	// change membership.
	ErrMLSGroupLegacy = errors.New("mls group has no recorded roster")
	// ErrMLSNotInGroup means the sender device is not an active group member.
	ErrMLSNotInGroup = errors.New("device is not in the mls group")
	// ErrMLSBundleRequired means a commit or Welcome was sent outside a
	// commit bundle for a group that is not legacy: one with a recorded
	// roster, or a conversation with no MLS history yet.
	ErrMLSBundleRequired = errors.New("mls group changes must use a commit bundle")
	// ErrMLSChangePending means an update-only commit was refused because
	// the group still has to remove a device: a pending revocation or a
	// device whose account left. Those commits go first.
	ErrMLSChangePending = errors.New("mls group has a pending removal")
	// ErrMLSGroupFull means a commit that adds devices would leave the group
	// with more than config.MaxGroupLeaves leaves. Devices that still wait
	// for their removal count: they are leaves until a commit removes them.
	ErrMLSGroupFull = errors.New("mls group would exceed its leaf limit")
	// ErrMLSSelfUpdateLimit means the device already made an update-only
	// commit in this conversation within the configured interval.
	ErrMLSSelfUpdateLimit = errors.New("mls self-update submitted too soon")
)

// mlsSelfUpdateLimitError carries how long until the device may submit its
// next update-only commit. It matches ErrMLSSelfUpdateLimit.
type mlsSelfUpdateLimitError struct{ retryAfter time.Duration }

func (e mlsSelfUpdateLimitError) Error() string { return ErrMLSSelfUpdateLimit.Error() }
func (e mlsSelfUpdateLimitError) Unwrap() error { return ErrMLSSelfUpdateLimit }

// MLSSelfUpdateRetryAfter reports how long a device refused with
// ErrMLSSelfUpdateLimit waits before its next update-only commit.
func MLSSelfUpdateRetryAfter(err error) (time.Duration, bool) {
	var limit mlsSelfUpdateLimitError
	if errors.As(err, &limit) {
		return limit.retryAfter, true
	}
	return 0, false
}

const (
	maxMLSBundleChanges = 256
	// MaxMLSHandshake caps one commit or Welcome (D145, suite 0x0906). The
	// crypto core's MAX_HANDSHAKE_BYTES is the same. Measured in release
	// (crypto/rust/tests/d145_pq_sizes.rs): the Welcome of a 1,000-leaf
	// group (config.MaxGroupLeaves; 250 members of 4 devices by default) is 10,593,027
	// bytes, and a commit of 255 adds 4,183,615 (a key package is 16 KiB),
	// so a full bundle of 256 changes to a 1,000-leaf tree stays near 6 MB.
	MaxMLSHandshake = 16 * 1024 * 1024
)

// MLSDeviceRef names one device in a membership change.
type MLSDeviceRef struct {
	AccountID string `json:"account_id"`
	DeviceID  string `json:"device_id"`
}

type MLSCommitBundleInput struct {
	ConversationID     string
	SenderAccountID    string
	SenderDeviceID     string
	Epoch              int64
	IdempotencyKey     string
	Commit             []byte
	Welcome            []byte
	Added              []MLSDeviceRef
	Removed            []MLSDeviceRef
	RevocationDeviceID string
	// RoleChange is the sender's declaration that a commit adding and
	// removing no one carries a C4 role-record change, not a self-update.
	// Like Added and Removed it is unverifiable here; receivers judge the
	// record. It exempts the commit from the self-update interval and from
	// waiting behind a pending removal (an unproven removal may stay pending
	// for good, docs/crypto.md "C4 app wiring"); such a role-only commit is
	// limited to one per MLSRoleChangeInterval per device instead.
	RoleChange bool
}

type MLSCommitBundleResult struct {
	Commit    *domain.MLSMessage
	Welcomes  []domain.MLSMessage
	Epoch     int64
	Duplicate bool
	// RevocationCompletedEventID is the mls.revocation.completed event the
	// bundle caused when its commit finished a revocation, else zero.
	RevocationCompletedEventID int64
}

// MLSPendingChange lists the devices a group should add or remove.
type MLSPendingChange struct {
	ConversationID string         `json:"conversation_id"`
	Epoch          int64          `json:"epoch"`
	Add            []MLSDeviceRef `json:"add"`
	Remove         []MLSDeviceRef `json:"remove"`
	// CoordinatorDeviceID is the group device expected to commit the change
	// first, so group devices do not all race for the same epoch. Others
	// act only when the change stays pending.
	CoordinatorDeviceID string `json:"coordinator_device_id"`
	// Truncated is true when the lists were cut at a cap, so more changes may
	// be pending than listed. Acting on the listed ones brings the rest into
	// the next call.
	Truncated bool `json:"truncated"`
}

func validMLSDeviceRefs(refs []MLSDeviceRef) bool {
	if len(refs) > maxMLSBundleChanges {
		return false
	}
	seen := make(map[string]bool, len(refs))
	for _, ref := range refs {
		if strings.TrimSpace(ref.AccountID) == "" || strings.TrimSpace(ref.DeviceID) == "" ||
			len(ref.AccountID) > 128 || len(ref.DeviceID) > 128 || seen[ref.DeviceID] {
			return false
		}
		seen[ref.DeviceID] = true
	}
	return true
}

// CreateMLSCommitBundle stores one commit with its Welcomes and roster
// change, or records the creator of a new group when there is nothing to
// commit yet.
//
// A commit that adds and removes no one is an update-only commit: the
// committer's periodic self-update, which refreshes its leaf keys for
// post-compromise security. The server cannot read a commit, so "update
// only" is what the sender declares, as Added and Removed are for every
// other bundle; receivers check only the commit's shape (docs/crypto.md,
// periodic self-update). It is ordered like any other commit (current epoch,
// idempotency key), and in addition waits while the group has a removal to
// commit, and is limited per device and conversation to one per
// Limits.MLSSelfUpdateMinutes.
func (s *Store) CreateMLSCommitBundle(ctx context.Context, input MLSCommitBundleInput) (MLSCommitBundleResult, error) {
	input.ConversationID = strings.TrimSpace(input.ConversationID)
	input.IdempotencyKey = strings.TrimSpace(input.IdempotencyKey)
	input.RevocationDeviceID = strings.TrimSpace(input.RevocationDeviceID)
	hasCommit := len(input.Commit) > 0
	// A Welcome needs an Added device and a revocation a Removed one (both
	// checked below), so an update-only commit carries neither.
	updateOnly := hasCommit && len(input.Added) == 0 && len(input.Removed) == 0 && !input.RoleChange
	roleOnly := hasCommit && len(input.Added) == 0 && len(input.Removed) == 0 && input.RoleChange
	if input.ConversationID == "" || input.SenderAccountID == "" || input.SenderDeviceID == "" ||
		input.Epoch < 0 || input.IdempotencyKey == "" || len(input.IdempotencyKey) > 96 ||
		len(input.Commit) > MaxMLSHandshake || len(input.Welcome) > MaxMLSHandshake ||
		!validMLSDeviceRefs(input.Added) || !validMLSDeviceRefs(input.Removed) ||
		(len(input.Added) > 0) != (len(input.Welcome) > 0) ||
		(!hasCommit && (len(input.Added) > 0 || len(input.Removed) > 0 || input.Epoch != 0 || input.RoleChange)) {
		return MLSCommitBundleResult{}, ErrInvalidInput
	}
	for _, removed := range input.Removed {
		if removed.DeviceID == input.SenderDeviceID {
			return MLSCommitBundleResult{}, ErrInvalidInput
		}
	}
	if input.RevocationDeviceID != "" {
		listed := false
		for _, removed := range input.Removed {
			listed = listed || removed.DeviceID == input.RevocationDeviceID
		}
		if !listed {
			return MLSCommitBundleResult{}, ErrInvalidInput
		}
	}

	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return MLSCommitBundleResult{}, err
	}
	defer tx.Rollback()

	var member bool
	if err := tx.QueryRowContext(ctx, `SELECT EXISTS(
		SELECT 1 FROM memberships m JOIN devices d ON d.account_id = m.account_id
		WHERE m.conversation_id = ? AND m.account_id = ? AND d.id = ? AND d.revoked_at IS NULL
	)`, input.ConversationID, input.SenderAccountID, input.SenderDeviceID).Scan(&member); err != nil {
		return MLSCommitBundleResult{}, err
	}
	if !member {
		return MLSCommitBundleResult{}, ErrNotMember
	}

	if hasCommit {
		existing, err := scanMLSMessage(tx.QueryRowContext(ctx, `
			SELECT id, conversation_id, sender_account_id, sender_device_id, recipient_device_id, revocation_device_id,
			       kind, payload, idempotency_key, sync_event_id, created_at
			FROM conversation_mls_messages WHERE sender_device_id = ? AND idempotency_key = ?`,
			input.SenderDeviceID, input.IdempotencyKey))
		if err == nil {
			if existing.ConversationID != input.ConversationID || existing.Kind != "commit" ||
				!bytes.Equal(existing.Payload, input.Commit) {
				return MLSCommitBundleResult{}, ErrIdempotencyConflict
			}
			epoch, _, err := mlsGroupEpoch(ctx, tx, input.ConversationID)
			if err != nil {
				return MLSCommitBundleResult{}, err
			}
			return MLSCommitBundleResult{Commit: &existing, Epoch: epoch, Duplicate: true}, tx.Commit()
		}
		if !errors.Is(err, sql.ErrNoRows) {
			return MLSCommitBundleResult{}, err
		}
	}

	epoch, exists, err := mlsGroupEpoch(ctx, tx, input.ConversationID)
	if err != nil {
		return MLSCommitBundleResult{}, err
	}
	now := time.Now().UTC()
	if !exists && updateOnly {
		// Nothing to update: the server knows no group with this device.
		return MLSCommitBundleResult{}, ErrMLSNotInGroup
	}
	if !exists {
		// A new group. Groups created before rosters were tracked are left
		// alone rather than guessed.
		legacy, err := mlsHasLegacyHistory(ctx, tx, input.ConversationID)
		if err != nil {
			return MLSCommitBundleResult{}, err
		}
		if legacy {
			return MLSCommitBundleResult{}, ErrMLSGroupLegacy
		}
		if input.Epoch != 0 || len(input.Removed) > 0 || input.RevocationDeviceID != "" {
			return MLSCommitBundleResult{}, ErrMLSEpochConflict
		}
		if _, err := tx.ExecContext(ctx, `INSERT INTO conversation_mls_groups(conversation_id, epoch, updated_at) VALUES(?, 0, ?)`,
			input.ConversationID, formatTime(now)); err != nil {
			return MLSCommitBundleResult{}, err
		}
		if _, err := tx.ExecContext(ctx, `INSERT INTO conversation_mls_devices(conversation_id, device_id, account_id, joined_after_event_id, joined_epoch)
			VALUES(?, ?, ?, 0, 0)`, input.ConversationID, input.SenderDeviceID, input.SenderAccountID); err != nil {
			return MLSCommitBundleResult{}, err
		}
		if err := dropStaleMLSRevocations(ctx, tx, input.ConversationID); err != nil {
			return MLSCommitBundleResult{}, err
		}
	} else {
		active, err := activeMLSDevice(ctx, tx, input.ConversationID, input.SenderDeviceID)
		if err != nil {
			return MLSCommitBundleResult{}, err
		}
		if !active {
			return MLSCommitBundleResult{}, ErrMLSNotInGroup
		}
		if !hasCommit {
			// A retried creator record: the group already exists.
			return MLSCommitBundleResult{Epoch: epoch, Duplicate: true}, tx.Commit()
		}
		if input.Epoch != epoch {
			return MLSCommitBundleResult{}, ErrMLSEpochConflict
		}
	}
	if !hasCommit {
		return MLSCommitBundleResult{Epoch: 0}, tx.Commit()
	}
	if updateOnly {
		if err := s.checkMLSSelfUpdate(ctx, tx, input.ConversationID, input.SenderDeviceID, now); err != nil {
			return MLSCommitBundleResult{}, err
		}
	}
	if roleOnly {
		if err := s.checkMLSRoleChange(ctx, tx, input.ConversationID, input.SenderDeviceID, now); err != nil {
			return MLSCommitBundleResult{}, err
		}
	}

	for _, added := range input.Added {
		var eligible bool
		if err := tx.QueryRowContext(ctx, `SELECT EXISTS(
			SELECT 1 FROM devices d JOIN memberships m ON m.account_id = d.account_id
			WHERE d.id = ? AND d.account_id = ? AND d.revoked_at IS NULL AND m.conversation_id = ?
			  AND `+deviceOnHeadSQL("d.account_id", "d.id")+`
		)`, added.DeviceID, added.AccountID, input.ConversationID).Scan(&eligible); err != nil {
			return MLSCommitBundleResult{}, err
		}
		active, err := activeMLSDevice(ctx, tx, input.ConversationID, added.DeviceID)
		if err != nil {
			return MLSCommitBundleResult{}, err
		}
		if !eligible || active {
			return MLSCommitBundleResult{}, ErrForbidden
		}
	}
	for _, removed := range input.Removed {
		var accountID string
		err := tx.QueryRowContext(ctx, `SELECT account_id FROM conversation_mls_devices
			WHERE conversation_id = ? AND device_id = ? AND removed_after_event_id IS NULL`,
			input.ConversationID, removed.DeviceID).Scan(&accountID)
		if errors.Is(err, sql.ErrNoRows) || (err == nil && accountID != removed.AccountID) {
			return MLSCommitBundleResult{}, ErrForbidden
		}
		if err != nil {
			return MLSCommitBundleResult{}, err
		}
		// The server cannot read the commit, so a Removed entry is taken only
		// when the server itself wants the device gone: its account left the
		// conversation, even if it is back (the pending-change remove set,
		// ListMLSPendingChanges), or the device was revoked or deleted. Otherwise any group device
		// could evict any other from the roster, which then also locks the
		// evicted device out of committing and claiming.
		var removable bool
		if err := tx.QueryRowContext(ctx, `SELECT
			EXISTS(SELECT 1 FROM conversation_mls_devices r WHERE r.conversation_id = ?1 AND r.device_id = ?2
				AND `+mlsLeafDeparted("r")+`)
			OR NOT EXISTS(SELECT 1 FROM devices WHERE id = ?2 AND revoked_at IS NULL)`,
			input.ConversationID, removed.DeviceID).Scan(&removable); err != nil {
			return MLSCommitBundleResult{}, err
		}
		if !removable {
			return MLSCommitBundleResult{}, ErrForbidden
		}
		// A device whose revocation is pending leaves the roster only through
		// its revocation commit, which the coordinator submits with
		// RevocationDeviceID. Any other bundle removing it would leave the
		// revocation pending for good: the coordinator's commit could no longer
		// name a device that is already gone. (Q-004: refuse, not reinterpret.)
		var revocationPending bool
		if err := tx.QueryRowContext(ctx, `SELECT EXISTS(SELECT 1 FROM mls_revocations
			WHERE conversation_id = ? AND revoked_device_id = ? AND state = 'pending')`,
			input.ConversationID, removed.DeviceID).Scan(&revocationPending); err != nil {
			return MLSCommitBundleResult{}, err
		}
		if revocationPending && removed.DeviceID != input.RevocationDeviceID {
			return MLSCommitBundleResult{}, ErrForbidden
		}
	}
	if err := checkMLSGroupLeaves(ctx, tx, input); err != nil {
		return MLSCommitBundleResult{}, err
	}
	if input.RevocationDeviceID != "" {
		allowed, err := mlsRevocationCommitAllowed(ctx, tx, input.ConversationID, input.RevocationDeviceID, input.SenderDeviceID)
		if err != nil {
			return MLSCommitBundleResult{}, err
		}
		if !allowed {
			return MLSCommitBundleResult{}, ErrForbidden
		}
	}

	commit, err := insertMLSMessage(ctx, tx, mlsMessageRow{
		conversationID: input.ConversationID, senderAccountID: input.SenderAccountID,
		senderDeviceID: input.SenderDeviceID, revocationDeviceID: input.RevocationDeviceID,
		kind: "commit", payload: input.Commit, idempotencyKey: input.IdempotencyKey, createdAt: now,
	})
	if err != nil {
		return MLSCommitBundleResult{}, err
	}
	if _, err := tx.ExecContext(ctx, `UPDATE conversation_mls_groups SET epoch = epoch + 1, updated_at = ? WHERE conversation_id = ?`,
		formatTime(now), input.ConversationID); err != nil {
		return MLSCommitBundleResult{}, err
	}
	// C4 server succession: a commit is activity, as in D81.
	if err := touchMembershipActivityTx(ctx, tx, input.ConversationID, input.SenderAccountID, now); err != nil {
		return MLSCommitBundleResult{}, err
	}
	if updateOnly {
		if _, err := tx.ExecContext(ctx, `UPDATE conversation_mls_devices SET last_self_update_at = ?
			WHERE conversation_id = ? AND device_id = ?`,
			formatTime(now), input.ConversationID, input.SenderDeviceID); err != nil {
			return MLSCommitBundleResult{}, err
		}
	}
	if roleOnly {
		if _, err := tx.ExecContext(ctx, `UPDATE conversation_mls_devices SET last_role_change_at = ?
			WHERE conversation_id = ? AND device_id = ?`,
			formatTime(now), input.ConversationID, input.SenderDeviceID); err != nil {
			return MLSCommitBundleResult{}, err
		}
	}
	// C7: the epoch this commit produces added or removed a device, so a
	// history_sync may name it (c7_sync_target.go).
	if len(input.Added) > 0 || len(input.Removed) > 0 {
		if _, err := tx.ExecContext(ctx, `INSERT OR IGNORE INTO c7_membership_epochs(conversation_id, epoch) VALUES(?, ?)`,
			input.ConversationID, epoch+1); err != nil {
			return MLSCommitBundleResult{}, err
		}
	}
	for _, removed := range input.Removed {
		if _, err := tx.ExecContext(ctx, `UPDATE conversation_mls_devices SET removed_after_event_id = ?
			WHERE conversation_id = ? AND device_id = ? AND removed_after_event_id IS NULL`,
			commit.SyncEventID, input.ConversationID, removed.DeviceID); err != nil {
			return MLSCommitBundleResult{}, err
		}
	}
	welcomes := make([]domain.MLSMessage, 0, len(input.Added))
	for _, added := range input.Added {
		// A device added again keeps its last window: if it was offline for
		// both commits it must apply its removal before this Welcome.
		if _, err := tx.ExecContext(ctx, `INSERT OR IGNORE INTO conversation_mls_past_devices(
				conversation_id, device_id, joined_after_event_id, removed_after_event_id)
			SELECT conversation_id, device_id, joined_after_event_id, removed_after_event_id
			FROM conversation_mls_devices
			WHERE conversation_id = ? AND device_id = ? AND removed_after_event_id IS NOT NULL`,
			input.ConversationID, added.DeviceID); err != nil {
			return MLSCommitBundleResult{}, err
		}
		// The join cursor is the commit: the new device sees everything after
		// it, starting with its Welcome, and nothing before.
		if _, err := tx.ExecContext(ctx, `INSERT INTO conversation_mls_devices(
				conversation_id, device_id, account_id, joined_after_event_id, joined_epoch, removed_after_event_id)
			VALUES(?, ?, ?, ?, ?, NULL)
			ON CONFLICT(conversation_id, device_id) DO UPDATE SET
				account_id = excluded.account_id,
				joined_after_event_id = excluded.joined_after_event_id,
				joined_epoch = excluded.joined_epoch,
				removed_after_event_id = NULL`,
			input.ConversationID, added.DeviceID, added.AccountID, commit.SyncEventID, epoch+1); err != nil {
			return MLSCommitBundleResult{}, err
		}
		welcome, err := insertMLSMessage(ctx, tx, mlsMessageRow{
			conversationID: input.ConversationID, senderAccountID: input.SenderAccountID,
			senderDeviceID: input.SenderDeviceID, recipientAccountID: added.AccountID,
			recipientDeviceID: added.DeviceID, kind: "welcome", payload: input.Welcome,
			idempotencyKey: input.IdempotencyKey + ":welcome:" + added.DeviceID, createdAt: now,
		})
		if err != nil {
			return MLSCommitBundleResult{}, err
		}
		welcomes = append(welcomes, welcome)
	}
	var completedEventID int64
	if input.RevocationDeviceID != "" {
		if _, err := tx.ExecContext(ctx, `UPDATE mls_revocations SET state = 'commit_submitted', commit_message_id = ?
			WHERE conversation_id = ? AND revoked_device_id = ? AND state = 'pending'`,
			commit.ID, input.ConversationID, input.RevocationDeviceID); err != nil {
			return MLSCommitBundleResult{}, err
		}
		if _, err := tx.ExecContext(ctx, `UPDATE mls_revocation_required_devices SET confirmed_at = ?
			WHERE conversation_id = ? AND revoked_device_id = ? AND device_id = ?`,
			formatTime(now), input.ConversationID, input.RevocationDeviceID, input.SenderDeviceID); err != nil {
			return MLSCommitBundleResult{}, err
		}
		completedEventID, err = completeMLSRevocationIfConfirmed(ctx, tx, input.ConversationID, input.RevocationDeviceID, now)
		if err != nil {
			return MLSCommitBundleResult{}, err
		}
	}
	if err := dropStaleMLSRevocations(ctx, tx, input.ConversationID); err != nil {
		return MLSCommitBundleResult{}, err
	}
	if err := tx.Commit(); err != nil {
		return MLSCommitBundleResult{}, err
	}
	return MLSCommitBundleResult{Commit: &commit, Welcomes: welcomes, Epoch: epoch + 1, RevocationCompletedEventID: completedEventID}, nil
}

// checkMLSGroupLeaves refuses a commit whose additions would leave the group
// with more than config.MaxGroupLeaves leaves (D146), the largest tree whose
// Welcome is measured to fit MaxMLSHandshake. Config bounds members times
// devices, but a departed or revoked device stays a leaf until a commit
// removes it, so its replacement can come before its removal. The caller has
// checked that every Added device is outside the roster and every Removed
// one inside it. A commit that adds no one always passes: removals are what
// frees the leaves, so a full group can never get stuck.
func checkMLSGroupLeaves(ctx context.Context, tx *sql.Tx, input MLSCommitBundleInput) error {
	if len(input.Added) == 0 {
		return nil
	}
	var leaves int
	if err := tx.QueryRowContext(ctx, `SELECT COUNT(*) FROM conversation_mls_devices
		WHERE conversation_id = ? AND removed_after_event_id IS NULL`, input.ConversationID).Scan(&leaves); err != nil {
		return err
	}
	if leaves+len(input.Added)-len(input.Removed) > config.MaxGroupLeaves {
		return ErrMLSGroupFull
	}
	return nil
}

// checkMLSSelfUpdate admits one update-only commit. Removals come first: a
// pending revocation, or a group device whose account left the
// conversation, refuses it with ErrMLSChangePending, so a self-update never
// takes the epoch a removal is waiting for. Then the per-device interval.
func (s *Store) checkMLSSelfUpdate(ctx context.Context, tx *sql.Tx, conversationID, deviceID string, now time.Time) error {
	var pending bool
	if err := tx.QueryRowContext(ctx, `SELECT
		EXISTS(SELECT 1 FROM mls_revocations WHERE conversation_id = ?1 AND state = 'pending')
		OR EXISTS(SELECT 1 FROM conversation_mls_devices r
			JOIN devices d ON d.id = r.device_id AND d.revoked_at IS NULL
			WHERE r.conversation_id = ?1 AND r.removed_after_event_id IS NULL
			AND `+mlsLeafDeparted("r")+`)`,
		conversationID).Scan(&pending); err != nil {
		return err
	}
	if pending {
		return ErrMLSChangePending
	}
	var last sql.NullString
	if err := tx.QueryRowContext(ctx, `SELECT last_self_update_at FROM conversation_mls_devices
		WHERE conversation_id = ? AND device_id = ?`, conversationID, deviceID).Scan(&last); err != nil {
		return err
	}
	if !last.Valid {
		return nil
	}
	next := parseTime(last.String).Add(time.Duration(s.limits.MLSSelfUpdateMinutes) * time.Minute)
	if now.Before(next) {
		voids, err := leaveVoidExempt(ctx, tx, conversationID, deviceID, last.String, now)
		if err != nil {
			return err
		}
		if voids {
			return nil
		}
		return s.refuse(admission.SelfUpdates, mlsSelfUpdateLimitError{retryAfter: next.Sub(now)})
	}
	return nil
}

// LeaveVoidWindow is how long after a C4 leave notice its device's next
// update-only commit in that conversation passes the self-update interval
// (owner decision A, 2026-11-11, docs/crypto.md "C4 leave proof in the
// commit"). A device whose leave did not go through voids the statement it
// signed with a self-update; the interval must not keep that statement
// usable for up to an hour (or the operator's longer setting).
const LeaveVoidWindow = time.Hour

// leaveVoidExempt reports whether an update-only commit from deviceID is the
// void of a cancelled leave: the same device sent a leave notice (the
// c4_leave mark) in this conversation within LeaveVoidWindow, after its last
// self-update. The sender is still an active member (the caller checked the
// roster and that no removal is pending), so the leave did not go through.
// The exempt commit moves last_self_update_at past the notice, so each
// notice buys at most one; notices are bounded by LeaveNoticesPerInterval.
// The server cannot tell a void from any other self-update, so this is a
// budget, not a proof: at most that many extra epochs an hour per device.
func leaveVoidExempt(ctx context.Context, tx *sql.Tx, conversationID, deviceID, lastSelfUpdate string, now time.Time) (bool, error) {
	since := formatTime(now.Add(-LeaveVoidWindow))
	if lastSelfUpdate > since {
		since = lastSelfUpdate
	}
	var exempt bool
	if err := tx.QueryRowContext(ctx, `SELECT EXISTS(SELECT 1 FROM message_envelopes
		WHERE conversation_id = ? AND sender_device_id = ?
		  AND json_extract(crypto_metadata_json, '$.c4_leave') = 1
		  AND created_at > ? AND created_at <= ?)`,
		conversationID, deviceID, since, formatTime(now)).Scan(&exempt); err != nil {
		return false, err
	}
	return exempt, nil
}

// MLSRoleChangeInterval is the shortest time between two role-only commits
// (declared role_change, adding and removing no one) from one device in one
// conversation. The flag is unverifiable, so it must not be a way around the
// self-update interval: a member can churn at most one epoch a minute with
// it. A real role change (a grant, a vote, a claim, a cancel) is one commit
// a person makes; the app retries a refused one after Retry-After.
const MLSRoleChangeInterval = time.Minute

// checkMLSRoleChange admits one role-only commit per MLSRoleChangeInterval.
// It does not wait behind a pending removal (an unproven removal may stay
// pending for good, docs/crypto.md "C4 app wiring").
func (s *Store) checkMLSRoleChange(ctx context.Context, tx *sql.Tx, conversationID, deviceID string, now time.Time) error {
	var last sql.NullString
	if err := tx.QueryRowContext(ctx, `SELECT last_role_change_at FROM conversation_mls_devices
		WHERE conversation_id = ? AND device_id = ?`, conversationID, deviceID).Scan(&last); err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			return nil
		}
		return err
	}
	if !last.Valid {
		return nil
	}
	next := parseTime(last.String).Add(MLSRoleChangeInterval)
	if now.Before(next) {
		return s.refuse(admission.SelfUpdates, mlsSelfUpdateLimitError{retryAfter: next.Sub(now)})
	}
	return nil
}

type mlsMessageRow struct {
	conversationID     string
	senderAccountID    string
	senderDeviceID     string
	recipientAccountID string
	recipientDeviceID  string
	revocationDeviceID string
	kind               string
	payload            []byte
	idempotencyKey     string
	createdAt          time.Time
}

// insertMLSMessage stores one MLS message and its sync event. A Welcome's
// event is visible only to its recipient device.
func insertMLSMessage(ctx context.Context, tx *sql.Tx, row mlsMessageRow) (domain.MLSMessage, error) {
	id, err := domain.NewID("mls")
	if err != nil {
		return domain.MLSMessage{}, err
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO conversation_mls_messages(
			id, conversation_id, sender_account_id, sender_device_id, recipient_device_id,
			kind, payload, idempotency_key, created_at, revocation_device_id
		) VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
		id, row.conversationID, row.senderAccountID, row.senderDeviceID,
		nullableEmptyString(row.recipientDeviceID), row.kind, row.payload,
		row.idempotencyKey, formatTime(row.createdAt), nullableEmptyString(row.revocationDeviceID)); err != nil {
		return domain.MLSMessage{}, err
	}
	var accountID *string
	if row.recipientAccountID != "" {
		accountID = &row.recipientAccountID
	}
	eventID, err := insertSyncEvent(ctx, tx, "mls.message.created", accountID,
		row.conversationID, map[string]string{"mls_message_id": id, "kind": row.kind}, formatTime(row.createdAt))
	if err != nil {
		return domain.MLSMessage{}, err
	}
	if row.recipientDeviceID != "" {
		if _, err := tx.ExecContext(ctx, `UPDATE sync_events SET device_id = ? WHERE id = ?`, row.recipientDeviceID, eventID); err != nil {
			return domain.MLSMessage{}, err
		}
	}
	if _, err := tx.ExecContext(ctx, `UPDATE conversation_mls_messages SET sync_event_id = ? WHERE id = ?`, eventID, id); err != nil {
		return domain.MLSMessage{}, err
	}
	return domain.MLSMessage{
		ID: id, ConversationID: row.conversationID, SenderAccountID: row.senderAccountID,
		SenderDeviceID: row.senderDeviceID, RecipientDeviceID: row.recipientDeviceID,
		RevocationDeviceID: row.revocationDeviceID, Kind: row.kind, Payload: row.payload,
		IdempotencyKey: row.idempotencyKey, SyncEventID: eventID, CreatedAt: row.createdAt,
	}, nil
}

type rowQuerier interface {
	QueryRowContext(context.Context, string, ...interface{}) *sql.Row
}

func mlsGroupEpoch(ctx context.Context, q rowQuerier, conversationID string) (int64, bool, error) {
	var epoch int64
	err := q.QueryRowContext(ctx, `SELECT epoch FROM conversation_mls_groups WHERE conversation_id = ?`, conversationID).Scan(&epoch)
	if errors.Is(err, sql.ErrNoRows) {
		return 0, false, nil
	}
	return epoch, err == nil, err
}

// mlsHasLegacyHistory reports whether a conversation with no recorded group
// holds a retained MLS message: a legacy group (pre-I51, no roster). It is
// the one rule both routes use, so that they never disagree: the commit
// bundle route refuses a genesis exactly when it is true
// (ErrMLSGroupLegacy), and the single-message route accepts a message
// exactly when it is true (otherwise ErrMLSBundleRequired). Callers check
// for a group row first. A legacy group whose every message was pruned
// reads false, as in queueMLSRevocations: its creator may then record a new
// group, and no member can make it legacy again.
func mlsHasLegacyHistory(ctx context.Context, q rowQuerier, conversationID string) (bool, error) {
	var legacy bool
	err := q.QueryRowContext(ctx, `SELECT EXISTS(SELECT 1 FROM conversation_mls_messages WHERE conversation_id = ?)`,
		conversationID).Scan(&legacy)
	return legacy, err
}

func activeMLSDevice(ctx context.Context, q rowQuerier, conversationID, deviceID string) (bool, error) {
	var active bool
	err := q.QueryRowContext(ctx, `SELECT EXISTS(SELECT 1 FROM conversation_mls_devices
		WHERE conversation_id = ? AND device_id = ? AND removed_after_event_id IS NULL)`,
		conversationID, deviceID).Scan(&active)
	return active, err
}

// MLSGroupEpoch reports the recorded epoch, for conflict responses.
func (s *Store) MLSGroupEpoch(ctx context.Context, conversationID string) (int64, bool, error) {
	return mlsGroupEpoch(ctx, s.db, conversationID)
}

// ListMLSPendingChanges returns, for groups the requester device belongs
// to, the member devices that are not in the group yet and the group devices
// whose account left the conversation. One whose account is back is listed
// for removal first and, once that is committed, as an addition: its app may
// have dropped the group. The requester's own leaf is left out: no device can
// remove itself. Revoked devices are handled by the revocation flow instead.
func (s *Store) ListMLSPendingChanges(ctx context.Context, accountID, deviceID string) ([]MLSPendingChange, error) {
	changes, _, err := s.ListMLSPendingChangesRead(ctx, accountID, deviceID)
	return changes, err
}

// ListMLSPendingChangesRead is ListMLSPendingChanges that also reports
// whether the whole read was cut at mlsPendingChangeLimit, so conversations
// may be missing from it. A single conversation over its own cap is flagged
// truncated but still listed, and does not set it.
func (s *Store) ListMLSPendingChangesRead(ctx context.Context, accountID, deviceID string) ([]MLSPendingChange, bool, error) {
	// Removals come first and each kind has its own caps, so a backlog of one
	// kind cannot hide the other, and every conversation keeps its share.
	// Within a conversation both lists are ordered by device id, adds with the
	// devices that have a usable key package ahead of those that have none:
	// a device without one stays pending (claiming skips it), and would
	// otherwise fill the list for good while a claimable device waits behind.
	// Each query reads one row past a cap so that clipping can be told.
	// One read transaction, so the epoch, both lists and the coordinator of an
	// item come from the same snapshot: a commit landing between the queries
	// must not give a list built for one epoch the coordinator of the next.
	tx, err := s.db.reader.BeginTx(ctx, &sql.TxOptions{ReadOnly: true})
	if err != nil {
		return nil, false, err
	}
	defer tx.Rollback()
	byConversation := map[string]*MLSPendingChange{}
	overall := false
	removeSQL := `
		SELECT conversation_id, epoch, account_id, device_id FROM (
			SELECT g.conversation_id AS conversation_id, g.epoch AS epoch, r.account_id AS account_id, r.device_id AS device_id,
			       ROW_NUMBER() OVER (PARTITION BY g.conversation_id ORDER BY r.device_id) AS position
			FROM conversation_mls_groups g
			JOIN conversation_mls_devices me ON me.conversation_id = g.conversation_id
				AND me.device_id = ?1 AND me.removed_after_event_id IS NULL
			JOIN memberships requester ON requester.conversation_id = g.conversation_id AND requester.account_id = ?2
			JOIN conversation_mls_devices r ON r.conversation_id = g.conversation_id AND r.removed_after_event_id IS NULL
			JOIN devices d ON d.id = r.device_id AND d.revoked_at IS NULL
			WHERE r.device_id <> ?1 AND ` + mlsLeafDeparted("r") + `
		) WHERE position <= ?3
		ORDER BY conversation_id, position
		LIMIT ?4`
	addSQL := `
		SELECT conversation_id, epoch, account_id, device_id FROM (
			SELECT g.conversation_id AS conversation_id, g.epoch AS epoch, d.account_id AS account_id, d.id AS device_id,
			       ROW_NUMBER() OVER (PARTITION BY g.conversation_id ORDER BY
			         EXISTS (SELECT 1 FROM device_key_packages kp
			                 WHERE kp.device_id = d.id AND kp.claimed_at IS NULL AND kp.expires_at > ?5) DESC,
			         d.id) AS position
			FROM conversation_mls_groups g
			JOIN conversation_mls_devices me ON me.conversation_id = g.conversation_id
				AND me.device_id = ?1 AND me.removed_after_event_id IS NULL
			JOIN memberships requester ON requester.conversation_id = g.conversation_id AND requester.account_id = ?2
			JOIN memberships m ON m.conversation_id = g.conversation_id
			JOIN devices d ON d.account_id = m.account_id AND d.revoked_at IS NULL
			WHERE NOT EXISTS (SELECT 1 FROM conversation_mls_devices r
				WHERE r.conversation_id = g.conversation_id AND r.device_id = d.id AND r.removed_after_event_id IS NULL)
			  AND ` + deviceOnHeadSQL("d.account_id", "d.id") + `
		) WHERE position <= ?3
		ORDER BY conversation_id, position
		LIMIT ?4`
	now := nowString()
	for _, kind := range []string{"remove", "add"} {
		query := removeSQL
		if kind == "add" {
			query = addSQL
		}
		rows, err := queryPendingChanges(ctx, tx, query, kind, deviceID, accountID, now)
		if err != nil {
			return nil, false, err
		}
		if len(rows) > mlsPendingChangeLimit {
			overall = true
			rows = rows[:mlsPendingChangeLimit]
		}
		for _, row := range rows {
			item := byConversation[row.conversationID]
			if item == nil {
				item = &MLSPendingChange{ConversationID: row.conversationID, Epoch: row.epoch, Add: []MLSDeviceRef{}, Remove: []MLSDeviceRef{}}
				byConversation[row.conversationID] = item
			}
			list := &item.Add
			if kind == "remove" {
				list = &item.Remove
			}
			if len(*list) >= maxMLSBundleChanges {
				item.Truncated = true
				continue
			}
			*list = append(*list, row.ref)
		}
	}
	if s.afterPendingChangesRead != nil {
		s.afterPendingChangesRead()
	}
	result := make([]MLSPendingChange, 0, len(byConversation))
	for _, item := range byConversation {
		if overall {
			// Some conversations were left out altogether; the caller cannot
			// tell which, so every list says it may be incomplete.
			item.Truncated = true
		}
		// The coordinator is the lowest live group device of a person
		// (mlsGroupCoordinator); a group with none left has none (empty).
		if err := tx.QueryRowContext(ctx, `SELECT COALESCE(`+mlsGroupCoordinator("?1")+`, '')`,
			item.ConversationID).Scan(&item.CoordinatorDeviceID); err != nil {
			return nil, false, err
		}
		result = append(result, *item)
	}
	sort.Slice(result, func(i, j int) bool { return result[i].ConversationID < result[j].ConversationID })
	return result, overall, nil
}

// mlsLeafDeparted is true when roster row r (SQL text: a table alias) is a
// leaf whose account left the conversation since the leaf joined, whether or
// not it is a member again (migration 0102): the leaf is to be removed, and
// its app may hold no group any more.
func mlsLeafDeparted(r string) string {
	return `(` + r + `.departed_join_event_id IS ` + r + `.joined_after_event_id
		OR NOT EXISTS (SELECT 1 FROM memberships lm WHERE lm.conversation_id = ` + r + `.conversation_id AND lm.account_id = ` + r + `.account_id))`
}

// mlsGroupCoordinator is the device expected to commit the pending changes of
// conversation (SQL text, never a value): the lowest live group device of a
// person. A service account's device never stages commits (M6), and a
// departed leaf (mlsLeafDeparted) is leaving itself. NULL without one.
func mlsGroupCoordinator(conversation string) string {
	return `(SELECT MIN(gr.device_id) FROM conversation_mls_devices gr
		JOIN devices gd ON gd.id = gr.device_id AND gd.revoked_at IS NULL
		JOIN accounts ga ON ga.id = gd.account_id AND ga.kind = 'person'
		WHERE gr.conversation_id = ` + conversation + ` AND gr.removed_after_event_id IS NULL
		  AND NOT ` + mlsLeafDeparted("gr") + `)`
}

// mlsPendingChangeLimit caps the rows read for each kind of change, across
// all of the requester's groups. Beyond it conversations are left out, in
// conversation id order, and the lists are flagged truncated.
const mlsPendingChangeLimit = 2000

type pendingChangeRow struct {
	conversationID string
	epoch          int64
	ref            MLSDeviceRef
}

// queryPendingChanges runs one of the two pending-change queries: at most
// maxMLSBundleChanges+1 rows per conversation and mlsPendingChangeLimit+1 in
// all.
func queryPendingChanges(ctx context.Context, tx *sql.Tx, query, kind, deviceID, accountID, now string) ([]pendingChangeRow, error) {
	args := []interface{}{deviceID, accountID, maxMLSBundleChanges + 1, mlsPendingChangeLimit + 1}
	if kind == "add" {
		args = append(args, now)
	}
	rows, err := tx.QueryContext(ctx, query, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var result []pendingChangeRow
	for rows.Next() {
		var row pendingChangeRow
		if err := rows.Scan(&row.conversationID, &row.epoch, &row.ref.AccountID, &row.ref.DeviceID); err != nil {
			return nil, err
		}
		result = append(result, row)
	}
	return result, rows.Err()
}

// ClaimDeviceKeyPackages claims one key package for each listed device of
// a conversation member, for creating a group or adding to an existing one. A device
// with no package left is skipped; the caller adds it later.
func (s *Store) ClaimDeviceKeyPackages(ctx context.Context, conversationID, requesterAccountID, requesterDeviceID string, deviceIDs []string) ([]domain.DeviceKeyPackage, error) {
	if len(deviceIDs) == 0 || len(deviceIDs) > maxMLSBundleChanges {
		return nil, ErrInvalidInput
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return nil, err
	}
	defer tx.Rollback()
	active, err := activeMLSDevice(ctx, tx, conversationID, requesterDeviceID)
	if err != nil {
		return nil, err
	}
	var member bool
	if err := tx.QueryRowContext(ctx, `SELECT EXISTS(
		SELECT 1 FROM memberships m JOIN devices d ON d.account_id = m.account_id
		WHERE m.conversation_id = ? AND m.account_id = ? AND d.id = ? AND d.revoked_at IS NULL
	)`, conversationID, requesterAccountID, requesterDeviceID).Scan(&member); err != nil {
		return nil, err
	}
	if !member {
		return nil, ErrNotMember
	}
	// C5 (docs/designs/C5-moderation.md): a ban refuses key-package claims
	// by or for the banned account in every conversation of the community.
	// The ban also drops its memberships, so the member checks refuse it
	// too; this keeps the ban row decisive on its own, whatever path wrote
	// a membership.
	if banned, err := conversationCommunityBannedTx(ctx, tx, conversationID, requesterAccountID); err != nil {
		return nil, err
	} else if banned {
		return nil, ErrForbidden
	}
	if !active {
		// Explicit claims also support first-group creation. Once any MLS state
		// exists, only an active leaf can claim; never reopen legacy groups.
		var initialized bool
		if err := tx.QueryRowContext(ctx, `SELECT
			EXISTS(SELECT 1 FROM conversation_mls_groups WHERE conversation_id = ?) OR
			EXISTS(SELECT 1 FROM conversation_mls_messages WHERE conversation_id = ?)`,
			conversationID, conversationID).Scan(&initialized); err != nil {
			return nil, err
		}
		if initialized {
			return nil, ErrMLSNotInGroup
		}
	}
	claimedAt := time.Now().UTC()
	seen := map[string]bool{}
	result := make([]domain.DeviceKeyPackage, 0, len(deviceIDs))
	for _, deviceID := range deviceIDs {
		deviceID = strings.TrimSpace(deviceID)
		if deviceID == "" || deviceID == requesterDeviceID || seen[deviceID] {
			return nil, ErrInvalidInput
		}
		seen[deviceID] = true
		var accountID string
		err := tx.QueryRowContext(ctx, `SELECT d.account_id FROM devices d
			JOIN memberships m ON m.account_id = d.account_id AND m.conversation_id = ?
			WHERE d.id = ? AND d.revoked_at IS NULL AND `+deviceOnHeadSQL("d.account_id", "d.id"), conversationID, deviceID).Scan(&accountID)
		if errors.Is(err, sql.ErrNoRows) {
			return nil, ErrForbidden
		}
		if err != nil {
			return nil, err
		}
		if banned, err := conversationCommunityBannedTx(ctx, tx, conversationID, accountID); err != nil {
			return nil, err
		} else if banned {
			return nil, ErrForbidden
		}
		// A device over its claim limit is skipped like one with no package
		// left: the caller adds it to the group later.
		allowed, err := s.keyPackageClaimAllowed(ctx, tx, deviceID, accountID, requesterAccountID, claimedAt)
		if err != nil {
			return nil, err
		}
		if !allowed {
			_ = s.refuse(admission.KeyPackages, ErrKeyPackageClaimLimit)
			continue
		}
		item, createdAt, expiresAt, err := claimListedKeyPackage(ctx, tx, accountID, deviceID, claimedAt)
		if errors.Is(err, sql.ErrNoRows) {
			continue
		}
		if err != nil {
			return nil, err
		}
		if _, err := tx.ExecContext(ctx, `UPDATE device_key_packages SET claimed_at = ?, claimed_by_device_id = ? WHERE id = ? AND claimed_at IS NULL`,
			formatTime(claimedAt), requesterDeviceID, item.ID); err != nil {
			return nil, err
		}
		item.DeviceID = deviceID
		item.AccountID = accountID
		item.CreatedAt = parseTime(createdAt)
		item.ExpiresAt = parseTime(expiresAt)
		result = append(result, item)
	}
	if err := tx.Commit(); err != nil {
		return nil, err
	}
	return result, nil
}

// mlsJoinFilterEventFor limits a conversation's encrypted events to the devices in
// its group, from their join cursor on (card I51). Groups without a
// recorded roster are not filtered. device is SQL text (a column or a
// positional parameter) for the device ID, never a value.
//
// An application envelope also names the epoch it was encrypted in; one from
// an epoch before the device joined is withheld even when it was stored
// later, because the device cannot decrypt it. A targeted C7 history_sync
// goes only to the devices that joined at its epoch and to its sender
// (c7SyncTargetFilter).
//
// A device that was added again also gets the MLS messages, and only those,
// of its earlier windows (mlsPastWindow): without the commit that removed it,
// it would still hold its old group and refuse the new Welcome. Everything
// else from those windows stays withheld, as the account had left by the time
// of the removal.
func mlsJoinFilterEventFor(device string) string {
	return `(
	NOT EXISTS (SELECT 1 FROM conversation_mls_groups jg WHERE jg.conversation_id = se.conversation_id)
	OR EXISTS (SELECT 1 FROM conversation_mls_devices jd
		WHERE jd.conversation_id = se.conversation_id AND jd.device_id = ` + device + `
		AND se.id > jd.joined_after_event_id
		AND (jd.removed_after_event_id IS NULL OR se.id <= jd.removed_after_event_id)
		AND ((se.event_type NOT LIKE 'message.envelope.%' AND se.event_type <> '` + SealedMessageEventType + `')
			OR json_type(se.payload_json, '$.envelope.crypto_metadata.mls_epoch') IS NOT 'integer'
			OR json_extract(se.payload_json, '$.envelope.crypto_metadata.mls_epoch') >= jd.joined_epoch)
		AND ` + c7SyncTargetFilter + `)
	OR (se.event_type = 'mls.message.created' AND ` + mlsPastWindow("se.conversation_id", "se.id", device) + `)
)`
}

// mlsPastWindow is true when event (SQL text, like the others) lies in a
// window device had in conversation's group before its current one.
func mlsPastWindow(conversation, event, device string) string {
	return `EXISTS (SELECT 1 FROM conversation_mls_past_devices pd
		WHERE pd.conversation_id = ` + conversation + ` AND pd.device_id = ` + device + `
		AND ` + event + ` > pd.joined_after_event_id AND ` + event + ` <= pd.removed_after_event_id)`
}

// mlsPastWindowExpired is true when retention pruned an event of one of
// device's earlier windows that a cursor had not reached: the commit that
// removed the device may be gone, so the device has to recover rather than
// meet the new Welcome with its old group. k is the conversation's prune mark.
func mlsPastWindowExpired(cursor, device string) string {
	return `EXISTS (SELECT 1 FROM conversation_mls_past_devices pd
		WHERE pd.conversation_id = k.conversation_id AND pd.device_id = ` + device + `
		AND k.pruned_through > pd.joined_after_event_id AND pd.removed_after_event_id > ` + cursor + `)`
}

// mlsJoinFilterMessage is mlsJoinFilterEventFor for conversation_mls_messages
// rows (alias mm), keyed by their sync event. Its one parameter, the device,
// is numbered by the caller (device), because it is named twice.
func mlsJoinFilterMessage(device string) string {
	return `(
	NOT EXISTS (SELECT 1 FROM conversation_mls_groups jg WHERE jg.conversation_id = mm.conversation_id)
	OR EXISTS (SELECT 1 FROM conversation_mls_devices jd
		WHERE jd.conversation_id = mm.conversation_id AND jd.device_id = ` + device + `
		AND mm.sync_event_id > jd.joined_after_event_id
		AND (jd.removed_after_event_id IS NULL OR mm.sync_event_id <= jd.removed_after_event_id))
	OR ` + mlsPastWindow("mm.conversation_id", "mm.sync_event_id", device) + `
)`
}
