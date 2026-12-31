package httpapi_test

import (
	"bytes"
	"crypto/ed25519"
	"net/http"
	"testing"

	"private-messenger/server/internal/devicelist"
	"private-messenger/server/internal/domain"
)

func (w *svcWorld) deviceList(token, accountID string) [][]byte {
	w.t.Helper()
	r := w.do(http.MethodGet, "/api/v1/accounts/"+accountID+"/device-list?after=0", token, nil)
	w.expect(r, http.StatusOK, "")
	var page struct {
		Statements []struct {
			Statement []byte `json:"statement"`
		} `json:"statements"`
	}
	w.decode(r, &page)
	var out [][]byte
	for _, item := range page.Statements {
		out = append(out, item.Statement)
	}
	return out
}

func (w *svcWorld) retirement(accountID string, head []byte, key ed25519.PrivateKey) []byte {
	w.t.Helper()
	body := dlBodyAfter(accountID, head, w.t, devicelist.ChangeRetire, nil, nil)
	body.OwnerKey = key.Public().(ed25519.PublicKey)
	return devicelist.SignOwner(body, key)
}

// The owner retires a bot with the key its genesis named: the device is
// revoked, the list ends, and nothing the bot's own key signs is taken again.
func TestOwnerKeyRetiresAServiceAccount(t *testing.T) {
	w := newSvcWorld(t, nil)
	seed := bytes.Repeat([]byte{7}, ed25519.SeedSize)
	w.botOwnerKey = ed25519.NewKeyFromSeed(seed)
	bot := w.enrolBotWith("alerts", true)
	token := w.token(bot, domain.ScopeSync)

	// The owner shares no chat with the bot and still reads its list.
	chain := w.deviceList(w.ownerToken, bot.accountID)
	if len(chain) != 1 {
		t.Fatalf("%d versions", len(chain))
	}
	// Another person who shares no chat with it does not.
	stranger, _ := registerMemberWithID(t, w.handler, w.ownerToken, "stranger")
	w.expect(w.do(http.MethodGet, "/api/v1/accounts/"+bot.accountID+"/device-list?after=0", stranger, nil), http.StatusNotFound, "")
	path := "/api/v1/service-accounts/" + bot.accountID + "/retire"
	good := w.retirement(bot.accountID, chain[0], w.botOwnerKey)
	send := func(token string, statement []byte) svcResponse {
		return w.do(http.MethodPost, path, token, map[string]interface{}{"device_list": statement})
	}

	// Refused, and nothing is revoked: another key, a version the bot signed
	// itself, no version, a caller who does not manage the bot.
	other := ed25519.NewKeyFromSeed(bytes.Repeat([]byte{8}, ed25519.SeedSize))
	forged := devicelist.SignOwner(dlParse(t, good).Body, other)
	w.expect(send(w.ownerToken, forged), http.StatusBadRequest, "invalid_device_list")
	w.expect(send(w.ownerToken, chain[0]), http.StatusBadRequest, "invalid_device_list")
	w.expect(send(w.ownerToken, nil), http.StatusBadRequest, "device_list_required")
	w.expect(send(token, good), http.StatusForbidden, "scope_forbidden")
	w.expect(w.do(http.MethodGet, "/api/v1/devices/me", token, nil), http.StatusOK, "")

	w.expect(send(w.ownerToken, good), http.StatusNoContent, "")
	w.expect(w.do(http.MethodGet, "/api/v1/devices/me", token, nil), http.StatusUnauthorized, "")
	// A lost answer: the same version again changes nothing.
	w.expect(send(w.ownerToken, good), http.StatusNoContent, "")
	var revoked, listEvents int
	if err := w.db.QueryRow(`SELECT COUNT(*) FROM sync_events WHERE event_type = 'device.revoked' AND account_id = ?`, bot.accountID).Scan(&revoked); err != nil || revoked != 1 {
		t.Fatalf("device.revoked events = %d (%v)", revoked, err)
	}
	if err := w.db.QueryRow(`SELECT COUNT(*) FROM device_list_devices WHERE account_id = ? AND removed_version IS NULL`, bot.accountID).Scan(&listEvents); err != nil || listEvents != 0 {
		t.Fatalf("devices still listed = %d (%v)", listEvents, err)
	}
	chain = w.deviceList(w.ownerToken, bot.accountID)
	if len(chain) != 2 || !bytes.Equal(chain[1], good) {
		t.Fatalf("%d versions after the retirement", len(chain))
	}
	// Reactivating the account brings no device back.
	w.expect(w.do(http.MethodPatch, "/api/v1/service-accounts/"+bot.accountID+"/status", w.ownerToken, map[string]interface{}{"status": "active"}), http.StatusOK, "")
	c := w.challenge(bot.deviceID)
	w.expect(w.redeem(c, bot.deviceID, bot.sign(t, c, bot.accountID, bot.deviceID), domain.ScopeSync), http.StatusUnauthorized, "invalid_credentials")
}

// A bot that was only revoked can be retired later; one with no owner key
// cannot be; and a person's account is no service account.
func TestRetirementAfterARevocationAndWithoutAnOwnerKey(t *testing.T) {
	w := newSvcWorld(t, nil)
	key := ed25519.NewKeyFromSeed(bytes.Repeat([]byte{7}, ed25519.SeedSize))
	plain := w.enrolBotWith("plain", true)
	w.botOwnerKey = key
	bot := w.enrolBotWith("alerts", true)

	statement := w.retirement(plain.accountID, w.deviceList(w.ownerToken, plain.accountID)[0], key)
	w.expect(w.do(http.MethodPost, "/api/v1/service-accounts/"+plain.accountID+"/retire", w.ownerToken, map[string]interface{}{"device_list": statement}), http.StatusBadRequest, "invalid_device_list")
	w.token(plain, domain.ScopeSync)

	w.expect(w.do(http.MethodDelete, "/api/v1/service-accounts/"+bot.accountID+"/devices/"+bot.deviceID, w.ownerToken, nil), http.StatusNoContent, "")
	statement = w.retirement(bot.accountID, w.deviceList(w.ownerToken, bot.accountID)[0], key)
	w.expect(w.do(http.MethodPost, "/api/v1/service-accounts/"+bot.accountID+"/retire", w.ownerToken, map[string]interface{}{"device_list": statement}), http.StatusNoContent, "")
	w.expect(w.do(http.MethodPost, "/api/v1/service-accounts/acct_00000000000000000000000000000000/retire", w.ownerToken, map[string]interface{}{"device_list": statement}), http.StatusNotFound, "not_found")
}

// Whoever may retire a bot can read the list the retirement is signed over:
// an admin who neither owns the bot nor shares a chat with it too. The role
// opens bots' lists only, and only while it lasts.
func TestAnAdminReadsTheListOfABotItMayRetire(t *testing.T) {
	w := newSvcWorld(t, nil)
	w.botOwnerKey = ed25519.NewKeyFromSeed(bytes.Repeat([]byte{7}, ed25519.SeedSize))
	bot := w.enrolBotWith("alerts", true)
	adminToken, adminID, _ := w.svcAdmin("listadmin")
	_, memberID := registerMemberWithID(t, w.handler, w.ownerToken, "listmember")
	list := func(accountID string) svcResponse {
		return w.do(http.MethodGet, "/api/v1/accounts/"+accountID+"/device-list?after=0", adminToken, nil)
	}
	unreadable := list("acct_00000000000000000000000000000000")
	w.expect(unreadable, http.StatusNotFound, "not_found")
	if r := list(memberID); r.status != http.StatusNotFound || !bytes.Equal(r.body, unreadable.body) {
		t.Fatalf("an admin read a person's list: %d %s", r.status, r.body)
	}
	w.exec(`UPDATE accounts SET role = 'member' WHERE id = ?`, adminID)
	w.expect(list(bot.accountID), http.StatusNotFound, "not_found")
	w.exec(`UPDATE accounts SET role = 'admin' WHERE id = ?`, adminID)

	chain := w.deviceList(adminToken, bot.accountID)
	if len(chain) != 1 {
		t.Fatalf("%d versions", len(chain))
	}
	w.expect(w.do(http.MethodPost, "/api/v1/service-accounts/"+bot.accountID+"/retire", adminToken,
		map[string]interface{}{"device_list": w.retirement(bot.accountID, chain[0], w.botOwnerKey)}), http.StatusNoContent, "")
}
