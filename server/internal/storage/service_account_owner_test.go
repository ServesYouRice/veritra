package storage

import (
	"context"
	"errors"
	"fmt"
	"sort"
	"strings"
	"testing"
	"time"

	"private-messenger/server/internal/auth"
	"private-messenger/server/internal/domain"
)

// The cap of ServiceChallengesPerDevice is a backstop: the issue rate keeps
// a device far below it, and a challenge never outlives the window the rate
// counts over. If the cap is ever reached all the same, the oldest goes.
func TestServiceChallengeCapIsUnreachable(t *testing.T) {
	if ServiceChallengeLifetime > serviceChallengeIssueWindow {
		t.Fatalf("a challenge (%v) outlives the issue window (%v)", ServiceChallengeLifetime, serviceChallengeIssueWindow)
	}
	if ServiceChallengeIssuesPerMinute >= ServiceChallengesPerDevice {
		t.Fatalf("issue rate %d reaches the cap %d", ServiceChallengeIssuesPerMinute, ServiceChallengesPerDevice)
	}
	ctx := context.Background()
	store, _ := newTestStore(t, ctx)
	defer store.Close()
	owner := createTestOwner(t, ctx, store)
	bot := createTestServiceAccount(t, ctx, store, owner.Account.ID, "bot")
	// Rows the rate no longer counts but that have not expired: only a
	// damaged clock or table holds these.
	old := time.Now().UTC().Add(-2 * serviceChallengeIssueWindow)
	expires := formatTime(time.Now().UTC().Add(time.Hour))
	for i := 0; i < ServiceChallengesPerDevice; i++ {
		if _, err := store.db.ExecContext(ctx, `INSERT INTO service_auth_challenges(id, device_id, challenge, created_at, expires_at) VALUES(?, ?, zeroblob(32), ?, ?)`,
			fmt.Sprintf("svcch_old_%03d", i), bot.Device.ID, formatTime(old.Add(time.Duration(i)*time.Millisecond)), expires); err != nil {
			t.Fatal(err)
		}
	}
	fresh, err := store.IssueServiceChallenge(ctx, bot.Device.ID)
	if err != nil {
		t.Fatal(err)
	}
	var stored int
	var oldest bool
	if err := store.db.QueryRowContext(ctx, `SELECT COUNT(*), COALESCE(SUM(id = 'svcch_old_000'), 0) FROM service_auth_challenges WHERE device_id = ?`, bot.Device.ID).Scan(&stored, &oldest); err != nil {
		t.Fatal(err)
	}
	if stored != ServiceChallengesPerDevice || oldest {
		t.Fatalf("stored %d (oldest kept %v), want %d without the oldest", stored, oldest, ServiceChallengesPerDevice)
	}
	if _, err := store.ConsumeServiceChallenge(ctx, fresh.ID, bot.Device.ID); err != nil {
		t.Fatalf("fresh challenge: %v", err)
	}
}

// Deleting a person who owns service accounts ends them in the same
// transaction: each live bot device is revoked as a device revocation
// revokes it (sessions, challenges, event, the group's MLS revocation), each
// bot is suspended, and the owner's unused codes go.
func TestDeletingAnOwnerEndsItsServiceAccounts(t *testing.T) {
	ctx := context.Background()
	store, _ := newTestStore(t, ctx)
	defer store.Close()
	owner := createTestOwner(t, ctx, store)
	adminInvite, err := store.CreateInvite(ctx, owner.Account.ID, 1, nil)
	if err != nil {
		t.Fatal(err)
	}
	admin := registerTestMember(t, ctx, store, adminInvite.Code, "admin")
	if _, err := store.db.ExecContext(ctx, `UPDATE accounts SET role = 'admin' WHERE id = ?`, admin.Account.ID); err != nil {
		t.Fatal(err)
	}
	bobInvite, err := store.CreateInvite(ctx, owner.Account.ID, 1, nil)
	if err != nil {
		t.Fatal(err)
	}
	bob := registerTestMember(t, ctx, store, bobInvite.Code, "bob")
	bot := createTestServiceAccount(t, ctx, store, admin.Account.ID, "bot")
	idle := createTestServiceAccount(t, ctx, store, admin.Account.ID, "idlebot")
	if err := store.SetServiceAccountStatus(ctx, idle.Account.ID, "suspended", AuditEvent{Type: "service_account.status_updated"}, admin.Account.ID); err != nil {
		t.Fatal(err)
	}
	ownersBot := createTestServiceAccount(t, ctx, store, owner.Account.ID, "ownersbot")
	if _, err := store.CreateServiceEnrollmentCode(ctx, admin.Account.ID, "pendingbot", 0); err != nil {
		t.Fatal(err)
	}

	conversation, err := store.CreateConversation(ctx, CreateConversationInput{Kind: "group", CreatedBy: admin.Account.ID,
		MemberAccountIDs: []string{bob.Account.ID, bot.Account.ID}})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := store.CreateMLSCommitBundle(ctx, MLSCommitBundleInput{
		ConversationID: conversation.ID, SenderAccountID: admin.Account.ID, SenderDeviceID: admin.Device.ID,
		Epoch: 0, IdempotencyKey: "genesis", Commit: []byte("commit-0"), Welcome: []byte("welcome-0"),
		Added: []MLSDeviceRef{
			{AccountID: bob.Account.ID, DeviceID: bob.Device.ID},
			{AccountID: bot.Account.ID, DeviceID: bot.Device.ID},
		},
	}); err != nil {
		t.Fatal(err)
	}
	_, tokenHash, err := auth.NewToken()
	if err != nil {
		t.Fatal(err)
	}
	if _, err := store.CreateServiceSession(ctx, tokenHash, bot.Account.ID, bot.Device.ID, []string{domain.ScopeSync}); err != nil {
		t.Fatal(err)
	}
	challenge, err := store.IssueServiceChallenge(ctx, bot.Device.ID)
	if err != nil {
		t.Fatal(err)
	}

	deletion, err := store.DeleteAccountWithOwnedServices(ctx, admin.Account.ID)
	if err != nil {
		t.Fatal(err)
	}
	wantIDs := []string{bot.Account.ID, idle.Account.ID}
	sort.Strings(wantIDs)
	if strings.Join(deletion.ServiceAccountIDs, ",") != strings.Join(wantIDs, ",") {
		t.Fatalf("service accounts ended %v, want %v", deletion.ServiceAccountIDs, wantIDs)
	}
	if len(deletion.ServiceRevocations) != 2 {
		t.Fatalf("service revocations %+v, want the two bots' devices", deletion.ServiceRevocations)
	}
	var botRevocation ServiceDeviceRevocation
	for _, revoked := range deletion.ServiceRevocations {
		if revoked.DeviceID == bot.Device.ID {
			botRevocation = revoked
		}
	}
	if botRevocation.AccountID != bot.Account.ID || botRevocation.EventID <= 0 ||
		len(botRevocation.MLSRevocations) != 1 || botRevocation.MLSRevocations[0].ConversationID != conversation.ID {
		t.Fatalf("bot device revocation %+v", botRevocation)
	}

	for _, device := range []string{bot.Device.ID, idle.Device.ID} {
		var revoked bool
		if err := store.db.QueryRowContext(ctx, `SELECT revoked_at IS NOT NULL FROM devices WHERE id = ?`, device).Scan(&revoked); err != nil || !revoked {
			t.Fatalf("bot device %s revoked = %v (err %v)", device, revoked, err)
		}
	}
	for _, account := range []string{bot.Account.ID, idle.Account.ID} {
		var status string
		if err := store.db.QueryRowContext(ctx, `SELECT status FROM accounts WHERE id = ?`, account).Scan(&status); err != nil || status != "suspended" {
			t.Fatalf("bot %s status = %q (err %v)", account, status, err)
		}
	}
	// The group's remaining person commits the removal; the deleted
	// owner's device neither coordinates nor confirms it.
	var coordinator string
	if err := store.db.QueryRowContext(ctx, `SELECT coordinator_device_id FROM mls_revocations WHERE conversation_id = ? AND revoked_device_id = ? AND state = 'pending'`,
		conversation.ID, bot.Device.ID).Scan(&coordinator); err != nil || coordinator != bob.Device.ID {
		t.Fatalf("bot revocation coordinator %q (err %v), want %q", coordinator, err, bob.Device.ID)
	}
	var waitsOnAdmin bool
	if err := store.db.QueryRowContext(ctx, `SELECT EXISTS(SELECT 1 FROM mls_revocation_required_devices WHERE revoked_device_id = ? AND device_id = ?)`,
		bot.Device.ID, admin.Device.ID).Scan(&waitsOnAdmin); err != nil || waitsOnAdmin {
		t.Fatalf("bot revocation waits on the deleted owner: %v (err %v)", waitsOnAdmin, err)
	}
	var events int
	if err := store.db.QueryRowContext(ctx, `SELECT COUNT(*) FROM sync_events WHERE event_type = 'device.revoked' AND account_id = ? AND payload_json LIKE ?`,
		bot.Account.ID, "%"+bot.Device.ID+"%").Scan(&events); err != nil || events != 1 {
		t.Fatalf("device.revoked events for the bot = %d (err %v)", events, err)
	}

	// Its token, its challenge and any new sign-in are refused, even if an
	// admin reactivates the account.
	if _, _, err := store.SessionPrincipal(ctx, tokenHash); !errors.Is(err, ErrUnauthorized) {
		t.Fatalf("bot token after the owner's deletion: err = %v", err)
	}
	if _, err := store.ConsumeServiceChallenge(ctx, challenge.ID, bot.Device.ID); !errors.Is(err, ErrUnauthorized) {
		t.Fatalf("bot challenge after the owner's deletion: err = %v", err)
	}
	if err := store.SetServiceAccountStatus(ctx, bot.Account.ID, "active", AuditEvent{Type: "service_account.status_updated"}, owner.Account.ID); err != nil {
		t.Fatal(err)
	}
	if _, err := store.IssueServiceChallenge(ctx, bot.Device.ID); !errors.Is(err, ErrNotFound) {
		t.Fatalf("challenge for a deleted owner's bot: err = %v", err)
	}
	if _, err := store.CreateServiceSession(ctx, "h", bot.Account.ID, bot.Device.ID, []string{domain.ScopeSync}); !errors.Is(err, ErrUnauthorized) {
		t.Fatalf("session for a deleted owner's bot: err = %v", err)
	}

	// Audit: ids only, under the deleted owner.
	var revokedAudits int
	if err := store.db.QueryRowContext(ctx, `SELECT COUNT(*) FROM audit_events WHERE event_type = 'service_account.revoked' AND actor_account_id = ?`, admin.Account.ID).Scan(&revokedAudits); err != nil || revokedAudits != 4 {
		t.Fatalf("service_account.revoked audit rows = %d (err %v), want a device and an account row per bot", revokedAudits, err)
	}
	var leaked int
	if err := store.db.QueryRowContext(ctx, `SELECT COUNT(*) FROM audit_events WHERE event_type = 'service_account.revoked' AND metadata_json LIKE '%bot%'`).Scan(&leaked); err != nil || leaked != 0 {
		t.Fatalf("audit rows carry more than ids: %d (err %v)", leaked, err)
	}
	// The pending code is gone and its username free again.
	if _, err := store.CreateServiceEnrollmentCode(ctx, owner.Account.ID, "pendingbot", 0); err != nil {
		t.Fatalf("username of the deleted owner's unused code: %v", err)
	}
	// Another owner's bot is untouched.
	if _, err := store.IssueServiceChallenge(ctx, ownersBot.Device.ID); err != nil {
		t.Fatalf("another owner's bot: %v", err)
	}
}

// A suspension reports the service accounts the suspended person owns, so
// the caller can close their sockets.
func TestSuspendingAnOwnerReportsItsServiceAccounts(t *testing.T) {
	ctx := context.Background()
	store, _ := newTestStore(t, ctx)
	defer store.Close()
	owner := createTestOwner(t, ctx, store)
	invite, err := store.CreateInvite(ctx, owner.Account.ID, 1, nil)
	if err != nil {
		t.Fatal(err)
	}
	admin := registerTestMember(t, ctx, store, invite.Code, "admin")
	if _, err := store.db.ExecContext(ctx, `UPDATE accounts SET role = 'admin' WHERE id = ?`, admin.Account.ID); err != nil {
		t.Fatal(err)
	}
	bot := createTestServiceAccount(t, ctx, store, admin.Account.ID, "bot")
	createTestServiceAccount(t, ctx, store, owner.Account.ID, "ownersbot")
	owned, err := store.SetAccountStatus(ctx, owner.Account.ID, admin.Account.ID, "suspended", AuditEvent{Type: "account.status.updated"})
	if err != nil {
		t.Fatal(err)
	}
	if len(owned) != 1 || owned[0] != bot.Account.ID {
		t.Fatalf("owned service accounts %v, want [%s]", owned, bot.Account.ID)
	}
	if _, err := store.IssueServiceChallenge(ctx, bot.Device.ID); !errors.Is(err, ErrNotFound) {
		t.Fatalf("challenge for a suspended owner's bot: err = %v", err)
	}
}
