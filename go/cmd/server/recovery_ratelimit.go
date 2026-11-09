package main

import (
	"sync"
	"time"
)

// Recovery rate limits are scoped per SyncServer pointer so tests with separate
// servers do not share counters. In production there is one server instance.
// The limiter is intentionally in-process: a multi-replica deployment should
// put the same limits in front of the service at the edge as well.
const (
	recoveryRateLimitWindow = 10 * time.Minute

	recoveryRequestIPLimit    = 60
	recoveryRequestEmailLimit = 10
	recoveryVerifyIPLimit     = 60
	recoveryCancelIPLimit     = 60
	recoveryStatusIPLimit     = 120
	recoveryCompleteIPLimit   = 30
)

type recoveryRateLimiter struct {
	mu          sync.Mutex
	windows     map[string][]time.Time
	lastCleanup time.Time
}

var recoveryRateLimiters sync.Map // map[*SyncServer]*recoveryRateLimiter

func (s *SyncServer) recoveryRateLimiter() *recoveryRateLimiter {
	if existing, ok := recoveryRateLimiters.Load(s); ok {
		return existing.(*recoveryRateLimiter)
	}
	created := &recoveryRateLimiter{
		windows:     make(map[string][]time.Time),
		lastCleanup: time.Now(),
	}
	actual, _ := recoveryRateLimiters.LoadOrStore(s, created)
	return actual.(*recoveryRateLimiter)
}

// allowRecoveryAction records an attempt for key and reports whether it is
// within limit for the sliding window. It is called before doing database or
// email work so abusive requests are cheap to reject.
func (s *SyncServer) allowRecoveryAction(key string, limit int, window time.Duration) bool {
	if limit <= 0 || window <= 0 {
		return false
	}
	limiter := s.recoveryRateLimiter()
	now := time.Now()

	limiter.mu.Lock()
	defer limiter.mu.Unlock()

	if now.Sub(limiter.lastCleanup) > time.Minute {
		limiter.cleanupLocked(now, window)
		limiter.lastCleanup = now
	}

	entries := limiter.windows[key]
	kept := entries[:0]
	for _, attemptedAt := range entries {
		if now.Sub(attemptedAt) < window {
			kept = append(kept, attemptedAt)
		}
	}
	if len(kept) >= limit {
		limiter.windows[key] = kept
		return false
	}
	limiter.windows[key] = append(kept, now)
	return true
}

func (limiter *recoveryRateLimiter) cleanupLocked(now time.Time, window time.Duration) {
	for key, entries := range limiter.windows {
		kept := entries[:0]
		for _, attemptedAt := range entries {
			if now.Sub(attemptedAt) < window {
				kept = append(kept, attemptedAt)
			}
		}
		if len(kept) == 0 {
			delete(limiter.windows, key)
			continue
		}
		limiter.windows[key] = kept
	}

	// Defensive bound: an attacker can rotate IPs or email addresses. Drop all
	// history if the map grows beyond a sane number of keys.
	const maxTrackedKeys = 50_000
	if len(limiter.windows) > maxTrackedKeys {
		limiter.windows = make(map[string][]time.Time)
	}
}

func resetRecoveryRateLimiterForTest(s *SyncServer) {
	recoveryRateLimiters.Delete(s)
}
