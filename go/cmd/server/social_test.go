package main

import (
	"crypto/rand"
	"crypto/rsa"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"math/big"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/golang-jwt/jwt/v4"
)

type accountTestOIDCProvider struct {
	server        *httptest.Server
	key           *rsa.PrivateKey
	kid           string
	mu            sync.Mutex
	nonce         string
	email         string
	subject       string
	emailVerified bool
}

func newAccountTestOIDCProvider(t *testing.T) *accountTestOIDCProvider {
	t.Helper()
	key, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		t.Fatalf("generate rsa key: %v", err)
	}
	provider := &accountTestOIDCProvider{
		key:           key,
		kid:           "test-key",
		email:         "social@example.com",
		subject:       "subject-1",
		emailVerified: true,
	}
	provider.server = httptest.NewServer(http.HandlerFunc(provider.handle))
	t.Cleanup(provider.server.Close)
	return provider
}

func (p *accountTestOIDCProvider) handle(w http.ResponseWriter, r *http.Request) {
	switch r.URL.Path {
	case "/.well-known/openid-configuration":
		accountTestWriteJSON(w, http.StatusOK, map[string]any{
			"issuer":                 p.server.URL,
			"authorization_endpoint": p.server.URL + "/authorize",
			"token_endpoint":         p.server.URL + "/token",
			"jwks_uri":               p.server.URL + "/jwks",
			"userinfo_endpoint":      p.server.URL + "/userinfo",
		})
	case "/jwks":
		accountTestWriteJSON(w, http.StatusOK, map[string]any{
			"keys": []map[string]any{{
				"kty": "RSA",
				"kid": p.kid,
				"n":   base64.RawURLEncoding.EncodeToString(p.key.PublicKey.N.Bytes()),
				"e":   base64.RawURLEncoding.EncodeToString(big.NewInt(int64(p.key.PublicKey.E)).Bytes()),
			}},
		})
	case "/token":
		if r.Method != http.MethodPost {
			http.Error(w, "method", http.StatusMethodNotAllowed)
			return
		}
		if err := r.ParseForm(); err != nil {
			http.Error(w, "form", http.StatusBadRequest)
			return
		}
		if r.Form.Get("code") != "test-code" || r.Form.Get("code_verifier") == "" ||
			r.Form.Get("client_id") != "test-client" || r.Form.Get("client_secret") != "test-secret" {
			http.Error(w, "invalid token request", http.StatusBadRequest)
			return
		}
		p.mu.Lock()
		nonce := p.nonce
		email := p.email
		subject := p.subject
		emailVerified := p.emailVerified
		p.mu.Unlock()

		claims := jwt.MapClaims{
			"iss":            p.server.URL,
			"aud":            "test-client",
			"sub":            subject,
			"email":          email,
			"email_verified": emailVerified,
			"nonce":          nonce,
			"exp":            time.Now().Add(5 * time.Minute).Unix(),
			"iat":            time.Now().Unix(),
		}
		token := jwt.NewWithClaims(jwt.SigningMethodRS256, claims)
		token.Header["kid"] = p.kid
		signed, err := token.SignedString(p.key)
		if err != nil {
			http.Error(w, "sign", http.StatusInternalServerError)
			return
		}
		accountTestWriteJSON(w, http.StatusOK, map[string]any{
			"access_token": "test-access-token",
			"id_token":     signed,
			"token_type":   "Bearer",
		})
	case "/userinfo":
		p.mu.Lock()
		email := p.email
		subject := p.subject
		emailVerified := p.emailVerified
		p.mu.Unlock()
		accountTestWriteJSON(w, http.StatusOK, map[string]any{
			"sub":            subject,
			"email":          email,
			"email_verified": emailVerified,
		})
	default:
		http.NotFound(w, r)
	}
}

type accountTestGitHubProvider struct {
	server        *httptest.Server
	verifiedEmail bool
}

func newAccountTestGitHubProvider(t *testing.T) *accountTestGitHubProvider {
	t.Helper()
	provider := &accountTestGitHubProvider{verifiedEmail: true}
	provider.server = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/login/oauth/access_token":
			if r.Method != http.MethodPost {
				http.Error(w, "method", http.StatusMethodNotAllowed)
				return
			}
			_ = r.ParseForm()
			if r.Form.Get("code") != "test-code" || r.Form.Get("code_verifier") == "" ||
				r.Form.Get("client_id") != "github-client" || r.Form.Get("client_secret") != "github-secret" {
				http.Error(w, "invalid token request", http.StatusBadRequest)
				return
			}
			accountTestWriteJSON(w, http.StatusOK, map[string]any{
				"access_token": "github-access-token",
				"token_type":   "bearer",
				"scope":        "user:email",
			})
		case "/user":
			if r.Header.Get("Authorization") != "Bearer github-access-token" {
				http.Error(w, "unauthorized", http.StatusUnauthorized)
				return
			}
			accountTestWriteJSON(w, http.StatusOK, map[string]any{
				"id":    12345,
				"login": "octocat",
			})
		case "/user/emails":
			if r.Header.Get("Authorization") != "Bearer github-access-token" {
				http.Error(w, "unauthorized", http.StatusUnauthorized)
				return
			}
			accountTestWriteJSON(w, http.StatusOK, []map[string]any{{
				"email":    "octo@example.com",
				"primary":  true,
				"verified": provider.verifiedEmail,
			}})
		default:
			http.NotFound(w, r)
		}
	}))
	t.Cleanup(provider.server.Close)
	return provider
}

func accountTestWriteJSON(w http.ResponseWriter, status int, payload any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(payload)
}

func accountTestSocialState(t *testing.T, ts *accountTestServer, token string) socialLoginState {
	t.Helper()
	ts.mu.RLock()
	defer ts.mu.RUnlock()
	state, ok := ts.socialStates[token]
	if !ok {
		t.Fatalf("social state %q not stored", token)
	}
	copy := *state
	return copy
}

func TestSocialProviderUnconfigured(t *testing.T) {
	ts := newAccountTestServer(t)
	t.Setenv("GOOGLE_CLIENT_ID", "")
	t.Setenv("GOOGLE_CLIENT_SECRET", "")

	rec := accountTestDo(t, ts.mux, http.MethodGet,
		"/api/v1/auth/social/google/start?redirectUri="+url.QueryEscape("https://app.example/cb"), nil, "")
	accountTestExpectStatus(t, rec, http.StatusServiceUnavailable)
	if code := accountTestMap(t, rec)["code"]; code != "provider_not_configured" {
		t.Fatalf("code = %#v", code)
	}
}

func TestSocialGoogleStartPKCEAndCallback(t *testing.T) {
	ts := newAccountTestServer(t)
	provider := newAccountTestOIDCProvider(t)

	t.Setenv("GOOGLE_CLIENT_ID", "test-client")
	t.Setenv("GOOGLE_CLIENT_SECRET", "test-secret")
	t.Setenv("GOOGLE_OIDC_ISSUER", provider.server.URL)
	t.Setenv("SOCIAL_CALLBACK_BASE_URL", "https://api.syncter.test")
	t.Setenv("SOCIAL_REDIRECT_URIS", "")

	redirectURI := "https://app.example/callback"
	start := accountTestDo(t, ts.mux, http.MethodGet,
		"/api/v1/auth/social/google/start?redirectUri="+url.QueryEscape(redirectURI), nil, "")
	accountTestExpectStatus(t, start, http.StatusOK)
	var startBody struct {
		URL   string `json:"url"`
		State string `json:"state"`
	}
	if err := json.Unmarshal(start.Body.Bytes(), &startBody); err != nil {
		t.Fatal(err)
	}
	if startBody.URL == "" || startBody.State == "" {
		t.Fatalf("unexpected start response: %s", start.Body.String())
	}

	authURL, err := url.Parse(startBody.URL)
	if err != nil {
		t.Fatal(err)
	}
	query := authURL.Query()
	if query.Get("client_id") != "test-client" {
		t.Fatalf("client_id = %q", query.Get("client_id"))
	}
	if query.Get("redirect_uri") != "https://api.syncter.test/api/v1/auth/social/google/callback" {
		t.Fatalf("redirect_uri = %q", query.Get("redirect_uri"))
	}
	if query.Get("code_challenge_method") != "S256" || query.Get("code_challenge") == "" {
		t.Fatalf("missing PKCE S256: %s", authURL.RawQuery)
	}
	if query.Get("state") != startBody.State || query.Get("nonce") == "" {
		t.Fatalf("missing state/nonce: %s", authURL.RawQuery)
	}
	if !strings.Contains(query.Get("scope"), "openid") || !strings.Contains(query.Get("scope"), "email") {
		t.Fatalf("scope = %q", query.Get("scope"))
	}

	state := accountTestSocialState(t, ts, startBody.State)
	if state.Provider != "google" || state.RedirectURI != redirectURI || state.CodeVerifier == "" {
		t.Fatalf("stored state = %#v", state)
	}
	sum := sha256.Sum256([]byte(state.CodeVerifier))
	expectedChallenge := base64.RawURLEncoding.EncodeToString(sum[:])
	if query.Get("code_challenge") != expectedChallenge {
		t.Fatal("stored PKCE verifier does not match the S256 challenge")
	}
	if state.Nonce != query.Get("nonce") {
		t.Fatal("stored nonce does not match the authorization URL")
	}

	provider.mu.Lock()
	provider.nonce = state.Nonce
	provider.mu.Unlock()

	callbackPath := "/api/v1/auth/social/google/callback?" + url.Values{
		"code":  {"test-code"},
		"state": {startBody.State},
	}.Encode()
	callback := accountTestDo(t, ts.mux, http.MethodGet, callbackPath, nil, "")
	accountTestExpectStatus(t, callback, http.StatusOK)
	auth := accountTestDecode[AuthResponse](t, callback)
	if auth.Token == "" {
		t.Fatalf("missing token: %s", callback.Body.String())
	}

	var user User
	if err := ts.db.Where("email = ?", "social@example.com").First(&user).Error; err != nil {
		t.Fatal(err)
	}
	if !user.EmailVerified || user.EmailVerifiedAt == nil {
		t.Fatal("social-created user must have a verified email")
	}
	var identity SocialIdentity
	if err := ts.db.Where("provider = ? AND subject = ?", "google", "subject-1").First(&identity).Error; err != nil {
		t.Fatal(err)
	}
	if identity.UserID != user.ID || !identity.EmailVerified || identity.Email != "social@example.com" {
		t.Fatalf("unexpected social identity: %#v", identity)
	}

	// State is single-use.
	replay := accountTestDo(t, ts.mux, http.MethodGet, callbackPath, nil, "")
	accountTestExpectStatus(t, replay, http.StatusBadRequest)
	if code := accountTestMap(t, replay)["code"]; code != "invalid_state" {
		t.Fatalf("replay code = %#v", code)
	}
}

func TestSocialRedirectAllowlist(t *testing.T) {
	ts := newAccountTestServer(t)
	provider := newAccountTestOIDCProvider(t)

	t.Setenv("GOOGLE_CLIENT_ID", "test-client")
	t.Setenv("GOOGLE_CLIENT_SECRET", "test-secret")
	t.Setenv("GOOGLE_OIDC_ISSUER", provider.server.URL)
	t.Setenv("SOCIAL_CALLBACK_BASE_URL", "https://api.syncter.test")
	t.Setenv("SOCIAL_REDIRECT_URIS", "https://allowed.example/callback")

	allowed := accountTestDo(t, ts.mux, http.MethodGet,
		"/api/v1/auth/social/google/start?redirectUri="+url.QueryEscape("https://allowed.example/callback"), nil, "")
	accountTestExpectStatus(t, allowed, http.StatusOK)

	denied := accountTestDo(t, ts.mux, http.MethodGet,
		"/api/v1/auth/social/google/start?redirectUri="+url.QueryEscape("https://evil.example/callback"), nil, "")
	accountTestExpectStatus(t, denied, http.StatusBadRequest)
	if code := accountTestMap(t, denied)["code"]; code != "redirect_uri_not_allowed" {
		t.Fatalf("denied code = %#v", code)
	}

	// Callback redirect mode returns the existing token shape as query params.
	var startBody struct {
		URL   string `json:"url"`
		State string `json:"state"`
	}
	if err := json.Unmarshal(allowed.Body.Bytes(), &startBody); err != nil {
		t.Fatal(err)
	}
	state := accountTestSocialState(t, ts, startBody.State)
	provider.mu.Lock()
	provider.nonce = state.Nonce
	provider.mu.Unlock()

	callback := accountTestDo(t, ts.mux, http.MethodGet,
		"/api/v1/auth/social/google/callback?"+url.Values{
			"code":  {"test-code"},
			"state": {startBody.State},
		}.Encode(), nil, "")
	accountTestExpectStatus(t, callback, http.StatusFound)
	location, err := url.Parse(callback.Header().Get("Location"))
	if err != nil {
		t.Fatal(err)
	}
	if location.Scheme != "https" || location.Host != "allowed.example" {
		t.Fatalf("redirect location = %s", location)
	}
	values := location.Query()
	if values.Get("token") == "" || values.Get("user_id") == "" || values.Get("email") != "social@example.com" {
		t.Fatalf("redirect query = %s", location.RawQuery)
	}
}

func TestSocialAccountExistsDoesNotAutoMerge(t *testing.T) {
	ts := newAccountTestServer(t)
	provider := newAccountTestOIDCProvider(t)
	existing, _ := ts.createUser(t, "taken@example.com", "correct horse battery")

	provider.mu.Lock()
	provider.email = "taken@example.com"
	provider.subject = "new-subject"
	provider.mu.Unlock()

	t.Setenv("GOOGLE_CLIENT_ID", "test-client")
	t.Setenv("GOOGLE_CLIENT_SECRET", "test-secret")
	t.Setenv("GOOGLE_OIDC_ISSUER", provider.server.URL)
	t.Setenv("SOCIAL_CALLBACK_BASE_URL", "https://api.syncter.test")
	t.Setenv("SOCIAL_REDIRECT_URIS", "")

	start := accountTestDo(t, ts.mux, http.MethodGet,
		"/api/v1/auth/social/google/start?redirectUri="+url.QueryEscape("https://app.example/callback"), nil, "")
	accountTestExpectStatus(t, start, http.StatusOK)
	var startBody struct {
		State string `json:"state"`
	}
	if err := json.Unmarshal(start.Body.Bytes(), &startBody); err != nil {
		t.Fatal(err)
	}
	state := accountTestSocialState(t, ts, startBody.State)
	provider.mu.Lock()
	provider.nonce = state.Nonce
	provider.mu.Unlock()

	callback := accountTestDo(t, ts.mux, http.MethodGet,
		"/api/v1/auth/social/google/callback?"+url.Values{
			"code":  {"test-code"},
			"state": {startBody.State},
		}.Encode(), nil, "")
	accountTestExpectStatus(t, callback, http.StatusConflict)
	body := accountTestMap(t, callback)
	if body["code"] != "account_exists" {
		t.Fatalf("code = %#v", body["code"])
	}
	if !strings.Contains(strings.ToLower(body["error"].(string)), "link") {
		t.Fatalf("error should instruct linking: %#v", body["error"])
	}

	var count int64
	ts.db.Model(&SocialIdentity{}).Where("provider = ? AND subject = ?", "google", "new-subject").Count(&count)
	if count != 0 {
		t.Fatal("conflicting social identity must not be created")
	}
	var stored User
	if err := ts.db.First(&stored, "id = ?", existing.ID).Error; err != nil {
		t.Fatal(err)
	}
	if stored.Email != existing.Email {
		t.Fatal("existing account was modified")
	}
}

func TestSocialGitHubVerifiedEmail(t *testing.T) {
	ts := newAccountTestServer(t)
	provider := newAccountTestGitHubProvider(t)

	t.Setenv("GITHUB_CLIENT_ID", "github-client")
	t.Setenv("GITHUB_CLIENT_SECRET", "github-secret")
	t.Setenv("GITHUB_OAUTH_AUTHORIZE_ENDPOINT", provider.server.URL+"/login/oauth/authorize")
	t.Setenv("GITHUB_OAUTH_TOKEN_ENDPOINT", provider.server.URL+"/login/oauth/access_token")
	t.Setenv("GITHUB_API_BASE", provider.server.URL)
	t.Setenv("SOCIAL_CALLBACK_BASE_URL", "https://api.syncter.test")
	t.Setenv("SOCIAL_REDIRECT_URIS", "")

	start := accountTestDo(t, ts.mux, http.MethodGet,
		"/api/v1/auth/social/github/start?redirectUri="+url.QueryEscape("https://app.example/callback"), nil, "")
	accountTestExpectStatus(t, start, http.StatusOK)
	var startBody struct {
		URL   string `json:"url"`
		State string `json:"state"`
	}
	if err := json.Unmarshal(start.Body.Bytes(), &startBody); err != nil {
		t.Fatal(err)
	}
	authURL, err := url.Parse(startBody.URL)
	if err != nil {
		t.Fatal(err)
	}
	if authURL.Query().Get("code_challenge_method") != "S256" ||
		authURL.Query().Get("code_challenge") == "" ||
		!strings.Contains(authURL.Query().Get("scope"), "user:email") {
		t.Fatalf("github authorization URL = %s", authURL)
	}

	callback := accountTestDo(t, ts.mux, http.MethodGet,
		"/api/v1/auth/social/github/callback?"+url.Values{
			"code":  {"test-code"},
			"state": {startBody.State},
		}.Encode(), nil, "")
	accountTestExpectStatus(t, callback, http.StatusOK)
	auth := accountTestDecode[AuthResponse](t, callback)
	if auth.Token == "" || auth.Email != "octo@example.com" {
		t.Fatalf("unexpected github login: %s", callback.Body.String())
	}

	var identity SocialIdentity
	if err := ts.db.Where("provider = ? AND subject = ?", "github", "12345").First(&identity).Error; err != nil {
		t.Fatal(err)
	}
	if identity.Email != "octo@example.com" || !identity.EmailVerified {
		t.Fatalf("unexpected github identity: %#v", identity)
	}
}

func TestSocialGitHubRequiresVerifiedEmail(t *testing.T) {
	ts := newAccountTestServer(t)
	provider := newAccountTestGitHubProvider(t)
	provider.verifiedEmail = false

	t.Setenv("GITHUB_CLIENT_ID", "github-client")
	t.Setenv("GITHUB_CLIENT_SECRET", "github-secret")
	t.Setenv("GITHUB_OAUTH_AUTHORIZE_ENDPOINT", provider.server.URL+"/login/oauth/authorize")
	t.Setenv("GITHUB_OAUTH_TOKEN_ENDPOINT", provider.server.URL+"/login/oauth/access_token")
	t.Setenv("GITHUB_API_BASE", provider.server.URL)
	t.Setenv("SOCIAL_CALLBACK_BASE_URL", "https://api.syncter.test")
	t.Setenv("SOCIAL_REDIRECT_URIS", "")

	start := accountTestDo(t, ts.mux, http.MethodGet,
		"/api/v1/auth/social/github/start?redirectUri="+url.QueryEscape("https://app.example/callback"), nil, "")
	accountTestExpectStatus(t, start, http.StatusOK)
	var startBody struct {
		State string `json:"state"`
	}
	if err := json.Unmarshal(start.Body.Bytes(), &startBody); err != nil {
		t.Fatal(err)
	}

	callback := accountTestDo(t, ts.mux, http.MethodGet,
		"/api/v1/auth/social/github/callback?"+url.Values{
			"code":  {"test-code"},
			"state": {startBody.State},
		}.Encode(), nil, "")
	accountTestExpectStatus(t, callback, http.StatusForbidden)
	if code := accountTestMap(t, callback)["code"]; code != "email_not_verified" {
		t.Fatalf("code = %#v", code)
	}
}

func TestSocialGoogleRequiresVerifiedEmail(t *testing.T) {
	ts := newAccountTestServer(t)
	provider := newAccountTestOIDCProvider(t)
	provider.emailVerified = false

	t.Setenv("GOOGLE_CLIENT_ID", "test-client")
	t.Setenv("GOOGLE_CLIENT_SECRET", "test-secret")
	t.Setenv("GOOGLE_OIDC_ISSUER", provider.server.URL)
	t.Setenv("SOCIAL_CALLBACK_BASE_URL", "https://api.syncter.test")
	t.Setenv("SOCIAL_REDIRECT_URIS", "")

	start := accountTestDo(t, ts.mux, http.MethodGet,
		"/api/v1/auth/social/google/start?redirectUri="+url.QueryEscape("https://app.example/callback"), nil, "")
	accountTestExpectStatus(t, start, http.StatusOK)
	var startBody struct {
		State string `json:"state"`
	}
	if err := json.Unmarshal(start.Body.Bytes(), &startBody); err != nil {
		t.Fatal(err)
	}
	state := accountTestSocialState(t, ts, startBody.State)
	provider.mu.Lock()
	provider.nonce = state.Nonce
	provider.mu.Unlock()

	callback := accountTestDo(t, ts.mux, http.MethodGet,
		"/api/v1/auth/social/google/callback?"+url.Values{
			"code":  {"test-code"},
			"state": {startBody.State},
		}.Encode(), nil, "")
	accountTestExpectStatus(t, callback, http.StatusForbidden)
	if code := accountTestMap(t, callback)["code"]; code != "email_not_verified" {
		t.Fatalf("code = %#v", code)
	}

	var count int64
	ts.db.Model(&User{}).Where("email = ?", "social@example.com").Count(&count)
	if count != 0 {
		t.Fatal("unverified social email must not create an account")
	}
}
