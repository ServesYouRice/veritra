package domain

import (
	"errors"
	"path"
	"sort"
	"strings"
)

// Account kinds (M6, docs/sdk.md §5). A person signs in with a password and
// device secret; a service account (a bot) has no password, belongs to a
// person, and holds only short-lived scoped tokens.
const (
	AccountKindPerson  = "person"
	AccountKindService = "service"
)

// Service token scopes. Each names the routes in serviceRoutes it opens; a
// service principal may call nothing else.
const (
	ScopeSync              = "sync"
	ScopeMessagesSend      = "messages:send"
	ScopeConversationsJoin = "conversations:join"
)

// scopeAny marks a route every service token may call, whatever its scopes.
const scopeAny = "*"

var knownScopes = map[string]bool{ScopeSync: true, ScopeMessagesSend: true, ScopeConversationsJoin: true}

var (
	// ErrInvalidScope is a scope list that is empty or names an unknown scope.
	ErrInvalidScope = errors.New("invalid scope")
	// ErrScopeForbidden is a service principal calling a route its scopes
	// do not open, or one no scope opens.
	ErrScopeForbidden = errors.New("scope forbidden")
)

// serviceRoute is one allowed (method, path pattern) pair. A pattern segment
// in braces matches exactly one non-empty path segment; every other segment
// must match literally.
type serviceRoute struct {
	method  string
	pattern []string
	scope   string
}

func route(method, pattern, scope string) serviceRoute {
	return serviceRoute{method: method, pattern: strings.Split(strings.TrimPrefix(pattern, "/"), "/"), scope: scope}
}

// serviceRoutes is the whole allow-list for service principals. A route not
// listed is refused (deny by default), so a route added to the server later
// is closed to bots until it is added here with a reason.
//
// Left out on purpose: POST /conversations/{id}/mls/commits (a bot never
// stages a commit: it has no C4 planner and is never elected coordinator),
// and POST /conversations/{id}/key-packages/claim (claiming is how an adder
// gets other devices' key packages for a commit; a bot that never commits
// would only use up its peers' packages).
var serviceRoutes = []serviceRoute{
	route("GET", "/api/v1/sync/events", ScopeSync),
	route("GET", "/api/v1/sync/ws", ScopeSync),
	route("GET", "/api/v1/mls/messages", ScopeSync),
	route("GET", "/api/v1/mls/messages/{id}", ScopeSync),
	route("GET", "/api/v1/mls/pending-changes", ScopeSync),
	route("GET", "/api/v1/mls/revocations", ScopeSync),
	route("GET", "/api/v1/conversations", ScopeSync),
	route("GET", "/api/v1/conversations/{id}/members", ScopeSync),
	route("GET", "/api/v1/accounts/{id}/device-list", ScopeSync),
	route("POST", "/api/v1/device-lists/query", ScopeSync),
	route("GET", "/api/v1/devices/me", ScopeSync),

	route("POST", "/api/v1/messages/envelopes", ScopeMessagesSend),
	route("POST", "/api/v1/conversations/{id}/mls/revocations/{device_id}/confirm", ScopeMessagesSend),

	route("POST", "/api/v1/devices/me/key-packages", ScopeConversationsJoin),

	route("POST", "/api/v1/auth/logout", scopeAny),
}

// ServiceRouteList returns the allow-list as "METHOD /pattern" -> scope, for
// tests and documentation. "*" means any scope.
func ServiceRouteList() map[string]string {
	out := make(map[string]string, len(serviceRoutes))
	for _, item := range serviceRoutes {
		out[item.method+" /"+strings.Join(item.pattern, "/")] = item.scope
	}
	return out
}

// IsService reports whether the principal is a service account's token.
func (p Principal) IsService() bool {
	return p.Kind == AccountKindService
}

// HasScope reports whether the principal's token carries scope.
func (p Principal) HasScope(scope string) bool {
	for _, held := range p.Scopes {
		if held == scope {
			return true
		}
	}
	return false
}

// AuthorizeRoute decides whether principal may call method on urlPath (the
// decoded r.URL.Path the handlers read). A person is never limited here;
// a service principal may call only a route in serviceRoutes whose scope its
// token holds. It is pure and independent of the HTTP layer, so every entry
// point that resolves a token applies the same rule.
func AuthorizeRoute(principal Principal, method, urlPath string) error {
	if principal.Kind == AccountKindPerson {
		return nil
	}
	if principal.Kind != AccountKindService {
		// An unknown kind is never trusted with anything.
		return ErrScopeForbidden
	}
	scope, ok := RequiredServiceScope(method, urlPath)
	if !ok {
		return ErrScopeForbidden
	}
	if scope == scopeAny || principal.HasScope(scope) {
		return nil
	}
	return ErrScopeForbidden
}

// RequiredServiceScope returns the scope a service token needs for method on
// urlPath, and false when no scope opens it. Only a clean absolute path
// matches: a trailing slash, an empty or dot segment, or any other spelling
// the router might read differently is refused rather than guessed at.
func RequiredServiceScope(method, urlPath string) (string, bool) {
	if urlPath == "" || urlPath[0] != '/' || path.Clean(urlPath) != urlPath {
		return "", false
	}
	segments := strings.Split(urlPath[1:], "/")
	for _, candidate := range serviceRoutes {
		if candidate.method == method && matchSegments(candidate.pattern, segments) {
			return candidate.scope, true
		}
	}
	return "", false
}

func matchSegments(pattern, segments []string) bool {
	if len(pattern) != len(segments) {
		return false
	}
	for i, want := range pattern {
		got := segments[i]
		if got == "" {
			return false
		}
		if strings.HasPrefix(want, "{") && strings.HasSuffix(want, "}") {
			continue
		}
		if got != want {
			return false
		}
	}
	return true
}

// ParseScopes validates a requested scope list and returns it in canonical
// form: deduplicated and sorted. An empty list or an unknown scope is
// ErrInvalidScope.
func ParseScopes(requested []string) ([]string, error) {
	if len(requested) == 0 || len(requested) > len(knownScopes)*4 {
		return nil, ErrInvalidScope
	}
	seen := map[string]bool{}
	out := make([]string, 0, len(requested))
	for _, scope := range requested {
		if !knownScopes[scope] {
			return nil, ErrInvalidScope
		}
		if !seen[scope] {
			seen[scope] = true
			out = append(out, scope)
		}
	}
	sort.Strings(out)
	return out, nil
}

// ScopesColumn is the stored form of a canonical scope list (sessions.scopes).
func ScopesColumn(scopes []string) string {
	return strings.Join(scopes, ",")
}

// ScopesFromColumn reads sessions.scopes back. Any value that is not a
// canonical list of known scopes yields no scopes at all, so a damaged row
// opens nothing.
func ScopesFromColumn(value string) []string {
	if value == "" {
		return nil
	}
	parsed, err := ParseScopes(strings.Split(value, ","))
	if err != nil || ScopesColumn(parsed) != value {
		return nil
	}
	return parsed
}
