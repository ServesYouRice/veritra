package httpapi

import (
	"math"
	"sync"
	"time"
)

// Defaults of the per-device service token bucket (M6): a bot's device may
// make DefaultServicePerMinute authenticated requests a minute on average,
// with bursts of up to DefaultServiceBurst.
const (
	DefaultServicePerMinute = 120
	DefaultServiceBurst     = 30
	// maxServiceBuckets bounds the table. Service devices are created by
	// owners and admins one at a time, so the bound is never reached in
	// practice; past it, idle (full) buckets are dropped first and a device
	// that still finds no room is refused rather than left unlimited.
	maxServiceBuckets = 10000
)

// ServiceRateLimiter is a token bucket per service device, applied to every
// authenticated request of a service principal on top of the per-address
// limiter and the account budget, so one bot cannot starve others behind
// the same address and many bots behind one address do not share one limit.
type ServiceRateLimiter struct {
	perSecond float64
	burst     float64

	mu      sync.Mutex
	buckets map[string]*serviceBucket
}

type serviceBucket struct {
	tokens float64
	last   time.Time
}

// NewServiceRateLimiter makes a limiter with perMinute requests a minute and
// burst; zero or negative values take the defaults.
func NewServiceRateLimiter(perMinute, burst int) *ServiceRateLimiter {
	if perMinute <= 0 {
		perMinute = DefaultServicePerMinute
	}
	if burst <= 0 {
		burst = DefaultServiceBurst
	}
	return &ServiceRateLimiter{perSecond: float64(perMinute) / 60, burst: float64(burst), buckets: map[string]*serviceBucket{}}
}

// Allow takes one token from deviceID's bucket at now. When none is left it
// reports false and the whole seconds until one is (at least 1).
func (l *ServiceRateLimiter) Allow(deviceID string, now time.Time) (bool, int) {
	l.mu.Lock()
	defer l.mu.Unlock()
	b, ok := l.buckets[deviceID]
	if !ok {
		if len(l.buckets) >= maxServiceBuckets {
			l.dropIdleLocked(now)
		}
		if len(l.buckets) >= maxServiceBuckets {
			return false, 60
		}
		b = &serviceBucket{tokens: l.burst, last: now}
		l.buckets[deviceID] = b
	}
	if elapsed := now.Sub(b.last).Seconds(); elapsed > 0 {
		b.tokens = math.Min(l.burst, b.tokens+elapsed*l.perSecond)
		b.last = now
	}
	if b.tokens >= 1 {
		b.tokens--
		return true, 0
	}
	wait := int(math.Ceil((1 - b.tokens) / l.perSecond))
	if wait < 1 {
		wait = 1
	}
	return false, wait
}

// dropIdleLocked removes buckets that have refilled completely: forgetting
// them changes nothing.
func (l *ServiceRateLimiter) dropIdleLocked(now time.Time) {
	for id, b := range l.buckets {
		if b.tokens+now.Sub(b.last).Seconds()*l.perSecond >= l.burst {
			delete(l.buckets, id)
		}
	}
}

func (a *API) serviceLimiter() *ServiceRateLimiter {
	a.serviceOnce.Do(func() {
		if a.ServiceLimits == nil {
			a.ServiceLimits = NewServiceRateLimiter(0, 0)
		}
	})
	return a.ServiceLimits
}
