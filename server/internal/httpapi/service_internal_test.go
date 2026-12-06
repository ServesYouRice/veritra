package httpapi

import (
	"testing"
	"time"

	"private-messenger/server/internal/domain"
)

// A service principal never counts as recently authenticated, whatever
// its timestamps say; a person with the same fields does.
func TestRecentAuthenticationIsNeverAServicePrincipal(t *testing.T) {
	now := time.Now().UTC()
	base := domain.Principal{AccountID: "acct_a", DeviceID: "dev_a", RecentAuthAt: &now}
	person := base
	person.Kind = domain.AccountKindPerson
	if !recentlyAuthenticated(person) {
		t.Fatal("a fresh person session is not recently authenticated")
	}
	service := base
	service.Kind = domain.AccountKindService
	service.Scopes = []string{domain.ScopeConversationsJoin, domain.ScopeMessagesSend, domain.ScopeSync}
	if recentlyAuthenticated(service) {
		t.Fatal("a service principal counts as recently authenticated")
	}
	if recentlyAuthenticated(base) {
		t.Fatal("a principal of no kind counts as recently authenticated")
	}
}

func TestServiceRateLimiterRefillsPerDevice(t *testing.T) {
	limiter := NewServiceRateLimiter(60, 2)
	start := time.Unix(1_700_000_000, 0)
	for i := 0; i < 2; i++ {
		if ok, _ := limiter.Allow("dev_a", start); !ok {
			t.Fatalf("request %d inside the burst refused", i)
		}
	}
	if ok, wait := limiter.Allow("dev_a", start); ok || wait != 1 {
		t.Fatalf("past the burst: ok=%v wait=%d, want refused with 1 s", ok, wait)
	}
	if ok, _ := limiter.Allow("dev_b", start); !ok {
		t.Fatal("another device shares the bucket")
	}
	if ok, _ := limiter.Allow("dev_a", start.Add(time.Second)); !ok {
		t.Fatal("no refill after a second at 60 a minute")
	}
	if ok, _ := limiter.Allow("dev_a", start.Add(time.Second)); ok {
		t.Fatal("refilled more than one token in a second")
	}
	// Idle buckets are what goes when the table is full.
	full := NewServiceRateLimiter(60, 1)
	for i := 0; i < maxServiceBuckets; i++ {
		full.buckets[string(rune(i))+"x"] = &serviceBucket{tokens: 1, last: start}
	}
	if ok, _ := full.Allow("dev_new", start.Add(time.Minute)); !ok {
		t.Fatal("a new device was refused although every bucket was idle")
	}
}
