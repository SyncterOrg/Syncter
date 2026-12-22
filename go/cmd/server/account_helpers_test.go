package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"
)

func TestClientAddressBehindAProxy(t *testing.T) {
	for _, c := range []struct {
		name, trust, remote string
		forwarded           []string
		want                string
	}{
		{"direct", "", "203.0.113.5:4000", nil, "203.0.113.5"},
		{"header without the setting", "", "172.18.0.2:4000", []string{"198.51.100.7"}, "172.18.0.2"},
		{"behind the proxy", "true", "172.18.0.2:4000", []string{"198.51.100.7"}, "198.51.100.7"},
		{"the client's own header does not count", "true", "172.18.0.2:4000", []string{"1.2.3.4, 198.51.100.7"}, "198.51.100.7"},
		{"nor does an earlier header line", "true", "172.18.0.2:4000", []string{"1.2.3.4", "198.51.100.7"}, "198.51.100.7"},
		{"a direct caller cannot name an address", "true", "203.0.113.5:4000", []string{"198.51.100.7"}, "203.0.113.5"},
		{"proxy on the same machine", "1", "[::1]:4000", []string{"2001:db8::7"}, "2001:db8::7"},
		{"no header", "true", "172.18.0.2:4000", nil, "172.18.0.2"},
		{"unreadable header", "true", "172.18.0.2:4000", []string{"somewhere"}, "172.18.0.2"},
	} {
		t.Setenv("TRUST_PROXY", c.trust)
		request := httptest.NewRequest(http.MethodGet, "/", nil)
		request.RemoteAddr = c.remote
		for _, value := range c.forwarded {
			request.Header.Add("X-Forwarded-For", value)
		}
		if got := accountClientIP(request); got != c.want {
			t.Errorf("%s: address = %q, want %q", c.name, got, c.want)
		}
	}
}

func TestRateKeyCountsAnIPv6NetworkOnce(t *testing.T) {
	key := func(remote string) string {
		request := httptest.NewRequest(http.MethodGet, "/", nil)
		request.RemoteAddr = remote
		return accountRateKey(request)
	}
	if key("[2001:db8:1:2::5]:1") != key("[2001:db8:1:2:ffff::9]:1") {
		t.Fatal("two addresses of one network have their own limits")
	}
	if key("[2001:db8:1:2::5]:1") == key("[2001:db8:1:3::5]:1") {
		t.Fatal("two networks share a limit")
	}
	if key("203.0.113.5:1") == key("203.0.113.6:1") {
		t.Fatal("two IPv4 addresses share a limit")
	}
}

// One person behind the proxy must not use up the sign-in and renewal limits of others.
func TestRateLimitsAreSeparateBehindAProxy(t *testing.T) {
	t.Setenv("TRUST_PROXY", "true")
	s := newAccountTestServer(t)
	key, _, session := s.keysTestAccount(t, "other-person@example.com")
	do := func(from, path string, body map[string]any) int {
		raw, err := json.Marshal(body)
		if err != nil {
			t.Fatal(err)
		}
		request := httptest.NewRequest(http.MethodPost, path, bytes.NewReader(raw))
		request.RemoteAddr = "172.18.0.2:41000"
		request.Header.Set("X-Forwarded-For", from)
		recorder := httptest.NewRecorder()
		s.mux.ServeHTTP(recorder, request)
		return recorder.Code
	}
	limited := false
	for i := range 60 {
		login := do("198.51.100.66", "/api/v1/accounts/login", map[string]any{
			"email": fmt.Sprintf("nobody-%d@example.com", i), "signInKey": key, "device": newSessionTestDevice(t, "x").reg})
		do("198.51.100.66", "/api/v1/accounts/session/challenge", map[string]any{"deviceId": "nope"})
		limited = limited || login == http.StatusTooManyRequests
	}
	if !limited {
		t.Fatal("one address has no limit")
	}
	if got := do("203.0.113.5", "/api/v1/accounts/login", map[string]any{
		"email": "other-person@example.com", "signInKey": key, "device": newSessionTestDevice(t, "Laptop").reg}); got != http.StatusOK {
		t.Fatalf("sign-in of another person = %d", got)
	}
	if got := do("203.0.113.5", "/api/v1/accounts/session/challenge", map[string]any{"deviceId": sessionDeviceID(t, session)}); got != http.StatusOK {
		t.Fatalf("session renewal of another person = %d", got)
	}
}

func TestLimitsForgetWhatNoLongerCounts(t *testing.T) {
	s := &SyncServer{}
	now := time.Now()
	s.accountCheckRateLimit("short", 5, time.Minute)
	s.accountCheckRateLimit("long", 5, time.Hour)
	s.accountCheckCooldown("mail", accountOTPSendCooldown)

	s.pruneLimits(now.Add(2 * time.Minute))
	if _, kept := s.rateLimiter["long"]; !kept || len(s.rateLimiter) != 1 || len(s.otpCooldowns) != 0 {
		t.Fatalf("limits kept = %v, cooldowns kept = %v", s.rateLimiter, s.otpCooldowns)
	}

	// Many new addresses at once do not wait for the hourly clean-up.
	for i := range accountLimitEntriesMax + 10 {
		s.accountCheckRateLimit(fmt.Sprint("address-", i), 5, time.Nanosecond)
	}
	s.limitsPrunedAt = time.Time{}
	s.accountCheckRateLimit("one more", 5, time.Hour)
	if len(s.rateLimiter) > 3 {
		t.Fatalf("%d entries kept", len(s.rateLimiter))
	}
}
