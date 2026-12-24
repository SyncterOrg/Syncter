package main

import (
	"crypto/rand"
	"crypto/rsa"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"math/big"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/golang-jwt/jwt/v4"
	"github.com/pquerna/otp/totp"
)

const socialTestPublicURL = "https://api.syncter.test"

// accountTestOIDCProvider is a fake OpenID Connect provider. emailVerifiedClaim
// is what the ID token says about email_verified; nil leaves the claim out.
type accountTestOIDCProvider struct {
	server             *httptest.Server
	key                *rsa.PrivateKey
	kid                string
	mu                 sync.Mutex
	nonce              string
	email              string
	subject            string
	emailVerifiedClaim any
	refreshToken       string
}

func newAccountTestOIDCProvider(t *testing.T) *accountTestOIDCProvider {
	t.Helper()
	key, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		t.Fatalf("generate rsa key: %v", err)
	}
	provider := &accountTestOIDCProvider{
		key:                key,
		kid:                "test-key",
		email:              "social@example.com",
		subject:            "subject-1",
		emailVerifiedClaim: true,
	}
	provider.server = httptest.NewServer(http.HandlerFunc(provider.handle))
	t.Cleanup(provider.server.Close)
	return provider
}

// set changes the identity the next ID token carries.
func (p *accountTestOIDCProvider) set(email, subject string, emailVerifiedClaim any) {
	p.mu.Lock()
	defer p.mu.Unlock()
	p.email, p.subject, p.emailVerifiedClaim = email, subject, emailVerifiedClaim
}

// setRefreshToken makes the next token response carry a refresh token, as Apple's does.
func (p *accountTestOIDCProvider) setRefreshToken(token string) {
	p.mu.Lock()
	defer p.mu.Unlock()
	p.refreshToken = token
}

// expectNonce makes the next ID token carry the nonce of the flow under test.
func (p *accountTestOIDCProvider) expectNonce(nonce string) {
	p.mu.Lock()
	defer p.mu.Unlock()
	p.nonce = nonce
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
		refresh := p.refreshToken
		claims := jwt.MapClaims{
			"iss":   p.server.URL,
			"aud":   "test-client",
			"sub":   p.subject,
			"email": p.email,
			"nonce": p.nonce,
			"exp":   time.Now().Add(5 * time.Minute).Unix(),
			"iat":   time.Now().Unix(),
		}
		if p.emailVerifiedClaim != nil {
			claims["email_verified"] = p.emailVerifiedClaim
		}
		p.mu.Unlock()
		token := jwt.NewWithClaims(jwt.SigningMethodRS256, claims)
		token.Header["kid"] = p.kid
		signed, err := token.SignedString(p.key)
		if err != nil {
			http.Error(w, "sign", http.StatusInternalServerError)
			return
		}
		response := map[string]any{
			"access_token": "test-access-token",
			"id_token":     signed,
			"token_type":   "Bearer",
		}
		if refresh != "" {
			response["refresh_token"] = refresh
		}
		accountTestWriteJSON(w, http.StatusOK, response)
	case "/userinfo":
		p.mu.Lock()
		email, subject := p.email, p.subject
		p.mu.Unlock()
		accountTestWriteJSON(w, http.StatusOK, map[string]any{"sub": subject, "email": email})
	default:
		http.NotFound(w, r)
	}
}

// accountTestGitHubProvider is a fake GitHub OAuth server with one user.
type accountTestGitHubProvider struct {
	server        *httptest.Server
	verifiedEmail bool
	userID        int64
}

func newAccountTestGitHubProvider(t *testing.T) *accountTestGitHubProvider {
	t.Helper()
	provider := &accountTestGitHubProvider{verifiedEmail: true, userID: 12345}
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
			accountTestWriteJSON(w, http.StatusOK, map[string]any{"id": provider.userID, "login": "octocat"})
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

// socialTestUseOIDC points a provider's client settings and issuer at the fake.
func socialTestUseOIDC(t *testing.T, provider string, fake *accountTestOIDCProvider) {
	t.Helper()
	prefix := strings.ToUpper(provider)
	t.Setenv(prefix+"_CLIENT_ID", "test-client")
	t.Setenv(prefix+"_CLIENT_SECRET", "test-secret")
	t.Setenv(prefix+"_OIDC_ISSUER", fake.server.URL)
	t.Setenv("SYNC_SERVER_PUBLIC_URL", socialTestPublicURL)
}

func socialTestUseGitHub(t *testing.T, fake *accountTestGitHubProvider) {
	t.Helper()
	t.Setenv("GITHUB_CLIENT_ID", "github-client")
	t.Setenv("GITHUB_CLIENT_SECRET", "github-secret")
	t.Setenv("GITHUB_OAUTH_AUTHORIZE_ENDPOINT", fake.server.URL+"/login/oauth/authorize")
	t.Setenv("GITHUB_OAUTH_TOKEN_ENDPOINT", fake.server.URL+"/login/oauth/access_token")
	t.Setenv("GITHUB_API_BASE", fake.server.URL)
	t.Setenv("SYNC_SERVER_PUBLIC_URL", socialTestPublicURL)
}

// socialStartForTest starts a flow and returns its state and the provider's
// authorization address.
func socialStartForTest(t *testing.T, ts *accountTestServer, provider string) (string, *url.URL) {
	t.Helper()
	body := map[string]any{"provider": provider, "returnTo": accountTestReturnTo}
	recorder := accountTestDo(t, ts.mux, http.MethodPost, "/api/v1/accounts/social/start", body, "")
	accountTestExpectStatus(t, recorder, http.StatusOK)
	payload := accountTestMap(t, recorder)
	authURL, err := url.Parse(payload["authorizationUrl"].(string))
	if err != nil {
		t.Fatal(err)
	}
	if payload["expiresIn"] != float64(600) {
		t.Fatalf("expiresIn = %v, want 600", payload["expiresIn"])
	}
	return payload["state"].(string), authURL
}

// socialCallbackForTest sends the provider's redirect to the callback and returns the
// error code, or "".
func socialCallbackForTest(t *testing.T, ts *accountTestServer, provider string, values url.Values) string {
	t.Helper()
	return ts.browserCallbackForTest(t, values.Get("state"), httptest.NewRequest(http.MethodGet,
		"/api/v1/accounts/social/"+provider+"/callback?"+values.Encode(), nil))
}

// socialExpectCallback runs the callback and checks its error code ("" for none).
func socialExpectCallback(t *testing.T, ts *accountTestServer, provider string, values url.Values, want string) {
	t.Helper()
	if got := socialCallbackForTest(t, ts, provider, values); got != want {
		t.Fatalf("callback error = %q, want %q", got, want)
	}
}

// socialCompleteForTest asks the server to finish the flow for a device.
func socialCompleteForTest(t *testing.T, ts *accountTestServer, state string, device sessionTestDevice, deviceID string) *httptest.ResponseRecorder {
	t.Helper()
	body := map[string]any{"state": state, "code": ts.finishCodes[state], "device": device.reg}
	if deviceID != "" {
		body["deviceId"] = deviceID
	}
	return accountTestDo(t, ts.mux, http.MethodPost, "/api/v1/accounts/social/complete", body, "")
}

// socialSignInForTest runs the whole flow against an OIDC fake and returns the session.
func socialSignInForTest(t *testing.T, ts *accountTestServer, provider string, fake *accountTestOIDCProvider, device sessionTestDevice) map[string]any {
	t.Helper()
	state, authURL := socialStartForTest(t, ts, provider)
	fake.expectNonce(authURL.Query().Get("nonce"))
	socialExpectCallback(t, ts, provider, url.Values{"code": {"test-code"}, "state": {state}}, "")
	complete := socialCompleteForTest(t, ts, state, device, "")
	accountTestExpectStatus(t, complete, http.StatusOK)
	return accountTestMap(t, complete)["session"].(map[string]any)
}

// socialCountAccounts counts accounts with the email, ignoring case.
func socialCountAccounts(t *testing.T, ts *accountTestServer, email string) int64 {
	t.Helper()
	var count int64
	if err := ts.db.Model(&User{}).Where("lower(email) = ?", email).Count(&count).Error; err != nil {
		t.Fatal(err)
	}
	return count
}

func TestSocialProvidersListsOnlyConfiguredInOrder(t *testing.T) {
	ts := newAccountTestServer(t)
	for _, provider := range []string{"google", "apple", "microsoft", "github"} {
		t.Setenv(strings.ToUpper(provider)+"_CLIENT_ID", "")
		t.Setenv(strings.ToUpper(provider)+"_CLIENT_SECRET", "")
	}
	none := accountTestMap(t, accountTestDo(t, ts.mux, http.MethodGet, "/api/v1/accounts/social/providers", nil, ""))
	if list, ok := none["providers"].([]any); !ok || len(list) != 0 {
		t.Fatalf("providers with none configured = %v", none["providers"])
	}

	t.Setenv("MICROSOFT_CLIENT_ID", "ms-client")
	t.Setenv("MICROSOFT_CLIENT_SECRET", "ms-secret")
	t.Setenv("GOOGLE_CLIENT_ID", "g-client")
	t.Setenv("GOOGLE_CLIENT_SECRET", "g-secret")
	got := accountTestMap(t, accountTestDo(t, ts.mux, http.MethodGet, "/api/v1/accounts/social/providers", nil, ""))
	want := []any{"google", "microsoft"}
	list, _ := got["providers"].([]any)
	if fmt.Sprint(list) != fmt.Sprint(want) {
		t.Fatalf("providers = %v, want %v", list, want)
	}
}

func TestSocialStartRefusesBadRequests(t *testing.T) {
	ts := newAccountTestServer(t)
	fake := newAccountTestOIDCProvider(t)
	socialTestUseOIDC(t, "google", fake)

	start := func(body map[string]any) *httptest.ResponseRecorder {
		return accountTestDo(t, ts.mux, http.MethodPost, "/api/v1/accounts/social/start", body, "")
	}
	accountTestExpectStatus(t, start(map[string]any{"provider": "yahoo"}), http.StatusBadRequest)
	if code := accountTestMap(t, start(map[string]any{"provider": "yahoo"}))["code"]; code != "unsupported_provider" {
		t.Fatalf("code = %v, want unsupported_provider", code)
	}
	refused := start(map[string]any{"provider": "google", "returnTo": "https://evil.example/done"})
	accountTestExpectStatus(t, refused, http.StatusBadRequest)
	if code := accountTestMap(t, refused)["code"]; code != "return_address_refused" {
		t.Fatalf("code = %v, want return_address_refused", code)
	}

	t.Setenv("MICROSOFT_CLIENT_ID", "")
	t.Setenv("MICROSOFT_CLIENT_SECRET", "")
	notConfigured := start(map[string]any{"provider": "microsoft", "returnTo": accountTestReturnTo})
	accountTestExpectStatus(t, notConfigured, http.StatusServiceUnavailable)
	if code := accountTestMap(t, notConfigured)["code"]; code != "provider_not_configured" {
		t.Fatalf("code = %v, want provider_not_configured", code)
	}

	t.Setenv("SYNC_SERVER_PUBLIC_URL", "")
	noAddress := start(map[string]any{"provider": "google", "returnTo": accountTestReturnTo})
	accountTestExpectStatus(t, noAddress, http.StatusServiceUnavailable)
	if code := accountTestMap(t, noAddress)["code"]; code != "public_address_missing" {
		t.Fatalf("code = %v, want public_address_missing", code)
	}
}

func TestSocialStartBuildsPKCEAndNonceAndStoresOnlyHashes(t *testing.T) {
	ts := newAccountTestServer(t)
	fake := newAccountTestOIDCProvider(t)
	socialTestUseOIDC(t, "google", fake)

	state, authURL := socialStartForTest(t, ts, "google")
	query := authURL.Query()
	if query.Get("client_id") != "test-client" || query.Get("redirect_uri") != socialTestPublicURL+"/api/v1/accounts/social/google/callback" {
		t.Fatalf("authorization query = %s", authURL.RawQuery)
	}
	if query.Get("code_challenge_method") != "S256" || query.Get("code_challenge") == "" {
		t.Fatalf("missing PKCE S256: %s", authURL.RawQuery)
	}
	if query.Get("state") != state || query.Get("nonce") == "" {
		t.Fatalf("missing state or nonce: %s", authURL.RawQuery)
	}
	if !strings.Contains(query.Get("scope"), "openid") || !strings.Contains(query.Get("scope"), "email") {
		t.Fatalf("scope = %q", query.Get("scope"))
	}

	var flow SocialSignInFlow
	if err := ts.db.First(&flow, "state_hash = ?", sessionHashToken(state)).Error; err != nil {
		t.Fatalf("flow not stored under the state hash: %v", err)
	}
	if flow.Verifier == "" {
		t.Fatal("PKCE verifier must be stored encrypted")
	}
	if ts.db.First(&SocialSignInFlow{}, "state_hash = ?", state).Error == nil {
		t.Fatal("the raw state must never be stored")
	}
	sum := sha256.Sum256([]byte(decryptedVerifierForTest(t, ts, flow)))
	if base64.RawURLEncoding.EncodeToString(sum[:]) != query.Get("code_challenge") {
		t.Fatal("code_challenge does not match the stored verifier")
	}

	apple := newAccountTestOIDCProvider(t)
	socialTestUseOIDC(t, "apple", apple)
	_, appleURL := socialStartForTest(t, ts, "apple")
	if appleURL.Query().Get("response_mode") != "form_post" {
		t.Fatalf("apple response_mode = %q, want form_post", appleURL.Query().Get("response_mode"))
	}
}

func decryptedVerifierForTest(t *testing.T, ts *accountTestServer, flow SocialSignInFlow) string {
	t.Helper()
	verifier, err := ts.decryptString(flow.Verifier)
	if err != nil {
		t.Fatal(err)
	}
	return verifier
}

// socialTestCase is one provider kind for the sign-up and sign-in table.
type socialTestCase struct {
	name     string
	provider string
	// emailVerifiedClaim is the ID token claim; nil means the claim is missing.
	emailVerifiedClaim any
	postBack           bool
	wantVerified       bool
}

func TestSocialEachProviderSignsUpAndSignsInAgain(t *testing.T) {
	cases := []socialTestCase{
		{name: "google", provider: "google", emailVerifiedClaim: true, wantVerified: true},
		{name: "apple form post", provider: "apple", emailVerifiedClaim: "true", postBack: true, wantVerified: true},
		{name: "microsoft without claim", provider: "microsoft", emailVerifiedClaim: nil, wantVerified: false},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			ts := newAccountTestServer(t)
			fake := newAccountTestOIDCProvider(t)
			socialTestUseOIDC(t, tc.provider, fake)
			email := tc.provider + "-user@example.com"
			fake.set(email, "sub-"+tc.provider, tc.emailVerifiedClaim)

			first := newSessionTestDevice(t, "Phone")
			state, authURL := socialStartForTest(t, ts, tc.provider)
			fake.expectNonce(authURL.Query().Get("nonce"))
			values := url.Values{"code": {"test-code"}, "state": {state}}
			callback := socialCallbackForTest
			if tc.postBack {
				callback = socialCallbackPostForTest
			}
			if errCode := callback(t, ts, tc.provider, values); errCode != "" {
				t.Fatalf("callback error = %s", errCode)
			}
			complete := socialCompleteForTest(t, ts, state, first, "")
			accountTestExpectStatus(t, complete, http.StatusOK)
			session := accountTestMap(t, complete)["session"].(map[string]any)
			if session["emailVerified"] != tc.wantVerified {
				t.Fatalf("emailVerified = %v, want %v", session["emailVerified"], tc.wantVerified)
			}
			userID := session["userId"].(string)

			if !tc.wantVerified {
				if n := ts.mailer.Count(accountOTPPurposeSignupVerify); n != 1 {
					t.Fatalf("sign-up codes sent = %d, want 1", n)
				}
			}

			// Second sign-in on a new device: the same account, not a second one.
			second := newSessionTestDevice(t, "Laptop")
			again := socialSignInDeviceForTest(t, ts, tc.provider, fake, second)
			if !tc.wantVerified {
				accountTestExpectStatus(t, again, http.StatusForbidden)
				if code := accountTestMap(t, again)["code"]; code != "email_unconfirmed" {
					t.Fatalf("unverified second device code = %v, want email_unconfirmed", code)
				}
				ts.confirmEmailForTest(t, sessionString(t, session, "accessToken"))
				again = socialSignInDeviceForTest(t, ts, tc.provider, fake, second)
			}
			accountTestExpectStatus(t, again, http.StatusOK)
			if got := accountTestMap(t, again)["session"].(map[string]any)["userId"]; got != userID {
				t.Fatalf("second sign-in userId = %v, want %s", got, userID)
			}
			if n := socialCountAccounts(t, ts, email); n != 1 {
				t.Fatalf("accounts for %s = %d, want 1", email, n)
			}
		})
	}
}

// socialSignInDeviceForTest runs start, callback and complete and returns the
// complete response, whatever its status.
func socialSignInDeviceForTest(t *testing.T, ts *accountTestServer, provider string, fake *accountTestOIDCProvider, device sessionTestDevice) *httptest.ResponseRecorder {
	t.Helper()
	state, authURL := socialStartForTest(t, ts, provider)
	fake.expectNonce(authURL.Query().Get("nonce"))
	socialExpectCallback(t, ts, provider, url.Values{"code": {"test-code"}, "state": {state}}, "")
	return socialCompleteForTest(t, ts, state, device, "")
}

// socialCallbackPostForTest sends Apple's form_post answer.
func socialCallbackPostForTest(t *testing.T, ts *accountTestServer, provider string, values url.Values) string {
	t.Helper()
	request := httptest.NewRequest(http.MethodPost,
		"/api/v1/accounts/social/"+provider+"/callback", strings.NewReader(values.Encode()))
	request.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	return ts.browserCallbackForTest(t, values.Get("state"), request)
}

func TestSocialGitHubSignsUpAndSignsInAgain(t *testing.T) {
	ts := newAccountTestServer(t)
	fake := newAccountTestGitHubProvider(t)
	socialTestUseGitHub(t, fake)

	first := newSessionTestDevice(t, "Phone")
	state, _ := socialStartForTest(t, ts, "github")
	socialExpectCallback(t, ts, "github", url.Values{"code": {"test-code"}, "state": {state}}, "")
	complete := socialCompleteForTest(t, ts, state, first, "")
	accountTestExpectStatus(t, complete, http.StatusOK)
	userID := accountTestMap(t, complete)["session"].(map[string]any)["userId"]

	state, _ = socialStartForTest(t, ts, "github")
	socialExpectCallback(t, ts, "github", url.Values{"code": {"test-code"}, "state": {state}}, "")
	again := socialCompleteForTest(t, ts, state, newSessionTestDevice(t, "Laptop"), "")
	accountTestExpectStatus(t, again, http.StatusOK)
	if accountTestMap(t, again)["session"].(map[string]any)["userId"] != userID {
		t.Fatal("GitHub sign-in made a second account")
	}
}

// A login name can be given up and taken by somebody else, so it never stands in for the ID.
func TestSocialGitHubWithoutAnIDIsRefused(t *testing.T) {
	ts := newAccountTestServer(t)
	fake := newAccountTestGitHubProvider(t)
	fake.userID = 0
	socialTestUseGitHub(t, fake)

	state, _ := socialStartForTest(t, ts, "github")
	socialExpectCallback(t, ts, "github", url.Values{"code": {"test-code"}, "state": {state}}, "provider_error")
	if n := socialCountAccounts(t, ts, "octo@example.com"); n != 0 {
		t.Fatalf("accounts = %d, want none", n)
	}
}

func TestSocialGitHubWithoutVerifiedEmailIsRefusedAtSignUp(t *testing.T) {
	ts := newAccountTestServer(t)
	fake := newAccountTestGitHubProvider(t)
	fake.verifiedEmail = false
	socialTestUseGitHub(t, fake)

	state, _ := socialStartForTest(t, ts, "github")
	socialExpectCallback(t, ts, "github", url.Values{"code": {"test-code"}, "state": {state}}, "")
	complete := socialCompleteForTest(t, ts, state, newSessionTestDevice(t, "Phone"), "")
	accountTestExpectStatus(t, complete, http.StatusForbidden)
	if code := accountTestMap(t, complete)["code"]; code != "social_email_missing" {
		t.Fatalf("code = %v, want social_email_missing", code)
	}
	if n := socialCountAccounts(t, ts, "octo@example.com"); n != 0 {
		t.Fatalf("account created without an email: %d", n)
	}
}

func TestSocialUnknownIdentityNeverJoinsAnAccountByEmail(t *testing.T) {
	ts := newAccountTestServer(t)
	ts.createUser(t, "Taken@example.com")
	fake := newAccountTestOIDCProvider(t)
	socialTestUseOIDC(t, "google", fake)
	fake.set("taken@EXAMPLE.com", "new-subject", true)

	state, authURL := socialStartForTest(t, ts, "google")
	fake.expectNonce(authURL.Query().Get("nonce"))
	socialExpectCallback(t, ts, "google", url.Values{"code": {"test-code"}, "state": {state}}, "")
	complete := socialCompleteForTest(t, ts, state, newSessionTestDevice(t, "Phone"), "")
	accountTestExpectStatus(t, complete, http.StatusConflict)
	body := accountTestMap(t, complete)
	if body["code"] != "account_exists" ||
		body["error"] != "You already have a Syncter account with this email. Sign in the way you did before." {
		t.Fatalf("account_exists body = %v", body)
	}
	var identities int64
	ts.db.Model(&SocialIdentity{}).Where("provider = ?", "google").Count(&identities)
	if identities != 0 {
		t.Fatalf("identity linked to an existing account: %d", identities)
	}
	if n := socialCountAccounts(t, ts, "taken@example.com"); n != 1 {
		t.Fatalf("accounts = %d, want the one existing account", n)
	}
}

func TestSocialUnverifiedEmailGetsSignUpCodeAndNeedsItBeforeSecondDevice(t *testing.T) {
	ts := newAccountTestServer(t)
	fake := newAccountTestOIDCProvider(t)
	socialTestUseOIDC(t, "microsoft", fake)
	fake.set("ms-user@example.com", "ms-sub", nil)

	session := socialSignInForTest(t, ts, "microsoft", fake, newSessionTestDevice(t, "Phone"))
	if session["emailVerified"] != false {
		t.Fatalf("emailVerified = %v, want false", session["emailVerified"])
	}
	if n := ts.mailer.Count(accountOTPPurposeSignupVerify); n != 1 {
		t.Fatalf("sign-up codes = %d, want 1", n)
	}
	ts.confirmEmailForTest(t, sessionString(t, session, "accessToken"))
	var user User
	ts.db.First(&user, "lower(email) = ?", "ms-user@example.com")
	if !user.EmailVerified {
		t.Fatal("confirmed code did not verify the account")
	}
}

func TestSocialWithoutAnEmailIsRefused(t *testing.T) {
	ts := newAccountTestServer(t)
	fake := newAccountTestOIDCProvider(t)
	socialTestUseOIDC(t, "google", fake)
	fake.set("", "no-email-subject", true)

	state, authURL := socialStartForTest(t, ts, "google")
	fake.expectNonce(authURL.Query().Get("nonce"))
	socialExpectCallback(t, ts, "google", url.Values{"code": {"test-code"}, "state": {state}}, "")
	complete := socialCompleteForTest(t, ts, state, newSessionTestDevice(t, "Phone"), "")
	accountTestExpectStatus(t, complete, http.StatusForbidden)
	if code := accountTestMap(t, complete)["code"]; code != "social_email_missing" {
		t.Fatalf("code = %v, want social_email_missing", code)
	}
	var count int64
	ts.db.Model(&User{}).Count(&count)
	if count != 0 {
		t.Fatalf("users created = %d, want 0", count)
	}
}

func TestSocialStateAndNonceChecks(t *testing.T) {
	ts := newAccountTestServer(t)
	fake := newAccountTestOIDCProvider(t)
	socialTestUseOIDC(t, "google", fake)

	t.Run("wrong nonce refuses the callback and the flow stays unfinished", func(t *testing.T) {
		state, _ := socialStartForTest(t, ts, "google")
		fake.expectNonce("not-the-nonce-we-sent")
		socialExpectCallback(t, ts, "google", url.Values{"code": {"test-code"}, "state": {state}}, "provider_error")
		complete := socialCompleteForTest(t, ts, state, newSessionTestDevice(t, "Phone"), "")
		accountTestExpectStatus(t, complete, http.StatusBadRequest)
	})

	t.Run("unknown state", func(t *testing.T) {
		callback := accountTestDo(t, ts.mux, http.MethodGet, "/api/v1/accounts/social/google/callback?"+url.Values{"code": {"test-code"}, "state": {"made-up-state"}}.Encode(), nil, "")
		accountTestExpectStatus(t, callback, http.StatusBadRequest)
		if code := accountTestMap(t, callback)["code"]; code != "social_state_invalid" {
			t.Fatalf("code = %v, want social_state_invalid", code)
		}
	})

	t.Run("reused state", func(t *testing.T) {
		state, authURL := socialStartForTest(t, ts, "google")
		fake.expectNonce(authURL.Query().Get("nonce"))
		values := url.Values{"code": {"test-code"}, "state": {state}}
		socialExpectCallback(t, ts, "google", values, "")
		accountTestExpectStatus(t, socialCompleteForTest(t, ts, state, newSessionTestDevice(t, "Phone"), ""), http.StatusOK)

		again := accountTestDo(t, ts.mux, http.MethodGet, "/api/v1/accounts/social/google/callback?"+values.Encode(), nil, "")
		accountTestExpectStatus(t, again, http.StatusBadRequest)
		if code := accountTestMap(t, again)["code"]; code != "social_state_invalid" {
			t.Fatalf("callback reuse code = %v", code)
		}
		completeAgain := socialCompleteForTest(t, ts, state, newSessionTestDevice(t, "Laptop"), "")
		accountTestExpectStatus(t, completeAgain, http.StatusBadRequest)
		if code := accountTestMap(t, completeAgain)["code"]; code != "social_state_invalid" {
			t.Fatalf("complete reuse code = %v", code)
		}
	})

	t.Run("expired state", func(t *testing.T) {
		state, authURL := socialStartForTest(t, ts, "google")
		fake.expectNonce(authURL.Query().Get("nonce"))
		ts.db.Model(&SocialSignInFlow{}).Where("state_hash = ?", sessionHashToken(state)).
			Update("expires_at", time.Now().Add(-time.Minute))
		socialExpectCallback(t, ts, "google", url.Values{"code": {"test-code"}, "state": {state}}, "social_expired")
		complete := socialCompleteForTest(t, ts, state, newSessionTestDevice(t, "Phone"), "")
		accountTestExpectStatus(t, complete, http.StatusGone)
		if code := accountTestMap(t, complete)["code"]; code != "social_expired" {
			t.Fatalf("code = %v, want social_expired", code)
		}
	})
}

func TestSocialCancelledAtProviderReturnsToTheApp(t *testing.T) {
	ts := newAccountTestServer(t)
	fake := newAccountTestOIDCProvider(t)
	socialTestUseOIDC(t, "google", fake)

	state, _ := socialStartForTest(t, ts, "google")
	socialExpectCallback(t, ts, "google", url.Values{"error": {"access_denied"}, "state": {state}}, "social_denied")
	accountTestExpectStatus(t, socialCompleteForTest(t, ts, state, newSessionTestDevice(t, "Phone"), ""), http.StatusBadRequest)
}

// A person who sends their own sign-in link to somebody else knows the state, but the
// one-time code reaches only the other browser.
func TestSocialSignInNeedsTheCodeFromTheBrowser(t *testing.T) {
	ts := newAccountTestServer(t)
	fake := newAccountTestOIDCProvider(t)
	socialTestUseOIDC(t, "google", fake)
	fake.set("victim@example.com", "victim-sub", true)
	state, authURL := socialStartForTest(t, ts, "google")
	fake.expectNonce(authURL.Query().Get("nonce"))
	socialExpectCallback(t, ts, "google", url.Values{"code": {"test-code"}, "state": {state}}, "")
	real := ts.finishCodes[state]
	for _, code := range []string{"", "guess"} {
		ts.finishCodes[state] = code
		accountTestExpectStatus(t, socialCompleteForTest(t, ts, state, newSessionTestDevice(t, "Thief"), ""), http.StatusBadRequest)
	}
	ts.finishCodes[state] = real
	accountTestExpectStatus(t, socialCompleteForTest(t, ts, state, newSessionTestDevice(t, "Phone"), ""), http.StatusOK)
}

func TestSocialTwoStepIsAskedAfterTheProvider(t *testing.T) {
	ts := newAccountTestServer(t)
	fake := newAccountTestOIDCProvider(t)
	socialTestUseOIDC(t, "google", fake)
	fake.set("two-step@example.com", "two-step-sub", true)

	owner := socialSignInForTest(t, ts, "google", fake, newSessionTestDevice(t, "Phone"))
	secret := enableTestTOTP(t, ts, sessionString(t, owner, "accessToken"))

	state, authURL := socialStartForTest(t, ts, "google")
	fake.expectNonce(authURL.Query().Get("nonce"))
	socialExpectCallback(t, ts, "google", url.Values{"code": {"test-code"}, "state": {state}}, "")
	laptop := newSessionTestDevice(t, "Laptop")
	complete := socialCompleteForTest(t, ts, state, laptop, "")
	accountTestExpectStatus(t, complete, http.StatusOK)
	challenge := accountTestMap(t, complete)
	if challenge["mfaRequired"] != true || challenge["challengeToken"] == "" {
		t.Fatalf("expected a two-step challenge: %s", complete.Body.String())
	}
	if _, ok := challenge["session"]; ok {
		t.Fatal("a two-step challenge must not carry a session")
	}

	// The flow is used up: a second complete for the same state is refused.
	again := socialCompleteForTest(t, ts, state, laptop, "")
	accountTestExpectStatus(t, again, http.StatusBadRequest)

	code, err := totp.GenerateCode(secret, time.Now())
	if err != nil {
		t.Fatal(err)
	}
	finish := accountTestDo(t, ts.mux, http.MethodPost, "/api/v1/accounts/login/mfa", map[string]any{
		"challengeToken": challenge["challengeToken"], "code": code, "method": "totp", "device": laptop.reg,
	}, "")
	accountTestExpectStatus(t, finish, http.StatusOK)
	if _, ok := accountTestMap(t, finish)["session"].(map[string]any); !ok {
		t.Fatalf("two-step finish gave no session: %s", finish.Body.String())
	}
}

func TestSocialBlockedWebAppIsRefusedAndTheFlowStaysOpen(t *testing.T) {
	ts := newAccountTestServer(t)
	fake := newAccountTestOIDCProvider(t)
	socialTestUseOIDC(t, "google", fake)
	fake.set("web-owner@example.com", "web-owner-sub", true)

	desktop := newSessionTestDevice(t, "Mac")
	owner := socialSignInForTest(t, ts, "google", fake, desktop)
	member := workspaceTestUser{
		email:  "web-owner@example.com",
		token:  sessionString(t, owner, "accessToken"),
		userID: owner["userId"].(string),
		device: desktop,
	}
	workspaceID := ts.createWorkspaceForTest(t, member, "Web rules")
	ts.setPolicyForTest(t, member, workspaceID, func(p map[string]any) { p["blockWebApp"] = true })

	state, authURL := socialStartForTest(t, ts, "google")
	fake.expectNonce(authURL.Query().Get("nonce"))
	socialExpectCallback(t, ts, "google", url.Values{"code": {"test-code"}, "state": {state}}, "")
	browser := newSessionTestDevice(t, "Browser")
	browser.reg.Platform = "web"
	refused := socialCompleteForTest(t, ts, state, browser, "")
	accountTestExpectStatus(t, refused, http.StatusForbidden)
	if code := accountTestMap(t, refused)["code"]; code != "web_app_blocked" {
		t.Fatalf("code = %v, want web_app_blocked", code)
	}

	ts.setPolicyForTest(t, member, workspaceID, func(p map[string]any) { p["blockWebApp"] = false })
	accountTestExpectStatus(t, socialCompleteForTest(t, ts, state, browser, ""), http.StatusOK)
}

func TestSocialReturningBrowserStaysOneDevice(t *testing.T) {
	ts := newAccountTestServer(t)
	fake := newAccountTestOIDCProvider(t)
	socialTestUseOIDC(t, "google", fake)
	fake.set("browser@example.com", "browser-sub", true)

	browser := newSessionTestDevice(t, "Browser")
	browser.reg.Platform = "web"
	first := socialSignInForTest(t, ts, "google", fake, browser)
	firstID := sessionDeviceID(t, first)

	state, authURL := socialStartForTest(t, ts, "google")
	fake.expectNonce(authURL.Query().Get("nonce"))
	socialExpectCallback(t, ts, "google", url.Values{"code": {"test-code"}, "state": {state}}, "")
	again := socialCompleteForTest(t, ts, state, browser, firstID)
	accountTestExpectStatus(t, again, http.StatusOK)
	token := sessionString(t, accountTestMap(t, again)["session"].(map[string]any), "accessToken")

	devices := accountTestMap(t, accountTestDo(t, ts.mux, http.MethodGet, "/api/v1/accounts/devices", nil, token))
	list, _ := devices["devices"].([]any)
	if len(list) != 1 {
		t.Fatalf("devices after returning browser = %d, want 1: %v", len(list), devices)
	}
}

func TestSocialTwoServerInstancesShareOneDatabase(t *testing.T) {
	first := newAccountTestServer(t)
	second := newAccountTestServerWithDB(t, first.db)
	fake := newAccountTestOIDCProvider(t)
	socialTestUseOIDC(t, "google", fake)
	fake.set("shared@example.com", "shared-sub", true)

	state, authURL := socialStartForTest(t, first, "google")
	fake.expectNonce(authURL.Query().Get("nonce"))
	socialExpectCallback(t, second, "google", url.Values{"code": {"test-code"}, "state": {state}}, "")
	first.finishCodes = second.finishCodes
	accountTestExpectStatus(t, socialCompleteForTest(t, first, state, newSessionTestDevice(t, "Phone"), ""), http.StatusOK)
}

func TestSocialSimultaneousCompletesMakeOneAccount(t *testing.T) {
	ts := newAccountTestServer(t)
	fake := newAccountTestOIDCProvider(t)
	socialTestUseOIDC(t, "google", fake)
	fake.set("race@example.com", "race-sub", true)

	var states []string
	for i := 0; i < 2; i++ {
		state, authURL := socialStartForTest(t, ts, "google")
		fake.expectNonce(authURL.Query().Get("nonce"))
		socialExpectCallback(t, ts, "google", url.Values{"code": {"test-code"}, "state": {state}}, "")
		states = append(states, state)
	}

	results := make([]*httptest.ResponseRecorder, len(states))
	var wg sync.WaitGroup
	for i, state := range states {
		wg.Add(1)
		go func(i int, state string) {
			defer wg.Done()
			results[i] = socialCompleteForTest(t, ts, state, newSessionTestDevice(t, fmt.Sprintf("Phone %d", i)), "")
		}(i, state)
	}
	wg.Wait()

	userIDs := map[string]bool{}
	for _, result := range results {
		accountTestExpectStatus(t, result, http.StatusOK)
		userIDs[accountTestMap(t, result)["session"].(map[string]any)["userId"].(string)] = true
	}
	if len(userIDs) != 1 {
		t.Fatalf("simultaneous completes signed in %d accounts, want 1", len(userIDs))
	}
	if n := socialCountAccounts(t, ts, "race@example.com"); n != 1 {
		t.Fatalf("accounts = %d, want 1", n)
	}
	var identities int64
	ts.db.Model(&SocialIdentity{}).Count(&identities)
	if identities != 1 {
		t.Fatalf("identities = %d, want 1", identities)
	}
}

// A person who signs in with Google and has lost every device has no password and no
// other device to ask. Signing in again and starting over must still work.
func TestSocialAccountCanStartOverAfterLosingItsDevice(t *testing.T) {
	ts := newAccountTestServer(t)
	fake := newAccountTestOIDCProvider(t)
	socialTestUseOIDC(t, "google", fake)
	fake.set("lost@example.com", "lost-sub", true)

	lost := socialSignInForTest(t, ts, "google", fake, newSessionTestDevice(t, "Lost phone"))
	lostToken, lostID := sessionString(t, lost, "accessToken"), sessionDeviceID(t, lost)
	accountTestExpectStatus(t, ts.putBundleForTest(t, lostToken, 0), http.StatusOK)
	accountTestExpectStatus(t, ts.putCopyForTest(t, lostToken, map[string]any{"kind": "device", "subject": lostID}), http.StatusOK)

	session := socialSignInForTest(t, ts, "google", fake, newSessionTestDevice(t, "New phone"))
	a := startOverTestAccount{s: ts, token: sessionString(t, session, "accessToken"), phoneID: sessionDeviceID(t, session)}
	accountTestExpectStatus(t, accountTestDo(t, ts.mux, http.MethodPost, "/api/v1/accounts/devices/"+lostID+"/sign-out", nil, a.token), http.StatusOK)
	accountTestExpectStatus(t, a.startOver(t, a.startOverBody(t, a.requestCode(t))), http.StatusOK)
}
