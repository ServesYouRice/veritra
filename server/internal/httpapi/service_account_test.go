package httpapi_test

import (
	"bytes"
	"crypto/ed25519"
	"database/sql"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"go/ast"
	"go/parser"
	"go/token"
	"log/slog"
	"net/http"
	"net/http/httptest"

	"path/filepath"
	"regexp"
	"sort"
	"strconv"
	"strings"

	"testing"
	"time"

	"private-messenger/server/internal/app"
	"private-messenger/server/internal/config"
	"private-messenger/server/internal/devicelist"
	"private-messenger/server/internal/devicesig"
	"private-messenger/server/internal/domain"
	"private-messenger/server/internal/mlswire/mlswiretest"
	"private-messenger/server/internal/serviceauth"
)

// M6 service accounts (docs/sdk.md §5): enrollment, challenge-signed scoped
// tokens, the deny-by-default scope gate, consent rules, the per-device
// limit, and logs that carry no secret.

type svcWorld struct {
	t          *testing.T
	app        *app.App
	handler    http.Handler
	db         *sql.DB
	ownerToken string
	logs       *lockedBuffer
	source     int
	// botOwnerKey, when set, is the owner key every genesis list names.
	botOwnerKey ed25519.PrivateKey
}

type svcResponse struct {
	status int
	body   []byte
	header http.Header
}

func (r svcResponse) errorCode() string {
	var decoded struct {
		Error string `json:"error"`
	}
	_ = json.Unmarshal(r.body, &decoded)
	return decoded.Error
}

// newSvcWorld starts a server with every optional route on, a debug log
// captured, and service limits high enough for the route walk; mutate may
// change the config further.
func newSvcWorld(t *testing.T, mutate func(*config.Config)) *svcWorld {
	t.Helper()
	logs := &lockedBuffer{}
	logger := slog.New(slog.NewTextHandler(logs, &slog.HandlerOptions{Level: slog.LevelDebug}))
	application, handler, ownerToken, dbPath := newTestAppWithOwnerConfigLog(t, func(cfg *config.Config) {
		cfg.PublicOrigin = recoveryTestOrigin
		cfg.ScopedSync = true
		cfg.SealedSender = true
		cfg.C7History = true
		cfg.RateLimits.ServiceDevicePerMinute = 100000
		cfg.RateLimits.ServiceDeviceBurst = 10000
		if mutate != nil {
			mutate(cfg)
		}
	}, logger)
	return &svcWorld{t: t, app: application, handler: handler, db: openSessionTestDB(t, dbPath), ownerToken: ownerToken, logs: logs}
}

// do sends one request from a new client address, so the per-address
// limiter stays out of the way.
func (w *svcWorld) do(method, path, token string, body interface{}) svcResponse {
	w.t.Helper()
	var raw []byte
	if body != nil {
		var err error
		if raw, err = json.Marshal(body); err != nil {
			w.t.Fatal(err)
		}
	}
	req := httptest.NewRequest(method, path, bytes.NewReader(raw))
	req.Header.Set("Content-Type", "application/json")
	if token != "" {
		req.Header.Set("Authorization", "Bearer "+token)
	}
	w.source++
	req.RemoteAddr = fmt.Sprintf("198.18.%d.%d:4000", w.source/250, w.source%250+1)
	rec := httptest.NewRecorder()
	w.handler.ServeHTTP(rec, req)
	return svcResponse{status: rec.Code, body: rec.Body.Bytes(), header: rec.Header()}
}

func (w *svcWorld) expect(r svcResponse, status int, code string) {
	w.t.Helper()
	if r.status != status || (code != "" && r.errorCode() != code) {
		w.t.Fatalf("status=%d body=%s, want %d %s", r.status, r.body, status, code)
	}
}

func (w *svcWorld) decode(r svcResponse, into interface{}) {
	w.t.Helper()
	if err := json.Unmarshal(r.body, into); err != nil {
		w.t.Fatalf("decode %s: %v", r.body, err)
	}
}

func (w *svcWorld) exec(query string, args ...interface{}) {
	w.t.Helper()
	if _, err := w.db.Exec(query, args...); err != nil {
		w.t.Fatalf("exec %q: %v", query, err)
	}
}

type svcBot struct {
	accountID, deviceID string
	username            string
	priv                devicesig.Signer
	keyPackage          []byte
	code                string
}

// createCode asks for an enrollment code as token's holder.
func (w *svcWorld) createCode(token, username string) svcResponse {
	return w.do(http.MethodPost, "/api/v1/service-accounts", token, map[string]interface{}{"username": username})
}

// enrolBot runs the whole enrollment: code, reservation, registration.
func (w *svcWorld) enrolBot(username string) svcBot {
	w.t.Helper()
	return w.enrolBotWith(username, false)
}

// enrolBotWith also sends a change-1 genesis device list when genesis is set.
func (w *svcWorld) enrolBotWith(username string, genesis bool) svcBot {
	w.t.Helper()
	return w.enrolBotFor(w.ownerToken, username, genesis)
}

// enrolBotFor enrols a bot whose code ownerToken's holder creates, so that
// holder owns it.
func (w *svcWorld) enrolBotFor(ownerToken, username string, genesis bool) svcBot {
	w.t.Helper()
	created := w.createCode(ownerToken, username)
	w.expect(created, http.StatusCreated, "")
	if got := created.header.Get("Cache-Control"); got != "no-store" {
		w.t.Fatalf("enrollment code answer Cache-Control %q, want no-store", got)
	}
	var code struct {
		EnrollmentCode string    `json:"enrollment_code"`
		ExpiresAt      time.Time `json:"expires_at"`
	}
	w.decode(created, &code)
	if code.EnrollmentCode == "" || time.Until(code.ExpiresAt) > 24*time.Hour || time.Until(code.ExpiresAt) < 23*time.Hour {
		w.t.Fatalf("enrollment code response %s", created.body)
	}
	reserved := w.do(http.MethodPost, "/api/v1/service/enrollment", "", map[string]interface{}{"enrollment_code": code.EnrollmentCode})
	w.expect(reserved, http.StatusCreated, "")
	var reservation testEnrollment
	w.decode(reserved, &reservation)
	priv := newTestDeviceSigner(w.t)
	pub := priv.PublicKey()
	reservation.SigningKey, reservation.PrivateKey = pub, priv
	keyPackage := mlswiretest.KeyPackage()
	body := map[string]interface{}{
		"enrollment_code":    code.EnrollmentCode,
		"device_name":        username + " host",
		"device_key_package": keyPackage,
	}
	addEnrollmentProof(body, reservation)
	if genesis {
		actor := dlActor{deviceID: reservation.DeviceID, accountID: reservation.AccountID, pub: pub, priv: priv}
		list := dlBodyAfter(reservation.AccountID, nil, w.t, devicelist.ChangeGenesis, []devicelist.Entry{actor.entry()}, nil)
		if w.botOwnerKey != nil {
			list.OwnerKey = w.botOwnerKey.Public().(ed25519.PublicKey)
		}
		body["device_list"] = dlSign(list, actor)
	}
	registered := w.do(http.MethodPost, "/api/v1/service/register", "", body)
	w.expect(registered, http.StatusCreated, "")
	var decoded map[string]json.RawMessage
	w.decode(registered, &decoded)
	for _, forbidden := range []string{"token", "device_secret", "password"} {
		if _, ok := decoded[forbidden]; ok {
			w.t.Fatalf("service registration answered %q: %s", forbidden, registered.body)
		}
	}
	var account struct {
		Account struct {
			ID             string `json:"id"`
			Kind           string `json:"kind"`
			OwnerAccountID string `json:"owner_account_id"`
			Role           string `json:"role"`
		} `json:"account"`
		Device struct {
			ID string `json:"id"`
		} `json:"device"`
	}
	w.decode(registered, &account)
	if account.Account.ID != reservation.AccountID || account.Device.ID != reservation.DeviceID ||
		account.Account.Kind != "service" || account.Account.OwnerAccountID == "" || account.Account.Role != "member" {
		w.t.Fatalf("registration response %s", registered.body)
	}
	return svcBot{accountID: account.Account.ID, deviceID: account.Device.ID, username: username, priv: priv, keyPackage: keyPackage, code: code.EnrollmentCode}
}

type svcChallenge struct {
	ChallengeID string    `json:"challenge_id"`
	Challenge   []byte    `json:"challenge"`
	ExpiresAt   time.Time `json:"expires_at"`
}

func (w *svcWorld) challenge(deviceID string) svcChallenge {
	w.t.Helper()
	r := w.do(http.MethodPost, "/api/v1/service/auth/challenge", "", map[string]interface{}{"device_id": deviceID})
	w.expect(r, http.StatusCreated, "")
	if got := r.header.Get("Cache-Control"); got != "no-store" {
		w.t.Fatalf("challenge answer Cache-Control %q, want no-store", got)
	}
	var c svcChallenge
	w.decode(r, &c)
	if len(c.Challenge) != 32 || c.ChallengeID == "" || time.Until(c.ExpiresAt) > time.Minute {
		w.t.Fatalf("challenge response %s", r.body)
	}
	return c
}

func (b svcBot) sign(t *testing.T, c svcChallenge, accountID, deviceID string) []byte {
	t.Helper()
	message, err := serviceauth.Message(c.Challenge, accountID, deviceID)
	if err != nil {
		t.Fatal(err)
	}
	return b.priv.Sign(message)
}

func (w *svcWorld) redeem(c svcChallenge, deviceID string, signature []byte, scopes ...string) svcResponse {
	return w.do(http.MethodPost, "/api/v1/service/auth/token", "", map[string]interface{}{
		"challenge_id": c.ChallengeID, "device_id": deviceID, "signature": signature, "scopes": scopes,
	})
}

// token signs in as bot with scopes and returns the token.
func (w *svcWorld) token(bot svcBot, scopes ...string) string {
	w.t.Helper()
	c := w.challenge(bot.deviceID)
	r := w.redeem(c, bot.deviceID, bot.sign(w.t, c, bot.accountID, bot.deviceID), scopes...)
	w.expect(r, http.StatusCreated, "")
	if got := r.header.Get("Cache-Control"); got != "no-store" {
		w.t.Fatalf("token answer Cache-Control %q, want no-store", got)
	}
	var decoded struct {
		Token     string    `json:"token"`
		ExpiresAt time.Time `json:"expires_at"`
		Scopes    []string  `json:"scopes"`
	}
	w.decode(r, &decoded)
	want, _ := domain.ParseScopes(scopes)
	if decoded.Token == "" || strings.Join(decoded.Scopes, ",") != strings.Join(want, ",") ||
		time.Until(decoded.ExpiresAt) > 15*time.Minute || time.Until(decoded.ExpiresAt) < 14*time.Minute {
		w.t.Fatalf("token response %s", r.body)
	}
	return decoded.Token
}

func allScopes() []string {
	return []string{domain.ScopeSync, domain.ScopeMessagesSend, domain.ScopeConversationsJoin}
}

func (w *svcWorld) createGroup(token string, members ...string) string {
	w.t.Helper()
	r := w.do(http.MethodPost, "/api/v1/conversations", token, map[string]interface{}{"kind": "group", "member_account_ids": members})
	w.expect(r, http.StatusCreated, "")
	var conversation struct {
		ID string `json:"id"`
	}
	w.decode(r, &conversation)
	return conversation.ID
}

// The whole flow, with the server's log captured: no token, code,
// challenge, signature or key package may appear in it.
func TestServiceAccountFlowWorksAndLogsNoSecrets(t *testing.T) {
	w := newSvcWorld(t, nil)
	bot := w.enrolBot("alerts")

	// No password path reaches a service account.
	login := w.do(http.MethodPost, "/api/v1/auth/login", "", map[string]interface{}{"username": "alerts", "password": "!", "device_id": bot.deviceID, "device_secret": ""})
	w.expect(login, http.StatusUnauthorized, "invalid_credentials")
	// The code is spent.
	w.expect(w.do(http.MethodPost, "/api/v1/service/enrollment", "", map[string]interface{}{"enrollment_code": bot.code}), http.StatusBadRequest, "invalid_enrollment_code")

	c := w.challenge(bot.deviceID)
	signature := bot.sign(t, c, bot.accountID, bot.deviceID)
	r := w.redeem(c, bot.deviceID, signature, domain.ScopeSync, domain.ScopeMessagesSend)
	w.expect(r, http.StatusCreated, "")
	var issued struct {
		Token string `json:"token"`
	}
	w.decode(r, &issued)
	token := issued.Token
	// One use.
	w.expect(w.redeem(c, bot.deviceID, signature, domain.ScopeSync), http.StatusUnauthorized, "invalid_credentials")

	// A scoped call works; others are refused before their handler.
	w.expect(w.do(http.MethodGet, "/api/v1/conversations", token, nil), http.StatusOK, "")
	w.expect(w.do(http.MethodPost, "/api/v1/conversations", token, map[string]interface{}{"kind": "group"}), http.StatusForbidden, "scope_forbidden")
	w.expect(w.do(http.MethodPost, "/api/v1/invites", token, map[string]interface{}{"max_uses": 1}), http.StatusForbidden, "scope_forbidden")
	w.expect(w.do(http.MethodPost, "/api/v1/devices/me/key-packages", token, map[string]interface{}{}), http.StatusForbidden, "scope_forbidden")
	w.expect(w.do(http.MethodPost, "/api/v1/auth/reauth", token, map[string]interface{}{"password": "x", "device_secret": "y"}), http.StatusForbidden, "scope_forbidden")

	// The owner adds the bot to a group; the bot posts ciphertext there and
	// members see it labelled.
	conversationID := w.createGroup(w.ownerToken, bot.accountID)
	posted := w.do(http.MethodPost, "/api/v1/messages/envelopes", token, map[string]interface{}{
		"conversation_id": conversationID, "idempotency_key": "alert-1",
		"ciphertext": base64.StdEncoding.EncodeToString([]byte("opaque-ciphertext")), "crypto_protocol": "mls10-openmls-v1",
	})
	w.expect(posted, http.StatusCreated, "")
	members := w.do(http.MethodGet, "/api/v1/conversations/"+conversationID+"/members", w.ownerToken, nil)
	w.expect(members, http.StatusOK, "")
	var listed struct {
		Members []struct {
			AccountID string `json:"account_id"`
			Kind      string `json:"kind"`
		} `json:"members"`
	}
	w.decode(members, &listed)
	kinds := map[string]string{}
	for _, member := range listed.Members {
		kinds[member.AccountID] = member.Kind
	}
	if kinds[bot.accountID] != "service" || len(kinds) != 2 {
		t.Fatalf("members %s", members.body)
	}
	if bytes.Contains(members.body, []byte(`"kind":""`)) || strings.Count(string(members.body), `"kind"`) != 1 {
		t.Fatalf("a person carries a kind: %s", members.body)
	}
	// The bot reads the roster too.
	w.expect(w.do(http.MethodGet, "/api/v1/conversations/"+conversationID+"/members", token, nil), http.StatusOK, "")

	// The owner revokes the device: the token dies with it.
	revoked := w.do(http.MethodDelete, "/api/v1/service-accounts/"+bot.accountID+"/devices/"+bot.deviceID, w.ownerToken, nil)
	w.expect(revoked, http.StatusNoContent, "")
	w.expect(w.do(http.MethodGet, "/api/v1/conversations", token, nil), http.StatusUnauthorized, "")
	var revokedEvents, audits int
	if err := w.db.QueryRow(`SELECT COUNT(*) FROM sync_events WHERE event_type = 'device.revoked' AND account_id = ?`, bot.accountID).Scan(&revokedEvents); err != nil || revokedEvents != 1 {
		t.Fatalf("device.revoked events = %d (err %v)", revokedEvents, err)
	}
	if err := w.db.QueryRow(`SELECT COUNT(*) FROM audit_events WHERE event_type IN ('service_account.enrollment_created', 'service_account.created', 'service_account.token_issued', 'service_account.revoked')`).Scan(&audits); err != nil || audits != 4 {
		t.Fatalf("service audit events = %d (err %v)", audits, err)
	}
	// Audit metadata holds ids and scope names only.
	rows, err := w.db.Query(`SELECT metadata_json FROM audit_events WHERE event_type LIKE 'service_account.%'`)
	if err != nil {
		t.Fatal(err)
	}
	var metadata []string
	for rows.Next() {
		var value string
		if err := rows.Scan(&value); err != nil {
			t.Fatal(err)
		}
		metadata = append(metadata, value)
	}
	rows.Close()
	idOrScope := regexp.MustCompile(`^(acct|dev|svcenr)_[0-9a-f]{32}$|^[a-z:,]+$`)
	for _, value := range metadata {
		var fields map[string]string
		if err := json.Unmarshal([]byte(value), &fields); err != nil {
			t.Fatalf("audit metadata %s: %v", value, err)
		}
		for key, field := range fields {
			if !idOrScope.MatchString(field) {
				t.Fatalf("audit metadata %s=%q is not an id or scope list", key, field)
			}
		}
	}

	secrets := map[string]string{
		"token":                 token,
		"enrollment code":       bot.code,
		"challenge (base64)":    base64.StdEncoding.EncodeToString(c.Challenge),
		"challenge (hex)":       hex.EncodeToString(c.Challenge),
		"signature (base64)":    base64.StdEncoding.EncodeToString(signature),
		"signature (hex)":       hex.EncodeToString(signature),
		"key package (base64)":  base64.StdEncoding.EncodeToString(bot.keyPackage),
		"key package (hex)":     hex.EncodeToString(bot.keyPackage),
		"owner token":           w.ownerToken,
		"ciphertext":            base64.StdEncoding.EncodeToString([]byte("opaque-ciphertext")),
		"ciphertext plain form": "opaque-ciphertext",
	}
	logs := w.logs.String()
	if logs == "" {
		t.Fatal("no log output captured; the check would prove nothing")
	}
	for name, secret := range secrets {
		if secret != "" && strings.Contains(logs, secret) {
			t.Errorf("the log holds the %s", name)
		}
	}
}

// Every failed redemption is the same 401; scopes are checked first and
// unknown ones are a 400.
func TestServiceTokenFailuresAreUniform(t *testing.T) {
	w := newSvcWorld(t, nil)
	bot := w.enrolBot("botone")
	other := w.enrolBot("bottwo")

	c := w.challenge(bot.deviceID)
	good := bot.sign(t, c, bot.accountID, bot.deviceID)
	w.expect(w.redeem(c, bot.deviceID, good), http.StatusBadRequest, "invalid_scope")
	w.expect(w.redeem(c, bot.deviceID, good, "admin"), http.StatusBadRequest, "invalid_scope")
	w.expect(w.redeem(c, bot.deviceID, good, domain.ScopeSync, "attachments"), http.StatusBadRequest, "invalid_scope")

	flipped := append([]byte(nil), good...)
	flipped[0] ^= 1
	w.expect(w.redeem(c, bot.deviceID, flipped, domain.ScopeSync), http.StatusUnauthorized, "invalid_credentials")
	// The failed try spent the challenge.
	w.expect(w.redeem(c, bot.deviceID, good, domain.ScopeSync), http.StatusUnauthorized, "invalid_credentials")

	// Another device's challenge, its key, or its ids.
	c = w.challenge(bot.deviceID)
	w.expect(w.redeem(c, other.deviceID, other.sign(t, c, other.accountID, other.deviceID), domain.ScopeSync), http.StatusUnauthorized, "invalid_credentials")
	w.expect(w.redeem(c, bot.deviceID, other.sign(t, c, bot.accountID, bot.deviceID), domain.ScopeSync), http.StatusUnauthorized, "invalid_credentials")
	c = w.challenge(bot.deviceID)
	w.expect(w.redeem(c, bot.deviceID, bot.sign(t, c, other.accountID, other.deviceID), domain.ScopeSync), http.StatusUnauthorized, "invalid_credentials")
	c = w.challenge(bot.deviceID)
	w.expect(w.redeem(c, bot.deviceID, good[:63], domain.ScopeSync), http.StatusUnauthorized, "invalid_credentials")

	// Expired.
	c = w.challenge(bot.deviceID)
	w.exec(`UPDATE service_auth_challenges SET expires_at = ? WHERE id = ?`, time.Now().UTC().Add(-time.Second).Format(time.RFC3339Nano), c.ChallengeID)
	w.expect(w.redeem(c, bot.deviceID, bot.sign(t, c, bot.accountID, bot.deviceID), domain.ScopeSync), http.StatusUnauthorized, "invalid_credentials")

	// Unknown device ids and a person's device get the same 201 with a
	// challenge that never redeems.
	ownerDevice := ""
	if err := w.db.QueryRow(`SELECT d.id FROM devices d JOIN accounts a ON a.id = d.account_id WHERE a.role = 'owner'`).Scan(&ownerDevice); err != nil {
		t.Fatal(err)
	}
	for _, deviceID := range []string{"dev_00000000000000000000000000000000", ownerDevice} {
		decoy := w.challenge(deviceID)
		w.expect(w.redeem(decoy, deviceID, bot.sign(t, decoy, bot.accountID, deviceID), domain.ScopeSync), http.StatusUnauthorized, "invalid_credentials")
	}
	w.expect(w.do(http.MethodPost, "/api/v1/service/auth/challenge", "", map[string]interface{}{"device_id": ""}), http.StatusBadRequest, "invalid_device_id")
	w.expect(w.do(http.MethodPost, "/api/v1/service/auth/challenge", "", map[string]interface{}{"device_id": bot.deviceID, "extra": 1}), http.StatusBadRequest, "invalid_json")

	// Still fine with a fresh challenge.
	w.token(bot, domain.ScopeSync)
}

// A token is good for fifteen minutes from issue and no longer, never
// carries recent authentication, and dies with its device or account.
func TestServiceTokenLifetimeAndRecentAuth(t *testing.T) {
	w := newSvcWorld(t, nil)
	bot := w.enrolBot("lifebot")
	token := w.token(bot, allScopes()...)
	var expires, absolute string
	var recent sql.NullString
	if err := w.db.QueryRow(`SELECT expires_at, absolute_expires_at, recent_auth_at FROM sessions WHERE account_id = ?`, bot.accountID).Scan(&expires, &absolute, &recent); err != nil {
		t.Fatal(err)
	}
	if expires != absolute || recent.Valid {
		t.Fatalf("service session expires=%s absolute=%s recent=%v", expires, absolute, recent)
	}
	// Even a recent-auth timestamp written into the row opens nothing.
	w.exec(`UPDATE sessions SET recent_auth_at = ? WHERE account_id = ?`, time.Now().UTC().Format(time.RFC3339Nano), bot.accountID)
	for _, route := range []struct{ method, path string }{
		{http.MethodPost, "/api/v1/invites"},
		{http.MethodDelete, "/api/v1/devices/" + bot.deviceID},
		{http.MethodPatch, "/api/v1/admin/accounts/" + bot.accountID + "/status"},
		{http.MethodGet, "/api/v1/account/export"},
		{http.MethodDelete, "/api/v1/account"},
		{http.MethodPost, "/api/v1/auth/logout-all"},
		{http.MethodPost, "/api/v1/service-accounts"},
	} {
		r := w.do(route.method, route.path, token, map[string]interface{}{})
		w.expect(r, http.StatusForbidden, "scope_forbidden")
	}
	w.expect(w.do(http.MethodGet, "/api/v1/devices/me", token, nil), http.StatusOK, "")
	// Fifteen minutes on, it is over.
	past := time.Now().UTC().Add(-time.Second).Format(time.RFC3339Nano)
	w.exec(`UPDATE sessions SET expires_at = ?, absolute_expires_at = ? WHERE account_id = ?`, past, past, bot.accountID)
	w.expect(w.do(http.MethodGet, "/api/v1/devices/me", token, nil), http.StatusUnauthorized, "")

	// Logout works with any scope and ends the token.
	token = w.token(bot, domain.ScopeConversationsJoin)
	w.expect(w.do(http.MethodPost, "/api/v1/auth/logout", token, nil), http.StatusNoContent, "")
	w.expect(w.do(http.MethodPost, "/api/v1/devices/me/key-packages", token, map[string]interface{}{}), http.StatusUnauthorized, "")
}

func TestServiceAccountsStayOutOfDMsAndCommunities(t *testing.T) {
	w := newSvcWorld(t, nil)
	bot := w.enrolBot("dmbot")
	memberToken, memberID := registerMemberWithID(t, w.handler, w.ownerToken, "moddy")

	r := w.do(http.MethodPost, "/api/v1/conversations", w.ownerToken, map[string]interface{}{"kind": "dm", "member_account_ids": []string{bot.accountID}})
	w.expect(r, http.StatusForbidden, "service_account_not_allowed")
	r = w.do(http.MethodPost, "/api/v1/conversations", memberToken, map[string]interface{}{"kind": "dm", "member_account_ids": []string{bot.accountID}})
	w.expect(r, http.StatusForbidden, "service_account_not_allowed")

	group := w.createGroup(w.ownerToken, memberID)
	w.expect(w.do(http.MethodPost, "/api/v1/conversations/"+group+"/members", w.ownerToken, map[string]interface{}{"account_id": memberID, "role": "moderator"}), http.StatusOK, "")
	// A moderator manages people, not bots.
	w.expect(w.do(http.MethodPost, "/api/v1/conversations/"+group+"/members", memberToken, map[string]interface{}{"account_id": bot.accountID}), http.StatusForbidden, "forbidden")
	w.expect(w.do(http.MethodPost, "/api/v1/conversations/"+group+"/members", w.ownerToken, map[string]interface{}{"account_id": bot.accountID, "role": "admin"}), http.StatusForbidden, "service_account_not_allowed")
	w.expect(w.do(http.MethodPost, "/api/v1/conversations/"+group+"/members", w.ownerToken, map[string]interface{}{"account_id": bot.accountID}), http.StatusOK, "")

	r = w.do(http.MethodPost, "/api/v1/communities", w.ownerToken, map[string]interface{}{})
	w.expect(r, http.StatusCreated, "")
	var community struct {
		ID string `json:"id"`
	}
	w.decode(r, &community)
	w.expect(w.do(http.MethodPost, "/api/v1/communities/"+community.ID+"/members", w.ownerToken, map[string]interface{}{"account_id": bot.accountID}), http.StatusForbidden, "service_account_not_allowed")
}

func TestServiceAccountManagementIsForOwnersAndAdmins(t *testing.T) {
	w := newSvcWorld(t, nil)
	memberToken, memberID := registerMemberWithID(t, w.handler, w.ownerToken, "plainmember")
	w.expect(w.createCode(memberToken, "memberbot"), http.StatusForbidden, "")
	w.expect(w.createCode(w.ownerToken, "x"), http.StatusBadRequest, "invalid_username")
	w.expect(w.createCode(w.ownerToken, "owner"), http.StatusConflict, "username_taken")
	w.expect(w.do(http.MethodPost, "/api/v1/service-accounts", w.ownerToken, map[string]interface{}{"username": "longbot", "expires_in_seconds": 8 * 24 * 3600}), http.StatusBadRequest, "invalid_expiry")
	bot := w.enrolBot("listbot")
	w.expect(w.createCode(w.ownerToken, "listbot"), http.StatusConflict, "username_taken")
	botToken := w.token(bot, allScopes()...)

	type listing struct {
		ServiceAccounts []struct {
			ID             string `json:"id"`
			Username       string `json:"username"`
			OwnerAccountID string `json:"owner_account_id"`
			Status         string `json:"status"`
			Devices        []struct {
				ID        string     `json:"id"`
				CreatedAt time.Time  `json:"created_at"`
				RevokedAt *time.Time `json:"revoked_at"`
			} `json:"devices"`
		} `json:"service_accounts"`
	}
	var owned listing
	r := w.do(http.MethodGet, "/api/v1/service-accounts", w.ownerToken, nil)
	w.expect(r, http.StatusOK, "")
	w.decode(r, &owned)
	if len(owned.ServiceAccounts) != 1 || owned.ServiceAccounts[0].ID != bot.accountID || owned.ServiceAccounts[0].Username != "listbot" ||
		owned.ServiceAccounts[0].Status != "active" || len(owned.ServiceAccounts[0].Devices) != 1 || owned.ServiceAccounts[0].Devices[0].ID != bot.deviceID {
		t.Fatalf("owner's listing %s", r.body)
	}
	var mine listing
	r = w.do(http.MethodGet, "/api/v1/service-accounts", memberToken, nil)
	w.expect(r, http.StatusOK, "")
	w.decode(r, &mine)
	if len(mine.ServiceAccounts) != 0 {
		t.Fatalf("a member sees someone else's bots: %s", r.body)
	}
	w.expect(w.do(http.MethodGet, "/api/v1/service-accounts", botToken, nil), http.StatusForbidden, "scope_forbidden")
	// The admin listing labels the bot.
	r = w.do(http.MethodGet, "/api/v1/admin/accounts", w.ownerToken, nil)
	w.expect(r, http.StatusOK, "")
	if strings.Count(string(r.body), `"kind":"service"`) != 1 {
		t.Fatalf("admin listing %s", r.body)
	}

	// Only the owner (or an instance admin) revokes or suspends. Anyone else
	// gets the same 404 for someone else's bot as for an id that is none,
	// so the route does not say which ids are bots.
	unknown := "acct_00000000000000000000000000000000"
	for _, target := range []string{bot.accountID, unknown, memberID} {
		revoke := w.do(http.MethodDelete, "/api/v1/service-accounts/"+target+"/devices/"+bot.deviceID, memberToken, nil)
		w.expect(revoke, http.StatusNotFound, "not_found")
		suspend := w.do(http.MethodPatch, "/api/v1/service-accounts/"+target+"/status", memberToken, map[string]interface{}{"status": "suspended"})
		w.expect(suspend, http.StatusNotFound, "not_found")
		if string(revoke.body) != string(suspend.body) {
			t.Fatalf("refusals differ: %s and %s", revoke.body, suspend.body)
		}
	}
	w.expect(w.do(http.MethodDelete, "/api/v1/service-accounts/"+unknown+"/devices/"+bot.deviceID, w.ownerToken, nil), http.StatusNotFound, "")

	w.expect(w.do(http.MethodPatch, "/api/v1/service-accounts/"+bot.accountID+"/status", w.ownerToken, map[string]interface{}{"status": "suspended"}), http.StatusOK, "")
	w.expect(w.do(http.MethodGet, "/api/v1/devices/me", botToken, nil), http.StatusUnauthorized, "")
	decoy := w.challenge(bot.deviceID)
	w.expect(w.redeem(decoy, bot.deviceID, bot.sign(t, decoy, bot.accountID, bot.deviceID), domain.ScopeSync), http.StatusUnauthorized, "invalid_credentials")
	w.expect(w.do(http.MethodPatch, "/api/v1/service-accounts/"+bot.accountID+"/status", w.ownerToken, map[string]interface{}{"status": "active"}), http.StatusOK, "")
	w.token(bot, domain.ScopeSync)

	w.expect(w.do(http.MethodDelete, "/api/v1/service-accounts/"+bot.accountID+"/devices/"+bot.deviceID, w.ownerToken, nil), http.StatusNoContent, "")
	r = w.do(http.MethodGet, "/api/v1/service-accounts", w.ownerToken, nil)
	var after listing
	w.decode(r, &after)
	if len(after.ServiceAccounts) != 1 || after.ServiceAccounts[0].Devices[0].RevokedAt == nil {
		t.Fatalf("listing after revocation %s", r.body)
	}
	decoy = w.challenge(bot.deviceID)
	w.expect(w.redeem(decoy, bot.deviceID, bot.sign(t, decoy, bot.accountID, bot.deviceID), domain.ScopeSync), http.StatusUnauthorized, "invalid_credentials")
}

// Each service device has its own token bucket on top of the address and
// account budgets.
func TestServiceDeviceRateLimit(t *testing.T) {
	w := newSvcWorld(t, func(cfg *config.Config) {
		cfg.RateLimits.ServiceDevicePerMinute = 6
		cfg.RateLimits.ServiceDeviceBurst = 2
	})
	bot := w.enrolBot("busybot")
	other := w.enrolBot("quietbot")
	token := w.token(bot, domain.ScopeSync)
	otherToken := w.token(other, domain.ScopeSync)
	w.expect(w.do(http.MethodGet, "/api/v1/devices/me", token, nil), http.StatusOK, "")
	w.expect(w.do(http.MethodGet, "/api/v1/devices/me", token, nil), http.StatusOK, "")
	limited := w.do(http.MethodGet, "/api/v1/devices/me", token, nil)
	w.expect(limited, http.StatusTooManyRequests, "rate_limited")
	if seconds, err := strconv.Atoi(limited.header.Get("Retry-After")); err != nil || seconds < 1 || seconds > 60 {
		t.Fatalf("Retry-After %q", limited.header.Get("Retry-After"))
	}
	// Another bot and the owner are unaffected.
	w.expect(w.do(http.MethodGet, "/api/v1/devices/me", otherToken, nil), http.StatusOK, "")
	for i := 0; i < 5; i++ {
		w.expect(w.do(http.MethodGet, "/api/v1/devices/me", w.ownerToken, nil), http.StatusOK, "")
	}
}

// registeredRoutes reads every mux registration in this package's source,
// resolving constants and local prefixes, so a route added later is walked
// without anyone listing it here.
func registeredRoutes(t *testing.T) []string {
	t.Helper()
	files, err := filepath.Glob("*.go")
	if err != nil {
		t.Fatal(err)
	}
	fset := token.NewFileSet()
	var parsed []*ast.File
	for _, name := range files {
		if strings.HasSuffix(name, "_test.go") {
			continue
		}
		file, err := parser.ParseFile(fset, name, nil, 0)
		if err != nil {
			t.Fatal(err)
		}
		parsed = append(parsed, file)
	}
	values := map[string]ast.Expr{}
	for _, file := range parsed {
		ast.Inspect(file, func(node ast.Node) bool {
			switch n := node.(type) {
			case *ast.ValueSpec:
				for i, name := range n.Names {
					if i < len(n.Values) {
						values[name.Name] = n.Values[i]
					}
				}
			case *ast.AssignStmt:
				if n.Tok == token.DEFINE && len(n.Lhs) == len(n.Rhs) {
					for i, lhs := range n.Lhs {
						if ident, ok := lhs.(*ast.Ident); ok {
							values[ident.Name] = n.Rhs[i]
						}
					}
				}
			}
			return true
		})
	}
	var eval func(ast.Expr) (string, bool)
	eval = func(expr ast.Expr) (string, bool) {
		switch e := expr.(type) {
		case *ast.BasicLit:
			if e.Kind != token.STRING {
				return "", false
			}
			s, err := strconv.Unquote(e.Value)
			return s, err == nil
		case *ast.BinaryExpr:
			if e.Op != token.ADD {
				return "", false
			}
			left, ok1 := eval(e.X)
			right, ok2 := eval(e.Y)
			return left + right, ok1 && ok2
		case *ast.ParenExpr:
			return eval(e.X)
		case *ast.Ident:
			if value, ok := values[e.Name]; ok {
				return eval(value)
			}
		}
		return "", false
	}
	var routes []string
	for _, file := range parsed {
		ast.Inspect(file, func(node ast.Node) bool {
			call, ok := node.(*ast.CallExpr)
			if !ok || len(call.Args) == 0 {
				return true
			}
			selector, ok := call.Fun.(*ast.SelectorExpr)
			if !ok || (selector.Sel.Name != "HandleFunc" && selector.Sel.Name != "Handle") {
				return true
			}
			if receiver, ok := selector.X.(*ast.Ident); !ok || receiver.Name != "mux" {
				return true
			}
			pattern, ok := eval(call.Args[0])
			if !ok {
				t.Fatalf("%s: cannot read the route pattern; teach registeredRoutes this form", fset.Position(call.Pos()))
			}
			routes = append(routes, pattern)
			return true
		})
	}
	sort.Strings(routes)
	if len(routes) < 150 {
		t.Fatalf("only %d routes found; the parser is missing registrations", len(routes))
	}
	return routes
}

var routeParameter = regexp.MustCompile(`\{[^}]*\}`)

type routeProbe struct{ method, path string }

// probesFor turns a mux pattern into concrete requests: its own method (or
// every method when it has none), path parameters filled in, and a prefix
// pattern probed one, two and three segments deep.
func probesFor(pattern string) []routeProbe {
	methods := []string{http.MethodGet, http.MethodPost, http.MethodPut, http.MethodPatch, http.MethodDelete}
	path := pattern
	if method, rest, ok := strings.Cut(pattern, " "); ok {
		methods, path = []string{method}, rest
	}
	path = routeParameter.ReplaceAllString(path, "probe1")
	paths := []string{path}
	if strings.HasSuffix(path, "/") {
		paths = []string{path + "probe1", path + "probe1/probe2", path + "probe1/probe2/probe3"}
	}
	var probes []routeProbe
	for _, method := range methods {
		for _, p := range paths {
			probes = append(probes, routeProbe{method, p})
		}
	}
	return probes
}

// The route walk: for every registered route, a service token holding
// every scope reaches the handler only when the route is on the allow-list.
// Any other route either answers 403 scope_forbidden or never looks at the
// token at all (it answers exactly as it does without one, and that answer
// is not the 401 of a session check).
func TestServiceTokenReachesOnlyTheAllowList(t *testing.T) {
	w := newSvcWorld(t, nil)
	bot := w.enrolBot("walkbot")
	token := w.token(bot, allScopes()...)
	routes := registeredRoutes(t)

	// Every allow-list entry names a route the server has.
	normalize := func(s string) string { return routeParameter.ReplaceAllString(s, "{}") }
	known := map[string]bool{}
	var prefixes []string
	for _, route := range routes {
		known[normalize(route)] = true
		if !strings.Contains(route, " ") && strings.HasSuffix(route, "/") {
			prefixes = append(prefixes, route)
		}
	}
	for entry := range domain.ServiceRouteList() {
		if known[normalize(entry)] {
			continue
		}
		_, path, _ := strings.Cut(entry, " ")
		covered := false
		for _, prefix := range prefixes {
			if strings.HasPrefix(path, prefix) {
				covered = true
			}
		}
		if !covered {
			t.Errorf("allow-list entry %s matches no registered route", entry)
		}
	}

	// The allow-list entries a subroute serves are probed directly too.
	walk := append([]string(nil), routes...)
	for entry := range domain.ServiceRouteList() {
		walk = append(walk, entry)
	}
	seen := map[routeProbe]bool{}
	allowed, refused, public := 0, 0, 0
	for _, route := range walk {
		for _, probe := range probesFor(route) {
			if seen[probe] || (probe.method == http.MethodPost && probe.path == "/api/v1/auth/logout") {
				continue
			}
			seen[probe] = true
			withToken := w.do(probe.method, probe.path, token, nil)
			if _, open := domain.RequiredServiceScope(probe.method, probe.path); open {
				allowed++
				if withToken.status == http.StatusForbidden && withToken.errorCode() == "scope_forbidden" {
					t.Errorf("%s %s is on the allow-list but was refused", probe.method, probe.path)
				}
				if withToken.status == http.StatusUnauthorized {
					t.Fatalf("%s %s answered 401: the walk's token died (%s)", probe.method, probe.path, withToken.body)
				}
				continue
			}
			if withToken.status == http.StatusForbidden && withToken.errorCode() == "scope_forbidden" {
				refused++
				continue
			}
			// L2-3: a sealed post refuses any Authorization header outright.
			if withToken.status == http.StatusBadRequest && withToken.errorCode() == "sealed_request_authenticated" {
				refused++
				continue
			}
			without := w.do(probe.method, probe.path, "", nil)
			if without.status == withToken.status && bytes.Equal(without.body, withToken.body) &&
				without.status != http.StatusUnauthorized && without.status != http.StatusTooManyRequests {
				public++
				continue
			}
			t.Errorf("%s %s (route %q): a service token got %d %s, not scope_forbidden; without a token %d %s",
				probe.method, probe.path, route, withToken.status, withToken.body, without.status, without.body)
		}
	}
	// The token is still alive, so no refusal above came from a dead session.
	w.expect(w.do(http.MethodGet, "/api/v1/devices/me", token, nil), http.StatusOK, "")
	if allowed < len(domain.ServiceRouteList())-1 || refused < 150 {
		t.Fatalf("walk too small: %d allowed, %d refused, %d public", allowed, refused, public)
	}
	t.Logf("route walk: %d allowed, %d refused, %d never read a token", allowed, refused, public)
}

// A service registration takes the genesis device list exactly as
// /register does: stored as version 1, its device listed, and a bad one
// refuses the whole registration.
func TestServiceRegistrationStoresTheGenesisDeviceList(t *testing.T) {
	w := newSvcWorld(t, nil)
	bot := w.enrolBotWith("listedbot", true)
	var head, listed int
	if err := w.db.QueryRow(`SELECT COALESCE(MAX(version), 0) FROM device_list_versions WHERE account_id = ?`, bot.accountID).Scan(&head); err != nil || head != 1 {
		t.Fatalf("head version %d (err %v)", head, err)
	}
	if err := w.db.QueryRow(`SELECT COUNT(*) FROM device_list_devices WHERE account_id = ? AND device_id = ? AND removed_version IS NULL`, bot.accountID, bot.deviceID).Scan(&listed); err != nil || listed != 1 {
		t.Fatalf("listed devices %d (err %v)", listed, err)
	}
	// A member who shares a group reads the bot's list.
	w.createGroup(w.ownerToken, bot.accountID)
	r := w.do(http.MethodGet, "/api/v1/accounts/"+bot.accountID+"/device-list", w.ownerToken, nil)
	w.expect(r, http.StatusOK, "")

	// A genesis signed by another key is refused and nothing is created.
	created := w.createCode(w.ownerToken, "badlistbot")
	w.expect(created, http.StatusCreated, "")
	var code struct {
		EnrollmentCode string `json:"enrollment_code"`
	}
	w.decode(created, &code)
	reserved := w.do(http.MethodPost, "/api/v1/service/enrollment", "", map[string]interface{}{"enrollment_code": code.EnrollmentCode})
	w.expect(reserved, http.StatusCreated, "")
	var reservation testEnrollment
	w.decode(reserved, &reservation)
	priv := newTestDeviceSigner(t)
	reservation.SigningKey, reservation.PrivateKey = priv.PublicKey(), priv
	body := map[string]interface{}{"enrollment_code": code.EnrollmentCode, "device_name": "host", "device_key_package": mlswiretest.KeyPackage()}
	addEnrollmentProof(body, reservation)
	other := newTestDeviceSigner(t)
	stranger := dlActor{deviceID: reservation.DeviceID, accountID: reservation.AccountID, pub: other.PublicKey(), priv: other}
	body["device_list"] = dlSign(dlBodyAfter(reservation.AccountID, nil, t, devicelist.ChangeGenesis, []devicelist.Entry{stranger.entry()}, nil), stranger)
	w.expect(w.do(http.MethodPost, "/api/v1/service/register", "", body), http.StatusBadRequest, "invalid_device_list")
	var accounts int
	if err := w.db.QueryRow(`SELECT COUNT(*) FROM accounts WHERE id = ?`, reservation.AccountID).Scan(&accounts); err != nil || accounts != 0 {
		t.Fatalf("a refused registration left %d accounts (err %v)", accounts, err)
	}
	// The code survives the refusal.
	w.expect(w.do(http.MethodPost, "/api/v1/service/enrollment", "", map[string]interface{}{"enrollment_code": code.EnrollmentCode}), http.StatusCreated, "")
}

// The commit route is closed to bots even for a member of the group with
// every scope (coordinator decision: a bot never stages commits).
func TestServiceTokenCannotCommit(t *testing.T) {
	w := newSvcWorld(t, nil)
	bot := w.enrolBot("commitbot")
	token := w.token(bot, allScopes()...)
	conversationID := w.createGroup(w.ownerToken, bot.accountID)
	for _, path := range []string{
		"/api/v1/conversations/" + conversationID + "/mls/commits",
		"/api/v1/conversations/" + conversationID + "/mls/messages",
		"/api/v1/conversations/" + conversationID + "/key-packages/claim",
	} {
		w.expect(w.do(http.MethodPost, path, token, map[string]interface{}{}), http.StatusForbidden, "scope_forbidden")
	}
}
