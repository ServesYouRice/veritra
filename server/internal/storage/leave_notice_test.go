package storage

import (
	"context"
	"encoding/json"
	"errors"
	"testing"
	"time"

	"private-messenger/server/internal/domain"
)

func leaveMetadata(base json.RawMessage, value interface{}) json.RawMessage {
	var fields map[string]interface{}
	_ = json.Unmarshal(base, &fields)
	if fields == nil {
		fields = map[string]interface{}{}
	}
	fields[EnvelopeLeaveNoticeKey] = value
	raw, _ := json.Marshal(fields)
	return raw
}

// A governing member's own leave proof passes the announcement rule, a
// timeout and slow mode; the mark carries nothing else and is bounded.
func TestLeaveNoticePassesPostingRulesInTheSharedGroup(t *testing.T) {
	ctx := context.Background()
	f := newLayoutFixture(t, ctx)
	notice := leaveMetadata(f.metadata(f.announcement.ID, 1), true)
	// Unmarked, the member's post in the announcement channel is refused.
	if _, err := f.post(ctx, f.shared, f.member, "plain", f.metadata(f.announcement.ID, 1)); !errors.Is(err, ErrPostingRestricted) {
		t.Fatalf("unmarked post: %v", err)
	}
	// Timed out and in slow mode as well.
	if _, err := f.store.SetMemberTimeout(ctx, f.community.ID, f.owner.Account.ID, f.member.Account.ID, time.Hour); err != nil {
		t.Fatal(err)
	}
	if err := f.store.SetChannelSlowMode(ctx, f.community.ID, f.announcement.ID, f.owner.Account.ID, time.Hour); err != nil {
		t.Fatal(err)
	}
	if _, err := f.post(ctx, f.shared, f.member, "open", f.metadata(f.open.ID, 1)); !errors.Is(err, ErrTimedOut) {
		t.Fatalf("timed-out post: %v", err)
	}
	if _, err := f.post(ctx, f.shared, f.member, "leave1", notice); err != nil {
		t.Fatalf("leave notice refused: %v", err)
	}
	// Its retry answers and does not count twice; a second notice (the
	// signed statement, ABI 24) is allowed. A leave that did not go through
	// may be tried again at once, so its two notices pass too (review LOW:
	// with two an hour, a cancelled leave kept the member from leaving for
	// an hour). A fifth inside the interval is refused.
	if _, err := f.post(ctx, f.shared, f.member, "leave1", notice); err != nil {
		t.Fatalf("leave notice replay: %v", err)
	}
	if _, err := f.post(ctx, f.shared, f.member, "leave2", notice); err != nil {
		t.Fatalf("second notice: %v", err)
	}
	if _, err := f.post(ctx, f.shared, f.member, "retry1", notice); err != nil {
		t.Fatalf("the retried leave's notice: %v", err)
	}
	if _, err := f.post(ctx, f.shared, f.member, "retry2", notice); err != nil {
		t.Fatalf("the retried leave's signed notice: %v", err)
	}
	_, err := f.post(ctx, f.shared, f.member, "leave2b", notice)
	var limited LeaveNoticeLimitedError
	if !errors.Is(err, ErrLeaveNoticeLimited) || !errors.As(err, &limited) || limited.Wait <= 0 || limited.Wait > LeaveNoticeInterval {
		t.Fatalf("fifth notice: %v wait=%v", err, limited.Wait)
	}
	// The wait runs from the oldest notice in the window.
	if _, err := f.store.db.ExecContext(ctx, `UPDATE memberships SET created_at = ? WHERE conversation_id = ? AND account_id = ?`, formatTime(time.Now().Add(-2*LeaveNoticeInterval)), f.shared, f.member.Account.ID); err != nil {
		t.Fatal(err)
	}
	if _, err := f.store.db.ExecContext(ctx, `UPDATE message_envelopes SET created_at = ? WHERE sender_account_id = ? AND idempotency_key = ?`, formatTime(time.Now().Add(-3*LeaveNoticeInterval/4)), f.member.Account.ID, "leave1"); err != nil {
		t.Fatal(err)
	}
	_, err = f.post(ctx, f.shared, f.member, "leave2c", notice)
	if !errors.As(err, &limited) || limited.Wait < LeaveNoticeInterval/4-time.Minute || limited.Wait > LeaveNoticeInterval/4+time.Minute {
		t.Fatalf("wait from the oldest: %v wait=%v", err, limited.Wait)
	}
	// Once the interval is over, another is allowed.
	if _, err := f.store.db.ExecContext(ctx, `UPDATE message_envelopes SET created_at = ? WHERE sender_account_id = ?`, formatTime(time.Now().Add(-2*LeaveNoticeInterval)), f.member.Account.ID); err != nil {
		t.Fatal(err)
	}
	if _, err := f.post(ctx, f.shared, f.member, "leave3", notice); err != nil {
		t.Fatalf("notice after the interval: %v", err)
	}
}

func TestLeaveNoticeMarkIsNarrow(t *testing.T) {
	ctx := context.Background()
	f := newLayoutFixture(t, ctx)
	base := f.metadata(f.announcement.ID, 1)
	for _, value := range []interface{}{false, 1, "true", map[string]interface{}{}} {
		if _, err := f.post(ctx, f.shared, f.member, "bad", leaveMetadata(base, value)); !errors.Is(err, ErrInvalidChannelRoute) {
			t.Fatalf("mark %v: %v", value, err)
		}
	}
	// A repeated key is refused: with an epoch by the epoch rule (review
	// L2), which runs first, and without one by the mark's own rule.
	repeated := json.RawMessage(`{"protocol_version":1,"mls_epoch":1,"channel_id":"` + f.announcement.ID + `","community_layout_generation":1,"c4_leave":true,"c4_leave":true}`)
	if _, err := f.post(ctx, f.shared, f.member, "rep", repeated); !errors.Is(err, ErrInvalidEpochMetadata) {
		t.Fatalf("repeated mark with an epoch: %v", err)
	}
	repeated = json.RawMessage(`{"protocol_version":1,"channel_id":"` + f.announcement.ID + `","community_layout_generation":1,"c4_leave":true,"c4_leave":true}`)
	if _, err := f.post(ctx, f.shared, f.member, "rep2", repeated); !errors.Is(err, ErrInvalidChannelRoute) {
		t.Fatalf("repeated mark: %v", err)
	}
	// Nothing rides along: no franking commitment, no reply or thread.
	marked := leaveMetadata(base, true)
	for name, envelope := range map[string]domain.MessageEnvelope{
		"franked": {FrankCommit: []byte("c")},
		"thread":  {ThreadRootID: func() *string { s := "msg_x"; return &s }()},
	} {
		envelope.ConversationID = f.shared
		envelope.SenderAccountID = f.member.Account.ID
		envelope.SenderDeviceID = f.member.Device.ID
		envelope.IdempotencyKey = "k_" + name
		envelope.Ciphertext = []byte("x")
		envelope.CryptoProtocol = "mls-openmls-todo"
		envelope.CryptoMetadata = marked
		if _, _, err := f.store.SaveMessageEnvelope(ctx, envelope); !errors.Is(err, ErrInvalidInput) {
			t.Fatalf("%s: %v", name, err)
		}
	}
	// A private channel's group carries no record: no leave notice there.
	if _, err := f.post(ctx, f.privateConv, f.owner, "priv", leaveMetadata(json.RawMessage(`{"protocol_version":1}`), true)); !errors.Is(err, ErrInvalidInput) {
		t.Fatalf("private channel group: %v", err)
	}
}

func TestLeaveNoticeInAnAdminsOnlyGroupAndNotInADM(t *testing.T) {
	ctx := context.Background()
	store, _ := newTestStore(t, ctx)
	defer store.Close()
	owner := createTestOwner(t, ctx, store)
	invite, err := store.CreateInvite(ctx, owner.Account.ID, 1, nil)
	if err != nil {
		t.Fatal(err)
	}
	moderator := registerTestMember(t, ctx, store, invite.Code, "moderator")
	group, err := store.CreateConversation(ctx, CreateConversationInput{Kind: "group", CreatedBy: owner.Account.ID})
	if err != nil {
		t.Fatal(err)
	}
	if err := store.AddConversationMember(ctx, group.ID, moderator.Account.ID, domain.RoleModerator); err != nil {
		t.Fatal(err)
	}
	if _, _, err := store.SetConversationPostingPolicy(ctx, group.ID, owner.Account.ID, PostingPolicyAdmins); err != nil {
		t.Fatal(err)
	}
	post := func(conversationID, key string, metadata json.RawMessage) error {
		_, _, err := store.SaveMessageEnvelope(ctx, domain.MessageEnvelope{
			ConversationID: conversationID, SenderAccountID: moderator.Account.ID, SenderDeviceID: moderator.Device.ID,
			IdempotencyKey: key, Ciphertext: []byte("x"), CryptoProtocol: "mls-openmls-todo", CryptoMetadata: metadata,
		})
		return err
	}
	if err := post(group.ID, "m1", json.RawMessage(`{"protocol_version":1}`)); !errors.Is(err, ErrPostingRestricted) {
		t.Fatalf("moderator post in admins-only group: %v", err)
	}
	if err := post(group.ID, "m2", json.RawMessage(`{"protocol_version":1,"c4_leave":true}`)); err != nil {
		t.Fatalf("moderator leave notice: %v", err)
	}
	dm, err := store.CreateConversation(ctx, CreateConversationInput{Kind: "dm", CreatedBy: owner.Account.ID, MemberAccountIDs: []string{moderator.Account.ID}})
	if err != nil {
		t.Fatal(err)
	}
	if err := post(dm.ID, "d1", json.RawMessage(`{"protocol_version":1,"c4_leave":true}`)); !errors.Is(err, ErrInvalidInput) {
		t.Fatalf("dm leave notice: %v", err)
	}
}

// postLive posts as the message route does, with its sync event.
func (f layoutFixture) postLive(ctx context.Context, conversationID string, who AccountDevice, key string, metadata json.RawMessage) error {
	_, _, _, err := f.store.SaveMessageEnvelopeWithSyncEvent(ctx, domain.MessageEnvelope{
		ConversationID: conversationID, SenderAccountID: who.Account.ID, SenderDeviceID: who.Device.ID,
		IdempotencyKey: key, Ciphertext: []byte("x"), CryptoProtocol: "mls-openmls-todo", CryptoMetadata: metadata,
	})
	return err
}

// commitFrom stores a commit of who in conversationID the way the bundle
// route does (insertMLSMessage), without a group's roster.
func commitFrom(t *testing.T, ctx context.Context, store *Store, conversationID string, accountID, deviceID, key string) {
	t.Helper()
	tx, err := store.db.BeginTx(ctx, nil)
	if err != nil {
		t.Fatal(err)
	}
	defer tx.Rollback()
	if _, err := insertMLSMessage(ctx, tx, mlsMessageRow{
		conversationID: conversationID, senderAccountID: accountID, senderDeviceID: deviceID,
		kind: "commit", payload: []byte("commit"), idempotencyKey: key, createdAt: time.Now().UTC(),
	}); err != nil {
		t.Fatal(err)
	}
	if err := tx.Commit(); err != nil {
		t.Fatal(err)
	}
}

// secondDevice gives an account another device row.
func secondDevice(t *testing.T, ctx context.Context, store *Store, accountID string) string {
	t.Helper()
	id, err := domain.NewID("dev")
	if err != nil {
		t.Fatal(err)
	}
	if _, err := store.db.ExecContext(ctx, `INSERT INTO devices(id, account_id, name, key_package, created_at) VALUES(?, ?, 'second', X'01', ?)`, id, accountID, nowString()); err != nil {
		t.Fatal(err)
	}
	return id
}

func leaveGroup(t *testing.T, ctx context.Context, f layoutFixture, members ...AccountDevice) domain.Conversation {
	t.Helper()
	group, err := f.store.CreateConversation(ctx, CreateConversationInput{Kind: "group", CreatedBy: f.owner.Account.ID})
	if err != nil {
		t.Fatal(err)
	}
	for _, member := range members {
		if err := f.store.AddConversationMember(ctx, group.ID, member.Account.ID, domain.RoleAdmin); err != nil {
			t.Fatal(err)
		}
	}
	return group
}

// A commit of the leaver's other device between its notice and its leave
// makes every member drop the proof, so the leave is refused until the notice
// is sent again. Nothing of a refused leave is kept.
func TestLeaveIsRefusedWhenTheAccountCommittedAfterItsNotice(t *testing.T) {
	ctx := context.Background()
	f := newLayoutFixture(t, ctx)
	group := leaveGroup(t, ctx, f, f.member, f.outsider)
	other := secondDevice(t, ctx, f.store, f.member.Account.ID)
	member := f.member
	notice := leaveMetadata(nil, true)
	leave := func(key string) error {
		_, err := f.store.LeaveConversation(ctx, group.ID, member.Account.ID, LeaveNotice{DeviceID: member.Device.ID, IdempotencyKey: key})
		return err
	}
	// The account's own commit before the notice, and another member's after
	// it, void nothing.
	commitFrom(t, ctx, f.store, group.ID, member.Account.ID, other, "before")
	if err := f.postLive(ctx, group.ID, member, "leave1", notice); err != nil {
		t.Fatal(err)
	}
	commitFrom(t, ctx, f.store, group.ID, f.outsider.Account.ID, f.outsider.Device.ID, "theirs")
	commitFrom(t, ctx, f.store, group.ID, member.Account.ID, other, "between")
	before := memberCount(t, ctx, f.store, group.ID)
	if err := leave("leave1"); !errors.Is(err, ErrLeaveNoticeStale) {
		t.Fatalf("leave after the other device's commit: %v", err)
	}
	if got := memberCount(t, ctx, f.store, group.ID); got != before {
		t.Fatalf("a refused leave changed the members: %d, had %d", got, before)
	}
	// The repeated notice proves it again; the old one still does not.
	if err := f.postLive(ctx, group.ID, member, "leave2", notice); err != nil {
		t.Fatal(err)
	}
	if err := leave("leave1"); !errors.Is(err, ErrLeaveNoticeStale) {
		t.Fatalf("leave with the old notice: %v", err)
	}
	if err := leave("leave2"); err != nil {
		t.Fatalf("leave with the repeated notice: %v", err)
	}
	if got := memberCount(t, ctx, f.store, group.ID); got != before-1 {
		t.Fatalf("members after the leave = %d, want %d", got, before-1)
	}
}

// Only this device's own leave notice in this conversation counts, and an
// app that names none leaves as before.
func TestLeaveNoticeMustBeTheLeaversOwn(t *testing.T) {
	ctx := context.Background()
	f := newLayoutFixture(t, ctx)
	group := leaveGroup(t, ctx, f, f.member, f.outsider)
	elsewhere := leaveGroup(t, ctx, f, f.member)
	notice := leaveMetadata(nil, true)
	for _, post := range []struct {
		conversation, key string
		who               AccountDevice
		metadata          json.RawMessage
	}{
		{group.ID, "plain", f.member, json.RawMessage(`{}`)},
		{group.ID, "theirs", f.outsider, notice},
		{elsewhere.ID, "elsewhere", f.member, notice},
	} {
		if err := f.postLive(ctx, post.conversation, post.who, post.key, post.metadata); err != nil {
			t.Fatal(err)
		}
	}
	for _, named := range []LeaveNotice{
		{DeviceID: f.member.Device.ID, IdempotencyKey: "unknown"},
		{DeviceID: f.member.Device.ID, IdempotencyKey: "plain"},
		{DeviceID: f.member.Device.ID, IdempotencyKey: "theirs"},
		{DeviceID: f.outsider.Device.ID, IdempotencyKey: "theirs"},
		{DeviceID: f.member.Device.ID, IdempotencyKey: "elsewhere"},
	} {
		if _, err := f.store.LeaveConversation(ctx, group.ID, f.member.Account.ID, named); !errors.Is(err, ErrLeaveNoticeStale) {
			t.Fatalf("leave naming %q: %v", named.IdempotencyKey, err)
		}
	}
	if _, err := f.store.LeaveConversation(ctx, group.ID, f.member.Account.ID, LeaveNotice{}); err != nil {
		t.Fatalf("leave without a notice: %v", err)
	}
}

// The same for a community, whose notice is sent in the shared group.
func TestCommunityLeaveChecksTheNoticeInTheSharedGroup(t *testing.T) {
	ctx := context.Background()
	f := newLayoutFixture(t, ctx)
	other := secondDevice(t, ctx, f.store, f.member.Account.ID)
	notice := leaveMetadata(f.metadata(f.open.ID, 1), true)
	leave := func(key string) error {
		_, err := f.store.LeaveCommunity(ctx, f.community.ID, f.member.Account.ID, LeaveNotice{DeviceID: f.member.Device.ID, IdempotencyKey: key})
		return err
	}
	if err := f.postLive(ctx, f.shared, f.member, "leave1", notice); err != nil {
		t.Fatal(err)
	}
	commitFrom(t, ctx, f.store, f.shared, f.member.Account.ID, other, "between")
	before := memberCount(t, ctx, f.store, f.shared)
	if err := leave("leave1"); !errors.Is(err, ErrLeaveNoticeStale) {
		t.Fatalf("leave after the other device's commit: %v", err)
	}
	if got := memberCount(t, ctx, f.store, f.shared); got != before {
		t.Fatalf("a refused leave changed the members: %d, had %d", got, before)
	}
	if err := f.postLive(ctx, f.shared, f.member, "leave2", notice); err != nil {
		t.Fatal(err)
	}
	if err := leave("leave2"); err != nil {
		t.Fatalf("leave with the repeated notice: %v", err)
	}
}
