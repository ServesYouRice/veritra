package domain

import (
	"errors"
	"reflect"
	"testing"
)

func TestParseScopesIsCanonicalAndClosed(t *testing.T) {
	got, err := ParseScopes([]string{ScopeSync, ScopeConversationsJoin, ScopeSync, ScopeMessagesSend})
	if err != nil {
		t.Fatal(err)
	}
	if want := []string{ScopeConversationsJoin, ScopeMessagesSend, ScopeSync}; !reflect.DeepEqual(got, want) {
		t.Fatalf("scopes %v, want %v", got, want)
	}
	if ScopesColumn(got) != "conversations:join,messages:send,sync" {
		t.Fatalf("column %q", ScopesColumn(got))
	}
	for _, bad := range [][]string{nil, {}, {"admin"}, {ScopeSync, "Sync"}, {""}, {"attachments"}, {"*"}} {
		if _, err := ParseScopes(bad); !errors.Is(err, ErrInvalidScope) {
			t.Errorf("%q accepted", bad)
		}
	}
	for value, want := range map[string][]string{
		"sync":                {ScopeSync},
		"messages:send,sync":  {ScopeMessagesSend, ScopeSync},
		"sync,messages:send":  nil,
		"sync,sync":           nil,
		"sync,admin":          nil,
		"":                    nil,
		" sync":               nil,
		"conversations:join,": nil,
	} {
		if got := ScopesFromColumn(value); !reflect.DeepEqual(got, want) {
			t.Errorf("ScopesFromColumn(%q) = %v, want %v", value, got, want)
		}
	}
}

func TestAuthorizeRouteIsDenyByDefaultForServicePrincipals(t *testing.T) {
	all := Principal{Kind: AccountKindService, Scopes: []string{ScopeConversationsJoin, ScopeMessagesSend, ScopeSync}}
	syncOnly := Principal{Kind: AccountKindService, Scopes: []string{ScopeSync}}
	person := Principal{Kind: AccountKindPerson}
	cases := []struct {
		method, path string
		all, sync    bool
	}{
		{"GET", "/api/v1/sync/events", true, true},
		{"GET", "/api/v1/sync/ws", true, true},
		{"GET", "/api/v1/mls/messages/mlsmsg_1", true, true},
		{"GET", "/api/v1/conversations/conv_1/members", true, true},
		{"GET", "/api/v1/accounts/acct_1/device-list", true, true},
		{"POST", "/api/v1/device-lists/query", true, true},
		{"GET", "/api/v1/devices/me", true, true},
		{"POST", "/api/v1/messages/envelopes", true, false},
		{"POST", "/api/v1/conversations/conv_1/mls/revocations/dev_1/confirm", true, false},
		{"POST", "/api/v1/devices/me/key-packages", true, false},
		{"POST", "/api/v1/auth/logout", true, true},
		// Never open to a bot.
		{"POST", "/api/v1/conversations/conv_1/mls/commits", false, false},
		{"POST", "/api/v1/conversations/conv_1/key-packages/claim", false, false},
		{"POST", "/api/v1/conversations", false, false},
		{"POST", "/api/v1/conversations/conv_1/members", false, false},
		{"DELETE", "/api/v1/conversations/conv_1/members/me", false, false},
		{"POST", "/api/v1/invites", false, false},
		{"DELETE", "/api/v1/devices/dev_1", false, false},
		{"POST", "/api/v1/account/device-list/history", false, false},
		{"GET", "/api/v1/admin/accounts", false, false},
		{"POST", "/api/v1/attachments", false, false},
		{"POST", "/api/v1/auth/reauth", false, false},
		{"POST", "/api/v1/auth/logout-all", false, false},
		{"GET", "/api/v1/service-accounts", false, false},
		// Spellings the router might read differently are refused.
		{"GET", "/api/v1/sync/events/", false, false},
		{"GET", "/api/v1/conversations//members", false, false},
		{"GET", "/api/v1/conversations/conv_1/members/", false, false},
		{"GET", "/api/v1/conversations/./members", false, false},
		{"GET", "/api/v1/conversations/a/../members", false, false},
		{"GET", "/api/v1/conversations/a/b/members", false, false},
		{"GET", "api/v1/sync/events", false, false},
		{"GET", "", false, false},
		{"HEAD", "/api/v1/sync/events", false, false},
		{"get", "/api/v1/sync/events", false, false},
		{"POST", "/api/v1/sync/events", false, false},
	}
	for _, c := range cases {
		if got := AuthorizeRoute(all, c.method, c.path) == nil; got != c.all {
			t.Errorf("all scopes %s %s: allowed=%v, want %v", c.method, c.path, got, c.all)
		}
		if got := AuthorizeRoute(syncOnly, c.method, c.path) == nil; got != c.sync {
			t.Errorf("sync scope %s %s: allowed=%v, want %v", c.method, c.path, got, c.sync)
		}
		if err := AuthorizeRoute(person, c.method, c.path); err != nil {
			t.Errorf("person refused %s %s", c.method, c.path)
		}
	}
	// A principal of no known kind is refused everything.
	if err := AuthorizeRoute(Principal{Scopes: all.Scopes}, "GET", "/api/v1/sync/events"); err == nil {
		t.Fatal("principal without a kind allowed")
	}
	if err := AuthorizeRoute(Principal{Kind: AccountKindService}, "GET", "/api/v1/sync/events"); err == nil {
		t.Fatal("service principal without scopes allowed")
	}
}

func TestServiceRouteListLeavesOutCommitsAndClaims(t *testing.T) {
	routes := ServiceRouteList()
	for _, closed := range []string{"POST /api/v1/conversations/{id}/mls/commits", "POST /api/v1/conversations/{id}/key-packages/claim"} {
		if _, ok := routes[closed]; ok {
			t.Errorf("%s is open to bots", closed)
		}
	}
	if len(routes) != 15 {
		t.Errorf("allow-list has %d routes; review the change and update this count", len(routes))
	}
}
