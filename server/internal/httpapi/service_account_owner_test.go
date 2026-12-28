package httpapi_test

import (
	"encoding/json"
	"net/http"
	"reflect"
	"testing"
	"time"

	"private-messenger/server/internal/domain"
	"private-messenger/server/internal/realtime"
)

// svcAdmin registers a person and makes it an instance admin, so it can own
// bots and be deleted (the instance owner is the last owner).
func (w *svcWorld) svcAdmin(username string) (token, accountID, deviceID string) {
	w.t.Helper()
	token, accountID = registerMemberWithID(w.t, w.handler, w.ownerToken, username)
	w.exec(`UPDATE accounts SET role = 'admin' WHERE id = ?`, accountID)
	return token, accountID, firstDeviceID(w.t, w.handler, token)
}

// socketClosed reports whether the hub closed client within a second.
func socketClosed(client *realtime.Client) bool {
	deadline := time.After(time.Second)
	for {
		select {
		case _, open := <-client.Send():
			if !open {
				return true
			}
		case <-deadline:
			return false
		}
	}
}

// Deleting a person ends the bots it owns: each bot device is revoked as a
// device revocation revokes it (its group's members hear the MLS revocation
// live), the bot is suspended, its token and sign-in are refused, and its
// socket closes.
func TestDeletingABotOwnerRevokesItsBots(t *testing.T) {
	w := newSvcWorld(t, nil)
	adminToken, adminID, adminDevice := w.svcAdmin("botkeeper")
	bobToken, bobID := registerMemberWithID(t, w.handler, w.ownerToken, "bob")
	bobDevice := firstDeviceID(t, w.handler, bobToken)
	bot := w.enrolBotFor(adminToken, "keptbot", false)
	botToken := w.token(bot, allScopes()...)
	conversationID := w.createGroup(adminToken, bobID, bot.accountID)
	// The group's MLS roster: the admin, Bob and the bot.
	w.exec(`INSERT INTO conversation_mls_groups(conversation_id, epoch, updated_at) VALUES(?, 1, ?)`, conversationID, time.Now().UTC().Format(time.RFC3339Nano))
	for _, member := range [][2]string{{adminID, adminDevice}, {bobID, bobDevice}, {bot.accountID, bot.deviceID}} {
		w.exec(`INSERT INTO conversation_mls_devices(conversation_id, device_id, account_id, joined_after_event_id, joined_epoch) VALUES(?, ?, ?, 0, 0)`, conversationID, member[1], member[0])
	}
	botLive, err := w.app.Hub.Register(bot.accountID, bot.deviceID, "10.0.0.5")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(botLive.Close)
	bobLive, err := w.app.Hub.Register(bobID, bobDevice, "10.0.0.6")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(bobLive.Close)

	w.expect(w.do(http.MethodDelete, "/api/v1/account", adminToken, nil), http.StatusNoContent, "")

	if !socketClosed(botLive) {
		t.Fatal("the bot's socket stayed open after its owner was deleted")
	}
	// Both devices leave the group: the deleted person's and the bot's.
	heard := drainRevocationsPending(t, bobLive)
	want := []map[string]string{
		{"account_id": adminID, "device_id": adminDevice},
		{"account_id": bot.accountID, "device_id": bot.deviceID},
	}
	if len(heard) != len(want) {
		t.Fatalf("Bob heard %d revocations (%v), want the owner device's and the bot device's", len(heard), heard)
	}
	for i, event := range heard {
		if event.conversationID != conversationID || !reflect.DeepEqual(event.payload, want[i]) {
			t.Fatalf("revocation %d = %v, want %v in %q", i, event, want[i], conversationID)
		}
	}
	var state, coordinator string
	if err := w.db.QueryRow(`SELECT state, coordinator_device_id FROM mls_revocations WHERE conversation_id = ? AND revoked_device_id = ?`, conversationID, bot.deviceID).Scan(&state, &coordinator); err != nil {
		t.Fatalf("no revocation queued for the bot device: %v", err)
	}
	if state != "pending" || coordinator != bobDevice {
		t.Fatalf("bot revocation state %q coordinator %q, want pending with Bob's device", state, coordinator)
	}
	var revoked bool
	var status string
	if err := w.db.QueryRow(`SELECT d.revoked_at IS NOT NULL, a.status FROM devices d JOIN accounts a ON a.id = d.account_id WHERE d.id = ?`, bot.deviceID).Scan(&revoked, &status); err != nil {
		t.Fatal(err)
	}
	if !revoked || status != "suspended" {
		t.Fatalf("bot device revoked %v, account %q; want revoked and suspended", revoked, status)
	}
	w.expect(w.do(http.MethodGet, "/api/v1/devices/me", botToken, nil), http.StatusUnauthorized, "")
	decoy := w.challenge(bot.deviceID)
	w.expect(w.redeem(decoy, bot.deviceID, bot.sign(t, decoy, bot.accountID, bot.deviceID), domain.ScopeSync), http.StatusUnauthorized, "invalid_credentials")
	// An instance owner reactivating it does not bring it back.
	w.expect(w.do(http.MethodPatch, "/api/v1/service-accounts/"+bot.accountID+"/status", w.ownerToken, map[string]interface{}{"status": "active"}), http.StatusOK, "")
	decoy = w.challenge(bot.deviceID)
	w.expect(w.redeem(decoy, bot.deviceID, bot.sign(t, decoy, bot.accountID, bot.deviceID), domain.ScopeSync), http.StatusUnauthorized, "invalid_credentials")
	// The audit trail names it, with ids only.
	var metadata string
	if err := w.db.QueryRow(`SELECT metadata_json FROM audit_events WHERE event_type = 'service_account.revoked' AND actor_account_id = ? AND metadata_json LIKE ?`,
		adminID, "%"+bot.deviceID+"%").Scan(&metadata); err != nil {
		t.Fatalf("no service_account.revoked audit for the bot device: %v", err)
	}
	var fields map[string]string
	if err := json.Unmarshal([]byte(metadata), &fields); err != nil || len(fields) != 2 || fields["account_id"] != bot.accountID || fields["device_id"] != bot.deviceID {
		t.Fatalf("audit metadata %s", metadata)
	}
}

// Suspending a person closes the sockets of the bots it owns; their tokens
// stop resolving until the owner is active again.
func TestSuspendingABotOwnerClosesItsBotsSockets(t *testing.T) {
	w := newSvcWorld(t, nil)
	adminToken, adminID, _ := w.svcAdmin("suspendee")
	bot := w.enrolBotFor(adminToken, "ownedbot", false)
	other := w.enrolBot("otherbot")
	botToken := w.token(bot, domain.ScopeSync)
	botLive, err := w.app.Hub.Register(bot.accountID, bot.deviceID, "10.0.0.7")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(botLive.Close)
	otherLive, err := w.app.Hub.Register(other.accountID, other.deviceID, "10.0.0.8")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(otherLive.Close)

	w.expect(w.do(http.MethodPatch, "/api/v1/admin/accounts/"+adminID+"/status", w.ownerToken, map[string]interface{}{"status": "suspended"}), http.StatusOK, "")

	if !socketClosed(botLive) {
		t.Fatal("the bot's socket stayed open after its owner was suspended")
	}
	if !otherLive.TrySend([]byte("{}")) {
		t.Fatal("another owner's bot lost its socket")
	}
	select {
	case _, open := <-otherLive.Send():
		if !open {
			t.Fatal("another owner's bot lost its socket")
		}
	case <-time.After(time.Second):
		t.Fatal("another owner's bot socket delivered nothing")
	}
	w.expect(w.do(http.MethodGet, "/api/v1/devices/me", botToken, nil), http.StatusUnauthorized, "")
}

// Asking for challenges in a bot's name does not take away the one it
// holds: after six, the first still redeems.
func TestServiceChallengeIsNotEvictedBySixMore(t *testing.T) {
	w := newSvcWorld(t, nil)
	bot := w.enrolBot("heldbot")
	first := w.challenge(bot.deviceID)
	for i := 0; i < 5; i++ {
		w.challenge(bot.deviceID)
	}
	w.expect(w.redeem(first, bot.deviceID, bot.sign(t, first, bot.accountID, bot.deviceID), domain.ScopeSync), http.StatusCreated, "")
}
