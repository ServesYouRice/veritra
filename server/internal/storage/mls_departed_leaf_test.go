package storage

import (
	"context"
	"errors"
	"testing"
	"time"

	"private-messenger/server/internal/domain"
)

// pendingFor is the conversation's pending change as device sees it.
func pendingFor(t *testing.T, ctx context.Context, store *Store, conversationID, accountID, deviceID string) MLSPendingChange {
	t.Helper()
	changes, err := store.ListMLSPendingChanges(ctx, accountID, deviceID)
	if err != nil {
		t.Fatal(err)
	}
	for _, change := range changes {
		if change.ConversationID == conversationID {
			return change
		}
	}
	return MLSPendingChange{}
}

func refsAre(refs []MLSDeviceRef, deviceIDs ...string) bool {
	if len(refs) != len(deviceIDs) {
		return false
	}
	for i, ref := range refs {
		if ref.DeviceID != deviceIDs[i] {
			return false
		}
	}
	return true
}

// An account that is added back before the commit that removes its leaf: the
// leaf still goes, then the device joins again.
func TestALeafStaysPendingForRemovalWhenItsAccountComesBack(t *testing.T) {
	w := newRejoinWorld(t)
	bobDevice := w.bob.Device.ID
	pending := func() MLSPendingChange {
		t.Helper()
		return pendingFor(t, w.ctx, w.store, w.conversation, w.owner.Account.ID, w.owner.Device.ID)
	}
	bob := []MLSDeviceRef{{AccountID: w.bob.Account.ID, DeviceID: bobDevice}}
	// Twice in a row, and leaving repeatedly before one removal.
	for round, key := range []string{"1", "2"} {
		for i := 0; i <= round; i++ {
			w.leave()
			w.rejoin()
		}
		if got := pending(); !refsAre(got.Remove, bobDevice) || len(got.Add) != 0 {
			t.Fatalf("back before the removal: pending %+v, want only the removal", got)
		}
		// Neither a second leaf nor an update goes before the removal.
		for name, input := range map[string]MLSCommitBundleInput{
			"add":    {Added: bob, Welcome: []byte("w")},
			"both":   {Added: bob, Removed: bob, Welcome: []byte("w")},
			"update": {},
		} {
			input.ConversationID, input.SenderAccountID, input.SenderDeviceID = w.conversation, w.owner.Account.ID, w.owner.Device.ID
			input.Epoch, input.IdempotencyKey, input.Commit = w.epoch, name+key, []byte(name+key)
			want := ErrForbidden
			if name == "update" {
				want = ErrMLSChangePending
			}
			if _, err := w.store.CreateMLSCommitBundle(w.ctx, input); !errors.Is(err, want) {
				t.Fatalf("%s before the removal: err = %v, want %v", name, err, want)
			}
		}
		removal := w.commit("remove-"+key, false, true)
		if got := pending(); !refsAre(got.Add, bobDevice) || len(got.Remove) != 0 {
			t.Fatalf("after the removal: pending %+v, want only the addition", got)
		}
		added := w.commit("add-"+key, true, false)
		if got := pending(); len(got.Add)+len(got.Remove) != 0 {
			t.Fatalf("after the addition: pending %+v, want nothing", got)
		}
		w.want(removal.Commit.SyncEventID-1, removal.Commit.SyncEventID, added.Welcomes[0].SyncEventID)
		// A live leaf is not up for removal.
		if _, err := w.store.CreateMLSCommitBundle(w.ctx, MLSCommitBundleInput{
			ConversationID: w.conversation, SenderAccountID: w.owner.Account.ID, SenderDeviceID: w.owner.Device.ID,
			Epoch: w.epoch, IdempotencyKey: "evict" + key, Commit: []byte("evict" + key), Removed: bob,
		}); !errors.Is(err, ErrForbidden) {
			t.Fatalf("eviction of a member: err = %v, want %v", err, ErrForbidden)
		}
	}
}

// comeBack takes the account out of the conversation and adds it again.
func (f rosteredRevocation) comeBack(t *testing.T, ctx context.Context, account AccountDevice) {
	t.Helper()
	if _, err := f.store.RemoveConversationMember(ctx, f.conversation.ID, f.owner.Account.ID, account.Account.ID); err != nil {
		t.Fatal(err)
	}
	if err := f.store.AddConversationMember(ctx, f.conversation.ID, account.Account.ID, domain.RoleMember); err != nil {
		t.Fatal(err)
	}
}

// The app of a departed leaf may have dropped its group, so it is never the
// coordinator, of ordinary changes or of a revocation, and never has to
// confirm one.
func TestADepartedLeafNeitherCoordinatesNorConfirms(t *testing.T) {
	ctx := context.Background()
	f := newRosteredRevocation(t, ctx)
	f.comeBack(t, ctx, f.bob)

	change := pendingFor(t, ctx, f.store, f.conversation.ID, f.owner.Account.ID, f.owner.Device.ID)
	if !refsAre(change.Remove, coordBob) || change.CoordinatorDeviceID != coordCarol {
		t.Fatalf("pending %+v, want bob's leaf removed by %s", change, coordCarol)
	}
	if got := f.listedCoordinator(t, ctx, f.carol.Account.ID, coordCarol); got != coordCarol {
		t.Fatalf("revocation coordinator %q, want %q", got, coordCarol)
	}
	if err := f.revocationBundle(ctx, f.bob.Account.ID, coordBob, 1, "departed"); !errors.Is(err, ErrForbidden) {
		t.Fatalf("commit by the departed coordinator: err = %v, want %v", err, ErrForbidden)
	}

	// A revocation queued while he is back but his old leaf is still there.
	addTestDevice(t, ctx, f.store, f.owner.Account.ID, coordOwnerNew)
	if _, err := f.store.CreateMLSCommitBundle(ctx, MLSCommitBundleInput{
		ConversationID: f.conversation.ID, SenderAccountID: f.owner.Account.ID, SenderDeviceID: f.owner.Device.ID,
		Epoch: 1, IdempotencyKey: "new", Commit: []byte("new"), Welcome: []byte("new-w"),
		Added: []MLSDeviceRef{{AccountID: f.owner.Account.ID, DeviceID: coordOwnerNew}},
	}); err != nil {
		t.Fatal(err)
	}
	if _, err := f.store.RevokeDeviceWithSyncEvent(ctx, f.owner.Account.ID, coordOwnerNew); err != nil {
		t.Fatal(err)
	}
	var stored string
	var bobConfirms bool
	if err := f.store.db.QueryRowContext(ctx, `SELECT coordinator_device_id,
		EXISTS(SELECT 1 FROM mls_revocation_required_devices WHERE revoked_device_id = ?1 AND device_id = ?2)
		FROM mls_revocations WHERE revoked_device_id = ?1`, coordOwnerNew, coordBob).Scan(&stored, &bobConfirms); err != nil {
		t.Fatal(err)
	}
	if stored != coordCarol || bobConfirms {
		t.Fatalf("queued with coordinator %q, bob confirms = %v, want %q and false", stored, bobConfirms, coordCarol)
	}
}

// A coordinator that does not act keeps a revoked device in the group only
// for MLSRevocationFallback: then every device that can commit the removal is
// told to and may, one of them lands, and a repeat changes nothing.
func TestAPendingRevocationOpensToEveryGroupDeviceAfterAWhile(t *testing.T) {
	ctx := context.Background()
	f := newRosteredRevocation(t, ctx)
	age := func(d time.Duration) {
		t.Helper()
		if _, err := f.store.db.ExecContext(ctx, `UPDATE mls_revocations SET requested_at = ?`, formatTime(time.Now().Add(-d))); err != nil {
			t.Fatal(err)
		}
	}
	age(MLSRevocationFallback - time.Minute)
	if got := f.listedCoordinator(t, ctx, f.carol.Account.ID, coordCarol); got != coordBob {
		t.Fatalf("before the fallback carol sees %q, want %q", got, coordBob)
	}
	if err := f.revocationBundle(ctx, f.carol.Account.ID, coordCarol, 1, "early"); !errors.Is(err, ErrForbidden) {
		t.Fatalf("before the fallback: err = %v, want %v", err, ErrForbidden)
	}
	age(MLSRevocationFallback + time.Second)
	for account, device := range map[string]string{f.carol.Account.ID: coordCarol, f.bob.Account.ID: coordBob, f.owner.Account.ID: f.owner.Device.ID} {
		if got := f.listedCoordinator(t, ctx, account, device); got != device {
			t.Fatalf("after the fallback %s sees %q, want itself", device, got)
		}
	}
	if err := f.revocationBundle(ctx, f.carol.Account.ID, coordCarol, 1, "fallback"); err != nil {
		t.Fatalf("after the fallback: %v", err)
	}
	if err := f.revocationBundle(ctx, f.bob.Account.ID, coordBob, 1, "late"); !errors.Is(err, ErrMLSEpochConflict) {
		t.Fatalf("the late coordinator: err = %v, want %v", err, ErrMLSEpochConflict)
	}
	if err := f.revocationBundle(ctx, f.carol.Account.ID, coordCarol, 1, "fallback"); err != nil {
		t.Fatalf("the same commit again: %v", err)
	}
}

// When every other leaf is departed nobody is named, but the wait still ends:
// a device whose app kept its group can commit the revocation.
func TestARevocationWithOnlyDepartedLeavesStillEnds(t *testing.T) {
	ctx := context.Background()
	f := newRosteredRevocation(t, ctx)
	f.comeBack(t, ctx, f.bob)
	f.comeBack(t, ctx, f.carol)
	if _, err := f.store.db.ExecContext(ctx, `UPDATE conversation_mls_devices SET departed_join_event_id = joined_after_event_id WHERE device_id = ?`, f.owner.Device.ID); err != nil {
		t.Fatal(err)
	}
	if err := f.revocationBundle(ctx, f.bob.Account.ID, coordBob, 1, "early"); !errors.Is(err, ErrForbidden) {
		t.Fatalf("before the fallback: err = %v, want %v", err, ErrForbidden)
	}
	if _, err := f.store.db.ExecContext(ctx, `UPDATE mls_revocations SET requested_at = ?`, formatTime(time.Now().Add(-MLSRevocationFallback-time.Second))); err != nil {
		t.Fatal(err)
	}
	if err := f.revocationBundle(ctx, f.bob.Account.ID, coordBob, 1, "fallback"); err != nil {
		t.Fatalf("after the fallback: %v", err)
	}
}
