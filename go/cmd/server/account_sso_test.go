package main

import (
	"context"
	"crypto/rand"
	"crypto/rsa"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"math/big"
	"net"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/golang-jwt/jwt/v4"
)

// ssoFakeIdP is an OpenID Connect provider for tests: discovery, JWKS and the
// token endpoint, with PKCE checked. A test plays the browser step by calling
// issue with the nonce and challenge from the authorization URL.
type ssoFakeIdP struct {
	server   *httptest.Server
	key      *rsa.PrivateKey
	clientID string
	secret   string
	mu       sync.Mutex
	codes    map[string]ssoFakeCode
}

type ssoFakeCode struct {
	challenge string
	idToken   string
}

// ssoIdentity is what the fake provider asserts about the person.
type ssoIdentity struct {
	email     string
	verified  *bool // nil leaves email_verified out of the token
	expiresIn time.Duration
	// issuer overrides the token's iss claim when set.
	issuer string
	// nonce and challenge override the values from the authorization URL.
	nonce     string
	challenge string
}

func ssoBool(value bool) *bool { return &value }

func newSSOFakeIdP(t *testing.T) *ssoFakeIdP {
	t.Helper()
	key, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		t.Fatalf("generate provider key: %v", err)
	}
	idp := &ssoFakeIdP{key: key, clientID: "syncter-client", secret: "provider-secret", codes: map[string]ssoFakeCode{}}
	mux := http.NewServeMux()
	mux.HandleFunc("/.well-known/openid-configuration", func(w http.ResponseWriter, r *http.Request) {
		base := idp.server.URL
		ssoTestWriteJSON(w, map[string]any{
			"issuer":                                base,
			"authorization_endpoint":                base + "/authorize",
			"token_endpoint":                        base + "/token",
			"jwks_uri":                              base + "/keys",
			"id_token_signing_alg_values_supported": []string{"RS256"},
			"response_types_supported":              []string{"code"},
			"subject_types_supported":               []string{"public"},
		})
	})
	mux.HandleFunc("/keys", func(w http.ResponseWriter, r *http.Request) {
		ssoTestWriteJSON(w, map[string]any{"keys": []map[string]any{{
			"kty": "RSA",
			"kid": "test-key",
			"alg": "RS256",
			"use": "sig",
			"n":   base64.RawURLEncoding.EncodeToString(idp.key.N.Bytes()),
			"e":   base64.RawURLEncoding.EncodeToString(big.NewInt(int64(idp.key.E)).Bytes()),
		}}})
	})
	mux.HandleFunc("/token", idp.handleToken)
	idp.server = httptest.NewServer(mux)
	t.Cleanup(idp.server.Close)
	return idp
}

func ssoTestWriteJSON(w http.ResponseWriter, payload any) {
	w.Header().Set("Content-Type", "application/json")
	_ = json.NewEncoder(w).Encode(payload)
}

func (idp *ssoFakeIdP) handleToken(w http.ResponseWriter, r *http.Request) {
	if err := r.ParseForm(); err != nil {
		http.Error(w, "bad form", http.StatusBadRequest)
		return
	}
	clientID, secret, ok := r.BasicAuth()
	if !ok {
		clientID, secret = r.Form.Get("client_id"), r.Form.Get("client_secret")
	}
	if clientID != idp.clientID || secret != idp.secret {
		http.Error(w, "bad client", http.StatusUnauthorized)
		return
	}
	code := r.Form.Get("code")
	idp.mu.Lock()
	entry, found := idp.codes[code]
	delete(idp.codes, code)
	idp.mu.Unlock()
	if !found {
		http.Error(w, "invalid_grant", http.StatusBadRequest)
		return
	}
	sum := sha256.Sum256([]byte(r.Form.Get("code_verifier")))
	if base64.RawURLEncoding.EncodeToString(sum[:]) != entry.challenge {
		http.Error(w, "pkce mismatch", http.StatusBadRequest)
		return
	}
	ssoTestWriteJSON(w, map[string]any{
		"access_token": "provider-access",
		"token_type":   "Bearer",
		"expires_in":   300,
		"id_token":     entry.idToken,
	})
}

// issue makes the authorization code for an authorization URL, the step the
// person's browser would take at the provider.
func (idp *ssoFakeIdP) issue(t *testing.T, authURL string, identity ssoIdentity) string {
	t.Helper()
	parsed, err := url.Parse(authURL)
	if err != nil {
		t.Fatalf("parse authorization url: %v", err)
	}
	query := parsed.Query()
	nonce := query.Get("nonce")
	if identity.nonce != "" {
		nonce = identity.nonce
	}
	challenge := query.Get("code_challenge")
	if identity.challenge != "" {
		challenge = identity.challenge
	}
	lifetime := identity.expiresIn
	if lifetime == 0 {
		lifetime = 5 * time.Minute
	}
	now := time.Now()
	claims := jwt.MapClaims{
		"iss":   idp.server.URL,
		"aud":   idp.clientID,
		"sub":   "subject-" + identity.email,
		"iat":   now.Unix(),
		"exp":   now.Add(lifetime).Unix(),
		"nonce": nonce,
		"email": identity.email,
	}
	if identity.verified != nil {
		claims["email_verified"] = *identity.verified
	}
	if identity.issuer != "" {
		claims["iss"] = identity.issuer
	}
	token := jwt.NewWithClaims(jwt.SigningMethodRS256, claims)
	token.Header["kid"] = "test-key"
	signed, err := token.SignedString(idp.key)
	if err != nil {
		t.Fatalf("sign id token: %v", err)
	}
	code, err := randomURLSafeToken(16)
	if err != nil {
		t.Fatalf("random code: %v", err)
	}
	idp.mu.Lock()
	idp.codes[code] = ssoFakeCode{challenge: challenge, idToken: signed}
	idp.mu.Unlock()
	return code
}

// fakeTXTResolver serves TXT records from memory. Names it does not know are
// "not found", as DNS reports them.
type fakeTXTResolver struct {
	mu      sync.Mutex
	records map[string][]string
	err     error
	lookups int
}

func newFakeTXTResolver() *fakeTXTResolver {
	return &fakeTXTResolver{records: map[string][]string{}}
}

func (f *fakeTXTResolver) LookupTXT(ctx context.Context, name string) ([]string, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.lookups++
	if f.err != nil {
		return nil, f.err
	}
	records, ok := f.records[name]
	if !ok {
		return nil, &net.DNSError{Err: "no such host", Name: name, IsNotFound: true}
	}
	return records, nil
}

func (f *fakeTXTResolver) set(name string, values ...string) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.records[name] = values
}

func (f *fakeTXTResolver) remove(name string) {
	f.mu.Lock()
	defer f.mu.Unlock()
	delete(f.records, name)
}

func (f *fakeTXTResolver) lookupCount() int {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.lookups
}

// ssoTestServer gives the account test server a fake DNS and a clean rate limit.
func ssoTestServer(t *testing.T) (*accountTestServer, *fakeTXTResolver) {
	t.Helper()
	t.Setenv("SYNC_SERVER_PUBLIC_URL", "https://sync.test")
	s := newAccountTestServer(t)
	resolver := newFakeTXTResolver()
	s.txtResolver = resolver
	return s, resolver
}

func (s *accountTestServer) resetRateLimits() {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.rateLimiter = make(map[string]*RateLimiter)
}

// verifyDomainForTest adds a domain, publishes its record in the fake DNS and
// verifies it. It returns the verify response.
func (s *accountTestServer) verifyDomainForTest(t *testing.T, resolver *fakeTXTResolver, actor workspaceTestUser, workspaceID, domain string) *httptest.ResponseRecorder {
	t.Helper()
	added := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/workspaces/"+workspaceID+"/domains", map[string]any{"domain": domain}, actor.token)
	accountTestExpectStatus(t, added, http.StatusCreated)
	view := accountTestMap(t, added)["domain"].(map[string]any)
	resolver.set(view["dnsName"].(string), view["dnsValue"].(string))
	return accountTestDo(t, s.mux, http.MethodPost, "/api/v1/workspaces/"+workspaceID+"/domains/"+domain+"/verify", nil, actor.token)
}

// ssoSetupForTest makes a workspace with a verified domain and company sign-in
// pointed at the fake provider.
func (s *accountTestServer) ssoSetupForTest(t *testing.T, resolver *fakeTXTResolver, owner workspaceTestUser, idp *ssoFakeIdP, name, domain string) string {
	t.Helper()
	id := s.createWorkspaceForTest(t, owner, name)
	accountTestExpectStatus(t, s.verifyDomainForTest(t, resolver, owner, id, domain), http.StatusOK)
	s.putSSOForTest(t, owner, id, map[string]any{
		"issuer":       idp.server.URL,
		"clientId":     idp.clientID,
		"clientSecret": idp.secret,
	}, http.StatusOK)
	return id
}

func (s *accountTestServer) putSSOForTest(t *testing.T, actor workspaceTestUser, workspaceID string, body map[string]any, status int) *httptest.ResponseRecorder {
	t.Helper()
	recorder := accountTestDo(t, s.mux, http.MethodPut, "/api/v1/workspaces/"+workspaceID+"/sso", body, actor.token)
	accountTestExpectStatus(t, recorder, status)
	return recorder
}

// ssoStartForTest starts company sign-in and returns its state and URL.
func (s *accountTestServer) ssoStartForTest(t *testing.T, email string) (string, string) {
	t.Helper()
	recorder := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/sso/start", map[string]any{"email": email, "returnTo": accountTestReturnTo}, "")
	accountTestExpectStatus(t, recorder, http.StatusOK)
	body := accountTestMap(t, recorder)
	return body["state"].(string), body["authorizationUrl"].(string)
}

// ssoCallbackForTest opens the provider's redirect and returns the error code, or "".
func (s *accountTestServer) ssoCallbackForTest(t *testing.T, state, code string) string {
	t.Helper()
	return s.browserCallbackForTest(t, state, httptest.NewRequest(http.MethodGet,
		"/api/v1/accounts/sso/callback?state="+url.QueryEscape(state)+"&code="+url.QueryEscape(code), nil))
}

// ssoSignInForTest runs the whole flow: start, provider, callback and completion
// with the device. It returns the completion response.
func (s *accountTestServer) ssoSignInForTest(t *testing.T, idp *ssoFakeIdP, email string, identity ssoIdentity, device sessionTestDevice) *httptest.ResponseRecorder {
	t.Helper()
	state, authURL := s.ssoStartForTest(t, email)
	identity.email = email
	code := idp.issue(t, authURL, identity)
	if errCode := s.ssoCallbackForTest(t, state, code); errCode != "" {
		t.Fatalf("callback error = %s", errCode)
	}
	return accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/sso/complete", map[string]any{
		"state":  state,
		"code":   s.finishCodes[state],
		"device": device.reg,
	}, "")
}

func TestSSOSignInCreatesAccountWithoutPassword(t *testing.T) {
	s, resolver := ssoTestServer(t)
	idp := newSSOFakeIdP(t)
	owner := s.workspaceTestUser(t, "sso-owner@acme.test")
	s.ssoSetupForTest(t, resolver, owner, idp, "Acme", "acme.test")

	device := newSessionTestDevice(t, "Laptop")
	state, authURL := s.ssoStartForTest(t, "new.person@acme.test")
	code := idp.issue(t, authURL, ssoIdentity{email: "new.person@acme.test", verified: ssoBool(true)})
	if errCode := s.ssoCallbackForTest(t, state, code); errCode != "" {
		t.Fatalf("callback error = %s", errCode)
	}
	complete := map[string]any{"state": state, "code": s.finishCodes[state], "device": device.reg}
	recorder := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/sso/complete", complete, "")
	accountTestExpectStatus(t, recorder, http.StatusOK)
	body := accountTestMap(t, recorder)
	session := body["session"].(map[string]any)
	if session["email"] != "new.person@acme.test" || session["emailVerified"] != true {
		t.Fatalf("session = %v", session)
	}
	var user User
	if err := s.db.First(&user, "email = ?", "new.person@acme.test").Error; err != nil {
		t.Fatalf("account not created: %v", err)
	}
	if user.SignInKeyHash != "" || !user.EmailVerified {
		t.Fatalf("account = %+v, want no sign-in key and verified email", user)
	}
	// The flow is single use.
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/sso/complete", complete, ""), http.StatusBadRequest)
}

func TestSSOSignInMatchesExistingAccountByVerifiedEmail(t *testing.T) {
	s, resolver := ssoTestServer(t)
	idp := newSSOFakeIdP(t)
	owner := s.workspaceTestUser(t, "sso-owner2@acme.test")
	s.ssoSetupForTest(t, resolver, owner, idp, "Acme", "acme.test")

	_, _, session := s.keysTestAccount(t, "existing@acme.test")
	existingID := session["userId"].(string)

	device := newSessionTestDevice(t, "Phone")
	recorder := s.ssoSignInForTest(t, idp, "existing@acme.test", ssoIdentity{verified: ssoBool(true)}, device)
	accountTestExpectStatus(t, recorder, http.StatusOK)
	if got := accountTestMap(t, recorder)["session"].(map[string]any)["userId"]; got != existingID {
		t.Fatalf("userId = %v, want the existing account %s", got, existingID)
	}
}

func TestSSOCallbackRefusesBadStateNonceExpiryAndEmail(t *testing.T) {
	s, resolver := ssoTestServer(t)
	idp := newSSOFakeIdP(t)
	owner := s.workspaceTestUser(t, "sso-owner3@acme.test")
	s.ssoSetupForTest(t, resolver, owner, idp, "Acme", "acme.test")

	expectCallback := func(state, code, want string) {
		t.Helper()
		if got := s.ssoCallbackForTest(t, state, code); got != want {
			t.Fatalf("callback error = %q, want %q", got, want)
		}
	}

	// Unknown state.
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodGet, "/api/v1/accounts/sso/callback?state=not-a-real-state&code=code", nil, ""), http.StatusBadRequest)

	// Wrong nonce in the ID token.
	state, authURL := s.ssoStartForTest(t, "nonce@acme.test")
	code := idp.issue(t, authURL, ssoIdentity{email: "nonce@acme.test", verified: ssoBool(true), nonce: "wrong-nonce"})
	expectCallback(state, code, "sso_nonce_invalid")

	// Expired ID token.
	state, authURL = s.ssoStartForTest(t, "expired@acme.test")
	code = idp.issue(t, authURL, ssoIdentity{email: "expired@acme.test", verified: ssoBool(true), expiresIn: -time.Hour})
	expectCallback(state, code, "sso_token_invalid")

	// Provider has not verified the email.
	s.resetRateLimits()
	state, authURL = s.ssoStartForTest(t, "unverified@acme.test")
	code = idp.issue(t, authURL, ssoIdentity{email: "unverified@acme.test", verified: ssoBool(false)})
	expectCallback(state, code, "sso_email_unverified")

	// The claim is missing, but the issuer and the verified domain are the
	// workspace's own, so the sign-in is accepted (see TestSSOMissingEmailVerifiedFlagRules).
	state, authURL = s.ssoStartForTest(t, "missing@acme.test")
	code = idp.issue(t, authURL, ssoIdentity{email: "missing@acme.test"})
	expectCallback(state, code, "")

	// The provider names an address outside the workspace's verified domains.
	state, authURL = s.ssoStartForTest(t, "outside@acme.test")
	code = idp.issue(t, authURL, ssoIdentity{email: "outside@other.test", verified: ssoBool(true)})
	expectCallback(state, code, "sso_domain_mismatch")

	// A flow that never reached the callback cannot be completed.
	device := newSessionTestDevice(t, "Laptop")
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/sso/complete", map[string]any{"state": state, "device": device.reg}, ""), http.StatusBadRequest)
}

func TestSSOStartNeedsVerifiedDomain(t *testing.T) {
	s, resolver := ssoTestServer(t)
	idp := newSSOFakeIdP(t)
	owner := s.workspaceTestUser(t, "sso-owner4@acme.test")
	id := s.createWorkspaceForTest(t, owner, "Acme")
	s.putSSOForTest(t, owner, id, map[string]any{"issuer": idp.server.URL, "clientId": idp.clientID, "clientSecret": idp.secret}, http.StatusOK)

	// The domain is added but not verified.
	added := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/workspaces/"+id+"/domains", map[string]any{"domain": "acme.test"}, owner.token)
	accountTestExpectStatus(t, added, http.StatusCreated)
	recorder := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/sso/start", map[string]any{"email": "a@acme.test", "returnTo": accountTestReturnTo}, "")
	accountTestExpectStatus(t, recorder, http.StatusNotFound)
	if code := accountTestMap(t, recorder)["code"]; code != "sso_not_configured" {
		t.Fatalf("code = %v", code)
	}

	// Enforcement cannot be switched on for an unverified domain.
	conflict := accountTestDo(t, s.mux, http.MethodPut, "/api/v1/workspaces/"+id+"/sso", map[string]any{
		"issuer": idp.server.URL, "clientId": idp.clientID, "requireSignIn": true,
	}, owner.token)
	accountTestExpectStatus(t, conflict, http.StatusConflict)
	if code := accountTestMap(t, conflict)["code"]; code != "domain_not_verified" {
		t.Fatalf("code = %v", code)
	}

	// Verified later, the same address starts sign-in.
	resolver.set("_syncter-verify.acme.test", accountTestMap(t, added)["domain"].(map[string]any)["dnsValue"].(string))
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/workspaces/"+id+"/domains/acme.test/verify", nil, owner.token), http.StatusOK)
	s.resetRateLimits()
	s.ssoStartForTest(t, "a@acme.test")
}

func TestSSOConfigNeverReturnsSecret(t *testing.T) {
	s, resolver := ssoTestServer(t)
	idp := newSSOFakeIdP(t)
	owner := s.workspaceTestUser(t, "sso-owner5@acme.test")
	id := s.ssoSetupForTest(t, resolver, owner, idp, "Acme", "acme.test")

	read := accountTestDo(t, s.mux, http.MethodGet, "/api/v1/workspaces/"+id+"/sso", nil, owner.token)
	accountTestExpectStatus(t, read, http.StatusOK)
	if strings.Contains(read.Body.String(), idp.secret) {
		t.Fatalf("GET /sso returned the client secret")
	}
	view := accountTestMap(t, read)["sso"].(map[string]any)
	if view["clientSecretSet"] != true || view["issuer"] != idp.server.URL {
		t.Fatalf("sso view = %v", view)
	}
	var stored WorkspaceSSOConfig
	if err := s.db.First(&stored, "workspace_id = ?", id).Error; err != nil {
		t.Fatalf("read stored config: %v", err)
	}
	if stored.ClientSecret == idp.secret || stored.ClientSecret == "" {
		t.Fatalf("client secret stored in clear or empty")
	}

	// A save without a secret keeps the stored one.
	s.putSSOForTest(t, owner, id, map[string]any{"issuer": idp.server.URL, "clientId": idp.clientID}, http.StatusOK)
	var kept WorkspaceSSOConfig
	s.db.First(&kept, "workspace_id = ?", id)
	if kept.ClientSecret != stored.ClientSecret {
		t.Fatalf("secret changed on a save without one")
	}

	// The first save needs a secret, and the issuer must be https (or localhost).
	fresh := s.createWorkspaceForTest(t, owner, "Other")
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPut, "/api/v1/workspaces/"+fresh+"/sso", map[string]any{"issuer": idp.server.URL, "clientId": idp.clientID}, owner.token), http.StatusBadRequest)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPut, "/api/v1/workspaces/"+fresh+"/sso", map[string]any{"issuer": "http://example.com", "clientId": "x", "clientSecret": "y"}, owner.token), http.StatusBadRequest)
}

// TestSSOAutoJoinRespectsModeAndTeamKeyMode covers every auto-join mode with
// every team key mode.
func TestSSOAutoJoinRespectsModeAndTeamKeyMode(t *testing.T) {
	for _, autoJoin := range []string{"off", "approve_once", "automatic"} {
		for _, teamKeyMode := range []string{"company_sign_in", "admin_signed_invites", "admin_approval"} {
			t.Run(autoJoin+"/"+teamKeyMode, func(t *testing.T) {
				s, resolver := ssoTestServer(t)
				idp := newSSOFakeIdP(t)
				owner := s.workspaceTestUser(t, "auto-owner@acme.test")
				id := s.ssoSetupForTest(t, resolver, owner, idp, "Acme", "acme.test")
				s.setPolicyForTest(t, owner, id, func(policy map[string]any) {
					policy["ssoAutoJoin"] = autoJoin
					policy["teamKeyMode"] = teamKeyMode
				})

				joinerEmail := "joiner@acme.test"
				device := newSessionTestDevice(t, "Laptop")
				recorder := s.ssoSignInForTest(t, idp, joinerEmail, ssoIdentity{verified: ssoBool(true)}, device)
				accountTestExpectStatus(t, recorder, http.StatusOK)
				body := accountTestMap(t, recorder)
				token := body["session"].(map[string]any)["accessToken"].(string)
				joiner := workspaceTestUser{email: joinerEmail, token: token, userID: body["session"].(map[string]any)["userId"].(string)}

				var member WorkspaceMember
				err := s.db.First(&member, "workspace_id = ? AND user_id = ?", id, joiner.userID).Error
				wantStatus := map[string]string{
					"off|company_sign_in":               "",
					"off|admin_signed_invites":          "",
					"off|admin_approval":                "",
					"approve_once|company_sign_in":      workspaceStatusPending,
					"approve_once|admin_signed_invites": workspaceStatusPending,
					"approve_once|admin_approval":       workspaceStatusPending,
					"automatic|company_sign_in":         workspaceStatusActive,
					"automatic|admin_signed_invites":    workspaceStatusActive,
					"automatic|admin_approval":          workspaceStatusPending,
				}[autoJoin+"|"+teamKeyMode]
				if wantStatus == "" {
					if err == nil {
						t.Fatalf("off must not join, got status %s", member.Status)
					}
					if body["autoJoin"] != nil {
						t.Fatalf("autoJoin = %v, want nil", body["autoJoin"])
					}
					return
				}
				if err != nil {
					t.Fatalf("no membership: %v", err)
				}
				if member.Status != wantStatus {
					t.Fatalf("status = %s, want %s", member.Status, wantStatus)
				}
				if body["autoJoin"].(map[string]any)["status"] != wantStatus {
					t.Fatalf("autoJoin = %v", body["autoJoin"])
				}

				if wantStatus == workspaceStatusPending {
					// Approval from an admin makes the member active, once.
					accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/workspaces/"+id+"/members/"+joiner.userID+"/approve", nil, owner.token), http.StatusOK)
					if s.workspaceForTest(t, joiner, id)["status"] != workspaceStatusActive {
						t.Fatalf("joiner not active after approval")
					}
					return
				}

				// Active: a company sign-in team hands out team keys, other modes need manage members.
				waiting := accountTestDo(t, s.mux, http.MethodGet, "/api/v1/workspaces/"+id+"/keys/waiting", nil, joiner.token)
				if teamKeyMode == "company_sign_in" {
					accountTestExpectStatus(t, waiting, http.StatusOK)
				} else {
					accountTestExpectStatus(t, waiting, http.StatusForbidden)
				}
			})
		}
	}
}

// TestSSORequiredRefusesPasswordSignInForMembers checks that a member of a
// workspace requiring company sign-in cannot use a password, on either sign-in
// endpoint, while others are unaffected.
func TestSSORequiredRefusesPasswordSignInForMembers(t *testing.T) {
	s, resolver := ssoTestServer(t)
	idp := newSSOFakeIdP(t)
	owner := s.workspaceTestUser(t, "required-owner@acme.test")
	id := s.ssoSetupForTest(t, resolver, owner, idp, "Acme", "acme.test")

	key, _, session := s.keysTestAccount(t, "member@acme.test")
	member := session["userId"].(string)
	if err := s.db.Create(&WorkspaceMember{ID: "m-" + member, WorkspaceID: id, UserID: member, Role: workspaceRoleMember, Status: workspaceStatusActive}).Error; err != nil {
		t.Fatalf("add member: %v", err)
	}
	outsiderKey, outsiderDevice, _ := s.keysTestAccount(t, "outsider@acme.test")
	device := newSessionTestDevice(t, "Laptop")

	// Before enforcement the member signs in with the password.
	accountTestExpectStatus(t, s.loginRawForTest(t, "member@acme.test", key, device), http.StatusOK)

	s.createUser(t, "old-member@acme.test")
	s.putSSOForTest(t, owner, id, map[string]any{"issuer": idp.server.URL, "clientId": idp.clientID, "requireSignIn": true}, http.StatusOK)

	refused := s.loginRawForTest(t, "member@acme.test", key, device)
	accountTestExpectStatus(t, refused, http.StatusForbidden)
	if code := accountTestMap(t, refused)["code"]; code != "sso_required" {
		t.Fatalf("code = %v", code)
	}
	// Someone who is not a member keeps the password.
	accountTestExpectStatus(t, s.loginRawForTest(t, "outsider@acme.test", outsiderKey, outsiderDevice), http.StatusOK)

	// A password sign-in is refused for a member the same way.
	var oldUser User
	s.db.First(&oldUser, "email = ?", "old-member@acme.test")
	if err := s.db.Create(&WorkspaceMember{ID: "m-old", WorkspaceID: id, UserID: oldUser.ID, Role: workspaceRoleMember, Status: workspaceStatusActive}).Error; err != nil {
		t.Fatalf("add old member: %v", err)
	}
	passwordLogin := s.loginRawForTest(t, "old-member@acme.test", s.keyFor(t, "old-member@acme.test"), newSessionTestDevice(t, "Phone"))
	accountTestExpectStatus(t, passwordLogin, http.StatusForbidden)
}

// loginRawForTest signs in with the account endpoint and returns the response.
func (s *accountTestServer) loginRawForTest(t *testing.T, email, signInKey string, device sessionTestDevice) *httptest.ResponseRecorder {
	t.Helper()
	return accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/login", map[string]any{
		"email":     email,
		"signInKey": signInKey,
		"device":    device.reg,
	}, "")
}

// TestSSODomainVerificationWithInjectedResolver covers the DNS record check.
func TestSSODomainVerificationWithInjectedResolver(t *testing.T) {
	s, resolver := ssoTestServer(t)
	owner := s.workspaceTestUser(t, "dns-owner@acme.test")
	other := s.workspaceTestUser(t, "dns-other@acme.test")
	id := s.createWorkspaceForTest(t, owner, "Acme")
	otherID := s.createWorkspaceForTest(t, other, "Other")

	added := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/workspaces/"+id+"/domains", map[string]any{"domain": "Acme.Test"}, owner.token)
	accountTestExpectStatus(t, added, http.StatusCreated)
	view := accountTestMap(t, added)["domain"].(map[string]any)
	if view["domain"] != "acme.test" || view["dnsName"] != "_syncter-verify.acme.test" {
		t.Fatalf("domain view = %v", view)
	}
	verify := "/api/v1/workspaces/" + id + "/domains/acme.test/verify"

	// No record yet.
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, verify, nil, owner.token), http.StatusConflict)

	// A record with another value does not count.
	resolver.set("_syncter-verify.acme.test", "syncter-verify=wrong")
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, verify, nil, owner.token), http.StatusConflict)

	// The right record verifies it.
	resolver.set("_syncter-verify.acme.test", view["dnsValue"].(string))
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, verify, nil, owner.token), http.StatusOK)

	// A DNS outage is not a verdict.
	resolver.err = fmt.Errorf("resolver timeout")
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, verify, nil, owner.token), http.StatusServiceUnavailable)
	resolver.err = nil

	// One domain has one owner: another workspace cannot verify it.
	otherAdd := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/workspaces/"+otherID+"/domains", map[string]any{"domain": "acme.test"}, other.token)
	accountTestExpectStatus(t, otherAdd, http.StatusCreated)
	otherView := accountTestMap(t, otherAdd)["domain"].(map[string]any)
	resolver.set("_syncter-verify.acme.test", view["dnsValue"].(string), otherView["dnsValue"].(string))
	claimed := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/workspaces/"+otherID+"/domains/acme.test/verify", nil, other.token)
	accountTestExpectStatus(t, claimed, http.StatusConflict)
	if code := accountTestMap(t, claimed)["code"]; code != "domain_claimed" {
		t.Fatalf("code = %v", code)
	}

	// Bad names are refused before any lookup.
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/workspaces/"+id+"/domains", map[string]any{"domain": "localhost"}, owner.token), http.StatusBadRequest)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/workspaces/"+id+"/domains", map[string]any{"domain": "acme.test"}, owner.token), http.StatusConflict)
}

// TestSSODomainRecheckDropsMissingRecords runs the daily re-check: a missing
// record unverifies the domain, a DNS outage keeps it, and a fresh check is skipped.
func TestSSODomainRecheckDropsMissingRecords(t *testing.T) {
	s, resolver := ssoTestServer(t)
	owner := s.workspaceTestUser(t, "recheck-owner@acme.test")
	id := s.createWorkspaceForTest(t, owner, "Acme")
	accountTestExpectStatus(t, s.verifyDomainForTest(t, resolver, owner, id, "acme.test"), http.StatusOK)

	now := time.Now()
	// Checked just now: nothing to do.
	before := resolver.lookupCount()
	if err := s.recheckWorkspaceDomains(context.Background(), now); err != nil {
		t.Fatalf("recheck: %v", err)
	}
	if resolver.lookupCount() != before {
		t.Fatalf("fresh domain was looked up again")
	}

	// A day later with the record still there: still verified.
	if err := s.recheckWorkspaceDomains(context.Background(), now.Add(25*time.Hour)); err != nil {
		t.Fatalf("recheck: %v", err)
	}
	var row WorkspaceDomain
	s.db.First(&row, "workspace_id = ? AND domain = ?", id, "acme.test")
	if !row.Verified {
		t.Fatalf("domain lost verification while its record was present")
	}

	// A DNS outage keeps the state.
	resolver.err = fmt.Errorf("resolver timeout")
	if err := s.recheckWorkspaceDomains(context.Background(), now.Add(50*time.Hour)); err != nil {
		t.Fatalf("recheck: %v", err)
	}
	s.db.First(&row, "workspace_id = ? AND domain = ?", id, "acme.test")
	if !row.Verified {
		t.Fatalf("domain unverified by a DNS outage")
	}
	resolver.err = nil

	// The record is removed. A missing record is a failed check; the domain
	// stays verified through two failed daily checks, and a DNS outage in between
	// does not count.
	resolver.remove("_syncter-verify.acme.test")
	state := func() WorkspaceDomain {
		var row WorkspaceDomain
		s.db.First(&row, "workspace_id = ? AND domain = ?", id, "acme.test")
		return row
	}
	if err := s.recheckWorkspaceDomains(context.Background(), now.Add(75*time.Hour)); err != nil {
		t.Fatalf("recheck: %v", err)
	}
	if row := state(); !row.Verified || row.FailedChecks != 1 {
		t.Fatalf("after first failed check: verified=%v failed=%d", row.Verified, row.FailedChecks)
	}
	resolver.err = fmt.Errorf("resolver timeout")
	if err := s.recheckWorkspaceDomains(context.Background(), now.Add(99*time.Hour)); err != nil {
		t.Fatalf("recheck: %v", err)
	}
	resolver.err = nil
	if row := state(); !row.Verified || row.FailedChecks != 1 {
		t.Fatalf("DNS outage counted as a failed check: verified=%v failed=%d", row.Verified, row.FailedChecks)
	}
	if err := s.recheckWorkspaceDomains(context.Background(), now.Add(123*time.Hour)); err != nil {
		t.Fatalf("recheck: %v", err)
	}
	if row := state(); !row.Verified || row.FailedChecks != 2 {
		t.Fatalf("after second failed check: verified=%v failed=%d", row.Verified, row.FailedChecks)
	}

	// The third failed check in a row unverifies the domain, and sign-in stops.
	if err := s.recheckWorkspaceDomains(context.Background(), now.Add(150*time.Hour)); err != nil {
		t.Fatalf("recheck: %v", err)
	}
	if dropped := state(); dropped.Verified || dropped.VerifiedAt != nil {
		t.Fatalf("domain still verified after three failed checks: %+v", dropped)
	}
	s.resetRateLimits()
	recorder := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/sso/start", map[string]any{"email": "a@acme.test", "returnTo": accountTestReturnTo}, "")
	accountTestExpectStatus(t, recorder, http.StatusNotFound)
}

func TestSSOStateIsSingleUseAndExpires(t *testing.T) {
	s, resolver := ssoTestServer(t)
	idp := newSSOFakeIdP(t)
	owner := s.workspaceTestUser(t, "expiry-owner@acme.test")
	s.ssoSetupForTest(t, resolver, owner, idp, "Acme", "acme.test")

	state, authURL := s.ssoStartForTest(t, "late@acme.test")
	code := idp.issue(t, authURL, ssoIdentity{email: "late@acme.test", verified: ssoBool(true)})
	if errCode := s.ssoCallbackForTest(t, state, code); errCode != "" {
		t.Fatalf("callback error = %s", errCode)
	}
	// The same callback again is refused.
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodGet, "/api/v1/accounts/sso/callback?state="+state+"&code="+code, nil, ""), http.StatusBadRequest)

	// A flow past its time is gone.
	s.db.Model(&WorkspaceSSOFlow{}).Where("state_hash = ?", sessionHashToken(state)).Update("expires_at", time.Now().Add(-time.Minute))
	device := newSessionTestDevice(t, "Laptop")
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/sso/complete", map[string]any{"state": state, "device": device.reg}, ""), http.StatusGone)
}

// Without the public address the redirect cannot be built, so sign-in stops
// before it reaches the provider.
func TestSSOStartNeedsPublicAddress(t *testing.T) {
	s, resolver := ssoTestServer(t)
	idp := newSSOFakeIdP(t)
	owner := s.workspaceTestUser(t, "address-owner@acme.test")
	s.ssoSetupForTest(t, resolver, owner, idp, "Acme", "acme.test")

	t.Setenv("SYNC_SERVER_PUBLIC_URL", "")
	recorder := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/sso/start", map[string]any{"email": "a@acme.test", "returnTo": accountTestReturnTo}, "")
	accountTestExpectStatus(t, recorder, http.StatusServiceUnavailable)
	if code := accountTestMap(t, recorder)["code"]; code != "public_address_missing" {
		t.Fatalf("code = %v", code)
	}
}

// TestSSOMissingEmailVerifiedFlagRules: a missing email_verified claim is taken
// only from the workspace's own issuer and a verified domain; an explicit false
// is always refused.
func TestSSOMissingEmailVerifiedFlagRules(t *testing.T) {
	s, resolver := ssoTestServer(t)
	idp := newSSOFakeIdP(t)
	owner := s.workspaceTestUser(t, "flag-owner@acme.test")
	s.ssoSetupForTest(t, resolver, owner, idp, "Acme", "acme.test")
	expectCallback := func(state, code, want string) {
		t.Helper()
		if got := s.ssoCallbackForTest(t, state, code); got != want {
			t.Fatalf("callback error = %q, want %q", got, want)
		}
	}

	// Missing flag, own issuer, verified domain: signs in.
	accountTestExpectStatus(t, s.ssoSignInForTest(t, idp, "flag@acme.test", ssoIdentity{}, newSessionTestDevice(t, "Laptop")), http.StatusOK)

	// Explicit false is refused on a verified domain.
	s.resetRateLimits()
	state, authURL := s.ssoStartForTest(t, "false@acme.test")
	code := idp.issue(t, authURL, ssoIdentity{email: "false@acme.test", verified: ssoBool(false)})
	expectCallback(state, code, "sso_email_unverified")

	// Missing flag on an address outside the verified domains is refused.
	s.resetRateLimits()
	state, authURL = s.ssoStartForTest(t, "outside@acme.test")
	code = idp.issue(t, authURL, ssoIdentity{email: "outside@other.test"})
	expectCallback(state, code, "sso_domain_mismatch")

	// Missing flag from an issuer other than the workspace's is refused.
	s.resetRateLimits()
	state, authURL = s.ssoStartForTest(t, "issuer@acme.test")
	code = idp.issue(t, authURL, ssoIdentity{email: "issuer@acme.test", issuer: "https://other-idp.test"})
	expectCallback(state, code, "sso_token_invalid")
}

// TestSSOSignInNeverAsksSyncterMFA: a member with Syncter 2FA on completes
// company sign-in without a second step.
func TestSSOSignInNeverAsksSyncterMFA(t *testing.T) {
	s, resolver := ssoTestServer(t)
	idp := newSSOFakeIdP(t)
	owner := s.workspaceTestUser(t, "mfa-owner@acme.test")
	s.ssoSetupForTest(t, resolver, owner, idp, "Acme", "acme.test")

	_, _, session := s.keysTestAccount(t, "mfa-member@acme.test")
	userID := session["userId"].(string)
	if err := s.db.Create(&MFAFactor{ID: userID + "-factor", UserID: userID, EmailEnabled: true}).Error; err != nil {
		t.Fatalf("enable 2FA: %v", err)
	}

	recorder := s.ssoSignInForTest(t, idp, "mfa-member@acme.test", ssoIdentity{verified: ssoBool(true)}, newSessionTestDevice(t, "Laptop"))
	accountTestExpectStatus(t, recorder, http.StatusOK)
	body := accountTestMap(t, recorder)
	if _, asked := body["mfaRequired"]; asked || body["session"] == nil {
		t.Fatalf("company sign-in asked for a second step: %s", recorder.Body.String())
	}
}

// TestSSOBlocksPasswordSignUpAndResetOnEnforcedDomain: where company sign-in is
// required, password sign-up and "Forgot password" stop for the verified domain
// and nowhere else.
func TestSSOBlocksPasswordSignUpAndResetOnEnforcedDomain(t *testing.T) {
	s, resolver := ssoTestServer(t)
	idp := newSSOFakeIdP(t)
	owner := s.workspaceTestUser(t, "block-owner@acme.test")
	id := s.ssoSetupForTest(t, resolver, owner, idp, "Acme", "acme.test")
	s.putSSOForTest(t, owner, id, map[string]any{"issuer": idp.server.URL, "clientId": idp.clientID, "requireSignIn": true}, http.StatusOK)
	s.resetRateLimits()

	expectSSORequired := func(name string, recorder *httptest.ResponseRecorder) {
		t.Helper()
		accountTestExpectStatus(t, recorder, http.StatusForbidden)
		body := accountTestMap(t, recorder)
		if body["code"] != "sso_required" || body["error"] != ssoRequiredMessage {
			t.Fatalf("%s: code=%v error=%v", name, body["code"], body["error"])
		}
	}

	signup := func(email string) *httptest.ResponseRecorder {
		return accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/signup", map[string]any{
			"email":     email,
			"signInKey": sessionTestSignInKey(t),
			"kdf":       sessionTestKDF(t),
			"device":    newSessionTestDevice(t, "Phone").reg,
		}, "")
	}
	expectSSORequired("sign-up", signup("new@acme.test"))
	accountTestExpectStatus(t, signup("new@elsewhere.test"), http.StatusCreated)

	reset := func(email string) *httptest.ResponseRecorder {
		return accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/password/reset/code", map[string]any{"email": email}, "")
	}
	expectSSORequired("reset code", reset("new@acme.test"))
	accountTestExpectStatus(t, reset("new@elsewhere.test"), http.StatusOK)

	expectSSORequired("reset", accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/password/reset", map[string]any{
		"email": "new@acme.test", "code": "123456", "signInKey": sessionTestSignInKey(t), "kdf": sessionTestKDF(t),
	}, ""))
}

// TestSSOMessagesEndWithFullStop checks the company sign-in and domain texts
// the person can see.
func TestSSOMessagesEndWithFullStop(t *testing.T) {
	s, resolver := ssoTestServer(t)
	idp := newSSOFakeIdP(t)
	owner := s.workspaceTestUser(t, "text-owner@acme.test")
	id := s.createWorkspaceForTest(t, owner, "Acme")

	expectText := func(name string, recorder *httptest.ResponseRecorder, status int, want string) {
		t.Helper()
		accountTestExpectStatus(t, recorder, status)
		if got := accountTestMap(t, recorder)["error"]; got != want {
			t.Fatalf("%s: error = %q, want %q", name, got, want)
		}
	}
	domains := "/api/v1/workspaces/" + id + "/domains"
	expectText("domain", accountTestDo(t, s.mux, http.MethodPost, domains, map[string]any{"domain": "localhost"}, owner.token),
		http.StatusBadRequest, "Enter a domain such as company.com.")
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, domains, map[string]any{"domain": "acme.test"}, owner.token), http.StatusCreated)
	expectText("domain exists", accountTestDo(t, s.mux, http.MethodPost, domains, map[string]any{"domain": "acme.test"}, owner.token),
		http.StatusConflict, "This domain is already in the workspace.")

	verify := domains + "/acme.test/verify"
	expectText("no record", accountTestDo(t, s.mux, http.MethodPost, verify, nil, owner.token),
		http.StatusConflict, "The TXT record was not found. DNS changes can take a while.")
	resolver.err = fmt.Errorf("resolver timeout")
	expectText("dns outage", accountTestDo(t, s.mux, http.MethodPost, verify, nil, owner.token),
		http.StatusServiceUnavailable, "Could not check DNS right now. Try again.")
	resolver.err = nil

	expectText("require unverified", accountTestDo(t, s.mux, http.MethodPut, "/api/v1/workspaces/"+id+"/sso", map[string]any{
		"issuer": idp.server.URL, "clientId": idp.clientID, "clientSecret": idp.secret, "requireSignIn": true,
	}, owner.token), http.StatusConflict, "Verify at least one email domain before requiring company sign-in.")

	expectText("start unconfigured", accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/sso/start", map[string]any{"email": "a@acme.test", "returnTo": accountTestReturnTo}, ""),
		http.StatusNotFound, "This email address does not use company sign-in.")
	expectText("callback denied", accountTestDo(t, s.mux, http.MethodGet, "/api/v1/accounts/sso/callback?error=access_denied", nil, ""),
		http.StatusBadRequest, "Company sign-in was cancelled or refused.")
	expectText("unknown state", accountTestDo(t, s.mux, http.MethodGet, "/api/v1/accounts/sso/callback?state=nope&code=nope", nil, ""),
		http.StatusBadRequest, "This sign-in is unknown or already used.")
	expectText("complete unknown", accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/sso/complete", map[string]any{
		"state": "nope", "device": newSessionTestDevice(t, "Laptop").reg,
	}, ""), http.StatusBadRequest, "This sign-in is unknown or already used.")
}

// TestSSOReturnAddressAllowList checks the addresses the callback may return to.
func TestSSOReturnAddressAllowList(t *testing.T) {
	t.Setenv("SYNC_SERVER_PUBLIC_URL", "https://sync.test")
	for _, raw := range []string{
		"https://sync.test/welcome",
		"http://127.0.0.1:51234/callback",
		"http://localhost:9/",
		"http://localhost:65535/x?y=1",
		"syncter://sso/done",
	} {
		if !ssoReturnAllowed(raw) {
			t.Errorf("allowed address refused: %s", raw)
		}
	}
	for _, raw := range []string{
		"",
		"https://evil.test/",
		"https://sync.test:444/",
		"http://sync.test/",
		"http://127.0.0.1/callback",
		"http://127.0.0.1:0/",
		"http://127.0.0.1:99999/",
		"http://evil.test:8080/",
		"https://user@sync.test/",
		"https://sync.test/#fragment",
		"syncter:///no-host",
		"javascript:alert(1)",
	} {
		if ssoReturnAllowed(raw) {
			t.Errorf("refused address allowed: %s", raw)
		}
	}
}

// TestSSOReturnAddressIsRequired: without an allowed address there is no way to bring
// the one-time code back, so the sign-in does not start.
func TestSSOReturnAddressIsRequired(t *testing.T) {
	s, resolver := ssoTestServer(t)
	idp := newSSOFakeIdP(t)
	owner := s.workspaceTestUser(t, "return-owner@acme.test")
	s.ssoSetupForTest(t, resolver, owner, idp, "Acme", "acme.test")
	for _, returnTo := range []string{"", "https://evil.test/"} {
		refused := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/sso/start", map[string]any{"email": "ret@acme.test", "returnTo": returnTo}, "")
		accountTestExpectStatus(t, refused, http.StatusBadRequest)
		if code := accountTestMap(t, refused)["code"]; code != "return_address_refused" {
			t.Fatalf("code = %v", code)
		}
	}
}

// TestSSOSignInNeedsTheCodeFromTheBrowser: a person who sends their own sign-in link to
// somebody else knows the state, but the one-time code reaches only the other browser.
func TestSSOSignInNeedsTheCodeFromTheBrowser(t *testing.T) {
	s, resolver := ssoTestServer(t)
	idp := newSSOFakeIdP(t)
	owner := s.workspaceTestUser(t, "phish-owner@acme.test")
	s.ssoSetupForTest(t, resolver, owner, idp, "Acme", "acme.test")
	state, authURL := s.ssoStartForTest(t, "victim@acme.test")
	if errCode := s.ssoCallbackForTest(t, state, idp.issue(t, authURL, ssoIdentity{email: "victim@acme.test", verified: ssoBool(true)})); errCode != "" {
		t.Fatalf("callback error = %s", errCode)
	}
	complete := func(code string) *httptest.ResponseRecorder {
		return accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/sso/complete", map[string]any{
			"state": state, "code": code, "device": newSessionTestDevice(t, "Laptop").reg,
		}, "")
	}
	accountTestExpectStatus(t, complete(""), http.StatusBadRequest)
	accountTestExpectStatus(t, complete("guess"), http.StatusBadRequest)
	accountTestExpectStatus(t, complete(s.finishCodes[state]), http.StatusOK)
}

func TestSSOCancelledAtProviderReturnsToTheApp(t *testing.T) {
	s, resolver := ssoTestServer(t)
	idp := newSSOFakeIdP(t)
	owner := s.workspaceTestUser(t, "cancel-owner@acme.test")
	s.ssoSetupForTest(t, resolver, owner, idp, "Acme", "acme.test")
	state, _ := s.ssoStartForTest(t, "cancel@acme.test")
	got := s.browserCallbackForTest(t, state, httptest.NewRequest(http.MethodGet, "/api/v1/accounts/sso/callback?error=access_denied&state="+state, nil))
	if got != "sso_denied" {
		t.Fatalf("callback error = %q, want sso_denied", got)
	}
}

// Whoever sets the provider can sign in as everybody on the verified domains, the Owner
// included, so a role that may change policies is not enough.
func TestOnlyTheOwnerChangesCompanySignIn(t *testing.T) {
	s, resolver := ssoTestServer(t)
	idp, other := newSSOFakeIdP(t), newSSOFakeIdP(t)
	owner := s.workspaceTestUser(t, "boss@acme.test")
	id := s.ssoSetupForTest(t, resolver, owner, idp, "Acme", "acme.test")
	mail := s.mailer.LastAlert(alertCompanySignInChanged)
	if mail == nil || mail.To != owner.email || !strings.Contains(mail.Body, "Acme") {
		t.Fatalf("mail to the Owner after the set-up = %+v", mail)
	}
	admin := s.workspaceTestUser(t, "admin@else.test")
	s.joinWorkspaceForTest(t, owner, admin, id, workspaceRoleAdmin)

	change := map[string]any{"issuer": other.server.URL, "clientId": other.clientID, "clientSecret": other.secret}
	refused := s.putSSOForTest(t, admin, id, change, http.StatusForbidden)
	if accountTestMap(t, refused)["code"] != "owner_required" {
		t.Fatalf("change by an Admin: %s", refused.Body.String())
	}
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodDelete, "/api/v1/workspaces/"+id+"/sso", nil, admin.token), http.StatusForbidden)
	var config WorkspaceSSOConfig
	if err := s.db.First(&config, "workspace_id = ?", id).Error; err != nil || config.Issuer != idp.server.URL {
		t.Fatalf("issuer = %q, err = %v", config.Issuer, err)
	}

	sent := s.mailer.Count("alert:" + alertCompanySignInChanged)
	s.putSSOForTest(t, owner, id, change, http.StatusOK)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodDelete, "/api/v1/workspaces/"+id+"/sso", nil, owner.token), http.StatusOK)
	if got := s.mailer.Count("alert:"+alertCompanySignInChanged) - sent; got != 2 {
		t.Fatalf("mails about a change and a removal = %d, want 2", got)
	}
}

// Company sign-in is the Owner's decision, so its domain is too while it is required.
func TestOnlyTheOwnerRemovesADomainOfRequiredSignIn(t *testing.T) {
	s, resolver := ssoTestServer(t)
	idp := newSSOFakeIdP(t)
	owner := s.workspaceTestUser(t, "boss@acme.test")
	id := s.ssoSetupForTest(t, resolver, owner, idp, "Acme", "acme.test")
	admin := s.workspaceTestUser(t, "admin@else.test")
	s.joinWorkspaceForTest(t, owner, admin, id, workspaceRoleAdmin)
	remove := func(actor workspaceTestUser) *httptest.ResponseRecorder {
		return accountTestDo(t, s.mux, http.MethodDelete, "/api/v1/workspaces/"+id+"/domains/acme.test", nil, actor.token)
	}
	require := func(on bool) {
		t.Helper()
		s.putSSOForTest(t, owner, id, map[string]any{"issuer": idp.server.URL, "clientId": idp.clientID, "requireSignIn": on}, http.StatusOK)
	}

	require(true)
	refused := remove(admin)
	accountTestExpectStatus(t, refused, http.StatusForbidden)
	if accountTestMap(t, refused)["code"] != "owner_required" {
		t.Fatalf("removal by an Admin: %s", refused.Body.String())
	}
	accountTestExpectStatus(t, remove(owner), http.StatusOK)

	accountTestExpectStatus(t, s.verifyDomainForTest(t, resolver, owner, id, "acme.test"), http.StatusOK)
	require(false)
	accountTestExpectStatus(t, remove(admin), http.StatusOK)
}
