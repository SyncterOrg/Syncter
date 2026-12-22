package main

import (
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"testing"
	"time"
)

func TestBuildOAuthAuthorizationURLUsesEndpointOverrideAndPreservesQuery(t *testing.T) {
	t.Setenv("GOOGLE_OAUTH_AUTH_ENDPOINT", "http://oauth.test/authorize?scenario=consent")

	raw, err := buildOAuthAuthorizationURL(
		"google",
		oauthAppCredentials{ClientID: "test-client"},
		"http://127.0.0.1:49152/oauth/callback",
		"state-value",
		"challenge-value",
	)
	if err != nil {
		t.Fatal(err)
	}

	parsed, err := url.Parse(raw)
	if err != nil {
		t.Fatal(err)
	}
	query := parsed.Query()
	if parsed.Scheme != "http" || parsed.Host != "oauth.test" {
		t.Fatalf("unexpected overridden endpoint: %s", parsed)
	}
	if query.Get("scenario") != "consent" {
		t.Fatalf("endpoint query was not preserved: %s", parsed.RawQuery)
	}
	if query.Get("state") != "state-value" || query.Get("code_challenge") != "challenge-value" {
		t.Fatalf("missing state or PKCE challenge: %s", parsed.RawQuery)
	}
	if query.Get("code_challenge_method") != "S256" {
		t.Fatalf("expected S256 PKCE, got %q", query.Get("code_challenge_method"))
	}
}

// The server's Google app asks only for the files Syncter makes, which needs no paid
// audit. A person's own app may open the whole Drive.
func TestGoogleDriveAccessDependsOnWhoseAppItIs(t *testing.T) {
	for _, tc := range []struct {
		provider string
		own      bool
		want     string
	}{
		{"google", false, "https://www.googleapis.com/auth/drive.file"},
		{"google", true, "https://www.googleapis.com/auth/drive"},
		{"onedrive", true, "Files.ReadWrite offline_access User.Read"},
	} {
		raw, err := buildOAuthAuthorizationURL(tc.provider, oauthAppCredentials{ClientID: "id", Own: tc.own}, "http://localhost/cb", "s", "c")
		if err != nil {
			t.Fatal(err)
		}
		parsed, err := url.Parse(raw)
		if err != nil {
			t.Fatal(err)
		}
		if got := parsed.Query().Get("scope"); got != tc.want {
			t.Errorf("%s, own app %v: scope %q, want %q", tc.provider, tc.own, got, tc.want)
		}
	}
}

func TestProviderOAuthSpecUsesProductionDefaults(t *testing.T) {
	t.Setenv("DROPBOX_OAUTH_AUTH_ENDPOINT", "")
	t.Setenv("DROPBOX_OAUTH_TOKEN_ENDPOINT", "")
	spec, err := providerOAuthSpecFor("dropbox")
	if err != nil {
		t.Fatal(err)
	}
	if spec.AuthEndpoint != "https://www.dropbox.com/oauth2/authorize" {
		t.Fatalf("unexpected Dropbox auth endpoint: %s", spec.AuthEndpoint)
	}
	if spec.TokenEndpoint != "https://api.dropboxapi.com/oauth2/token" {
		t.Fatalf("unexpected Dropbox token endpoint: %s", spec.TokenEndpoint)
	}
}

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

// A signed-in person who saved their own app signs in to the storage with it, also
// when the token is renewed. Everybody else uses the server's app.
func TestStorageSignInUsesThePersonsOwnApp(t *testing.T) {
	got := storageProviderForTest(t)
	s, mux := oauthRoutesForTest(t)
	person := s.workspaceTestUser(t, "own-app@example.com")
	accountTestExpectStatus(t, accountTestDo(t, mux, http.MethodPut, "/api/v1/oauth/providers/google/custom-app",
		map[string]any{"clientId": "own-app", "clientSecret": "own-secret"}, person.token), http.StatusOK)

	connect := func(token string) map[string]any {
		t.Helper()
		start := accountTestDo(t, mux, http.MethodPost, "/api/v1/oauth/start",
			map[string]any{"provider": "google", "redirectUri": "http://127.0.0.1:9/cb"}, token)
		accountTestExpectStatus(t, start, http.StatusOK)
		exchange := accountTestDo(t, mux, http.MethodPost, "/api/v1/oauth/exchange",
			map[string]any{"provider": "google", "state": accountTestMap(t, start)["state"], "code": "code"}, token)
		accountTestExpectStatus(t, exchange, http.StatusOK)
		return accountTestMap(t, exchange)
	}
	if tokens := connect(person.token); tokens["clientId"] != "own-app" || got.Get("client_secret") != "own-secret" {
		t.Fatalf("signed in with %v", tokens["clientId"])
	}
	if tokens := connect(""); tokens["clientId"] != "server-app" {
		t.Fatalf("without a session: signed in with %v", tokens["clientId"])
	}

	// The person's choice wins over what is saved, and own never falls back to server.
	choose := func(own bool, token string) *httptest.ResponseRecorder {
		return accountTestDo(t, mux, http.MethodPost, "/api/v1/oauth/start", map[string]any{
			"provider": "google", "redirectUri": "http://127.0.0.1:9/cb", "useCustomProviderCredentials": own,
		}, token)
	}
	for own, want := range map[bool]string{true: "client_id=own-app", false: "client_id=server-app"} {
		started := choose(own, person.token)
		accountTestExpectStatus(t, started, http.StatusOK)
		if address, _ := accountTestMap(t, started)["authorizationUrl"].(string); !strings.Contains(address, want) {
			t.Fatalf("own=%v opened %q", own, address)
		}
	}
	other := s.workspaceTestUser(t, "no-own-app@example.com")
	accountTestExpectStatus(t, choose(true, other.token), http.StatusBadRequest)

	renew := func(token, client string) *httptest.ResponseRecorder {
		return accountTestDo(t, mux, http.MethodPost, "/api/v1/oauth/refresh",
			map[string]any{"provider": "google", "refreshToken": "refresh", "clientIdHint": client}, token)
	}
	accountTestExpectStatus(t, renew(person.token, "own-app"), http.StatusOK)
	if got.Get("client_id") != "own-app" {
		t.Fatalf("renewed with %q", got.Get("client_id"))
	}
	// A login made with the server's app keeps its app after the person saves their own.
	accountTestExpectStatus(t, renew(person.token, "server-app"), http.StatusOK)
	if got.Get("client_id") != "server-app" {
		t.Fatalf("renewed with %q", got.Get("client_id"))
	}
}

// A session that ended must not quietly turn a sign-in with the person's own app into
// one with the server's app.
func TestStorageSignInWithADeadSessionIsRefused(t *testing.T) {
	storageProviderForTest(t)
	_, mux := oauthRoutesForTest(t)
	recorder := accountTestDo(t, mux, http.MethodPost, "/api/v1/oauth/start",
		map[string]any{"provider": "google", "redirectUri": "http://127.0.0.1:9/cb"}, "not-a-session")
	accountTestExpectStatus(t, recorder, http.StatusUnauthorized)

	// Renewing says so too, instead of a refusal from the provider that looks final. A
	// login made with the server's app needs no session.
	for client, want := range map[string]int{"own-app": http.StatusUnauthorized, "server-app": http.StatusOK, "": http.StatusOK} {
		recorder = accountTestDo(t, mux, http.MethodPost, "/api/v1/oauth/refresh",
			map[string]any{"provider": "google", "refreshToken": "refresh", "clientIdHint": client}, "not-a-session")
		if recorder.Code != want {
			t.Errorf("renew %q answers %d, want %d", client, recorder.Code, want)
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
