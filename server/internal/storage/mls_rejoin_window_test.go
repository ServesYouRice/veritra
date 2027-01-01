package storage

import (
	"context"
	"errors"
	"slices"
	"testing"

	"private-messenger/server/internal/domain"
)

// rejoinWorld is a group of an owner and Bob whose phone is offline while
// others change the group.
type rejoinWorld struct {
	t            *testing.T
	ctx          context.Context
	store        *Store
	owner, bob   AccountDevice
	conversation string
	epoch        int64
}

func newRejoinWorld(t *testing.T) *rejoinWorld {
	t.Helper()
	ctx := context.Background()
	store, _ := newTestStore(t, ctx)
	t.Cleanup(func() { store.Close() })
	owner := createTestOwner(t, ctx, store)
	invite, err := store.CreateInvite(ctx, owner.Account.ID, 2, nil)
	if err != nil {
		t.Fatal(err)
	}
	bob := registerTestMember(t, ctx, store, invite.Code, "bob")
	conversation, err := store.CreateConversation(ctx, CreateConversationInput{
		Kind: "group", CreatedBy: owner.Account.ID, MemberAccountIDs: []string{bob.Account.ID},
	})
	if err != nil {
		t.Fatal(err)
	}
	w := &rejoinWorld{t: t, ctx: ctx, store: store, owner: owner, bob: bob, conversation: conversation.ID}
	w.commit("genesis", true, false)
	return w
}

// commit adds or removes Bob's phone and returns the commit and Welcome.
func (w *rejoinWorld) commit(key string, add, remove bool) MLSCommitBundleResult {
	w.t.Helper()
	bob := []MLSDeviceRef{{AccountID: w.bob.Account.ID, DeviceID: w.bob.Device.ID}}
	input := MLSCommitBundleInput{
		ConversationID: w.conversation, SenderAccountID: w.owner.Account.ID, SenderDeviceID: w.owner.Device.ID,
		Epoch: w.epoch, IdempotencyKey: key, Commit: []byte(key),
	}
	if add {
		input.Added, input.Welcome = bob, []byte("welcome-"+key)
	}
	if remove {
		input.Removed = bob
	}
	result, err := w.store.CreateMLSCommitBundle(w.ctx, input)
	if err != nil {
		w.t.Fatalf("%s: %v", key, err)
	}
	w.epoch = result.Epoch
	return result
}

func (w *rejoinWorld) leave() {
	w.t.Helper()
	if _, err := w.store.RemoveConversationMember(w.ctx, w.conversation, w.owner.Account.ID, w.bob.Account.ID); err != nil {
		w.t.Fatal(err)
	}
}

func (w *rejoinWorld) rejoin() {
	w.t.Helper()
	if err := w.store.AddConversationMember(w.ctx, w.conversation, w.bob.Account.ID, domain.RoleMember); err != nil {
		w.t.Fatal(err)
	}
}

func (w *rejoinWorld) send(key string) int64 {
	w.t.Helper()
	_, _, eventID, err := w.store.SaveMessageEnvelopeWithSyncEvent(w.ctx, domain.MessageEnvelope{
		ConversationID: w.conversation, SenderAccountID: w.owner.Account.ID, SenderDeviceID: w.owner.Device.ID,
		IdempotencyKey: key, Ciphertext: []byte("ciphertext-" + key), CryptoProtocol: "mls-openmls-todo",
	})
	if err != nil {
		w.t.Fatal(err)
	}
	return eventID
}

// encrypted is what Bob's phone is served after cursor: every MLS message
// and application message event of the group, in order.
func (w *rejoinWorld) encrypted(after int64) []int64 {
	w.t.Helper()
	events, err := w.store.ListSyncEvents(w.ctx, w.bob.Account.ID, w.bob.Device.ID, after, 200)
	if err != nil {
		w.t.Fatal(err)
	}
	var ids []int64
	for _, event := range events {
		if event.Type == "mls.message.created" || event.Type == "message.envelope.created" {
			ids = append(ids, event.ID)
		}
	}
	return ids
}

func (w *rejoinWorld) want(after int64, want ...int64) {
	w.t.Helper()
	if got := w.encrypted(after); !slices.Equal(got, want) {
		w.t.Fatalf("after %d the phone is served %v, want %v", after, got, want)
	}
	// The message list and the single-message route agree with sync.
	listed, err := w.store.ListMLSMessages(w.ctx, w.bob.Account.ID, w.bob.Device.ID, after, 200)
	if err != nil {
		w.t.Fatal(err)
	}
	for _, message := range listed {
		if !slices.Contains(want, message.SyncEventID) {
			w.t.Fatalf("the list serves %s at %d, sync does not", message.Kind, message.SyncEventID)
		}
		if _, err := w.store.MLSMessage(w.ctx, message.ID, w.bob.Account.ID, w.bob.Device.ID); err != nil {
			w.t.Fatalf("message %d: %v", message.SyncEventID, err)
		}
	}
}

func TestADeviceAddedAgainGetsItsRemovalBeforeItsWelcome(t *testing.T) {
	w := newRejoinWorld(t)
	joined := w.encrypted(0)
	cursor := joined[len(joined)-1]

	// All of this happens while the phone is offline.
	update := w.commit("update", false, false)
	w.send("before-leave")
	w.leave()
	w.send("after-leave")
	removal := w.commit("remove-1", false, true)
	// Not a test of the self-update budget.
	if _, err := w.store.db.ExecContext(w.ctx, `UPDATE conversation_mls_devices SET last_self_update_at = NULL`); err != nil {
		t.Fatal(err)
	}
	outside := w.commit("while-out", false, false)
	w.send("while-out")
	w.rejoin()
	again := w.commit("add-1", true, false)
	w.send("before-welcome-epoch")
	after := w.encrypted(again.Welcomes[0].SyncEventID)
	if len(after) != 1 {
		t.Fatalf("after its Welcome the phone is served %v, want the one new message", after)
	}

	w.want(cursor, update.Commit.SyncEventID, removal.Commit.SyncEventID, again.Welcomes[0].SyncEventID, after[0])
	// From every point on the way the rest is still served, so an app that
	// stops in between goes on where it was.
	w.want(update.Commit.SyncEventID, removal.Commit.SyncEventID, again.Welcomes[0].SyncEventID, after[0])
	w.want(removal.Commit.SyncEventID, again.Welcomes[0].SyncEventID, after[0])
	// A commit of the time it was out is not served by any route.
	if _, err := w.store.MLSMessage(w.ctx, outside.Commit.ID, w.bob.Account.ID, w.bob.Device.ID); !errors.Is(err, ErrNotFound) {
		t.Fatalf("commit made while the device was out: err = %v, want %v", err, ErrNotFound)
	}

	// Twice more, still offline: every window is kept, in order.
	want := []int64{update.Commit.SyncEventID, removal.Commit.SyncEventID, again.Welcomes[0].SyncEventID}
	for _, round := range []string{"2", "3"} {
		w.leave()
		out := w.commit("remove-"+round, false, true)
		w.rejoin()
		in := w.commit("add-"+round, true, false)
		want = append(want, out.Commit.SyncEventID, in.Welcomes[0].SyncEventID)
	}
	w.want(cursor, want...)
	// The answer to a repeated request changes no window.
	if again, err := w.store.CreateMLSCommitBundle(w.ctx, MLSCommitBundleInput{
		ConversationID: w.conversation, SenderAccountID: w.owner.Account.ID, SenderDeviceID: w.owner.Device.ID,
		Epoch: w.epoch - 1, IdempotencyKey: "add-3", Commit: []byte("add-3"), Welcome: []byte("welcome-add-3"),
		Added: []MLSDeviceRef{{AccountID: w.bob.Account.ID, DeviceID: w.bob.Device.ID}},
	}); err != nil || again.Epoch != w.epoch {
		t.Fatalf("replayed add: %+v, %v", again, err)
	}
	w.want(cursor, want...)
}

// While the account is out of the chat nothing is served, and a device that
// saw its removal in time is not sent it again.
func TestPastWindowsServeNothingToAnAccountThatIsOut(t *testing.T) {
	w := newRejoinWorld(t)
	joined := w.encrypted(0)
	cursor := joined[len(joined)-1]
	for _, round := range []string{"1", "2"} {
		w.leave()
		removal := w.commit("remove-"+round, false, true)
		if got := w.encrypted(cursor); len(got) != 0 {
			t.Fatalf("out of the chat, the phone is served %v", got)
		}
		if _, err := w.store.MLSMessage(w.ctx, removal.Commit.ID, w.bob.Account.ID, w.bob.Device.ID); !errors.Is(err, ErrNotFound) {
			t.Fatalf("removal while out: err = %v, want %v", err, ErrNotFound)
		}
		w.rejoin()
		added := w.commit("add-"+round, true, false)
		w.want(removal.Commit.SyncEventID, added.Welcomes[0].SyncEventID)
		cursor = added.Welcomes[0].SyncEventID
	}
}

// Once retention pruned the removal, a phone that had not read it must
// recover instead of meeting the Welcome with its old group.
func TestAPrunedPastWindowExpiresTheCursor(t *testing.T) {
	w := newRejoinWorld(t)
	joined := w.encrypted(0)
	cursor := joined[len(joined)-1]
	w.leave()
	removal := w.commit("remove", false, true)
	w.rejoin()
	w.commit("add", true, false)
	pruneSyncEventsThrough(t, w.ctx, w.store, removal.Commit.SyncEventID)
	if !syncCursorExpiredFor(t, w.ctx, w.store, w.bob, cursor) {
		t.Fatal("the removal is gone and the cursor before it still stands")
	}
	if syncCursorExpiredFor(t, w.ctx, w.store, w.bob, removal.Commit.SyncEventID) {
		t.Fatal("a device that read its removal lost nothing")
	}
}

// The same for a phone that was online: it read on to the notice that its
// account is out, which nothing else of the pruned range follows. Both the
// account's stream and the conversation's say so.
func TestAPrunedRemovalExpiresACursorAtTheRemovalNotice(t *testing.T) {
	w := newRejoinWorld(t)
	out, err := w.store.RemoveConversationMember(w.ctx, w.conversation, w.owner.Account.ID, w.bob.Account.ID)
	if err != nil {
		t.Fatal(err)
	}
	cursor := out.RemovedMemberEventID
	removal := w.commit("remove", false, true)
	w.rejoin()
	added := w.commit("add", true, false)
	scoped := func(after int64) error {
		_, err := w.store.ListConversationSyncEvents(w.ctx, w.bob.Account.ID, w.bob.Device.ID, w.conversation, after, 50)
		return err
	}
	// Before pruning the conversation's stream gives an earlier commit back
	// whatever the account's cursor is.
	if err := scoped(cursor); err != nil {
		t.Fatal(err)
	}
	pruneSyncEventsThrough(t, w.ctx, w.store, removal.Commit.SyncEventID)
	if !syncCursorExpiredFor(t, w.ctx, w.store, w.bob, cursor) {
		t.Fatal("the removal is gone and the account's cursor before it still stands")
	}
	if err := scoped(cursor); !errors.Is(err, ErrSyncCursorExpired) {
		t.Fatalf("the conversation's cursor before the removal: err = %v, want %v", err, ErrSyncCursorExpired)
	}
	for _, read := range []int64{removal.Commit.SyncEventID, added.Welcomes[0].SyncEventID} {
		if syncCursorExpiredFor(t, w.ctx, w.store, w.bob, read) {
			t.Fatalf("a device that read up to %d lost nothing", read)
		}
		if err := scoped(read); err != nil {
			t.Fatalf("the conversation's cursor at %d: %v", read, err)
		}
	}
}

// The answer names where to go on from. For a device that was out when the
// last pruned events were made, that is the end of its own window, never the
// number of an event from while it was out.
func TestThePrunedAnswerStaysInsideTheDevicesWindow(t *testing.T) {
	w := newRejoinWorld(t)
	joined := w.encrypted(0)
	cursor := joined[len(joined)-1]
	w.leave()
	removal := w.commit("remove", false, true)
	var outside int64
	for _, key := range []string{"out-1", "out-2", "out-3"} {
		outside = w.send(key)
	}
	w.rejoin()
	added := w.commit("add", true, false)
	pruneSyncEventsThrough(t, w.ctx, w.store, outside)

	read := func(after int64) (SyncPage, error) {
		return w.store.ListConversationSyncPage(w.ctx, w.bob.Account.ID, w.bob.Device.ID, w.conversation, after, 50, true)
	}
	page, err := read(cursor)
	if !errors.Is(err, ErrSyncCursorExpired) {
		t.Fatalf("cursor before the removal: err = %v, want %v", err, ErrSyncCursorExpired)
	}
	if page.PrunedThrough <= cursor || page.PrunedThrough > removal.Commit.SyncEventID {
		t.Fatalf("pruned through %d, want above the cursor %d and at most the removal %d (pruned to %d)",
			page.PrunedThrough, cursor, removal.Commit.SyncEventID, outside)
	}
	// One answer is enough: the stream goes on from it, up to the Welcome.
	page, err = read(page.PrunedThrough)
	if err != nil {
		t.Fatalf("going on from the answer: %v", err)
	}
	if !slices.ContainsFunc(page.Events, func(event domain.SyncEvent) bool { return event.ID == added.Welcomes[0].SyncEventID }) {
		t.Fatalf("the Welcome %d is not served after the answer: %+v", added.Welcomes[0].SyncEventID, page.Events)
	}

	// A member who stayed is still told the last pruned event.
	page, err = w.store.ListConversationSyncPage(w.ctx, w.owner.Account.ID, w.owner.Device.ID, w.conversation, cursor, 50, true)
	if !errors.Is(err, ErrSyncCursorExpired) || page.PrunedThrough != outside {
		t.Fatalf("the owner is told %d (%v), want %d", page.PrunedThrough, err, outside)
	}
	// Pruned events after the return are named again.
	later := w.send("later")
	w.send("last")
	pruneSyncEventsThrough(t, w.ctx, w.store, later)
	page, err = read(cursor)
	if !errors.Is(err, ErrSyncCursorExpired) || page.PrunedThrough != later {
		t.Fatalf("after the return the phone is told %d (%v), want %d", page.PrunedThrough, err, later)
	}
}
