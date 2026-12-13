package session

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/store"
)

func driveConfig(expiry time.Time) map[string]string {
	token, _ := json.Marshal(map[string]string{
		"access_token":  "old-access",
		"token_type":    "Bearer",
		"refresh_token": "old-refresh",
		"expiry":        expiry.UTC().Format(time.RFC3339Nano),
	})
	return map[string]string{"type": "drive", "token": string(token)}
}

func refreshServer(t *testing.T, calls *int) *httptest.Server {
	t.Helper()
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		*calls++
		if r.URL.Path != "/api/v1/oauth/refresh" {
			http.NotFound(w, r)
			return
		}
		_ = json.NewEncoder(w).Encode(map[string]any{
			"accessToken": "new-access",
			"expiresAt":   time.Now().Add(time.Hour).Unix(),
			"clientId":    "client",
		})
	}))
	t.Cleanup(srv.Close)
	return srv
}

func newStore(t *testing.T) *store.Store {
	t.Helper()
	path := filepath.Join(t.TempDir(), "syncter.sqlite")
	st, err := store.OpenOrCreate(path, "")
	if err != nil {
		t.Fatalf("OpenOrCreate: %v", err)
	}
	t.Cleanup(func() { st.Close() })
	return st
}

func accessToken(t *testing.T, cfg map[string]string) string {
	t.Helper()
	var token map[string]any
	if err := json.Unmarshal([]byte(cfg["token"]), &token); err != nil {
		t.Fatalf("token: %v", err)
	}
	s, _ := token["access_token"].(string)
	return s
}

func TestFreshConfigRefreshesAndPersists(t *testing.T) {
	calls := 0
	t.Setenv("SYNCTER_SERVER_URL", refreshServer(t, &calls).URL)
	st := newStore(t)

	var saved string
	cfg, err := FreshConfig(context.Background(), st, driveConfig(time.Now().Add(time.Minute)), false,
		func(raw string) error { saved = raw; return nil })
	if err != nil {
		t.Fatalf("FreshConfig: %v", err)
	}
	if calls != 1 || accessToken(t, cfg) != "new-access" {
		t.Fatalf("calls=%d access=%q, want 1 refresh to new-access", calls, accessToken(t, cfg))
	}
	var persisted map[string]string
	if err := json.Unmarshal([]byte(saved), &persisted); err != nil || accessToken(t, persisted) != "new-access" {
		t.Fatalf("persisted config = %q (%v), want the refreshed token", saved, err)
	}
}

func TestFreshConfigLeavesValidTokenAlone(t *testing.T) {
	calls := 0
	t.Setenv("SYNCTER_SERVER_URL", refreshServer(t, &calls).URL)
	cfg, err := FreshConfig(context.Background(), newStore(t), driveConfig(time.Now().Add(time.Hour)), false, nil)
	if err != nil || calls != 0 || accessToken(t, cfg) != "old-access" {
		t.Fatalf("err=%v calls=%d access=%q, want no refresh", err, calls, accessToken(t, cfg))
	}
	// force refreshes even a valid token.
	if cfg, err = FreshConfig(context.Background(), newStore(t), cfg, true, nil); err != nil || calls != 1 {
		t.Fatalf("forced: err=%v calls=%d", err, calls)
	}
}

func TestFreshConfigFailureIsOnlyAWarningUnlessForced(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		http.Error(w, `{"error":"invalid_grant"}`, http.StatusBadRequest)
	}))
	t.Cleanup(srv.Close)
	t.Setenv("SYNCTER_SERVER_URL", srv.URL)
	var warned bool
	Warnf = func(string, ...any) { warned = true }
	t.Cleanup(func() { Warnf = func(string, ...any) {} })

	in := driveConfig(time.Now().Add(-time.Hour))
	cfg, err := FreshConfig(context.Background(), newStore(t), in, false, nil)
	if err != nil || !warned || accessToken(t, cfg) != "old-access" {
		t.Fatalf("err=%v warned=%v, want old config and a warning", err, warned)
	}
	if _, err := FreshConfig(context.Background(), newStore(t), in, true, nil); err == nil {
		t.Fatal("forced refresh failure returned nil error")
	}
}

func TestServerURLPrecedence(t *testing.T) {
	st := newStore(t)
	t.Setenv("SYNCTER_SERVER_URL", "")
	if got := ServerURL(st); got != store.DefaultServerURL {
		t.Fatalf("ServerURL = %q, want the saved default %q", got, store.DefaultServerURL)
	}
	t.Setenv("SYNCTER_SERVER_URL", "https://example.test")
	if got := ServerURL(st); got != "https://example.test" {
		t.Fatalf("ServerURL = %q, want the environment override", got)
	}
}

func TestIsAuthExpired(t *testing.T) {
	for _, tc := range []struct {
		err  error
		want bool
	}{
		{&EngineError{Code: "REMOTE_AUTH_EXPIRED"}, true},
		{&EngineError{Message: "couldn't fetch token: invalid_grant"}, true},
		{&EngineError{Message: "permission denied"}, false},
		{context.Canceled, false},
	} {
		if got := IsAuthExpired(tc.err); got != tc.want {
			t.Errorf("IsAuthExpired(%v) = %v, want %v", tc.err, got, tc.want)
		}
	}
}
