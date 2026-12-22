package httpapi_test

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"private-messenger/server/internal/app"
	"private-messenger/server/internal/config"
	"private-messenger/server/internal/devicelist"
)

// A server restored from an older backup holds older device lists. The
// account's own devices send the versions it lost again
// (POST /account/device-list/history). These tests restore a real copy of the
// database: everything written after the copy is gone, as in a restore.

const historyPath = "/api/v1/account/device-list/history"

// backup copies the live database, as `messenger-server backup` does.
func (w *dlWorld) backup() string {
	w.t.Helper()
	path := filepath.Join(w.t.TempDir(), "backup.db")
	w.exec(`VACUUM INTO '` + strings.ReplaceAll(path, "'", "''") + `'`)
	return path
}

// restore starts the server again on a backup, in a new data directory.
func (w *dlWorld) restore(backup string) {
	w.t.Helper()
	if err := w.app.Close(); err != nil {
		w.t.Fatal(err)
	}
	raw, err := os.ReadFile(backup)
	if err != nil {
		w.t.Fatal(err)
	}
	dir := w.t.TempDir()
	path := filepath.Join(dir, "private-messenger.db")
	if err := os.WriteFile(path, raw, 0o600); err != nil {
		w.t.Fatal(err)
	}
	application, err := app.New(context.Background(), config.Config{
		Addr: ":0", DataDir: dir, DatabasePath: path, StoragePath: filepath.Join(dir, "blobs"),
		InstanceName: "Test Messenger", SetupToken: "test-setup-token", PublicOrigin: recoveryTestOrigin,
	}, nil)
	if err != nil {
		w.t.Fatalf("start on the backup: %v", err)
	}
	w.t.Cleanup(func() { _ = application.Close() })
	w.app, w.handler, w.dbPath, w.db = application, application.Handler(), path, openSessionTestDB(w.t, path)
}

func (w *dlWorld) sendHistory(token string, statements ...[]byte) (int, []byte) {
	return w.do(http.MethodPost, historyPath, token, map[string]interface{}{"device_lists": statements})
}

// authNow and authLongAgo set when the owner account last typed its password.
func (w *dlWorld) authNow() {
	w.exec(`UPDATE sessions SET recent_auth_at = ? WHERE account_id = ?`, time.Now().UTC().Format("2006-01-02T15:04:05.000000000Z"), w.owner.accountID)
}

func (w *dlWorld) authLongAgo() {
	w.exec(`UPDATE sessions SET recent_auth_at = '2020-01-01T00:00:00Z' WHERE account_id = ?`, w.owner.accountID)
}

// linkSignedIn links a second device that can sign and has a session.
func (w *dlWorld) linkSignedIn() dlActor {
	w.t.Helper()
	fixture, device := w.linkV3(w.t)
	if status, body := fixture.complete(w.t); status != http.StatusOK {
		w.t.Fatalf("complete the link status=%d body=%s", status, body)
	}
	device.priv, device.token, device.accountID = fixture.recipientKey, fixture.sessionToken, w.owner.accountID
	return device
}

// frankStatement is change 7: signer sets its own franking key.
func (w *dlWorld) frankStatement(signer dlActor, first byte, entries ...devicelist.Entry) []byte {
	head := w.chain[len(w.chain)-1]
	body := dlBodyAfter(w.owner.accountID, head, w.t, devicelist.ChangeFrankKey, entries, dlParse(w.t, head).Body.RecoveryKey)
	key := bytes.Repeat([]byte{first}, 32)
	key[31] = 0x11
	body.FrankKeys = append(append([]devicelist.FrankKey(nil), dlParse(w.t, head).Body.FrankKeys...), devicelist.FrankKey{DeviceID: signer.deviceID, Key: key})
	if len(body.FrankKeys) == 2 && body.FrankKeys[0].DeviceID > body.FrankKeys[1].DeviceID {
		body.FrankKeys[0], body.FrankKeys[1] = body.FrankKeys[1], body.FrankKeys[0]
	}
	return dlSign(body, signer)
}

// publish stores a version on the running server and remembers it.
func (w *dlWorld) publish(token string, statement []byte) {
	w.t.Helper()
	if status, body := w.post(token, statement); status != http.StatusOK {
		w.t.Fatalf("publish status=%d body=%s", status, body)
	}
	w.chain = append(w.chain, statement)
}

// remove revokes device with the version that takes it off, signed by the owner.
func (w *dlWorld) remove(device dlActor, rest ...devicelist.Entry) {
	w.t.Helper()
	body := dlBodyAfter(w.owner.accountID, w.chain[len(w.chain)-1], w.t, devicelist.ChangeRemove, rest, nil)
	for _, frank := range dlParse(w.t, w.chain[len(w.chain)-1]).Body.FrankKeys {
		if frank.DeviceID != device.deviceID {
			body.FrankKeys = append(body.FrankKeys, frank)
		}
	}
	statement := dlSign(body, w.owner)
	if status, response := w.do(http.MethodDelete, "/api/v1/devices/"+device.deviceID, w.owner.token, map[string]interface{}{"device_list": statement}); status != http.StatusNoContent {
		w.t.Fatalf("remove status=%d body=%s", status, response)
	}
	w.chain = append(w.chain, statement)
}

// wantServed checks that the server serves exactly the first n versions.
func (w *dlWorld) wantServed(n int) {
	w.t.Helper()
	status, body, page := w.get(w.owner.token, w.owner.accountID, "")
	if status != http.StatusOK || page.HeadVersion != uint64(n) || len(page.Statements) != n {
		w.t.Fatalf("served list: status=%d head=%d statements=%d, want %d; body=%.200s", status, page.HeadVersion, len(page.Statements), n, body)
	}
	for i := range page.Statements {
		if !bytes.Equal(page.Statements[i].Statement, w.chain[i]) {
			w.t.Fatalf("version %d is not the one the account signed", i+1)
		}
	}
}

func historyVersion(t *testing.T, body []byte) int {
	t.Helper()
	var decoded struct {
		Version int `json:"version"`
	}
	if err := json.Unmarshal(body, &decoded); err != nil {
		t.Fatalf("decode %s: %v", body, err)
	}
	return decoded.Version
}

func (w *dlWorld) events(eventType string) int {
	w.t.Helper()
	return w.count(`SELECT COUNT(*) FROM sync_events WHERE event_type = ? AND account_id = ?`, eventType, w.owner.accountID)
}

func TestHistoryBringsLostVersionsBackAfterARestore(t *testing.T) {
	w := newDLWorld(t, true)
	tablet := w.linkSignedIn() // v2
	backup := w.backup()
	both := []devicelist.Entry{w.owner.entry(), tablet.entry()}
	w.publish(tablet.token, w.frankStatement(tablet, 0x21, both...))
	w.publish(w.owner.token, w.frankStatement(w.owner, 0x31, both...))
	w.restore(backup)
	w.authLongAgo()
	w.wantServed(2)

	// The owner's phone sends both, the tablet's version among them.
	before := w.events("device_list.updated")
	status, body := w.sendHistory(w.owner.token, w.chain[2], w.chain[3])
	if status != http.StatusOK || historyVersion(t, body) != 4 {
		t.Fatalf("history status=%d body=%s", status, body)
	}
	w.wantServed(4)
	if got := w.events("device_list.updated") - before; got != 1 {
		t.Fatalf("device_list.updated events = %d, want 1 for the newest version", got)
	}

	// A lost answer: the same upload again changes nothing and is answered.
	status, body = w.sendHistory(w.owner.token, w.chain[2], w.chain[3])
	if status != http.StatusOK || historyVersion(t, body) != 4 {
		t.Fatalf("repeated history status=%d body=%s", status, body)
	}
	// So does a second device that sends less or the whole chain.
	for _, statements := range [][][]byte{{w.chain[2]}, w.chain} {
		if status, body = w.sendHistory(tablet.token, statements...); status != http.StatusOK || historyVersion(t, body) != 4 {
			t.Fatalf("second device status=%d body=%s", status, body)
		}
	}
	w.wantServed(4)
	if got := w.events("device_list.updated") - before; got != 1 {
		t.Fatalf("a repeated upload made %d events", got-1)
	}
	// The list goes on from there.
	if status, body = w.do(http.MethodDelete, "/api/v1/devices/"+tablet.deviceID, w.owner.token, nil); status != http.StatusForbidden {
		t.Fatalf("removal without the password status=%d body=%s", status, body)
	}
	w.authNow()
	w.remove(tablet, w.owner.entry())
	w.wantServed(5)
}

func TestHistoryRemovesALostDeviceAgainOnlyAfterThePassword(t *testing.T) {
	w := newDLWorld(t, true)
	stolen := w.linkSignedIn()
	backup := w.backup()
	w.remove(stolen, w.owner.entry())
	if status, _, _ := w.get(stolen.token, w.owner.accountID, ""); status != http.StatusUnauthorized {
		t.Fatalf("the removed device still reads: %d", status)
	}
	w.restore(backup)
	// The restore brought the removed device back.
	if status, _, _ := w.get(stolen.token, w.owner.accountID, ""); status != http.StatusOK {
		t.Fatalf("the restored server does not know the device: %d", status)
	}

	// Taking a live device out needs the password, as DELETE /devices does.
	w.authLongAgo()
	if status, body := w.sendHistory(w.owner.token, w.chain[2]); status != http.StatusForbidden || !jsonErrorIs(body, "recent_auth_required") {
		t.Fatalf("without the password status=%d body=%s", status, body)
	}
	w.wantServed(2)
	if w.count(`SELECT COUNT(*) FROM devices WHERE id = ? AND revoked_at IS NULL`, stolen.deviceID) != 1 {
		t.Fatal("a refused upload revoked the device")
	}

	w.authNow()
	before := w.events("device.revoked")
	if status, body := w.sendHistory(w.owner.token, w.chain[2]); status != http.StatusOK || historyVersion(t, body) != 3 {
		t.Fatalf("with the password status=%d body=%s", status, body)
	}
	w.wantServed(3)
	// List and account agree: the device is off the list and signed out.
	if status, _, _ := w.get(stolen.token, w.owner.accountID, ""); status != http.StatusUnauthorized {
		t.Fatalf("the device is off the list but still signed in: %d", status)
	}
	if got := w.events("device.revoked") - before; got != 1 {
		t.Fatalf("device.revoked events = %d", got)
	}
	if n := w.count(`SELECT COUNT(*) FROM audit_events WHERE event_type = 'device.revoked' AND metadata_json LIKE ?`, "%"+stolen.deviceID+"%"); n != 1 {
		t.Fatalf("device.revoked audit rows = %d", n)
	}
	if w.count(`SELECT COUNT(*) FROM device_list_devices WHERE account_id = ? AND device_id = ? AND removed_version = 3`, w.owner.accountID, stolen.deviceID) != 1 {
		t.Fatal("the derived row is not marked removed")
	}
	// It never comes back, whoever signs.
	again := w.ownerStatement(devicelist.ChangeAdd, []devicelist.Entry{w.owner.entry(), stolen.entry()}, nil, w.owner)
	if status, body := w.sendHistory(w.owner.token, again); status != http.StatusBadRequest || !jsonErrorIs(body, "invalid_device_list") {
		t.Fatalf("bringing it back status=%d body=%s", status, body)
	}
	w.wantServed(3)
}

func TestHistoryOfAnAlreadyRevokedDeviceNeedsNoPassword(t *testing.T) {
	w := newDLWorld(t, true)
	stolen := w.linkSignedIn()
	backup := w.backup()
	w.publish(w.owner.token, w.frankStatement(w.owner, 0x31, w.owner.entry(), stolen.entry()))
	w.remove(stolen, w.owner.entry())
	w.restore(backup)
	// Someone signed it out again before the list caught up (an older app
	// sends no version with that).
	if status, body := w.do(http.MethodDelete, "/api/v1/devices/"+stolen.deviceID, w.owner.token, nil); status != http.StatusNoContent {
		t.Fatalf("revoke status=%d body=%s", status, body)
	}
	w.authLongAgo()
	// Version 3 still lists the device; only the newest version has to agree
	// with the devices the server knows.
	if status, body := w.sendHistory(w.owner.token, w.chain[2], w.chain[3]); status != http.StatusOK || historyVersion(t, body) != 4 {
		t.Fatalf("history status=%d body=%s", status, body)
	}
	w.wantServed(4)
}

func TestHistoryKeepsWhatItCanWhenALaterVersionNeedsAPerson(t *testing.T) {
	w := newDLWorld(t, true)
	stolen := w.linkSignedIn()
	backup := w.backup()
	w.publish(w.owner.token, w.frankStatement(w.owner, 0x31, w.owner.entry(), stolen.entry()))
	w.remove(stolen, w.owner.entry())
	w.restore(backup)
	w.authLongAgo()
	if status, body := w.sendHistory(w.owner.token, w.chain[2], w.chain[3]); status != http.StatusOK || historyVersion(t, body) != 3 {
		t.Fatalf("history status=%d body=%s", status, body)
	}
	w.wantServed(3)
	if status, body := w.sendHistory(w.owner.token, w.chain[2], w.chain[3]); status != http.StatusForbidden || !jsonErrorIs(body, "recent_auth_required") {
		t.Fatalf("the rest status=%d body=%s", status, body)
	}
	w.authNow()
	if status, body := w.sendHistory(w.owner.token, w.chain[2], w.chain[3]); status != http.StatusOK || historyVersion(t, body) != 4 {
		t.Fatalf("after the password status=%d body=%s", status, body)
	}
	w.wantServed(4)
}

// The restored server does not know a device linked after the backup: it has
// no row, session or key package for it. Its version stays refused, and so
// does everything after it while the newest version still lists it.
func TestHistoryRefusesADeviceTheServerDoesNotKnow(t *testing.T) {
	w := newDLWorld(t, true)
	backup := w.backup()
	lost := w.linkSignedIn() // v2
	w.publish(lost.token, w.frankStatement(lost, 0x21, w.owner.entry(), lost.entry()))
	w.restore(backup)
	w.authNow()
	if status, body := w.sendHistory(w.owner.token, w.chain[1], w.chain[2]); status != http.StatusConflict || !jsonErrorIs(body, "device_list_history_refused") {
		t.Fatalf("a list with an unknown device status=%d body=%s", status, body)
	}
	w.wantServed(1)

	// Linked and removed again since the backup: the newest version lists
	// only devices the server knows, so the whole run is taken.
	w.chain = append(w.chain, w.ownerStatement(devicelist.ChangeRemove, []devicelist.Entry{w.owner.entry()}, nil, w.owner))
	if status, body := w.sendHistory(w.owner.token, w.chain[1:]...); status != http.StatusOK || historyVersion(t, body) != 4 {
		t.Fatalf("linked and removed again status=%d body=%s", status, body)
	}
	w.wantServed(4)
	if w.count(`SELECT COUNT(*) FROM device_list_devices WHERE account_id = ? AND device_id = ? AND added_version = 2 AND removed_version = 4`, w.owner.accountID, lost.deviceID) != 1 {
		t.Fatal("the lost device's derived row is wrong")
	}
}

// A device row under the same id with another signing key is not the listed
// device.
func TestHistoryRefusesAListedDeviceWithAnotherKey(t *testing.T) {
	w := newDLWorld(t, true)
	backup := w.backup()
	lost := w.linkSignedIn()
	w.restore(backup)
	w.authNow()
	other := newDLActor(t, lost.deviceID)
	w.exec(`INSERT INTO devices(id, account_id, name, key_package, signing_key, auth_secret_hash, created_at) VALUES(?, ?, 'x', X'01', ?, 'h', '2026-11-07T00:00:00Z')`, lost.deviceID, w.owner.accountID, []byte(other.pub))
	if status, body := w.sendHistory(w.owner.token, w.chain[1]); status != http.StatusConflict || !jsonErrorIs(body, "device_list_history_refused") {
		t.Fatalf("status=%d body=%s", status, body)
	}
	w.wantServed(1)
}

// The server cannot tell a version signed long ago from one signed just now.
// So the route gives a stolen, signed-in device nothing the routes with a
// password refuse it: it takes no live device off the list and puts none on
// it, not even one the account has and its list does not name.
func TestHistoryGivesAStolenDeviceNoWayAroundThePassword(t *testing.T) {
	w := newDLWorld(t, true)
	stolen := w.linkSignedIn()
	w.authLongAgo()
	if status, body := w.sendHistory(stolen.token, dlSign(dlBodyAfter(w.owner.accountID, w.chain[1], t, devicelist.ChangeRemove, []devicelist.Entry{stolen.entry()}, nil), stolen)); status != http.StatusForbidden || !jsonErrorIs(body, "recent_auth_required") {
		t.Fatalf("a new removal of a live device status=%d body=%s", status, body)
	}
	ghost := newDLActor(t, "dev_"+strings.Repeat("7", 32))
	w.exec(`INSERT INTO devices(id, account_id, name, key_package, signing_key, auth_secret_hash, created_at) VALUES(?, ?, 'x', X'01', ?, 'h', '2026-11-07T00:00:00Z')`, ghost.deviceID, w.owner.accountID, []byte(ghost.pub))
	add := dlSign(dlBodyAfter(w.owner.accountID, w.chain[1], t, devicelist.ChangeAdd, []devicelist.Entry{w.owner.entry(), stolen.entry(), ghost.entry()}, nil), stolen)
	if status, body := w.sendHistory(stolen.token, add); status != http.StatusConflict || !jsonErrorIs(body, "device_list_history_refused") {
		t.Fatalf("a new device status=%d body=%s", status, body)
	}
	// Added and removed again it would be signed out here: the password again.
	remove := dlSign(dlBodyAfter(w.owner.accountID, add, t, devicelist.ChangeRemove, []devicelist.Entry{w.owner.entry(), stolen.entry()}, nil), stolen)
	if status, body := w.sendHistory(stolen.token, add, remove); status != http.StatusForbidden || !jsonErrorIs(body, "recent_auth_required") {
		t.Fatalf("added and removed status=%d body=%s", status, body)
	}
	// Nor does it write one the server never heard of into the chain, not
	// even to take it off again: each would use up a version and an id for good.
	unknown := newDLActor(t, "dev_"+strings.Repeat("8", 32))
	add = dlSign(dlBodyAfter(w.owner.accountID, w.chain[1], t, devicelist.ChangeAdd, []devicelist.Entry{w.owner.entry(), stolen.entry(), unknown.entry()}, nil), stolen)
	remove = dlSign(dlBodyAfter(w.owner.accountID, add, t, devicelist.ChangeRemove, []devicelist.Entry{w.owner.entry(), stolen.entry()}, nil), stolen)
	if status, body := w.sendHistory(stolen.token, add, remove); status != http.StatusForbidden || !jsonErrorIs(body, "recent_auth_required") {
		t.Fatalf("an unknown device added and removed status=%d body=%s", status, body)
	}
	w.wantServed(2)
	if n := w.count(`SELECT COUNT(*) FROM devices WHERE account_id = ? AND revoked_at IS NOT NULL`, w.owner.accountID); n != 0 {
		t.Fatalf("%d devices were revoked", n)
	}
	// A session with no device sends nothing.
	w.exec(`UPDATE sessions SET device_id = NULL WHERE device_id = ?`, stolen.deviceID)
	if status, body := w.sendHistory(stolen.token, w.chain...); status != http.StatusForbidden || !jsonErrorIs(body, "forbidden") {
		t.Fatalf("a session with no device status=%d body=%s", status, body)
	}
}

// A device removed after the backup is signed in again on the restored server,
// whose list still names it. It must not get a version of its own in before the
// removal comes back.
func TestHistoryDoesNotLetARemovedDeviceKeepItsRemovalOut(t *testing.T) {
	w := newDLWorld(t, true)
	removed := w.linkSignedIn()
	backup := w.backup()
	w.remove(removed, w.owner.entry())
	w.restore(backup)
	w.authLongAgo()
	guest := newDLActor(t, "dev_"+strings.Repeat("9", 32))
	add := dlSign(dlBodyAfter(w.owner.accountID, w.chain[1], t, devicelist.ChangeAdd, []devicelist.Entry{w.owner.entry(), removed.entry(), guest.entry()}, nil), removed)
	drop := dlSign(dlBodyAfter(w.owner.accountID, add, t, devicelist.ChangeRemove, []devicelist.Entry{w.owner.entry(), removed.entry()}, nil), removed)
	if status, body := w.sendHistory(removed.token, add, drop); status != http.StatusForbidden || !jsonErrorIs(body, "recent_auth_required") {
		t.Fatalf("the removed device status=%d body=%s", status, body)
	}
	w.wantServed(2)
	w.authNow()
	if status, body := w.sendHistory(w.owner.token, w.chain[2]); status != http.StatusOK || historyVersion(t, body) != 3 {
		t.Fatalf("the removal status=%d body=%s", status, body)
	}
	w.wantServed(3)
}

// The server's own recovery key record went back with the restore. A list
// that names another recovery key would not match it, so change 5 stays with
// its own route.
func TestHistoryRefusesARecoveryKeyChange(t *testing.T) {
	w := newDLWorld(t, true)
	w.authNow()
	listPub, _, _ := ed25519.GenerateKey(rand.Reader)
	setKey := w.ownerStatement(devicelist.ChangeRecoveryKey, []devicelist.Entry{w.owner.entry()}, listPub, w.owner)
	if status, body := w.sendHistory(w.owner.token, setKey); status != http.StatusConflict || !jsonErrorIs(body, "device_list_history_refused") {
		t.Fatalf("change 5 status=%d body=%s", status, body)
	}
	w.wantServed(1)
	// What comes before it is still taken; nothing after it is.
	w.chain = append(w.chain, w.frankStatement(w.owner, 0x31, w.owner.entry()))
	body := dlBodyAfter(w.owner.accountID, w.chain[1], t, devicelist.ChangeRecoveryKey, []devicelist.Entry{w.owner.entry()}, listPub)
	body.FrankKeys = dlParse(t, w.chain[1]).Body.FrankKeys
	if status, response := w.sendHistory(w.owner.token, w.chain[1], dlSign(body, w.owner)); status != http.StatusOK || historyVersion(t, response) != 2 {
		t.Fatalf("up to the change 5 status=%d body=%s", status, response)
	}
	w.wantServed(2)
}

func TestHistoryRefusesGapsChangedVersionsAndForeignLists(t *testing.T) {
	w := newDLWorld(t, true)
	tablet := w.linkSignedIn()
	alice := w.registerMember("alice", true)
	backup := w.backup()
	both := []devicelist.Entry{w.owner.entry(), tablet.entry()}
	w.publish(tablet.token, w.frankStatement(tablet, 0x21, both...))
	w.publish(w.owner.token, w.frankStatement(w.owner, 0x31, both...))
	w.restore(backup)
	w.authNow()

	stranger := newDLActor(t, "dev_"+strings.Repeat("9", 32))
	entryBody := func(mutate func(*devicelist.Body)) devicelist.Body {
		body := dlParse(t, w.chain[2]).Body
		mutate(&body)
		return body
	}
	otherGenesis := dlSign(dlBodyAfter(w.owner.accountID, nil, t, devicelist.ChangeGenesis, []devicelist.Entry{tablet.entry()}, nil), tablet)
	damaged := append([]byte(nil), w.chain[3]...)
	damaged[len(damaged)-1] ^= 1
	many := make([][]byte, 65)
	for i := range many {
		many[i] = w.chain[2]
	}
	cases := []struct {
		name       string
		statements [][]byte
		status     int
		code       string
	}{
		{"a gap after the head", [][]byte{w.chain[3]}, http.StatusConflict, "device_list_conflict"},
		{"a gap inside", [][]byte{w.chain[1], w.chain[3]}, http.StatusBadRequest, "invalid_device_list"},
		{"out of order", [][]byte{w.chain[3], w.chain[2]}, http.StatusBadRequest, "invalid_device_list"},
		{"a changed past version", [][]byte{otherGenesis, w.chain[1], w.chain[2]}, http.StatusConflict, "device_list_conflict"},
		{"a version after another past", [][]byte{dlSign(entryBody(func(b *devicelist.Body) { b.PrevHash = bytes.Repeat([]byte{3}, 32) }), tablet)}, http.StatusConflict, "device_list_conflict"},
		{"signed by a device not on the list", [][]byte{dlSign(entryBody(func(*devicelist.Body) {}), stranger)}, http.StatusBadRequest, "invalid_device_list"},
		{"signed in another device's name", [][]byte{devicelist.SignDevice(entryBody(func(*devicelist.Body) {}), tablet.deviceID, stranger.priv)}, http.StatusBadRequest, "invalid_device_list"},
		{"a damaged later version", [][]byte{w.chain[2], damaged}, http.StatusBadRequest, "invalid_device_list"},
		{"not a statement", [][]byte{[]byte("VDL1 garbage")}, http.StatusBadRequest, "invalid_device_list"},
		{"nothing", [][]byte{}, http.StatusBadRequest, "device_list_required"},
		{"too many", many, http.StatusBadRequest, "invalid_device_list"},
	}
	for _, test := range cases {
		status, body := w.sendHistory(w.owner.token, test.statements...)
		if status != test.status || !strings.Contains(string(body), `"`+test.code+`"`) {
			t.Errorf("%s: status=%d body=%s, want %d %s", test.name, status, body, test.status, test.code)
		}
		w.wantServed(2)
	}
	// Somebody else's list, sent by them or by a member of theirs.
	if status, body := w.sendHistory(alice.token, w.chain[2], w.chain[3]); status == http.StatusOK {
		t.Fatalf("another account stored the owner's list: %s", body)
	}
	if got := w.headVersion(alice.accountID); got != 1 {
		t.Fatalf("alice's head = %d", got)
	}
	w.wantServed(2)
	if status, _ := w.sendHistory("", w.chain[2]); status != http.StatusUnauthorized {
		t.Fatalf("without a session status=%d", status)
	}
}

// Histories that contradict each other stay as they are: what a sibling that
// had missed the lost versions signed after the restore is not replaced.
func TestHistoryDoesNotReplaceAContradictingVersion(t *testing.T) {
	w := newDLWorld(t, true)
	tablet := w.linkSignedIn()
	backup := w.backup()
	both := []devicelist.Entry{w.owner.entry(), tablet.entry()}
	fork := w.frankStatement(tablet, 0x41, both...)
	w.publish(w.owner.token, w.frankStatement(w.owner, 0x31, both...))
	w.restore(backup)
	w.authNow()
	if status, body := w.post(tablet.token, fork); status != http.StatusOK {
		t.Fatalf("the sibling's version status=%d body=%s", status, body)
	}
	lost := w.chain[2]
	w.chain = append(w.chain[:2:2], fork)
	for _, statements := range [][][]byte{{lost}, {w.chain[0], w.chain[1], lost}} {
		if status, body := w.sendHistory(w.owner.token, statements...); status != http.StatusConflict || !strings.Contains(string(body), "device_list_conflict") {
			t.Fatalf("status=%d body=%s", status, body)
		}
	}
	w.wantServed(3)
}

// The caller must be a device the newest version lists: a device the history
// itself takes off stores nothing, even its own genuine removal.
func TestHistoryIsRefusedFromADeviceItRemoves(t *testing.T) {
	w := newDLWorld(t, true)
	stolen := w.linkSignedIn()
	backup := w.backup()
	w.remove(stolen, w.owner.entry())
	w.restore(backup)
	w.authNow()
	if status, body := w.sendHistory(stolen.token, w.chain[2]); status != http.StatusConflict || !jsonErrorIs(body, "device_list_history_refused") {
		t.Fatalf("status=%d body=%s", status, body)
	}
	w.wantServed(2)
}

func TestTwoDevicesSendingHistoryAtOnceEndInOneList(t *testing.T) {
	w := newDLWorld(t, true)
	tablet := w.linkSignedIn()
	backup := w.backup()
	both := []devicelist.Entry{w.owner.entry(), tablet.entry()}
	w.publish(tablet.token, w.frankStatement(tablet, 0x21, both...))
	w.publish(w.owner.token, w.frankStatement(w.owner, 0x31, both...))
	for round := 0; round < 5; round++ {
		w.restore(backup)
		type answer struct {
			status int
			body   []byte
		}
		answers := make([]answer, 8)
		requests := make([]func() (int, []byte), len(answers))
		for i := range requests {
			token, statements := w.owner.token, w.chain[2:]
			if i%2 == 1 {
				// The tablet saw less, or sends the whole chain.
				token, statements = tablet.token, w.chain[2:3]
				if i%4 == 3 {
					statements = w.chain
				}
			}
			raw, err := json.Marshal(map[string]interface{}{"device_lists": statements})
			if err != nil {
				t.Fatal(err)
			}
			request := httptest.NewRequest(http.MethodPost, historyPath, bytes.NewReader(raw))
			request.Header.Set("Content-Type", "application/json")
			request.Header.Set("Authorization", "Bearer "+token)
			request.RemoteAddr = fmt.Sprintf("203.0.%d.%d:5000", 100+round, i+1)
			requests[i] = func() (int, []byte) {
				recorder := httptest.NewRecorder()
				w.handler.ServeHTTP(recorder, request)
				return recorder.Code, recorder.Body.Bytes()
			}
		}
		var wait sync.WaitGroup
		start := make(chan struct{})
		for i := range requests {
			wait.Add(1)
			go func(i int) {
				defer wait.Done()
				<-start
				answers[i].status, answers[i].body = requests[i]()
			}(i)
		}
		close(start)
		wait.Wait()
		for i, got := range answers {
			if got.status != http.StatusOK {
				t.Fatalf("round %d, upload %d: status=%d body=%s", round, i, got.status, got.body)
			}
		}
		w.wantServed(4)
	}
}

func TestHistoryAuditCarriesOnlyAccountVersionAndChange(t *testing.T) {
	w := newDLWorld(t, true)
	backup := w.backup()
	w.publish(w.owner.token, w.frankStatement(w.owner, 0x31, w.owner.entry()))
	w.restore(backup)
	if status, body := w.sendHistory(w.owner.token, w.chain[1]); status != http.StatusOK {
		t.Fatalf("status=%d body=%s", status, body)
	}
	var metadata string
	if err := w.db.QueryRow(`SELECT metadata_json FROM audit_events WHERE event_type = 'account.device_list_updated' ORDER BY id DESC LIMIT 1`).Scan(&metadata); err != nil {
		t.Fatal(err)
	}
	var decoded map[string]interface{}
	if err := json.Unmarshal([]byte(metadata), &decoded); err != nil || len(decoded) != 2 || decoded["version"] != 2.0 || decoded["change"] != 7.0 {
		t.Fatalf("audit metadata %s: %v", metadata, err)
	}
}
