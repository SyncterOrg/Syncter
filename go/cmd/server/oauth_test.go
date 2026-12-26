package main

import (
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"testing"
	"time"
)

// storageProviderForTest plays a storage provider's token endpoint and records the
// last request.
func storageProviderForTest(t *testing.T) *url.Values {
	t.Helper()
	got := &url.Values{}
	provider := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_ = r.ParseForm()
		*got = r.PostForm
		w.Header().Set("Content-Type", "application/json")
		_, _ = w.Write([]byte(`{"access_token":"access","refresh_token":"refresh","expires_in":3600}`))
	}))
	t.Cleanup(provider.Close)
	t.Setenv("GOOGLE_OAUTH_TOKEN_ENDPOINT", provider.URL)
	t.Setenv("GOOGLE_CLIENT_ID", "server-app")
	t.Setenv("GOOGLE_CLIENT_SECRET", "server-secret")
	return got
}

func oauthRoutesForTest(t *testing.T) (*accountTestServer, *http.ServeMux) {
	t.Helper()
	s := newAccountTestServer(t)
	mux := http.NewServeMux()
	s.registerRoutes(mux)
	return s, mux
}

// The server signs in and renews with its own app, with an account and without one. A
// session that ended changes nothing: the server's app belongs to nobody.
func TestStorageSignInUsesTheServersApp(t *testing.T) {
	got := storageProviderForTest(t)
	s, mux := oauthRoutesForTest(t)
	person := s.workspaceTestUser(t, "person@example.com")
	for _, token := range []string{person.token, "", "not-a-session"} {
		start := accountTestDo(t, mux, http.MethodPost, "/api/v1/oauth/start",
			map[string]any{"provider": "google", "redirectUri": "http://127.0.0.1:9/cb"}, token)
		accountTestExpectStatus(t, start, http.StatusOK)
		started := accountTestMap(t, start)
		address, err := url.Parse(started["authorizationUrl"].(string))
		if err != nil {
			t.Fatal(err)
		}
		query := address.Query()
		// The server's Google app asks only for the files Syncter makes: more needs a paid audit.
		if query.Get("client_id") != "server-app" || query.Get("scope") != "https://www.googleapis.com/auth/drive.file" {
			t.Errorf("signs in at %s", address)
		}
		if strings.Contains(start.Body.String(), "erifier") {
			t.Error("the answer gives the verifier away")
		}
		exchange := accountTestDo(t, mux, http.MethodPost, "/api/v1/oauth/exchange",
			map[string]any{"provider": "google", "state": started["state"], "code": "code"}, token)
		accountTestExpectStatus(t, exchange, http.StatusOK)
		tokens := accountTestMap(t, exchange)
		if tokens["clientId"] != "server-app" || tokens["accessToken"] != "access" || tokens["refreshToken"] != "refresh" ||
			got.Get("client_secret") != "server-secret" || got.Get("code_verifier") == "" {
			t.Errorf("exchange gave %v", tokens["clientId"])
		}
		renewed := accountTestDo(t, mux, http.MethodPost, "/api/v1/oauth/refresh",
			map[string]any{"provider": "google", "refreshToken": "refresh"}, token)
		accountTestExpectStatus(t, renewed, http.StatusOK)
		if got.Get("grant_type") != "refresh_token" || got.Get("client_id") != "server-app" {
			t.Errorf("renewed with %q", got.Get("client_id"))
		}
	}
}

// An app that catches the callback link has the state and the code, but not the key.
func TestStorageSignInNeedsTheKeyItStartedWith(t *testing.T) {
	storageProviderForTest(t)
	_, mux := oauthRoutesForTest(t)
	for _, c := range []struct {
		startKey, finishKey string
		want                int
	}{
		{"key", "key", http.StatusOK},
		{"key", "", http.StatusBadRequest},
		{"key", "other", http.StatusBadRequest},
		{"", "", http.StatusOK},
	} {
		start := accountTestDo(t, mux, http.MethodPost, "/api/v1/oauth/start",
			map[string]any{"provider": "google", "redirectUri": "syncter://oauth/callback", "finishKey": c.startKey}, "")
		accountTestExpectStatus(t, start, http.StatusOK)
		exchange := accountTestDo(t, mux, http.MethodPost, "/api/v1/oauth/exchange",
			map[string]any{"provider": "google", "state": accountTestMap(t, start)["state"], "code": "code", "finishKey": c.finishKey}, "")
		if exchange.Code != c.want {
			t.Errorf("started with %q, finished with %q: %d, want %d", c.startKey, c.finishKey, exchange.Code, c.want)
		}
	}
}

func TestStorageSignInRoutesHaveLimits(t *testing.T) {
	storageProviderForTest(t)
	for route, limit := range map[string]int{"start": oauthStartLimit, "exchange": oauthExchangeLimit, "refresh": oauthRefreshLimit} {
		_, mux := oauthRoutesForTest(t)
		last := 0
		for range limit + 1 {
			last = accountTestDo(t, mux, http.MethodPost, "/api/v1/oauth/"+route, map[string]any{}, "").Code
		}
		if last != http.StatusTooManyRequests {
			t.Errorf("%s: call %d answers %d, want 429", route, limit+1, last)
		}
	}
}

func TestUnfinishedStorageSignInsAreForgotten(t *testing.T) {
	now := time.Now()
	s := &SyncServer{oauthSessions: map[string]oauthPendingSession{
		"old": {CreatedAt: now.Add(-oauthSessionTTL - time.Minute)},
		"new": {CreatedAt: now},
	}}
	s.pruneOAuthSessions(now)
	if _, kept := s.oauthSessions["new"]; !kept || len(s.oauthSessions) != 1 {
		t.Fatalf("sessions left = %v", s.oauthSessions)
	}
}
