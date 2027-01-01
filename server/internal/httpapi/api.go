package httpapi

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"log/slog"
	"math"
	"net/http"
	"net/mail"
	"strconv"
	"strings"
	"sync"
	"time"

	"private-messenger/server/internal/admission"
	"private-messenger/server/internal/attest"
	"private-messenger/server/internal/auth"
	"private-messenger/server/internal/domain"
	"private-messenger/server/internal/messaging"
	"private-messenger/server/internal/mlswire"
	"private-messenger/server/internal/push"
	"private-messenger/server/internal/realtime"
	"private-messenger/server/internal/storage"
	"private-messenger/server/internal/uploads"
	"private-messenger/server/internal/webrtc"
)

type API struct {
	Store               *storage.Store
	Hub                 *realtime.Hub
	Blobs               uploads.Store
	Log                 *slog.Logger
	SetupToken          string
	DefaultInstanceName string
	PasswordCost        int
	Messages            *messaging.Service
	Push                push.Provider
	VAPIDPublicKey      string
	PushProviders       []string
	pushTestMu          sync.Mutex
	pushWakes           accountWakes
	pushTestLast        map[string]time.Time
	TURNURLs            []string
	TURNSharedSecret    string
	// RoomMedia is nil while group calls are off (B6): rooms answer rooms_unavailable.
	RoomMedia        webrtc.RoomMedia
	ClientIdentities *ClientIdentityResolver
	LoginBackoff     *LoginBackoff
	// Passkeys is nil while passkeys are off (B7).
	Passkeys      *PasskeyService
	Ready         func() bool
	typing        typingLimiter
	deliveries    deliveryQueue
	passwordsOnce sync.Once
	passwords     *auth.Passwords
	// Budget meters fan-out writes per account and Admission counts refusals;
	// LowDisk reports a nearly full data file system (admission.go). All
	// three are optional.
	Budget    *admission.Budget
	Admission *admission.Counters
	LowDisk   func() bool
	// beforeWebSocketRegister is a test hook run between WebSocket
	// authentication and hub registration. It is nil in production.
	beforeWebSocketRegister func()
	// applyDeliveries replaces Store.ApplyDeliveries in tests.
	applyDeliveries func(ctx context.Context, accountID string, advances []storage.DeliveryAdvance) ([]storage.DeliveryAdvance, error)
	// MaxAttachmentBytes is the operator's per-file cap (plaintext); zero
	// means the default. The setup status tells clients, the upload enforces it.
	MaxAttachmentBytes int64
	// PublicOrigin is the canonical origin recovery proofs are checked
	// against (config.PublicOrigin). Empty turns account recovery off.
	PublicOrigin string
	// RecoveryActiveWindow, RecoveryWait and RecoveryFailureCap tune K0
	// recovery (D78, D79); zero means the default.
	RecoveryActiveWindow time.Duration
	RecoveryWait         time.Duration
	RecoveryFailureCap   int
	// ScopedSync turns on the per-scope sync routes (scoped_sync_handlers.go).
	// Off, they are not registered and answer 404.
	ScopedSync bool
	// C7History mirrors config.C7History for the setup status (c7_history).
	C7History bool
	// SealedSender registers the L2-3 sealed sender routes
	// (sealed_handlers.go); off, they answer 404. SealedTokensPerDay is the
	// daily token cap per account and conversation (200 when zero).
	SealedSender       bool
	SealedTokensPerDay int
	// sealedReaders caches the device ids already recorded as reading
	// sealed events (noteSealedReader), so a sync page writes at most once
	// per device and process.
	sealedReaders sync.Map
	// Attest is the L3 proof hook. Nil (the default) leaves
	// GET /api/v1/attestation unregistered, so it answers 404.
	Attest       attest.Provider
	TLSKeyHash   [32]byte
	ClaimedBuild ClaimedBuild
	// ServiceLimits is the per-device token bucket for service principals
	// (M6); nil uses DefaultServicePerMinute and DefaultServiceBurst.
	ServiceLimits *ServiceRateLimiter
	serviceOnce   sync.Once
}

// passwordService returns the account password verifier. PasswordCost is the
// legacy bcrypt cost it uses for timing equalisation; new hashes are Argon2id.
func (a *API) passwordService() *auth.Passwords {
	a.passwordsOnce.Do(func() {
		a.passwords = auth.NewPasswords(a.Store, a.PasswordCost, a.Log)
	})
	return a.passwords
}

func (a *API) clientIP(r *http.Request) string {
	return a.ClientIdentities.ClientIP(r)
}

func (a *API) Register(mux *http.ServeMux) {
	mux.HandleFunc("GET /livez", a.liveness)
	mux.HandleFunc("GET /healthz", a.health)
	mux.HandleFunc("GET /readyz", a.readiness)
	mux.HandleFunc("GET /api/v1/health", a.health)
	if a.Attest != nil && a.Attest.Kind() != "none" {
		mux.HandleFunc("GET /api/v1/attestation", a.attestation)
	}
	registerWebPages(mux)
	mux.HandleFunc("GET /api/v1/setup/status", a.setupStatus)
	mux.HandleFunc("GET /api/v1/recovery", a.recoverBackup)
	mux.HandleFunc("POST /api/v1/setup/owner/enrollment", a.reserveOwnerEnrollment)
	mux.HandleFunc("POST /api/v1/setup/owner", a.createOwner)
	mux.HandleFunc("POST /api/v1/auth/login", a.login)
	mux.HandleFunc("POST /api/v1/auth/passkey/options", a.passkeyLoginOptions)
	mux.HandleFunc("POST /api/v1/auth/passkey", a.passkeyLogin)
	mux.HandleFunc("GET /.well-known/assetlinks.json", a.assetLinks)
	mux.HandleFunc("GET /.well-known/apple-app-site-association", a.appleAssociation)
	mux.HandleFunc("GET /api/v1/account/passkeys", a.withAuth(a.listPasskeys))
	mux.HandleFunc("POST /api/v1/account/passkeys/options", a.withRecentAuth(a.passkeyRegisterOptions))
	mux.HandleFunc("POST /api/v1/account/passkeys", a.withRecentAuth(a.passkeyRegister))
	mux.HandleFunc("PATCH /api/v1/account/passkeys/{id}", a.withAuth(a.renamePasskey))
	mux.HandleFunc("DELETE /api/v1/account/passkeys/{id}", a.withRecentAuth(a.deletePasskey))
	mux.HandleFunc("POST /api/v1/auth/reauth", a.withAuth(a.reauthenticate))
	mux.HandleFunc("POST /api/v1/auth/logout", a.withAuth(a.logout))
	mux.HandleFunc("POST /api/v1/auth/logout-all", a.withRecentAuth(a.logoutAll))
	mux.HandleFunc("POST /api/v1/account/password", a.withRecentAuth(a.changePassword))
	mux.HandleFunc("POST /api/v1/register", a.register)
	a.registerServiceAccountRoutes(mux)
	mux.HandleFunc("POST /api/v1/register/enrollment", a.reserveRegistrationEnrollment)
	mux.HandleFunc("POST /api/v1/invites", a.withRecentAuth(a.createInvite))
	mux.HandleFunc("GET /api/v1/invites", a.withAuth(a.listInvites))
	mux.HandleFunc("DELETE /api/v1/invites/{id}", a.withRecentAuth(a.revokeInvite))
	mux.HandleFunc("GET /api/v1/devices/me", a.withAuth(a.listDevices))
	mux.HandleFunc("POST /api/v1/devices/me/key-packages", a.withAuth(a.publishDeviceKeyPackages))
	mux.HandleFunc("DELETE /api/v1/devices/{id}", a.withRecentAuth(a.revokeDevice))
	mux.HandleFunc("POST /api/v1/device-links", a.withRecentAuth(a.createDeviceLink))
	mux.HandleFunc("POST /api/v1/device-links/claim-enrollment", a.reserveDeviceLinkEnrollment)
	mux.HandleFunc("POST /api/v1/device-links/claim", a.claimDeviceLink)
	a.registerDeviceLinkV3Routes(mux)
	a.registerAccountRecoveryRoutes(mux)
	a.registerDeviceListRoutes(mux)
	mux.HandleFunc("POST /api/v1/communities", a.withAuth(a.withWriteBudget(a.createCommunity)))
	mux.HandleFunc("GET /api/v1/communities", a.withAuth(a.listCommunities))
	a.registerMembershipInviteRoutes(mux)
	a.registerProfileRoutes(mux)
	a.registerChannelMoveRoutes(mux)
	a.registerSuccessionRoutes(mux)
	mux.HandleFunc("POST /api/v1/conversations", a.withAuth(a.withWriteBudget(a.createConversation)))
	mux.HandleFunc("GET /api/v1/conversations", a.withAuth(a.listConversations))
	mux.HandleFunc("POST /api/v1/conversations/{id}/key-packages/claim", a.withAuth(a.withWriteBudget(a.claimConversationKeyPackages)))
	mux.HandleFunc("POST /api/v1/conversations/{id}/mls/messages", a.withAuth(a.withWriteBudget(a.createMLSMessage)))
	mux.HandleFunc("POST /api/v1/conversations/{id}/mls/commits", a.withAuth(a.withWriteBudget(a.createMLSCommitBundle)))
	mux.HandleFunc("GET /api/v1/mls/pending-changes", a.withAuth(a.listMLSPendingChanges))
	mux.HandleFunc("GET /api/v1/mls/messages", a.withAuth(a.listMLSMessages))
	mux.HandleFunc("GET /api/v1/mls/messages/{id}", a.withAuth(a.getMLSMessage))
	mux.HandleFunc("GET /api/v1/mls/revocations", a.withAuth(a.listMLSRevocations))
	mux.HandleFunc("POST /api/v1/conversations/{id}/mls/revocations/{device_id}/confirm", a.withAuth(a.withWriteBudget(a.confirmMLSRevocation)))
	mux.HandleFunc("POST /api/v1/messages/envelopes", a.withAuth(a.withWriteBudget(a.createMessageEnvelope)))
	mux.HandleFunc("PUT /api/v1/reports/inbox-keys/instance", a.withRecentAuth(a.putInstanceReportKey))
	mux.HandleFunc("GET /api/v1/reports/inbox-keys/instance", a.withAuth(a.getInstanceReportKey))
	mux.HandleFunc("PUT /api/v1/reports/inbox-keys/community/{community_id}", a.withRecentAuth(a.putCommunityReportKey))
	mux.HandleFunc("GET /api/v1/reports/inbox-keys/community/{community_id}", a.withAuth(a.getCommunityReportKey))
	mux.HandleFunc("GET /api/v1/reports/inbox", a.withAuth(a.getReportInbox))
	mux.HandleFunc("POST /api/v1/reports", a.withAuth(a.withWriteBudget(a.createReport)))
	mux.HandleFunc("GET /api/v1/reports", a.withAuth(a.listReports))
	mux.HandleFunc("GET /api/v1/reports/{id}/envelope", a.withAuth(a.getReportEnvelope))
	mux.HandleFunc("DELETE /api/v1/reports/{id}", a.withAuth(a.deleteReport))
	mux.HandleFunc("POST /api/v1/attachments", a.withAuth(a.uploadAttachment))
	mux.HandleFunc("GET /api/v1/attachments", a.withAuth(a.listAttachments))
	mux.HandleFunc("POST /api/v1/push/subscriptions", a.withAuth(a.createPushSubscription))
	mux.HandleFunc("GET /api/v1/push/config", a.withAuth(a.pushConfig))
	mux.HandleFunc("DELETE /api/v1/push/subscriptions/{id}", a.withAuth(a.deletePushSubscription))
	mux.HandleFunc("GET /api/v1/push/subscriptions/me", a.withAuth(a.listDevicePushSubscriptions))
	mux.HandleFunc("POST /api/v1/push/test", a.withAuth(a.sendTestPush))
	mux.HandleFunc("POST /api/v1/calls", a.withAuth(a.withWriteBudget(a.createCall)))
	mux.HandleFunc("GET /api/v1/calls/config", a.withAuth(a.callConfig))
	mux.HandleFunc("GET /api/v1/calls", a.withAuth(a.listCalls))
	mux.HandleFunc("/api/v1/calls/", a.withAuth(a.withWriteBudget(a.callSubroute)))
	mux.HandleFunc("POST /api/v1/rooms/join", a.withAuth(a.withWriteBudget(a.joinRoom)))
	mux.HandleFunc("GET /api/v1/rooms/{id}", a.withAuth(a.roomState))
	mux.HandleFunc("GET /api/v1/rooms/{id}/commits", a.withAuth(a.roomCommits))
	mux.HandleFunc("POST /api/v1/rooms/{id}/commit", a.withAuth(a.withWriteBudget(a.roomCommit)))
	mux.HandleFunc("POST /api/v1/rooms/{id}/offer", a.withAuth(a.withWriteBudget(a.roomOffer)))
	mux.HandleFunc("POST /api/v1/rooms/{id}/leave", a.withAuth(a.withWriteBudget(a.leaveRoom)))
	mux.HandleFunc("POST /api/v1/rooms/webhook", a.roomWebhook)
	mux.HandleFunc("GET /api/v1/sync/ws", a.syncWebSocket)
	mux.HandleFunc("GET /api/v1/sync/events", a.withAuth(a.syncEvents))
	a.registerScopedSyncRoutes(mux)
	mux.HandleFunc("GET /api/v1/search/metadata", a.withAuth(a.searchMetadata))
	mux.HandleFunc("GET /api/v1/account/export", a.withRecentAuth(a.exportAccount))
	mux.HandleFunc("DELETE /api/v1/account", a.withRecentAuth(a.deleteAccount))
	mux.HandleFunc("GET /api/v1/account/read-receipts", a.withAuth(a.getReadReceiptsSetting))
	mux.HandleFunc("PUT /api/v1/account/read-receipts", a.withAuth(a.putReadReceiptsSetting))
	mux.HandleFunc("GET /api/v1/account/blocks", a.withAuth(a.listAccountBlocks))
	mux.HandleFunc("PUT /api/v1/account/blocks/{id}", a.withAuth(a.blockAccount))
	mux.HandleFunc("DELETE /api/v1/account/blocks/{id}", a.withAuth(a.unblockAccount))
	mux.HandleFunc("GET /api/v1/admin/accounts", a.withAuth(a.listAdminAccounts))
	mux.HandleFunc("PATCH /api/v1/admin/accounts/{id}/status", a.withRecentAuth(a.setAdminAccountStatus))
	mux.HandleFunc("GET /api/v1/admin/audit-events", a.withAuth(a.listAdminAuditEvents))
	mux.HandleFunc("DELETE /api/v1/admin/invites/{id}", a.withRecentAuth(a.adminRevokeInvite))
	mux.HandleFunc("POST /api/v1/backups", a.withAuth(a.uploadBackup))
	mux.HandleFunc("GET /api/v1/backups", a.withAuth(a.listBackups))
	mux.HandleFunc("/api/v1/attachments/", a.withAuth(a.attachmentSubroute))
	mux.HandleFunc("/api/v1/backups/", a.withAuth(a.backupSubroute))
	mux.HandleFunc("/api/v1/messages/", a.withAuth(a.withWriteBudget(a.messageSubroute)))
	mux.HandleFunc("/api/v1/conversations/", a.withAuth(a.withWriteBudget(a.conversationSubroute)))
	mux.HandleFunc("/api/v1/communities/", a.withAuth(a.withWriteBudget(a.communitySubroute)))
	mux.HandleFunc("/api/v1/device-links/", a.deviceLinkSubroute)
	a.registerSealedSender(mux)
}

func bearerToken(r *http.Request) string {
	authz := r.Header.Get("Authorization")
	const scheme = "Bearer "
	if len(authz) < len(scheme) || !strings.EqualFold(authz[:len(scheme)], scheme) {
		return ""
	}
	return strings.TrimSpace(authz[len(scheme):])
}

// logout revokes the caller's current session token.
func (a *API) withAuth(next authedHandler) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		tokenHash, ok := bearerTokenHash(r)
		if !ok {
			refuseUnauthenticated(w, r)
			return
		}
		// The read validates expiry, idle expiry, account status and device
		// revocation on every request. Activity writes are skipped while the
		// stored timestamps are fresh so most requests never take the writer.
		principal, activity, err := a.Store.SessionPrincipal(r.Context(), tokenHash)
		if err != nil {
			a.refuseSessionLookup(w, r, err)
			return
		}
		if !a.admitPrincipal(w, r, principal) {
			return
		}
		now := time.Now().UTC()
		if principal.DeviceID != "" && activity.DeviceSeenDue(now) {
			if err := a.Store.MarkDeviceSeen(r.Context(), principal.DeviceID); err != nil && !requestCancelled(r) {
				a.warn("device_last_seen_update_failed", "err", err)
			}
		}
		if activity.SessionTouchDue(now) {
			if err := a.Store.TouchSession(r.Context(), tokenHash); err != nil {
				// Only a session that vanished between the read and the
				// write is refused. Any other failure is a transient
				// bookkeeping error on an already validated session: log it
				// and serve the request (a skipped touch is routine).
				if errors.Is(err, storage.ErrUnauthorized) {
					refuseUnauthenticated(w, r)
					return
				}
				if !requestCancelled(r) {
					a.warn("session_touch_failed", "err", err)
				}
			}
		}
		next(w, r, principal)
	}
}

func (a *API) withRecentAuth(next authedHandler) http.HandlerFunc {
	return a.withAuth(func(w http.ResponseWriter, r *http.Request, principal domain.Principal) {
		if !recentlyAuthenticated(principal) {
			writeError(w, http.StatusForbidden, "recent_auth_required")
			return
		}
		next(w, r, principal)
	})
}

// recentlyAuthenticated is false for anything but a person's session: a
// service token never satisfies it, whatever its timestamps (M6).
func recentlyAuthenticated(principal domain.Principal) bool {
	return principal.Kind == domain.AccountKindPerson && principal.DeviceID != "" && principal.RecentAuthAt != nil && principal.RecentAuthAt.After(time.Now().UTC().Add(-5*time.Minute))
}

// refuseSessionLookup answers a session lookup that failed. Only
// storage.ErrUnauthorized (no such session, or it expired, was revoked or
// its account or device is gone) is a 401: the app ends its session on a
// 401, so any other failure (a busy or timed-out database, a closed store,
// a cancelled request) must not read as one. Those answer 503
// session_check_unavailable with Retry-After, and the app retries. A request
// whose own context ended (the client went away) is not logged; anything
// else is, without the token or its hash.
func (a *API) refuseSessionLookup(w http.ResponseWriter, r *http.Request, err error) {
	if errors.Is(err, storage.ErrUnauthorized) {
		refuseUnauthenticated(w, r)
		return
	}
	if !requestCancelled(r) {
		a.warn("session_lookup_failed", "err", err)
	}
	w.Header().Set("Retry-After", "1")
	writeError(w, http.StatusServiceUnavailable, "session_check_unavailable")
}

// requestCancelled reports whether the request's own context was cancelled
// (the client went away). A failure caused by that is not worth a warning;
// a deadline that ran out still is.
func requestCancelled(r *http.Request) bool {
	return errors.Is(r.Context().Err(), context.Canceled)
}

// authenticate resolves the request's session for handlers outside withAuth
// and charges it to the account's request budget. It writes the 401, 429 or
// 503 itself and reports whether the handler may go on.
func (a *API) authenticate(w http.ResponseWriter, r *http.Request) (domain.Principal, bool) {
	tokenHash, ok := bearerTokenHash(r)
	if !ok {
		refuseUnauthenticated(w, r)
		return domain.Principal{}, false
	}
	principal, err := a.Store.PrincipalByTokenHash(r.Context(), tokenHash)
	if err != nil {
		a.refuseSessionLookup(w, r, err)
		return domain.Principal{}, false
	}
	if !a.admitPrincipal(w, r, principal) {
		return domain.Principal{}, false
	}
	return principal, true
}

// admitPrincipal runs, in order, every check a resolved session passes
// before any handler sees it: the route must be open to the principal
// (domain.AuthorizeRoute: a service token only reaches its scopes'
// routes, 403 scope_forbidden otherwise), a service device must have
// room in its own token bucket (429), and the account's request budget is
// charged (admitAccount, 429). withAuth and authenticate are the only two
// places a bearer token becomes a principal, and both call it.
func (a *API) admitPrincipal(w http.ResponseWriter, r *http.Request, principal domain.Principal) bool {
	if err := domain.AuthorizeRoute(principal, r.Method, r.URL.Path); err != nil {
		writeError(w, http.StatusForbidden, "scope_forbidden")
		return false
	}
	if principal.IsService() {
		if ok, retryAfter := a.serviceLimiter().Allow(principal.DeviceID, time.Now()); !ok {
			w.Header().Set("Retry-After", strconv.Itoa(retryAfter))
			writeError(w, http.StatusTooManyRequests, "rate_limited")
			return false
		}
	}
	return admitAccount(w, r, principal.AccountID)
}

// bearerTokenHash returns the hash of a well-formed bearer token. The raw
// token never leaves this function.
func bearerTokenHash(r *http.Request) (string, bool) {
	token := bearerToken(r)
	if token == "" {
		return "", false
	}
	return auth.HashToken(token), true
}

func (a *API) effectiveConversationRole(ctx context.Context, conversationID string, principal domain.Principal) (string, error) {
	convRole, err := a.Store.ConversationMemberRole(ctx, conversationID, principal.AccountID)
	if err != nil {
		return "", err
	}
	return convRole, nil
}

func readLimitedJSON(w http.ResponseWriter, r *http.Request) ([]byte, bool) {
	return readJSONUpTo(w, r, 1<<20)
}

// readJSONUpTo is readLimitedJSON for a route whose body may be larger.
func readJSONUpTo(w http.ResponseWriter, r *http.Request, limit int64) ([]byte, bool) {
	defer r.Body.Close()
	raw, err := io.ReadAll(http.MaxBytesReader(w, r.Body, limit))
	if err != nil {
		writeError(w, http.StatusBadRequest, "invalid_body")
		return nil, false
	}
	if len(bytes.TrimSpace(raw)) == 0 {
		writeError(w, http.StatusBadRequest, "empty_body")
		return nil, false
	}
	return raw, true
}

func decodeJSON(w http.ResponseWriter, r *http.Request, dest interface{}) bool {
	raw, ok := readLimitedJSON(w, r)
	if !ok {
		return false
	}
	return decodeRawJSON(w, raw, dest)
}

func decodeOptionalJSON(w http.ResponseWriter, r *http.Request, dest interface{}) bool {
	defer r.Body.Close()
	raw, err := io.ReadAll(http.MaxBytesReader(w, r.Body, 1<<20))
	if err != nil {
		writeError(w, http.StatusBadRequest, "invalid_body")
		return false
	}
	if len(bytes.TrimSpace(raw)) == 0 {
		return true
	}
	return decodeRawJSON(w, raw, dest)
}

func decodeRawJSON(w http.ResponseWriter, raw []byte, dest interface{}) bool {
	decoder := json.NewDecoder(bytes.NewReader(raw))
	decoder.DisallowUnknownFields()
	if err := decoder.Decode(dest); err != nil {
		writeError(w, http.StatusBadRequest, "invalid_json")
		return false
	}
	// Reject trailing data after the first JSON value so a request body cannot
	// smuggle a second document past the decoder.
	var extra struct{}
	if err := decoder.Decode(&extra); !errors.Is(err, io.EOF) {
		writeError(w, http.StatusBadRequest, "invalid_json")
		return false
	}
	return true
}

func containsPlaintextMessageKey(raw []byte) bool {
	var value interface{}
	if err := json.Unmarshal(raw, &value); err != nil {
		return false
	}
	return containsForbiddenPlaintextKey(value)
}

func containsForbiddenPlaintextKey(value interface{}) bool {
	switch typed := value.(type) {
	case map[string]interface{}:
		for key, nested := range typed {
			if isForbiddenPlaintextKey(key) || containsForbiddenPlaintextKey(nested) {
				return true
			}
		}
	case []interface{}:
		for _, nested := range typed {
			if containsForbiddenPlaintextKey(nested) {
				return true
			}
		}
	}
	return false
}

func isForbiddenPlaintextKey(key string) bool {
	switch strings.ToLower(key) {
	case "plaintext", "plain_text", "body", "text", "message", "message_text", "content":
		return true
	default:
		return false
	}
}

func optionalQuery(r *http.Request, name string) *string {
	value := strings.TrimSpace(r.URL.Query().Get(name))
	if value == "" {
		return nil
	}
	return &value
}

func normalizeLimit(value, fallback, max int) int {
	if value <= 0 || value > max {
		return fallback
	}
	return value
}

func normalizeOffset(value int) int {
	if value < 0 {
		return 0
	}
	return value
}

// validRetention bounds the retention window to [0, 10 years]. A nil pointer
// (no retention) is allowed.
func validRetention(seconds *int64) bool {
	if seconds == nil {
		return true
	}
	const tenYears int64 = 10 * 365 * 24 * 60 * 60
	return *seconds >= 0 && *seconds <= tenYears
}

// validDeviceKeyPackage reports whether keyPackage is one RFC 9420
// KeyPackage in the client's encoding, within the 64 B to 48 KiB transport
// bound. The check is structural only: signatures and the credential's
// binding to the enrollment signing key are not verified.
func validDeviceKeyPackage(keyPackage []byte) bool {
	return mlswire.ValidateKeyPackage(keyPackage) == nil
}

func isReservedNonProductionKeyPackage(keyPackage []byte) bool {
	marker := strings.ToLower(string(keyPackage))
	return strings.Contains(marker, "test_only") ||
		strings.Contains(marker, "test-only") ||
		strings.Contains(marker, "non-production") ||
		strings.Contains(marker, "placeholder")
}

func validDisplayName(name string) bool {
	trimmed := strings.TrimSpace(name)
	return trimmed != "" && len(trimmed) <= 64
}

// validUsername enforces an ASCII-only charset (letters, digits, '_', '-') and a
// 3-32 character length bound. ASCII-only is deliberate: it keeps usernames free
// of confusable/homoglyph characters (e.g. Cyrillic 'а' vs Latin 'a') that could
// be used to impersonate another account, and it keeps NormalizeUsername's
// case-folding unambiguous (no Unicode fold collisions).
func validUsername(username string) bool {
	username = strings.TrimSpace(username)
	if len(username) < 3 || len(username) > 32 {
		return false
	}
	for i := 0; i < len(username); i++ {
		c := username[i]
		isLower := c >= 'a' && c <= 'z'
		isUpper := c >= 'A' && c <= 'Z'
		isDigit := c >= '0' && c <= '9'
		if !isLower && !isUpper && !isDigit && c != '_' && c != '-' {
			return false
		}
	}
	return true
}

func validOptionalEmail(email *string) bool {
	if email == nil {
		return true
	}
	value := strings.TrimSpace(*email)
	if value == "" || len(value) > 254 {
		return false
	}
	parsed, err := mail.ParseAddress(value)
	return err == nil && parsed.Address == value
}

func messageQueryLimit(r *http.Request) int {
	v, _ := strconv.Atoi(r.URL.Query().Get("limit"))
	return v
}

func deviceLinkPayload(link domain.DeviceLink) map[string]interface{} {
	payload := map[string]interface{}{
		"id":                   link.ID,
		"state":                link.State,
		"account_id":           link.AccountID,
		"created_by_device_id": link.CreatedByDeviceID,
		"protocol_version":     link.ProtocolVersion,
		"link_nonce":           link.LinkNonce,
		"claim_tag":            link.ClaimTag,
		"existing_signing_key": link.ExistingSigningKey,
		"created_at":           link.CreatedAt,
		"expires_at":           link.ExpiresAt,
	}
	if link.Code != "" {
		payload["code"] = link.Code
	}
	if link.ClaimedDeviceName != nil {
		payload["claimed_device_name"] = *link.ClaimedDeviceName
	}
	if link.ClaimedDeviceID != "" {
		payload["claimed_device_id"] = link.ClaimedDeviceID
	}
	if len(link.ClaimedSigningKey) != 0 {
		payload["claimed_signing_key"] = link.ClaimedSigningKey
	}
	if len(link.TranscriptHash) != 0 {
		payload["transcript_hash"] = link.TranscriptHash
	}
	if link.ApprovedDeviceID != nil {
		payload["approved_device_id"] = *link.ApprovedDeviceID
	}
	return payload
}

func handleStorageError(w http.ResponseWriter, err error) {
	switch {
	case errors.Is(err, storage.ErrUnauthorized):
		writeError(w, http.StatusUnauthorized, "unauthorized")
	case errors.Is(err, storage.ErrKeyPackageNotListed):
		writeError(w, http.StatusBadRequest, "key_package_not_listed")
	case errors.Is(err, storage.ErrInvalidDeviceList):
		writeError(w, http.StatusBadRequest, "invalid_device_list")
	case errors.Is(err, storage.ErrDeviceListRequired):
		writeError(w, http.StatusBadRequest, "device_list_required")
	case errors.Is(err, storage.ErrDeviceListConflict):
		head, _ := storage.DeviceListConflictHead(err)
		writeJSON(w, http.StatusConflict, map[string]interface{}{"error": "device_list_conflict", "head_version": head})
	case errors.Is(err, storage.ErrDeviceListHistoryNeedsAuth):
		writeError(w, http.StatusForbidden, "recent_auth_required")
	case errors.Is(err, storage.ErrDeviceListHistoryRefused):
		writeError(w, http.StatusConflict, "device_list_history_refused")
	case storage.IsServiceAccountNotAllowed(err):
		writeError(w, http.StatusForbidden, "service_account_not_allowed")
	case errors.Is(err, storage.ErrNotMember), errors.Is(err, storage.ErrForbidden):
		writeError(w, http.StatusForbidden, "forbidden")
	case errors.Is(err, storage.ErrHistoryRouteOnly):
		writeError(w, http.StatusConflict, "history_route_only")
	case errors.Is(err, storage.ErrInvalidSealedBody):
		writeError(w, http.StatusBadRequest, "invalid_sealed_body")
	case errors.Is(err, storage.ErrPostingRestricted):
		writeError(w, http.StatusForbidden, "posting_restricted")
	case errors.Is(err, storage.ErrTimedOut):
		writeError(w, http.StatusForbidden, "timed_out")
	case errors.Is(err, storage.ErrSlowMode):
		var slow storage.SlowModeError
		if errors.As(err, &slow) {
			w.Header().Set("Retry-After", strconv.Itoa(int(math.Ceil(slow.Wait.Seconds()))))
		}
		writeError(w, http.StatusTooManyRequests, "slow_mode")
	case errors.Is(err, storage.ErrLeaveNoticeLimited):
		var limited storage.LeaveNoticeLimitedError
		if errors.As(err, &limited) {
			w.Header().Set("Retry-After", strconv.Itoa(int(math.Ceil(limited.Wait.Seconds()))))
		}
		writeError(w, http.StatusTooManyRequests, "leave_notice_limited")
	case errors.Is(err, storage.ErrLeaveNoticeStale):
		writeError(w, http.StatusConflict, "leave_notice_stale")
	case errors.Is(err, storage.ErrNotFound):
		writeError(w, http.StatusNotFound, "not_found")
	case errors.Is(err, storage.ErrMessageExpired):
		writeError(w, http.StatusGone, "message_expired")
	case errors.Is(err, storage.ErrMLSEpochConflict):
		writeError(w, http.StatusConflict, "mls_epoch_conflict")
	case errors.Is(err, storage.ErrMLSGroupLegacy):
		writeError(w, http.StatusConflict, "mls_group_legacy")
	case errors.Is(err, storage.ErrMLSBundleRequired):
		writeError(w, http.StatusConflict, "mls_commit_bundle_required")
	case errors.Is(err, storage.ErrMLSChangePending):
		writeError(w, http.StatusConflict, "mls_change_pending")
	case errors.Is(err, storage.ErrMLSGroupFull):
		writeError(w, http.StatusConflict, "mls_group_full")
	case errors.Is(err, storage.ErrMLSNotInGroup):
		writeError(w, http.StatusForbidden, "mls_not_in_group")
	case errors.Is(err, storage.ErrInvalidChannelRoute), errors.Is(err, storage.ErrInvalidEpochMetadata):
		writeError(w, http.StatusBadRequest, "invalid_crypto_metadata")
	case errors.Is(err, storage.ErrInvalidHistorySyncTarget):
		writeError(w, http.StatusBadRequest, "invalid_history_sync_target")
	case errors.Is(err, storage.ErrHistorySyncDelivered):
		writeError(w, http.StatusConflict, "history_sync_delivered")
	case errors.Is(err, storage.ErrHistorySyncRequestTooSoon):
		writeError(w, http.StatusConflict, "history_sync_request_too_soon")
	case errors.Is(err, storage.ErrEpochOutOfRange):
		writeError(w, http.StatusBadRequest, "mls_epoch_out_of_range")
	case errors.Is(err, storage.ErrInvalidInput):
		writeError(w, http.StatusBadRequest, "invalid_input")
	case errors.Is(err, storage.ErrLastOwner):
		writeError(w, http.StatusConflict, "last_owner_required")
	case errors.Is(err, storage.ErrAlreadyMember):
		writeError(w, http.StatusConflict, "already_member")
	case errors.Is(err, storage.ErrJoinRequestResolved):
		writeError(w, http.StatusConflict, "join_request_resolved")
	case errors.Is(err, storage.ErrMembershipInviteUnavailable):
		writeError(w, http.StatusConflict, "invite_unavailable")
	case errors.Is(err, storage.ErrJoinRequestLimit):
		writeError(w, http.StatusConflict, "join_request_limit_reached")
	case errors.Is(err, storage.ErrIdempotencyConflict):
		writeError(w, http.StatusConflict, "idempotency_conflict")
	case errors.Is(err, storage.ErrReportInboxUnavailable):
		writeError(w, http.StatusConflict, "report_inbox_unavailable")
	case errors.Is(err, storage.ErrReportInboxChanged):
		writeError(w, http.StatusConflict, "report_inbox_changed")
	case errors.Is(err, storage.ErrReportKeyChanged):
		writeError(w, http.StatusConflict, "report_key_changed")
	case errors.Is(err, storage.ErrReportDuplicate):
		writeError(w, http.StatusConflict, "already_reported")
	case errors.Is(err, storage.ErrReportLimit):
		writeError(w, http.StatusTooManyRequests, "report_limit_reached")
	case errors.Is(err, storage.ErrCallVersion):
		writeError(w, http.StatusConflict, "call_version_conflict")
	case errors.Is(err, storage.ErrDeviceLinkInvalid):
		writeError(w, http.StatusBadRequest, "invalid_device_link")
	case errors.Is(err, storage.ErrStorageQuota):
		writeError(w, http.StatusInsufficientStorage, "storage_quota_exceeded")
	case errors.Is(err, storage.ErrDeviceLimit):
		writeError(w, http.StatusConflict, "device_limit_reached")
	case errors.Is(err, storage.ErrDeviceLinkLimit):
		writeError(w, http.StatusConflict, "device_link_limit_reached")
	case errors.Is(err, storage.ErrConversationLimit):
		writeError(w, http.StatusConflict, "conversation_limit_reached")
	case errors.Is(err, storage.ErrConversationMemberLimit):
		writeError(w, http.StatusConflict, "conversation_member_limit_reached")
	case errors.Is(err, storage.ErrChannelLimit):
		writeError(w, http.StatusConflict, "channel_limit_reached")
	default:
		writeError(w, http.StatusInternalServerError, "storage_error")
	}
}

func writeJSON(w http.ResponseWriter, status int, value interface{}) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(value)
}

func writeError(w http.ResponseWriter, status int, code string) {
	writeJSON(w, status, map[string]string{"error": code})
}
