package httpapi_test

import (
	"encoding/json"
	"fmt"
	"net/http"
	"strings"
	"testing"
	"time"

	"private-messenger/server/internal/storage"
)

type svcListing struct {
	ServiceAccounts []struct {
		ID             string `json:"id"`
		Username       string `json:"username"`
		Status         string `json:"status"`
		OwnerSuspended bool   `json:"owner_suspended"`
	} `json:"service_accounts"`
	EnrollmentCodes []struct {
		ID             string    `json:"id"`
		Username       string    `json:"username"`
		OwnerAccountID string    `json:"owner_account_id"`
		ExpiresAt      time.Time `json:"expires_at"`
	} `json:"enrollment_codes"`
	Truncated bool `json:"truncated"`
}

func (w *svcWorld) listing(token string) (svcListing, string) {
	w.t.Helper()
	r := w.do(http.MethodGet, "/api/v1/service-accounts", token, nil)
	w.expect(r, http.StatusOK, "")
	var decoded svcListing
	w.decode(r, &decoded)
	return decoded, string(r.body)
}

func (w *svcWorld) count(query string, args ...interface{}) int {
	w.t.Helper()
	var n int
	if err := w.db.QueryRow(query, args...).Scan(&n); err != nil {
		w.t.Fatal(err)
	}
	return n
}

// A setup code nobody used is listed without anything it can be found from,
// and cancelling it refuses it at every step and frees its name.
func TestOpenEnrollmentCodesAreListedAndCancelled(t *testing.T) {
	w := newSvcWorld(t, nil)
	adminToken, adminID, _ := w.svcAdmin("codeadmin")
	memberToken, _ := registerMemberWithID(t, w.handler, w.ownerToken, "codemember")

	created := w.createCode(adminToken, "leaked")
	w.expect(created, http.StatusCreated, "")
	var secret struct {
		EnrollmentCode string `json:"enrollment_code"`
	}
	w.decode(created, &secret)
	var hash string
	if err := w.db.QueryRow(`SELECT code_hash FROM service_enrollment_codes WHERE username = 'leaked'`).Scan(&hash); err != nil {
		t.Fatal(err)
	}

	list, raw := w.listing(w.ownerToken)
	if len(list.EnrollmentCodes) != 1 || list.EnrollmentCodes[0].Username != "leaked" || list.EnrollmentCodes[0].OwnerAccountID != adminID ||
		time.Until(list.EnrollmentCodes[0].ExpiresAt) < 23*time.Hour || list.Truncated {
		t.Fatalf("open codes %s", raw)
	}
	for _, leak := range []string{secret.EnrollmentCode, strings.ToUpper(secret.EnrollmentCode), hash, "hash"} {
		if strings.Contains(raw, leak) {
			t.Fatalf("the listing holds %q: %s", leak, raw)
		}
	}
	// Exactly the fields above and when it was made.
	var fields struct {
		EnrollmentCodes []map[string]json.RawMessage `json:"enrollment_codes"`
	}
	if err := json.Unmarshal([]byte(raw), &fields); err != nil || len(fields.EnrollmentCodes[0]) != 5 {
		t.Fatalf("fields of an open code: %s", raw)
	}
	if mine, body := w.listing(memberToken); len(mine.EnrollmentCodes) != 0 {
		t.Fatalf("a member sees someone else's code: %s", body)
	}

	// A bot program got as far as its reservation.
	reserve := func(code string) svcResponse {
		return w.do(http.MethodPost, "/api/v1/service/enrollment", "", map[string]interface{}{"enrollment_code": code})
	}
	reserved := reserve(secret.EnrollmentCode)
	w.expect(reserved, http.StatusCreated, "")
	var reservation testEnrollment
	w.decode(reserved, &reservation)

	path := "/api/v1/service-accounts/enrollment-codes/" + list.EnrollmentCodes[0].ID
	w.expect(w.do(http.MethodDelete, path, "", nil), http.StatusUnauthorized, "")
	w.expect(w.do(http.MethodDelete, path, memberToken, nil), http.StatusNotFound, "not_found")
	bot := w.enrolBot("codebot")
	w.expect(w.do(http.MethodDelete, path, w.token(bot, allScopes()...), nil), http.StatusForbidden, "scope_forbidden")
	w.exec(`UPDATE sessions SET recent_auth_at = '2000-01-01T00:00:00Z' WHERE account_id = ?`, adminID)
	w.expect(w.do(http.MethodDelete, path, adminToken, nil), http.StatusForbidden, "recent_auth_required")
	w.expect(w.createCode(w.ownerToken, "leaked"), http.StatusConflict, "username_taken")

	// Another admin than its creator cancels it.
	w.expect(w.do(http.MethodDelete, path, w.ownerToken, nil), http.StatusNoContent, "")
	w.expect(w.do(http.MethodDelete, path, w.ownerToken, nil), http.StatusNotFound, "not_found")
	if n := w.count(`SELECT COUNT(*) FROM audit_events WHERE event_type = 'service_account.enrollment_cancelled'`); n != 1 {
		t.Fatalf("%d cancellation audit rows", n)
	}
	if after, body := w.listing(w.ownerToken); len(after.EnrollmentCodes) != 0 {
		t.Fatalf("still listed: %s", body)
	}
	w.expect(reserve(secret.EnrollmentCode), http.StatusBadRequest, "invalid_enrollment_code")
	priv := newTestDeviceSigner(t)
	reservation.SigningKey, reservation.PrivateKey = priv.PublicKey(), priv
	body := map[string]interface{}{"enrollment_code": secret.EnrollmentCode, "device_name": "thief", "device_key_package": bot.keyPackage}
	addEnrollmentProof(body, reservation)
	w.expect(w.do(http.MethodPost, "/api/v1/service/register", "", body), http.StatusBadRequest, "invalid_enrollment")
	if n := w.count(`SELECT COUNT(*) FROM accounts WHERE username = 'leaked'`); n != 0 {
		t.Fatal("a cancelled code made an account")
	}
	// The name is free at once.
	w.enrolBot("leaked")

	// A code that was used is no open code: it is not listed and not
	// cancellable, and its bot stays.
	var used string
	if err := w.db.QueryRow(`SELECT id FROM service_enrollment_codes WHERE account_id = ?`, bot.accountID).Scan(&used); err != nil {
		t.Fatal(err)
	}
	w.expect(w.do(http.MethodDelete, "/api/v1/service-accounts/enrollment-codes/"+used, w.ownerToken, nil), http.StatusNotFound, "not_found")
	w.token(bot, allScopes()...)
	// Nor is an expired one listed.
	w.expect(w.createCode(w.ownerToken, "expired"), http.StatusCreated, "")
	w.exec(`UPDATE service_enrollment_codes SET expires_at = '2000-01-01T00:00:00Z' WHERE username = 'expired'`)
	if after, body := w.listing(w.ownerToken); len(after.EnrollmentCodes) != 0 {
		t.Fatalf("an expired code is listed: %s", body)
	}
}

// A code's creator who is no admin any more can still take it back.
func TestTheCreatorCancelsItsOwnCode(t *testing.T) {
	w := newSvcWorld(t, nil)
	adminToken, adminID, _ := w.svcAdmin("formeradmin")
	w.expect(w.createCode(adminToken, "mybot"), http.StatusCreated, "")
	w.expect(w.createCode(w.ownerToken, "theirbot"), http.StatusCreated, "")
	w.exec(`UPDATE accounts SET role = 'member' WHERE id = ?`, adminID)
	list, raw := w.listing(adminToken)
	if len(list.EnrollmentCodes) != 1 || list.EnrollmentCodes[0].Username != "mybot" {
		t.Fatalf("own codes %s", raw)
	}
	w.expect(w.do(http.MethodDelete, "/api/v1/service-accounts/enrollment-codes/"+list.EnrollmentCodes[0].ID, adminToken, nil), http.StatusNoContent, "")
	others, _ := w.listing(w.ownerToken)
	w.expect(w.do(http.MethodDelete, "/api/v1/service-accounts/enrollment-codes/"+others.EnrollmentCodes[0].ID, adminToken, nil), http.StatusNotFound, "not_found")
}

// A bot stops with its owner, so its listing must not read as working. Its
// own status is untouched and it works again with its owner.
func TestABotOfASuspendedOwnerIsListedAsStopped(t *testing.T) {
	w := newSvcWorld(t, nil)
	adminToken, adminID, _ := w.svcAdmin("botowner")
	w.enrolBotFor(adminToken, "ownedbot", false)
	w.enrolBot("otherbot")
	stopped := func() map[string]bool {
		list, raw := w.listing(w.ownerToken)
		out := map[string]bool{}
		for _, bot := range list.ServiceAccounts {
			if bot.Status != "active" {
				t.Fatalf("status changed: %s", raw)
			}
			out[bot.Username] = bot.OwnerSuspended
		}
		return out
	}
	if got := stopped(); got["ownedbot"] || got["otherbot"] || len(got) != 2 {
		t.Fatalf("before: %v", got)
	}
	suspend := func(status string) {
		w.expect(w.do(http.MethodPatch, "/api/v1/admin/accounts/"+adminID+"/status", w.ownerToken, map[string]interface{}{"status": status}), http.StatusOK, "")
	}
	suspend("suspended")
	if got := stopped(); !got["ownedbot"] || got["otherbot"] {
		t.Fatalf("while its owner is suspended: %v", got)
	}
	suspend("active")
	if got := stopped(); got["ownedbot"] {
		t.Fatalf("after its owner is back: %v", got)
	}
}

// Past the limit the listing says it was cut, and it drops revoked bots
// before any that can still sign in, however new.
func TestALongBotListSaysItWasCut(t *testing.T) {
	w := newSvcWorld(t, nil)
	bot := w.enrolBot("newest")
	var ownerID string
	if err := w.db.QueryRow(`SELECT owner_account_id FROM accounts WHERE id = ?`, bot.accountID).Scan(&ownerID); err != nil {
		t.Fatal(err)
	}
	add := func(i int) {
		id := fmt.Sprintf("acct_old%04d", i)
		w.exec(`INSERT INTO accounts(id, username, password_hash, role, status, created_at, kind, owner_account_id)
			VALUES(?, ?, '!', 'member', 'active', '2020-01-01T00:00:00Z', 'service', ?)`, id, fmt.Sprintf("old%04d", i), ownerID)
		w.exec(`INSERT INTO devices(id, account_id, name, key_package, created_at, revoked_at)
			VALUES(?, ?, 'old', x'00', '2020-01-01T00:00:00Z', '2020-01-02T00:00:00Z')`, "dev_"+id, id)
	}
	for i := 1; i < storage.ServiceAccountListMax; i++ {
		add(i)
	}
	list, _ := w.listing(w.ownerToken)
	if len(list.ServiceAccounts) != storage.ServiceAccountListMax || list.Truncated {
		t.Fatalf("%d bots, truncated %v", len(list.ServiceAccounts), list.Truncated)
	}
	add(storage.ServiceAccountListMax)
	list, _ = w.listing(w.ownerToken)
	if len(list.ServiceAccounts) != storage.ServiceAccountListMax || !list.Truncated {
		t.Fatalf("%d bots, truncated %v", len(list.ServiceAccounts), list.Truncated)
	}
	if list.ServiceAccounts[0].ID != bot.accountID {
		t.Fatal("the bot that can still sign in is not first")
	}
}

func TestRevokingABotTwiceIsLoggedOnce(t *testing.T) {
	w := newSvcWorld(t, nil)
	bot := w.enrolBot("twice")
	path := "/api/v1/service-accounts/" + bot.accountID + "/devices/" + bot.deviceID
	for i := 0; i < 3; i++ {
		w.expect(w.do(http.MethodDelete, path, w.ownerToken, nil), http.StatusNoContent, "")
	}
	for _, event := range []string{"service_account.revoked", "device.revoked"} {
		if n := w.count(`SELECT COUNT(*) FROM audit_events WHERE event_type = ?`, event); n != 1 {
			t.Fatalf("%d %s audit rows", n, event)
		}
	}
	if n := w.count(`SELECT COUNT(*) FROM sync_events WHERE event_type = 'device.revoked' AND account_id = ?`, bot.accountID); n != 1 {
		t.Fatalf("%d device.revoked events", n)
	}
	w.expect(w.do(http.MethodDelete, path+"x", w.ownerToken, nil), http.StatusNotFound, "not_found")
}
