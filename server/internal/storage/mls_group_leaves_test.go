package storage

import (
	"context"
	"errors"
	"fmt"
	"testing"

	"private-messenger/server/internal/config"
)

// D146: a group never holds more than config.MaxGroupLeaves leaves. Config
// bounds members times live devices, so only leaves still waiting for their
// removal can push a group over: a replacement device is refused until the
// old one is removed, in the same commit or an earlier one, and a full group
// can always remove.
func TestMLSCommitBundleKeepsTheGroupWithinItsLeafLimit(t *testing.T) {
	ctx := context.Background()
	store, _ := newTestStore(t, ctx)
	defer store.Close()
	owner := createTestOwner(t, ctx, store)
	invite, err := store.CreateInvite(ctx, owner.Account.ID, 3, nil)
	if err != nil {
		t.Fatal(err)
	}
	bob := registerTestMember(t, ctx, store, invite.Code, "bob")
	carol := registerTestMember(t, ctx, store, invite.Code, "carol")
	conversation, err := store.CreateConversation(ctx, CreateConversationInput{
		Kind: "group", CreatedBy: owner.Account.ID, MemberAccountIDs: []string{bob.Account.ID},
	})
	if err != nil {
		t.Fatal(err)
	}
	ref := func(device AccountDevice) MLSDeviceRef {
		return MLSDeviceRef{AccountID: device.Account.ID, DeviceID: device.Device.ID}
	}
	epoch := int64(0)
	commit := func(key string, added, removed []MLSDeviceRef) error {
		t.Helper()
		input := MLSCommitBundleInput{
			ConversationID: conversation.ID, SenderAccountID: owner.Account.ID, SenderDeviceID: owner.Device.ID,
			Epoch: epoch, IdempotencyKey: key, Commit: []byte(key), Added: added, Removed: removed,
		}
		if len(added) > 0 {
			input.Welcome = []byte("welcome-" + key)
		}
		result, err := store.CreateMLSCommitBundle(ctx, input)
		if err == nil {
			epoch = result.Epoch
		}
		return err
	}
	leaves := func() int {
		t.Helper()
		var count int
		if err := store.db.QueryRowContext(ctx, `SELECT COUNT(*) FROM conversation_mls_devices
			WHERE conversation_id = ? AND removed_after_event_id IS NULL`, conversation.ID).Scan(&count); err != nil {
			t.Fatal(err)
		}
		return count
	}
	if err := commit("genesis", []MLSDeviceRef{ref(bob)}, nil); err != nil {
		t.Fatal(err)
	}

	// Carol's account left and her devices are still leaves: with the owner
	// and Bob that is one short of the limit.
	departed := func(n int) MLSDeviceRef {
		return MLSDeviceRef{AccountID: carol.Account.ID, DeviceID: fmt.Sprintf("dev_gone_%04d", n)}
	}
	for n := 0; n < config.MaxGroupLeaves-3; n++ {
		addTestDevice(t, ctx, store, carol.Account.ID, departed(n).DeviceID)
		if _, err := store.db.ExecContext(ctx, `INSERT INTO conversation_mls_devices(conversation_id, device_id, account_id, joined_after_event_id, joined_epoch)
			VALUES(?, ?, ?, 0, 1)`, conversation.ID, departed(n).DeviceID, carol.Account.ID); err != nil {
			t.Fatal(err)
		}
	}
	tablets := make([]MLSDeviceRef, 4)
	for n := range tablets {
		tablets[n] = MLSDeviceRef{AccountID: bob.Account.ID, DeviceID: fmt.Sprintf("dev_bob_%d", n)}
		addTestDevice(t, ctx, store, bob.Account.ID, tablets[n].DeviceID)
	}

	// Two more would be 1,001 leaves; nothing of the refused commit is kept.
	before := epoch
	if err := commit("over-by-one", tablets[:2], nil); !errors.Is(err, ErrMLSGroupFull) {
		t.Fatalf("1,001 leaves err=%v", err)
	}
	if now, _, err := store.MLSGroupEpoch(ctx, conversation.ID); err != nil || now != before || leaves() != config.MaxGroupLeaves-1 {
		t.Fatalf("refused commit left epoch=%d leaves=%d err=%v", now, leaves(), err)
	}
	// Exactly 1,000 fits.
	if err := commit("exactly-full", tablets[:1], nil); err != nil || leaves() != config.MaxGroupLeaves {
		t.Fatalf("1,000 leaves: count=%d err=%v", leaves(), err)
	}
	if err := commit("full", tablets[1:2], nil); !errors.Is(err, ErrMLSGroupFull) {
		t.Fatalf("add to a full group err=%v", err)
	}
	// A commit that removes fewer devices than it adds is still too large.
	if err := commit("one-for-two", tablets[1:3], []MLSDeviceRef{departed(0)}); !errors.Is(err, ErrMLSGroupFull) {
		t.Fatalf("one removal for two additions err=%v", err)
	}
	// A replacement in one commit keeps the count.
	if err := commit("replace", tablets[1:2], []MLSDeviceRef{departed(0)}); err != nil || leaves() != config.MaxGroupLeaves {
		t.Fatalf("replacement: count=%d err=%v", leaves(), err)
	}
	// A full group can always remove, and the freed leaf can then be used.
	if err := commit("remove", nil, []MLSDeviceRef{departed(1)}); err != nil || leaves() != config.MaxGroupLeaves-1 {
		t.Fatalf("removal from a full group: count=%d err=%v", leaves(), err)
	}
	if err := commit("add-after-remove", tablets[2:3], nil); err != nil || leaves() != config.MaxGroupLeaves {
		t.Fatalf("addition after a removal: count=%d err=%v", leaves(), err)
	}
}
