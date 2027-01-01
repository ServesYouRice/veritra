package httpapi

import "strings"

// RouteClass is the fixed per-address budget a route falls under in the
// outer rate limiter (docs/operations.md, "Credential abuse controls").
type RouteClass int

const (
	// OrdinaryRoute is every route without a fixed budget.
	OrdinaryRoute RouteClass = iota
	// CredentialRoute is a route that checks a password, a recovery
	// secret or a device-link claim token: 10 a minute per address.
	CredentialRoute
	// EnrollmentRoute is a route that reserves an enrollment against an
	// invite, setup or device-link code: 5 a minute per address.
	EnrollmentRoute
	// PublicRoute is a route that never looks a session token up (health,
	// readiness, setup status, the pages for a browser): it stays on the address's general budget
	// whatever Authorization header it carries.
	PublicRoute
)

// credentialRoutes, enrollmentRoutes and publicRoutes are exact routes in
// Register. The
// mux reaches their handlers only for exactly these decoded paths: it
// redirects a path that is not clean, and another spelling (a trailing
// slash, an encoded slash) matches no route or one that answers 404.
var (
	credentialRoutes = map[string]bool{
		"/api/v1/setup/owner":           true,
		"/api/v1/auth/login":            true,
		"/api/v1/auth/reauth":           true,
		"/api/v1/auth/passkey/options":  true,
		"/api/v1/auth/passkey":          true,
		"/api/v1/register":              true,
		"/api/v1/recovery":              true,
		"/api/v1/device-links/claim":    true,
		"/api/v1/device-links/v3/claim": true,
		// M6: a service registration checks an enrollment code and proof;
		// a challenge and its redemption are the bot's sign-in.
		"/api/v1/service/register":       true,
		"/api/v1/service/auth/challenge": true,
		"/api/v1/service/auth/token":     true,
	}
	enrollmentRoutes = map[string]bool{
		"/api/v1/setup/owner/enrollment":           true,
		"/api/v1/register/enrollment":              true,
		"/api/v1/device-links/claim-enrollment":    true,
		"/api/v1/device-links/v3/claim-enrollment": true,
		"/api/v1/service/enrollment":               true,
	}
	publicRoutes = map[string]bool{
		"/livez":               true,
		"/healthz":             true,
		"/readyz":              true,
		"/api/v1/health":       true,
		"/":                    true,
		"/setup":               true,
		"/invite":              true,
		"/join":                true,
		"/api/v1/setup/status": true,
		// L2-3: neither looks a session up (a sealed post refuses one).
		"/api/v1/sealed/key":      true,
		"/api/v1/sealed/messages": true,
	}
)

// ClassifyRoute returns the budget for a request to urlPath (the decoded
// r.URL.Path the handlers read). Paths under /api/v1/device-links/ are
// split exactly as deviceLinkSubroute splits them, so a spelling that
// reaches the claim-status handler (a trailing slash, an encoded slash) is
// always a credential request. Any other path ending in /enrollment stays
// an enrollment request, as before.
func ClassifyRoute(urlPath string) RouteClass {
	// K0 recovery: the reservation keeps the enrollment budget; every other
	// path under the prefix, in any spelling, can check a password, a
	// recovery proof or a claim token.
	if urlPath == accountRecoveryPrefix+"/enrollment" {
		return EnrollmentRoute
	}
	if urlPath == accountRecoveryPrefix || strings.HasPrefix(urlPath, accountRecoveryPrefix+"/") {
		return CredentialRoute
	}
	switch {
	case credentialRoutes[urlPath]:
		return CredentialRoute
	case enrollmentRoutes[urlPath], strings.HasSuffix(urlPath, "/enrollment"):
		return EnrollmentRoute
	case publicRoutes[urlPath]:
		return PublicRoute
	}
	// Every nested v3 path can check a claim capability now or in the history
	// follow-up. Use the fixed credential budget even for alternate decoded
	// slash spellings; authenticated source operations share that safe bound.
	if sessionOnlyDeviceLinkV3Route(urlPath) {
		return OrdinaryRoute
	}
	if strings.HasPrefix(urlPath, deviceLinkV3Prefix+"/") {
		return CredentialRoute
	}
	if strings.HasPrefix(urlPath, deviceLinkPrefix) {
		if parts := deviceLinkPathParts(urlPath); len(parts) == 2 && parts[1] == "claim-status" {
			return CredentialRoute
		}
	}
	return OrdinaryRoute
}

const deviceLinkPrefix = "/api/v1/device-links/"

// sessionOnlyDeviceLinkV3Route is the source's reveal (L1-3) or approval of
// a v3 link: both authenticate a session token only, never a claim token,
// password or code, like the v2 approval, so they take the signed-in budget.
// A link needs both on top of the claim-token polls, and the two devices of
// one user usually share an address. Only a decoded path of exactly
// `<prefix>/<link id>/reveal|approve` qualifies; whatever handler such a path
// reaches (these two, or the session-authenticated GET/DELETE of an ID that
// held an encoded slash) checks only a session. Every other spelling stays a
// credential request.
func sessionOnlyDeviceLinkV3Route(urlPath string) bool {
	rest, ok := strings.CutPrefix(urlPath, deviceLinkV3Prefix+"/")
	if !ok {
		return false
	}
	parts := strings.Split(rest, "/")
	if len(parts) != 2 || (parts[1] != "reveal" && parts[1] != "approve") || parts[0] == "" || len(parts[0]) > 128 {
		return false
	}
	for _, c := range parts[0] {
		if !(c == '_' || c == '-' || ('0' <= c && c <= '9') || ('a' <= c && c <= 'z') || ('A' <= c && c <= 'Z')) {
			return false
		}
	}
	return true
}

// deviceLinkPathParts splits a path under /api/v1/device-links/ for
// deviceLinkSubroute: surrounding slashes are ignored.
func deviceLinkPathParts(urlPath string) []string {
	return strings.Split(strings.Trim(strings.TrimPrefix(urlPath, deviceLinkPrefix), "/"), "/")
}
