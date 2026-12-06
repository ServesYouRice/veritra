package storage

import (
	"bytes"
	"context"
	"errors"
	"strings"
	"testing"
	"time"

	"private-messenger/server/internal/auth"
	"private-messenger/server/internal/domain"
)

// createTestServiceAccount enrols a service account owned by owner through
// the store (the HTTP layer checks the enrollment proof).
func createTestServiceAccount(t *testing.T, ctx context.Context, store *Store, ownerAccountID, username string) AccountDevice {
	t.Helper()
	code, err := store.CreateServiceEnrollmentCode(ctx, ownerAccountID, username, 0)
	if err != nil {
		t.Fatalf("service enrollment code: %v", err)
	}
	reservation, err := store.ReserveServiceEnrollment(ctx, code.Code)
	if err != nil {
		t.Fatalf("reserve service enrollment: %v", err)
	}
	created, err := store.RegisterServiceAccount(ctx, RegisterServiceInput{
		EnrollmentReservationID: reservation.ID, EnrollmentCode: code.Code,
		DeviceName: username + " host", KeyPackage: []byte(username + "-key-package"),
		SigningKey: bytes.Repeat([]byte{7}, 32),
	})
	if err != nil {
		t.Fatalf("register service account: %v", err)
	}
	return created
}

func TestServiceEnrollmentCodeIsOneUseAndBoundToItsUsername(t *testing.T) {
	ctx := context.Background()
	store, _ := newTestStore(t, ctx)
	defer store.Close()
	owner := createTestOwner(t, ctx, store)

	if _, err := store.CreateServiceEnrollmentCode(ctx, owner.Account.ID, "owner", 0); !errors.Is(err, ErrUsernameTaken) {
		t.Fatalf("code for a taken username: err = %v", err)
	}
	if _, err := store.CreateServiceEnrollmentCode(ctx, owner.Account.ID, "alerts", ServiceEnrollmentMaxLifetime+time.Second); !errors.Is(err, ErrInvalidInput) {
		t.Fatalf("code past seven days: err = %v", err)
	}
	code, err := store.CreateServiceEnrollmentCode(ctx, owner.Account.ID, "Alerts", 0)
	if err != nil {
		t.Fatal(err)
	}
	if got := code.ExpiresAt.Sub(time.Now()); got > ServiceEnrollmentDefaultLifetime || got < ServiceEnrollmentDefaultLifetime-time.Minute {
		t.Fatalf("default lifetime %v", got)
	}
	if _, err := store.CreateServiceEnrollmentCode(ctx, owner.Account.ID, "alerts", 0); !errors.Is(err, ErrUsernameTaken) {
		t.Fatalf("second live code for one username: err = %v", err)
	}
	// Only the hash is stored.
	var stored int
	if err := store.db.QueryRowContext(ctx, `SELECT COUNT(*) FROM service_enrollment_codes WHERE code_hash = ? AND code_hash <> ?`, inviteCodeHash(code.Code), code.Code).Scan(&stored); err != nil || stored != 1 {
		t.Fatalf("stored hash rows = %d, err = %v", stored, err)
	}

	reservation, err := store.ReserveServiceEnrollment(ctx, code.Code)
	if err != nil {
		t.Fatal(err)
	}
	if reservation.Kind != "service" {
		t.Fatalf("reservation kind %q", reservation.Kind)
	}
	// A registration reservation cannot be used with a service code.
	invite, err := store.CreateInvite(ctx, owner.Account.ID, 1, nil)
	if err != nil {
		t.Fatal(err)
	}
	other, err := store.ReserveRegistrationEnrollment(ctx, invite.Code)
	if err != nil {
		t.Fatal(err)
	}
	input := RegisterServiceInput{EnrollmentReservationID: other.ID, EnrollmentCode: code.Code, DeviceName: "host", KeyPackage: []byte("kp"), SigningKey: bytes.Repeat([]byte{7}, 32)}
	if _, err := store.RegisterServiceAccount(ctx, input); !errors.Is(err, ErrEnrollmentInvalid) {
		t.Fatalf("register with a register reservation: err = %v", err)
	}
	input.EnrollmentReservationID = reservation.ID
	created, err := store.RegisterServiceAccount(ctx, input)
	if err != nil {
		t.Fatal(err)
	}
	if created.Account.Kind != domain.AccountKindService || created.Account.OwnerAccountID != owner.Account.ID || created.Account.Username != "alerts" || created.Account.Role != domain.RoleMember {
		t.Fatalf("created account %+v", created.Account)
	}
	var passwordHash string
	var secret, kind, ownerID *string
	if err := store.db.QueryRowContext(ctx, `SELECT a.password_hash, d.auth_secret_hash, a.kind, a.owner_account_id FROM accounts a JOIN devices d ON d.account_id = a.id WHERE a.id = ?`, created.Account.ID).Scan(&passwordHash, &secret, &kind, &ownerID); err != nil {
		t.Fatal(err)
	}
	if passwordHash != servicePasswordMarker || secret != nil || *kind != "service" || *ownerID != owner.Account.ID {
		t.Fatalf("stored service account: hash=%q secret=%v kind=%v owner=%v", passwordHash, secret, *kind, *ownerID)
	}
	var sessions int
	if err := store.db.QueryRowContext(ctx, `SELECT COUNT(*) FROM sessions WHERE account_id = ?`, created.Account.ID).Scan(&sessions); err != nil || sessions != 0 {
		t.Fatalf("registration made %d sessions (err %v)", sessions, err)
	}
	if _, err := store.ReserveServiceEnrollment(ctx, code.Code); !errors.Is(err, ErrServiceEnrollmentInvalid) {
		t.Fatalf("used code reserved again: err = %v", err)
	}
	if _, err := store.CreateServiceEnrollmentCode(ctx, owner.Account.ID, "alerts", 0); !errors.Is(err, ErrUsernameTaken) {
		t.Fatalf("code for the enrolled bot's username: err = %v", err)
	}

	// Password login, reauthentication and recovery never find a service
	// account.
	if _, err := store.LoginRecord(ctx, "alerts", created.Device.ID); !errors.Is(err, ErrUnauthorized) {
		t.Fatalf("login record for a service account: err = %v", err)
	}
	if _, _, err := store.ReauthenticationRecord(ctx, created.Account.ID, created.Device.ID); !errors.Is(err, ErrUnauthorized) {
		t.Fatalf("reauthentication record for a service account: err = %v", err)
	}
	if _, err := store.RecoveryClaimRecord(ctx, created.Account.ID); !errors.Is(err, ErrUnauthorized) {
		t.Fatalf("recovery claim record for a service account: err = %v", err)
	}
	recovery, err := store.ReserveRecoveryEnrollment(ctx, "alerts")
	if err != nil {
		t.Fatal(err)
	}
	if recovery.AccountID == created.Account.ID {
		t.Fatal("recovery reservation names the service account")
	}
	if _, err := store.PasskeyDeviceByID(ctx, created.Device.ID); !errors.Is(err, ErrUnauthorized) {
		t.Fatalf("passkey device lookup for a service device: err = %v", err)
	}
}

func TestServiceEnrollmentNeedsAnOwnerOrAdmin(t *testing.T) {
	ctx := context.Background()
	store, _ := newTestStore(t, ctx)
	defer store.Close()
	owner := createTestOwner(t, ctx, store)
	invite, err := store.CreateInvite(ctx, owner.Account.ID, 1, nil)
	if err != nil {
		t.Fatal(err)
	}
	member := registerTestMember(t, ctx, store, invite.Code, "member")
	if _, err := store.CreateServiceEnrollmentCode(ctx, member.Account.ID, "bot", 0); !errors.Is(err, ErrForbidden) {
		t.Fatalf("member made a code: err = %v", err)
	}
	bot := createTestServiceAccount(t, ctx, store, owner.Account.ID, "bot")
	if _, err := store.CreateServiceEnrollmentCode(ctx, bot.Account.ID, "bot2", 0); !errors.Is(err, ErrForbidden) {
		t.Fatalf("service account made a code: err = %v", err)
	}
}

func TestServiceAccountSchemaRules(t *testing.T) {
	ctx := context.Background()
	store, _ := newTestStore(t, ctx)
	defer store.Close()
	owner := createTestOwner(t, ctx, store)
	bot := createTestServiceAccount(t, ctx, store, owner.Account.ID, "bot")
	now := nowString()
	for name, statement := range map[string]string{
		"service without owner": `INSERT INTO accounts(id, username, password_hash, role, status, created_at, kind) VALUES('acct_x1', 'x1', '!', 'member', 'active', '` + now + `', 'service')`,
		"person with owner":     `INSERT INTO accounts(id, username, password_hash, role, status, created_at, owner_account_id) VALUES('acct_x2', 'x2', '!', 'member', 'active', '` + now + `', '` + owner.Account.ID + `')`,
		"service admin":         `INSERT INTO accounts(id, username, password_hash, role, status, created_at, kind, owner_account_id) VALUES('acct_x3', 'x3', '!', 'admin', 'active', '` + now + `', 'service', '` + owner.Account.ID + `')`,
		"unknown kind":          `INSERT INTO accounts(id, username, password_hash, role, status, created_at, kind) VALUES('acct_x4', 'x4', '!', 'member', 'active', '` + now + `', 'robot')`,
		"kind changed":          `UPDATE accounts SET kind = 'person', owner_account_id = NULL WHERE id = '` + bot.Account.ID + `'`,
		"owner changed":         `UPDATE accounts SET owner_account_id = '` + bot.Account.ID + `' WHERE id = '` + bot.Account.ID + `'`,
		"promoted":              `UPDATE accounts SET role = 'admin' WHERE id = '` + bot.Account.ID + `'`,
	} {
		if _, err := store.db.ExecContext(ctx, statement); err == nil {
			t.Errorf("%s: accepted", name)
		}
	}
}

func TestServiceAccountsStayOutOfDMsCommunitiesAndAdminRoles(t *testing.T) {
	ctx := context.Background()
	store, _ := newTestStore(t, ctx)
	defer store.Close()
	owner := createTestOwner(t, ctx, store)
	invite, err := store.CreateInvite(ctx, owner.Account.ID, 2, nil)
	if err != nil {
		t.Fatal(err)
	}
	mod := registerTestMember(t, ctx, store, invite.Code, "moddy")
	peer := registerTestMember(t, ctx, store, invite.Code, "peer")
	bot := createTestServiceAccount(t, ctx, store, owner.Account.ID, "bot")

	if _, err := store.CreateConversation(ctx, CreateConversationInput{Kind: "dm", CreatedBy: owner.Account.ID, MemberAccountIDs: []string{bot.Account.ID}}); !errors.Is(err, ErrServiceAccountNotAllowed) {
		t.Fatalf("DM with a bot: err = %v", err)
	}
	group, err := store.CreateConversation(ctx, CreateConversationInput{Kind: "group", CreatedBy: owner.Account.ID, MemberAccountIDs: []string{mod.Account.ID}})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := store.ManageConversationMember(ctx, group.ID, owner.Account.ID, mod.Account.ID, domain.RoleModerator); err != nil {
		t.Fatal(err)
	}
	if _, err := store.ManageConversationMember(ctx, group.ID, mod.Account.ID, bot.Account.ID, domain.RoleMember); !errors.Is(err, ErrForbidden) {
		t.Fatalf("moderator added a bot: err = %v", err)
	}
	if _, err := store.ManageConversationMember(ctx, group.ID, owner.Account.ID, bot.Account.ID, domain.RoleAdmin); !errors.Is(err, ErrServiceAccountNotAllowed) {
		t.Fatalf("bot added as admin: err = %v", err)
	}
	if _, err := store.ManageConversationMember(ctx, group.ID, owner.Account.ID, bot.Account.ID, domain.RoleMember); err != nil {
		t.Fatalf("owner adds a bot to a group: %v", err)
	}
	members, err := store.ListConversationMembers(ctx, group.ID, mod.Account.ID)
	if err != nil {
		t.Fatal(err)
	}
	kinds := map[string]string{}
	for _, member := range members {
		kinds[member.AccountID] = member.Kind
	}
	if kinds[bot.Account.ID] != "service" || kinds[owner.Account.ID] != "" || kinds[mod.Account.ID] != "" {
		t.Fatalf("member kinds %v", kinds)
	}
	if _, err := store.ManageConversationMember(ctx, group.ID, owner.Account.ID, bot.Account.ID, domain.RoleAdmin); !errors.Is(err, ErrServiceAccountNotAllowed) {
		t.Fatalf("bot promoted: err = %v", err)
	}
	community, err := store.CreateCommunity(ctx, owner.Account.ID)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := store.ManageCommunityMember(ctx, community.ID, owner.Account.ID, bot.Account.ID, domain.RoleMember); !errors.Is(err, ErrServiceAccountNotAllowed) {
		t.Fatalf("bot added to a community: err = %v", err)
	}

	// The schema refuses what the code paths above refuse.
	dm, err := store.CreateConversation(ctx, CreateConversationInput{Kind: "dm", CreatedBy: owner.Account.ID, MemberAccountIDs: []string{peer.Account.ID}})
	if err != nil {
		t.Fatal(err)
	}
	_, err = store.db.ExecContext(ctx, `INSERT INTO memberships(id, account_id, conversation_id, role, created_at) VALUES('mbr_x', ?, ?, 'member', ?)`, bot.Account.ID, dm.ID, nowString())
	if !IsServiceAccountNotAllowed(err) {
		t.Fatalf("raw DM membership for a bot: err = %v", err)
	}
	_, err = store.db.ExecContext(ctx, `INSERT INTO memberships(id, account_id, community_id, role, created_at) VALUES('mbr_y', ?, ?, 'member', ?)`, bot.Account.ID, community.ID, nowString())
	if !IsServiceAccountNotAllowed(err) {
		t.Fatalf("raw community membership for a bot: err = %v", err)
	}
	_, err = store.db.ExecContext(ctx, `UPDATE memberships SET role = 'owner' WHERE conversation_id = ? AND account_id = ?`, group.ID, bot.Account.ID)
	if !IsServiceAccountNotAllowed(err) {
		t.Fatalf("raw promotion of a bot: err = %v", err)
	}
}

func TestServiceChallengesAreOneUseShortAndPerDevice(t *testing.T) {
	ctx := context.Background()
	store, _ := newTestStore(t, ctx)
	defer store.Close()
	owner := createTestOwner(t, ctx, store)
	bot := createTestServiceAccount(t, ctx, store, owner.Account.ID, "bot")
	other := createTestServiceAccount(t, ctx, store, owner.Account.ID, "otherbot")

	if _, err := store.IssueServiceChallenge(ctx, owner.Device.ID); !errors.Is(err, ErrNotFound) {
		t.Fatalf("challenge for a person's device: err = %v", err)
	}
	if _, err := store.IssueServiceChallenge(ctx, "dev_unknown"); !errors.Is(err, ErrNotFound) {
		t.Fatalf("challenge for an unknown device: err = %v", err)
	}
	challenge, err := store.IssueServiceChallenge(ctx, bot.Device.ID)
	if err != nil {
		t.Fatal(err)
	}
	if len(challenge.Challenge) != ServiceChallengeBytes || challenge.ExpiresAt.Sub(time.Now()) > ServiceChallengeLifetime {
		t.Fatalf("challenge %d bytes, expires in %v", len(challenge.Challenge), challenge.ExpiresAt.Sub(time.Now()))
	}
	if _, err := store.ConsumeServiceChallenge(ctx, challenge.ID, other.Device.ID); !errors.Is(err, ErrUnauthorized) {
		t.Fatalf("another device's challenge: err = %v", err)
	}
	proof, err := store.ConsumeServiceChallenge(ctx, challenge.ID, bot.Device.ID)
	if err != nil {
		t.Fatal(err)
	}
	if !bytes.Equal(proof.Challenge, challenge.Challenge) || proof.AccountID != bot.Account.ID || proof.DeviceID != bot.Device.ID || !bytes.Equal(proof.SigningKey, bot.Device.SigningKey) {
		t.Fatalf("proof %+v", proof)
	}
	if _, err := store.ConsumeServiceChallenge(ctx, challenge.ID, bot.Device.ID); !errors.Is(err, ErrUnauthorized) {
		t.Fatalf("replayed challenge: err = %v", err)
	}

	expired, err := store.IssueServiceChallenge(ctx, bot.Device.ID)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := store.db.ExecContext(ctx, `UPDATE service_auth_challenges SET expires_at = ? WHERE id = ?`, formatTime(time.Now().UTC().Add(-time.Second)), expired.ID); err != nil {
		t.Fatal(err)
	}
	if _, err := store.ConsumeServiceChallenge(ctx, expired.ID, bot.Device.ID); !errors.Is(err, ErrUnauthorized) {
		t.Fatalf("expired challenge: err = %v", err)
	}

	// Asking for challenges in the bot's name never takes away one it
	// holds: after six more, the first is still good.
	var issued []ServiceChallenge
	for i := 0; i < 6; i++ {
		item, err := store.IssueServiceChallenge(ctx, bot.Device.ID)
		if err != nil {
			t.Fatal(err)
		}
		issued = append(issued, item)
	}
	if _, err := store.ConsumeServiceChallenge(ctx, issued[0].ID, bot.Device.ID); err != nil {
		t.Fatalf("first of six challenges: %v", err)
	}
	// Past ServiceChallengeIssuesPerMinute in a minute the device gets the
	// decoy answer and nothing is stored; the challenges it holds stay good.
	countStored := func() int {
		t.Helper()
		var stored int
		if err := store.db.QueryRowContext(ctx, `SELECT COUNT(*) FROM service_auth_challenges WHERE device_id = ?`, bot.Device.ID).Scan(&stored); err != nil {
			t.Fatal(err)
		}
		return stored
	}
	for countStored() < ServiceChallengeIssuesPerMinute {
		item, err := store.IssueServiceChallenge(ctx, bot.Device.ID)
		if err != nil {
			t.Fatalf("challenge %d of the minute: %v", countStored()+1, err)
		}
		issued = append(issued, item)
	}
	for i := 0; i < 3; i++ {
		if _, err := store.IssueServiceChallenge(ctx, bot.Device.ID); !errors.Is(err, ErrNotFound) {
			t.Fatalf("challenge past the minute's limit: err = %v", err)
		}
	}
	if got := countStored(); got != ServiceChallengeIssuesPerMinute {
		t.Fatalf("stored challenges = %d after the limit, want %d", got, ServiceChallengeIssuesPerMinute)
	}
	if _, err := store.ConsumeServiceChallenge(ctx, issued[1].ID, bot.Device.ID); err != nil {
		t.Fatalf("held challenge after the limit: %v", err)
	}
	if _, err := store.ConsumeServiceChallenge(ctx, issued[len(issued)-1].ID, bot.Device.ID); err != nil {
		t.Fatalf("newest challenge: %v", err)
	}
	// A minute later the device is issued challenges again.
	aged := formatTime(time.Now().UTC().Add(-serviceChallengeIssueWindow - time.Second))
	if _, err := store.db.ExecContext(ctx, `UPDATE service_auth_challenges SET created_at = ?, expires_at = ? WHERE device_id = ?`, aged, aged, bot.Device.ID); err != nil {
		t.Fatal(err)
	}

	// A revoked device's open challenges die with it.
	last, err := store.IssueServiceChallenge(ctx, bot.Device.ID)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := store.RevokeDeviceWithSyncEvent(ctx, bot.Account.ID, bot.Device.ID); err != nil {
		t.Fatal(err)
	}
	if _, err := store.ConsumeServiceChallenge(ctx, last.ID, bot.Device.ID); !errors.Is(err, ErrUnauthorized) {
		t.Fatalf("challenge of a revoked device: err = %v", err)
	}
	if _, err := store.IssueServiceChallenge(ctx, bot.Device.ID); !errors.Is(err, ErrNotFound) {
		t.Fatalf("challenge for a revoked device: err = %v", err)
	}
}

func TestServiceSessionsAreScopedShortAndNeverExtended(t *testing.T) {
	ctx := context.Background()
	store, _ := newTestStore(t, ctx)
	defer store.Close()
	owner := createTestOwner(t, ctx, store)
	bot := createTestServiceAccount(t, ctx, store, owner.Account.ID, "bot")
	newSession := func(scopes ...string) string {
		t.Helper()
		_, hash, err := auth.NewToken()
		if err != nil {
			t.Fatal(err)
		}
		expires, err := store.CreateServiceSession(ctx, hash, bot.Account.ID, bot.Device.ID, scopes)
		if err != nil {
			t.Fatalf("service session: %v", err)
		}
		if left := time.Until(expires); left > ServiceTokenLifetime || left < ServiceTokenLifetime-time.Minute {
			t.Fatalf("token lifetime %v", left)
		}
		return hash
	}
	if _, err := store.CreateServiceSession(ctx, "h", bot.Account.ID, bot.Device.ID, []string{"admin"}); !errors.Is(err, ErrInvalidInput) {
		t.Fatalf("unknown scope: err = %v", err)
	}
	if _, err := store.CreateServiceSession(ctx, "h", owner.Account.ID, owner.Device.ID, []string{domain.ScopeSync}); !errors.Is(err, ErrUnauthorized) {
		t.Fatalf("service session for a person's device: err = %v", err)
	}

	hash := newSession(domain.ScopeSync, domain.ScopeMessagesSend, domain.ScopeSync)
	principal, _, err := store.SessionPrincipal(ctx, hash)
	if err != nil {
		t.Fatal(err)
	}
	if principal.Kind != domain.AccountKindService || principal.RecentAuthAt != nil || principal.DeviceID != bot.Device.ID ||
		strings.Join(principal.Scopes, ",") != "messages:send,sync" {
		t.Fatalf("service principal %+v", principal)
	}
	// A touch never moves the expiry: idle and absolute end together.
	var expiresBefore string
	if err := store.db.QueryRowContext(ctx, `SELECT expires_at FROM sessions WHERE token_hash = ?`, hash).Scan(&expiresBefore); err != nil {
		t.Fatal(err)
	}
	if _, err := store.db.ExecContext(ctx, `UPDATE sessions SET last_used_at = ? WHERE token_hash = ?`, formatTime(time.Now().UTC().Add(-5*time.Minute)), hash); err != nil {
		t.Fatal(err)
	}
	if err := store.TouchSession(ctx, hash); err != nil {
		t.Fatal(err)
	}
	var expiresAfter, absolute string
	if err := store.db.QueryRowContext(ctx, `SELECT expires_at, absolute_expires_at FROM sessions WHERE token_hash = ?`, hash).Scan(&expiresAfter, &absolute); err != nil {
		t.Fatal(err)
	}
	if expiresAfter != expiresBefore || absolute != expiresBefore {
		t.Fatalf("touch moved the expiry: %s -> %s (absolute %s)", expiresBefore, expiresAfter, absolute)
	}
	// At fifteen minutes it is over.
	if _, err := store.db.ExecContext(ctx, `UPDATE sessions SET expires_at = ?, absolute_expires_at = ? WHERE token_hash = ?`, nowString(), nowString(), hash); err != nil {
		t.Fatal(err)
	}
	if _, _, err := store.SessionPrincipal(ctx, hash); !errors.Is(err, ErrUnauthorized) {
		t.Fatalf("expired service token: err = %v", err)
	}

	// Damaged rows open nothing.
	for name, update := range map[string]string{
		"no scopes":      `UPDATE sessions SET scopes = NULL WHERE token_hash = ?`,
		"unknown scope":  `UPDATE sessions SET scopes = 'admin' WHERE token_hash = ?`,
		"unsorted scope": `UPDATE sessions SET scopes = 'sync,messages:send' WHERE token_hash = ?`,
	} {
		hash := newSession(domain.ScopeSync)
		if _, err := store.db.ExecContext(ctx, update, hash); err != nil {
			t.Fatal(err)
		}
		if _, _, err := store.SessionPrincipal(ctx, hash); !errors.Is(err, ErrUnauthorized) {
			t.Errorf("%s: err = %v", name, err)
		}
	}
	_, personHash, err := auth.NewToken()
	if err != nil {
		t.Fatal(err)
	}
	if err := store.CreateSession(ctx, personHash, owner.Account.ID, owner.Device.ID, time.Time{}); err != nil {
		t.Fatal(err)
	}
	if _, err := store.db.ExecContext(ctx, `UPDATE sessions SET scopes = 'sync' WHERE token_hash = ?`, personHash); err != nil {
		t.Fatal(err)
	}
	if _, _, err := store.SessionPrincipal(ctx, personHash); !errors.Is(err, ErrUnauthorized) {
		t.Fatalf("person session with scopes: err = %v", err)
	}

	// The owner's suspension ends the bot's tokens; reactivation restores
	// only tokens still in their fifteen minutes.
	live := newSession(domain.ScopeSync)
	if _, err := store.db.ExecContext(ctx, `UPDATE accounts SET status = 'suspended' WHERE id = ?`, owner.Account.ID); err != nil {
		t.Fatal(err)
	}
	if _, _, err := store.SessionPrincipal(ctx, live); !errors.Is(err, ErrUnauthorized) {
		t.Fatalf("token of a suspended owner's bot: err = %v", err)
	}
	if _, err := store.IssueServiceChallenge(ctx, bot.Device.ID); !errors.Is(err, ErrNotFound) {
		t.Fatalf("challenge for a suspended owner's bot: err = %v", err)
	}
	if _, err := store.db.ExecContext(ctx, `UPDATE accounts SET status = 'active' WHERE id = ?`, owner.Account.ID); err != nil {
		t.Fatal(err)
	}
	if _, _, err := store.SessionPrincipal(ctx, live); err != nil {
		t.Fatalf("token after the owner is back: %v", err)
	}
	// Suspending the bot itself ends its tokens.
	if err := store.SetServiceAccountStatus(ctx, bot.Account.ID, "suspended", AuditEvent{Type: "service_account.status_updated"}, owner.Account.ID); err != nil {
		t.Fatal(err)
	}
	if _, _, err := store.SessionPrincipal(ctx, live); !errors.Is(err, ErrUnauthorized) {
		t.Fatalf("token of a suspended bot: err = %v", err)
	}
}

// serviceCoordinatorFixture is a rostered group of the owner's device,
// coordBob and a bot device whose id sorts before every other, then Bob's
// second device is revoked.
type serviceCoordinatorFixture struct {
	store        *Store
	conversation domain.Conversation
	owner, bob   AccountDevice
	bot          AccountDevice
}

const (
	coordBot       = "dev-0-bot"
	coordBobTablet = "dev-y-bob-tablet"
)

func newServiceCoordinatorFixture(t *testing.T, ctx context.Context) serviceCoordinatorFixture {
	t.Helper()
	store, _ := newTestStore(t, ctx)
	t.Cleanup(func() { store.Close() })
	owner := createTestOwner(t, ctx, store)
	invite, err := store.CreateInvite(ctx, owner.Account.ID, 1, nil)
	if err != nil {
		t.Fatal(err)
	}
	bob := registerTestMember(t, ctx, store, invite.Code, "bob")
	bot := createTestServiceAccount(t, ctx, store, owner.Account.ID, "bot")
	conversation, err := store.CreateConversation(ctx, CreateConversationInput{Kind: "group", CreatedBy: owner.Account.ID,
		MemberAccountIDs: []string{bob.Account.ID, bot.Account.ID}})
	if err != nil {
		t.Fatal(err)
	}
	addTestDevice(t, ctx, store, bob.Account.ID, coordBob)
	addTestDevice(t, ctx, store, bob.Account.ID, coordBobTablet)
	addTestDevice(t, ctx, store, bot.Account.ID, coordBot)
	// Only the low-id bot device is in the group.
	if _, err := store.RevokeDeviceWithSyncEvent(ctx, bot.Account.ID, bot.Device.ID); err != nil {
		t.Fatal(err)
	}
	if _, err := store.CreateMLSCommitBundle(ctx, MLSCommitBundleInput{
		ConversationID: conversation.ID, SenderAccountID: owner.Account.ID, SenderDeviceID: owner.Device.ID,
		Epoch: 0, IdempotencyKey: "genesis", Commit: []byte("commit-0"), Welcome: []byte("welcome-0"),
		Added: []MLSDeviceRef{
			{AccountID: bob.Account.ID, DeviceID: coordBob},
			{AccountID: bob.Account.ID, DeviceID: coordBobTablet},
			{AccountID: bot.Account.ID, DeviceID: coordBot},
		},
	}); err != nil {
		t.Fatal(err)
	}
	return serviceCoordinatorFixture{store: store, conversation: conversation, owner: owner, bob: bob, bot: bot}
}

// A service device is never elected to commit a revocation, even when its
// id sorts first, but it still has to confirm it.
func TestRevocationCoordinatorIsNeverAServiceDevice(t *testing.T) {
	ctx := context.Background()
	f := newServiceCoordinatorFixture(t, ctx)
	if _, err := f.store.RevokeDeviceWithSyncEvent(ctx, f.bob.Account.ID, coordBobTablet); err != nil {
		t.Fatal(err)
	}
	var stored string
	if err := f.store.db.QueryRowContext(ctx, `SELECT coordinator_device_id FROM mls_revocations WHERE conversation_id = ? AND revoked_device_id = ?`,
		f.conversation.ID, coordBobTablet).Scan(&stored); err != nil {
		t.Fatal(err)
	}
	if stored != coordBob {
		t.Fatalf("stored coordinator %q, want %q (not the bot %q)", stored, coordBob, coordBot)
	}
	var required bool
	if err := f.store.db.QueryRowContext(ctx, `SELECT EXISTS(SELECT 1 FROM mls_revocation_required_devices WHERE conversation_id = ? AND revoked_device_id = ? AND device_id = ?)`,
		f.conversation.ID, coordBobTablet, coordBot).Scan(&required); err != nil || !required {
		t.Fatalf("bot is a required confirmer: %v (err %v)", required, err)
	}
	items, err := f.store.ListMLSRevocations(ctx, f.bot.Account.ID, coordBot)
	if err != nil {
		t.Fatal(err)
	}
	if len(items) != 1 || items[0].CoordinatorDeviceID != coordBob {
		t.Fatalf("bot's revocation list %+v", items)
	}

	// With every person device unable to commit, there is no coordinator
	// rather than the bot. Bob's device goes; the owner leaves the roster.
	if _, err := f.store.RevokeDeviceWithSyncEvent(ctx, f.bob.Account.ID, coordBob); err != nil {
		t.Fatal(err)
	}
	if _, err := f.store.db.ExecContext(ctx, `UPDATE conversation_mls_devices SET removed_after_event_id = 1 WHERE conversation_id = ? AND device_id = ?`, f.conversation.ID, f.owner.Device.ID); err != nil {
		t.Fatal(err)
	}
	items, err = f.store.ListMLSRevocations(ctx, f.bot.Account.ID, coordBot)
	if err != nil {
		t.Fatal(err)
	}
	for _, item := range items {
		if item.CoordinatorDeviceID == coordBot {
			t.Fatalf("bot elected coordinator: %+v", item)
		}
	}
	allowed, err := mlsRevocationCommitAllowed(ctx, f.store.db, f.conversation.ID, coordBobTablet, coordBot)
	if err != nil || allowed {
		t.Fatalf("bot may commit the revocation: %v (err %v)", allowed, err)
	}
}

// A newly queued revocation whose only other group devices belong to a
// service account records one (the column needs a device) but names no
// coordinator.
func TestRevocationWithOnlyAServiceDeviceLeftHasNoCoordinator(t *testing.T) {
	ctx := context.Background()
	f := newServiceCoordinatorFixture(t, ctx)
	if _, err := f.store.db.ExecContext(ctx, `UPDATE conversation_mls_devices SET removed_after_event_id = 1 WHERE conversation_id = ? AND device_id IN (?, ?)`,
		f.conversation.ID, f.owner.Device.ID, coordBob); err != nil {
		t.Fatal(err)
	}
	if _, err := f.store.RevokeDeviceWithSyncEvent(ctx, f.bob.Account.ID, coordBobTablet); err != nil {
		t.Fatal(err)
	}
	items, err := f.store.ListMLSRevocations(ctx, f.bot.Account.ID, coordBot)
	if err != nil {
		t.Fatal(err)
	}
	if len(items) != 1 || items[0].CoordinatorDeviceID != "" {
		t.Fatalf("revocation with only the bot left: %+v", items)
	}
}

// The pending-change coordinator skips service devices too, and is empty
// when no person device is left in the group.
func TestPendingChangeCoordinatorIsNeverAServiceDevice(t *testing.T) {
	ctx := context.Background()
	f := newServiceCoordinatorFixture(t, ctx)
	// Bob's new device is a pending add.
	addTestDevice(t, ctx, f.store, f.bob.Account.ID, "dev-x-bob-new")
	coordinator := func() string {
		t.Helper()
		changes, err := f.store.ListMLSPendingChanges(ctx, f.bot.Account.ID, coordBot)
		if err != nil {
			t.Fatal(err)
		}
		for _, change := range changes {
			if change.ConversationID == f.conversation.ID {
				return change.CoordinatorDeviceID
			}
		}
		t.Fatal("no pending change listed")
		return ""
	}
	if got := coordinator(); got != coordBob {
		t.Fatalf("pending-change coordinator %q, want %q", got, coordBob)
	}
	if _, err := f.store.db.ExecContext(ctx, `UPDATE conversation_mls_devices SET removed_after_event_id = 1 WHERE conversation_id = ? AND device_id IN (?, ?, ?)`,
		f.conversation.ID, f.owner.Device.ID, coordBob, coordBobTablet); err != nil {
		t.Fatal(err)
	}
	if got := coordinator(); got != "" {
		t.Fatalf("pending-change coordinator with only the bot left: %q", got)
	}
}
