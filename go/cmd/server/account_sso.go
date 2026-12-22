package main

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"net/url"
	"os"
	"strconv"
	"strings"
	"time"

	"github.com/coreos/go-oidc/v3/oidc"
	"github.com/google/uuid"
	"golang.org/x/oauth2"
	"gorm.io/gorm"
)

// Company sign-in is OpenID Connect (authorization code with PKCE, state and
// nonce). A workspace admin sets the issuer and client; the account is matched
// by the email the provider verified, and no Syncter password is involved.

const (
	ssoFlowTTL         = 10 * time.Minute
	ssoHTTPTimeout     = 10 * time.Second
	ssoStartLimit      = 10 // per IP per minute
	ssoCallbackLimit   = 30
	ssoCompleteLimit   = 20
	ssoIssuerMax       = 512
	ssoClientIDMax     = 256
	ssoClientSecretMax = 1024
	ssoCallbackPath    = "/api/v1/accounts/sso/callback"

	// ssoRequiredMessage is shown when a member signs in with a password on a
	// workspace that requires company sign-in.
	ssoRequiredMessage = "Your workspace requires company sign-in. Sign in with your company account."
)

type workspaceSSOView struct {
	Issuer          string `json:"issuer"`
	ClientID        string `json:"clientId"`
	ClientSecretSet bool   `json:"clientSecretSet"`
	RequireSignIn   bool   `json:"requireSignIn"`
	// RedirectURI is the address to register with the provider.
	RedirectURI string `json:"redirectUri"`
}

func (s *SyncServer) registerWorkspaceSSORoutes(mux *http.ServeMux) {
	mux.HandleFunc("GET /api/v1/workspaces/{id}/sso", s.corsMiddleware(s.requireAuth(s.handleGetWorkspaceSSO)))
	mux.HandleFunc("PUT /api/v1/workspaces/{id}/sso", s.corsMiddleware(s.requireAuth(s.handlePutWorkspaceSSO)))
	mux.HandleFunc("DELETE /api/v1/workspaces/{id}/sso", s.corsMiddleware(s.requireAuth(s.handleDeleteWorkspaceSSO)))
	mux.HandleFunc("GET /api/v1/workspaces/{id}/domains", s.corsMiddleware(s.requireAuth(s.handleListWorkspaceDomains)))
	mux.HandleFunc("POST /api/v1/workspaces/{id}/domains", s.corsMiddleware(s.requireAuth(s.handleAddWorkspaceDomain)))
	mux.HandleFunc("POST /api/v1/workspaces/{id}/domains/{domain}/verify", s.corsMiddleware(s.requireAuth(s.handleVerifyWorkspaceDomain)))
	mux.HandleFunc("DELETE /api/v1/workspaces/{id}/domains/{domain}", s.corsMiddleware(s.requireAuth(s.handleRemoveWorkspaceDomain)))
	mux.HandleFunc("POST /api/v1/accounts/sso/start", s.corsMiddleware(s.handleSSOStart))
	// The provider redirects the browser here; it is not a CORS request.
	mux.HandleFunc("GET /api/v1/accounts/sso/callback", s.handleSSOCallback)
	mux.HandleFunc("POST /api/v1/accounts/sso/complete", s.corsMiddleware(s.handleSSOComplete))
}

// errPublicAddressUnset means SYNC_SERVER_PUBLIC_URL is not set. Invite links and
// the company sign-in redirect cannot be built without it.
var errPublicAddressUnset = errors.New("SYNC_SERVER_PUBLIC_URL is not set")

// accountPublicBaseURL is the server's public https address, from
// SYNC_SERVER_PUBLIC_URL. Invite links and the company sign-in redirect are
// built from it.
func accountPublicBaseURL() (string, error) {
	base := strings.TrimRight(strings.TrimSpace(os.Getenv("SYNC_SERVER_PUBLIC_URL")), "/")
	if base == "" {
		return "", errPublicAddressUnset
	}
	if err := validateAccountPublicBaseURL(base); err != nil {
		return "", err
	}
	return base, nil
}

// validateAccountPublicBaseURL checks SYNC_SERVER_PUBLIC_URL. Unset is not an
// error here; accountPublicBaseURL reports it where the address is needed.
func validateAccountPublicBaseURL(raw string) error {
	base := strings.TrimRight(strings.TrimSpace(raw), "/")
	if base == "" {
		return nil
	}
	if !validSSOIssuer(base) {
		return errors.New("SYNC_SERVER_PUBLIC_URL must be an https address (http is allowed only for localhost)")
	}
	return nil
}

// ssoCallbackURL is the redirect address registered with the provider.
func ssoCallbackURL() (string, error) {
	base, err := accountPublicBaseURL()
	if err != nil {
		return "", err
	}
	return base + ssoCallbackPath, nil
}

func ssoViewOf(config WorkspaceSSOConfig, redirectURI string) workspaceSSOView {
	return workspaceSSOView{
		Issuer:          config.Issuer,
		ClientID:        config.ClientID,
		ClientSecretSet: config.ClientSecret != "",
		RequireSignIn:   config.RequireSignIn,
		RedirectURI:     redirectURI,
	}
}

func (s *SyncServer) loadWorkspaceSSO(db *gorm.DB, workspaceID string) (WorkspaceSSOConfig, bool, error) {
	var config WorkspaceSSOConfig
	err := db.First(&config, "workspace_id = ?", workspaceID).Error
	if errors.Is(err, gorm.ErrRecordNotFound) {
		return WorkspaceSSOConfig{}, false, nil
	}
	if err != nil {
		return WorkspaceSSOConfig{}, false, err
	}
	return config, true, nil
}

// validSSOIssuer accepts an https issuer. Plain http is allowed only for a
// local provider, as in development.
func validSSOIssuer(raw string) bool {
	if raw == "" || len(raw) > ssoIssuerMax {
		return false
	}
	u, err := url.Parse(raw)
	if err != nil || u.Host == "" || u.User != nil || u.RawQuery != "" || u.Fragment != "" {
		return false
	}
	switch u.Scheme {
	case "https":
		return true
	case "http":
		host := u.Hostname()
		return host == "localhost" || host == "127.0.0.1" || host == "::1"
	}
	return false
}

// ssoHTTPClient talks to the sign-in provider that a workspace names. Any account can
// name one, so the size of its answers is limited too.
var ssoHTTPClient = &http.Client{Timeout: ssoHTTPTimeout, Transport: limitedTransport{maxBytes: 1 << 20}}

// limitedTransport cuts each response body off after maxBytes.
type limitedTransport struct{ maxBytes int64 }

func (t limitedTransport) RoundTrip(r *http.Request) (*http.Response, error) {
	resp, err := http.DefaultTransport.RoundTrip(r)
	if err != nil {
		return nil, err
	}
	resp.Body = struct {
		io.Reader
		io.Closer
	}{io.LimitReader(resp.Body, t.maxBytes), resp.Body}
	return resp, nil
}

// ssoDiscover reads the provider's discovery document. The client carries the
// timeout; the context must outlive the provider, because its key set keeps it.
func ssoDiscover(issuer string) (*oidc.Provider, error) {
	ctx := oidc.ClientContext(context.Background(), ssoHTTPClient)
	return oidc.NewProvider(ctx, issuer)
}

func (s *SyncServer) handleGetWorkspaceSSO(w http.ResponseWriter, r *http.Request) {
	access, ok := s.workspaceAccessFor(w, r, permManagePolicies)
	if !ok {
		return
	}
	config, found, err := s.loadWorkspaceSSO(s.db, access.workspace.ID)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "workspace_read_failed", "Failed to read company sign-in.")
		return
	}
	var view *workspaceSSOView
	if found {
		redirect, _ := ssoCallbackURL()
		v := ssoViewOf(config, redirect)
		view = &v
	}
	accountWriteJSON(w, http.StatusOK, map[string]any{"sso": view})
}

// ssoOwnerAccess lets only the Owner change company sign-in. The provider decides who
// signs in with every address on the verified domains, the Owner's included, so this
// is more than an ordinary policy.
func (s *SyncServer) ssoOwnerAccess(w http.ResponseWriter, r *http.Request) (*workspaceAccess, bool) {
	access, ok := s.workspaceAccessFor(w, r, "")
	if !ok {
		return nil, false
	}
	if !access.isOwner() {
		accountWriteError(w, http.StatusForbidden, "owner_required", "Only the Owner can change company sign-in")
		return nil, false
	}
	return access, true
}

// tellOwnerSSOChanged emails the Owner about a change to company sign-in.
func (s *SyncServer) tellOwnerSSOChanged(r *http.Request, access *workspaceAccess, state string) {
	source := s.accountSourceForDevice(accountRequestDeviceID(r))
	source.Workspace = access.workspace.Name
	source.State = state
	s.accountRecordAlert(access.user.ID, alertCompanySignInChanged, source)
}

func (s *SyncServer) handlePutWorkspaceSSO(w http.ResponseWriter, r *http.Request) {
	access, ok := s.ssoOwnerAccess(w, r)
	if !ok {
		return
	}
	var req struct {
		Issuer        string `json:"issuer"`
		ClientID      string `json:"clientId"`
		ClientSecret  string `json:"clientSecret"`
		RequireSignIn bool   `json:"requireSignIn"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "Invalid request")
		return
	}
	req.Issuer = strings.TrimSpace(req.Issuer)
	req.ClientID = strings.TrimSpace(req.ClientID)
	if !validSSOIssuer(req.Issuer) {
		accountWriteError(w, http.StatusBadRequest, "issuer_invalid", "The issuer must be an https address")
		return
	}
	if req.ClientID == "" || len(req.ClientID) > ssoClientIDMax {
		accountWriteError(w, http.StatusBadRequest, "client_id_invalid", "clientId must be 1 to 256 characters")
		return
	}
	if len(req.ClientSecret) > ssoClientSecretMax {
		accountWriteError(w, http.StatusBadRequest, "client_secret_invalid", "clientSecret must be 1024 characters at most")
		return
	}

	existing, found, err := s.loadWorkspaceSSO(s.db, access.workspace.ID)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "workspace_read_failed", "Failed to read company sign-in.")
		return
	}
	// An empty secret keeps the stored one; the first save needs a secret.
	secret := ""
	if req.ClientSecret != "" {
		secret, err = s.encryptString(req.ClientSecret)
		if err != nil {
			accountWriteError(w, http.StatusInternalServerError, "sso_save_failed", "Failed to save company sign-in.")
			return
		}
	} else if found {
		secret = existing.ClientSecret
	} else {
		accountWriteError(w, http.StatusBadRequest, "client_secret_required", "clientSecret is required the first time")
		return
	}

	if req.RequireSignIn {
		verified, err := s.workspaceHasVerifiedDomain(access.workspace.ID)
		if err != nil {
			accountWriteError(w, http.StatusInternalServerError, "workspace_read_failed", "Failed to read domains.")
			return
		}
		if !verified {
			accountWriteError(w, http.StatusConflict, "domain_not_verified", "Verify at least one email domain before requiring company sign-in.")
			return
		}
	}

	if _, err := ssoDiscover(req.Issuer); err != nil {
		accountWriteError(w, http.StatusBadRequest, "issuer_unreachable", "Could not read the sign-in settings at this address.")
		return
	}

	config := WorkspaceSSOConfig{
		ID:            existing.ID,
		WorkspaceID:   access.workspace.ID,
		Issuer:        req.Issuer,
		ClientID:      req.ClientID,
		ClientSecret:  secret,
		RequireSignIn: req.RequireSignIn,
	}
	if found {
		err = s.db.Model(&WorkspaceSSOConfig{}).Where("id = ?", existing.ID).Updates(map[string]any{
			"issuer":          config.Issuer,
			"client_id":       config.ClientID,
			"client_secret":   config.ClientSecret,
			"require_sign_in": config.RequireSignIn,
		}).Error
	} else {
		config.ID = uuid.NewString()
		err = s.db.Create(&config).Error
	}
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "sso_save_failed", "Failed to save company sign-in.")
		return
	}
	s.logAction(access.user.ID, "workspace_sso_saved", "Changed company sign-in settings")
	state := "changed"
	if !found {
		state = "set up"
	}
	s.tellOwnerSSOChanged(r, access, state)
	redirect, _ := ssoCallbackURL()
	accountWriteJSON(w, http.StatusOK, map[string]any{"sso": ssoViewOf(config, redirect)})
}

func (s *SyncServer) handleDeleteWorkspaceSSO(w http.ResponseWriter, r *http.Request) {
	access, ok := s.ssoOwnerAccess(w, r)
	if !ok {
		return
	}
	result := s.db.Delete(&WorkspaceSSOConfig{}, "workspace_id = ?", access.workspace.ID)
	if result.Error != nil {
		accountWriteError(w, http.StatusInternalServerError, "sso_save_failed", "Failed to turn off company sign-in.")
		return
	}
	if result.RowsAffected > 0 {
		s.logAction(access.user.ID, "workspace_sso_removed", "Turned off company sign-in")
		s.tellOwnerSSOChanged(r, access, "turned off")
	}
	accountWriteJSON(w, http.StatusOK, map[string]any{"success": true})
}

// workspaceHasVerifiedDomain reports whether the workspace has at least one
// verified email domain.
func (s *SyncServer) workspaceHasVerifiedDomain(workspaceID string) (bool, error) {
	var count int64
	err := s.db.Model(&WorkspaceDomain{}).Where("workspace_id = ? AND verified = ?", workspaceID, true).Count(&count).Error
	return count > 0, err
}

// ssoConfigForEmail finds the workspace whose verified domain matches the email
// and that has company sign-in set up. Verification is unique per domain, so at
// most one workspace matches.
func (s *SyncServer) ssoConfigForEmail(email string) (WorkspaceSSOConfig, bool, error) {
	domain := emailDomainOf(email)
	if domain == "" {
		return WorkspaceSSOConfig{}, false, nil
	}
	var row WorkspaceDomain
	err := s.db.Where("domain = ? AND verified = ?", domain, true).First(&row).Error
	if errors.Is(err, gorm.ErrRecordNotFound) {
		return WorkspaceSSOConfig{}, false, nil
	}
	if err != nil {
		return WorkspaceSSOConfig{}, false, err
	}
	return s.loadWorkspaceSSO(s.db, row.WorkspaceID)
}

func emailDomainOf(email string) string {
	at := strings.LastIndex(email, "@")
	if at < 0 || at == len(email)-1 {
		return ""
	}
	return strings.ToLower(email[at+1:])
}

// ssoOAuthConfig builds the OAuth2 client for a workspace's provider.
func (s *SyncServer) ssoOAuthConfig(provider *oidc.Provider, config WorkspaceSSOConfig, redirect string) (*oauth2.Config, error) {
	secret, err := s.decryptString(config.ClientSecret)
	if err != nil {
		return nil, err
	}
	return &oauth2.Config{
		ClientID:     config.ClientID,
		ClientSecret: secret,
		Endpoint:     provider.Endpoint(),
		RedirectURL:  redirect,
		Scopes:       []string{oidc.ScopeOpenID, "email", "profile"},
	}, nil
}

func (s *SyncServer) handleSSOStart(w http.ResponseWriter, r *http.Request) {
	if !s.accountCheckRateLimit("sso-start:ip:"+accountRateKey(r), ssoStartLimit, time.Minute) {
		accountWriteError(w, http.StatusTooManyRequests, "rate_limited", "Too many requests")
		return
	}
	var req struct {
		Email    string `json:"email"`
		ReturnTo string `json:"returnTo"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "Invalid request")
		return
	}
	email := normalizeAccountEmail(req.Email)
	if email == "" || !strings.Contains(email, "@") || len(email) > 254 {
		accountWriteError(w, http.StatusBadRequest, "email_invalid", "A valid email address is required")
		return
	}
	returnTo := strings.TrimSpace(req.ReturnTo)
	if !ssoReturnAllowed(returnTo) {
		accountWriteError(w, http.StatusBadRequest, "return_address_refused", "The return address is not allowed.")
		return
	}
	config, found, err := s.ssoConfigForEmail(email)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "workspace_read_failed", "Failed to read company sign-in.")
		return
	}
	if !found {
		accountWriteError(w, http.StatusNotFound, "sso_not_configured", "This email address does not use company sign-in.")
		return
	}
	redirect, err := ssoCallbackURL()
	if err != nil {
		accountWriteError(w, http.StatusServiceUnavailable, "public_address_missing", "The server's public address is not set.")
		return
	}
	provider, err := ssoDiscover(config.Issuer)
	if err != nil {
		accountWriteError(w, http.StatusBadGateway, "sso_provider_unavailable", "Company sign-in is unavailable right now.")
		return
	}
	oauthConfig, err := s.ssoOAuthConfig(provider, config, redirect)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "sso_save_failed", "Failed to read company sign-in.")
		return
	}

	state, err := randomURLSafeToken(32)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "token_failed", "Failed to generate token")
		return
	}
	nonce, err := randomURLSafeToken(32)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "token_failed", "Failed to generate token")
		return
	}
	verifier, err := randomURLSafeToken(48)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "token_failed", "Failed to generate token")
		return
	}
	encryptedVerifier, err := s.encryptString(verifier)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "token_failed", "Failed to generate token")
		return
	}

	now := time.Now()
	// Expired flows are dropped when a new one starts, so the table stays small.
	s.db.Where("expires_at < ?", now).Delete(&WorkspaceSSOFlow{})
	flow := WorkspaceSSOFlow{
		StateHash:   sessionHashToken(state),
		WorkspaceID: config.WorkspaceID,
		Nonce:       nonce,
		Verifier:    encryptedVerifier,
		ReturnTo:    returnTo,
		ExpiresAt:   now.Add(ssoFlowTTL),
		CreatedAt:   now,
	}
	if err := s.db.Create(&flow).Error; err != nil {
		accountWriteError(w, http.StatusInternalServerError, "sso_save_failed", "Failed to start company sign-in.")
		return
	}

	authURL := oauthConfig.AuthCodeURL(state,
		oidc.Nonce(nonce),
		oauth2.S256ChallengeOption(verifier),
		oauth2.SetAuthURLParam("login_hint", email),
	)
	accountWriteJSON(w, http.StatusOK, map[string]any{
		"state":            state,
		"authorizationUrl": authURL,
		"expiresIn":        int(ssoFlowTTL.Seconds()),
	})
}

// handleSSOCallback exchanges the code, verifies the ID token and checks the
// nonce and the verified email. It stores the verified identity on the flow;
// the app's completion call turns that into a session.
func (s *SyncServer) handleSSOCallback(w http.ResponseWriter, r *http.Request) {
	if !s.accountCheckRateLimit("sso-callback:ip:"+accountRateKey(r), ssoCallbackLimit, time.Minute) {
		accountWriteError(w, http.StatusTooManyRequests, "rate_limited", "Too many requests")
		return
	}
	query := r.URL.Query()
	state, code, denied := query.Get("state"), query.Get("code"), query.Get("error") != ""
	if state == "" && denied {
		accountWriteError(w, http.StatusBadRequest, "sso_denied", "Company sign-in was cancelled or refused.")
		return
	}
	if state == "" || (code == "" && !denied) {
		accountWriteError(w, http.StatusBadRequest, "sso_callback_invalid", "state and code are required.")
		return
	}

	var flow WorkspaceSSOFlow
	err := s.db.First(&flow, "state_hash = ?", sessionHashToken(state)).Error
	if errors.Is(err, gorm.ErrRecordNotFound) || (err == nil && flow.Verified) {
		accountWriteError(w, http.StatusBadRequest, "sso_state_invalid", "This sign-in is unknown or already used.")
		return
	}
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "sso_save_failed", "Failed to read company sign-in.")
		return
	}
	// The browser goes back to the app with every answer from here on; the app
	// shows the text for the code.
	fail := func(code string) { returnToApp(w, r, flow.ReturnTo, "error", code) }
	if denied {
		fail("sso_denied")
		return
	}
	if time.Now().After(flow.ExpiresAt) {
		fail("sso_expired")
		return
	}
	config, found, err := s.loadWorkspaceSSO(s.db, flow.WorkspaceID)
	if err != nil {
		fail("workspace_read_failed")
		return
	}
	if !found {
		fail("sso_not_configured")
		return
	}
	redirect, err := ssoCallbackURL()
	if err != nil {
		fail("public_address_missing")
		return
	}
	provider, err := ssoDiscover(config.Issuer)
	if err != nil {
		fail("sso_provider_unavailable")
		return
	}
	oauthConfig, err := s.ssoOAuthConfig(provider, config, redirect)
	if err != nil {
		fail("sso_save_failed")
		return
	}
	verifier, err := s.decryptString(flow.Verifier)
	if err != nil {
		fail("sso_save_failed")
		return
	}

	exchangeCtx := oidc.ClientContext(r.Context(), ssoHTTPClient)
	token, err := oauthConfig.Exchange(exchangeCtx, code, oauth2.VerifierOption(verifier))
	if err != nil {
		fail("sso_code_invalid")
		return
	}
	rawIDToken, ok := token.Extra("id_token").(string)
	if !ok {
		fail("sso_token_invalid")
		return
	}
	idToken, err := provider.Verifier(&oidc.Config{ClientID: config.ClientID}).Verify(exchangeCtx, rawIDToken)
	if err != nil {
		fail("sso_token_invalid")
		return
	}
	if !accountSecretsEqual(idToken.Nonce, flow.Nonce) {
		fail("sso_nonce_invalid")
		return
	}
	var claims struct {
		Email         string `json:"email"`
		EmailVerified *bool  `json:"email_verified"`
	}
	if err := idToken.Claims(&claims); err != nil {
		fail("sso_token_invalid")
		return
	}
	email := normalizeAccountEmail(claims.Email)
	if email == "" {
		fail("sso_email_missing")
		return
	}
	// A missing email_verified claim is taken on trust only from the workspace's
	// own issuer; the verified domain check below still applies. An explicit
	// false is always refused.
	if claims.EmailVerified != nil && !*claims.EmailVerified {
		fail("sso_email_unverified")
		return
	}
	if claims.EmailVerified == nil && idToken.Issuer != config.Issuer {
		fail("sso_email_unverified")
		return
	}
	domainOK, err := s.workspaceOwnsDomain(flow.WorkspaceID, emailDomainOf(email))
	if err != nil {
		fail("workspace_read_failed")
		return
	}
	if !domainOK {
		fail("sso_domain_mismatch")
		return
	}

	finishCode, err := randomURLSafeToken(32)
	if err != nil {
		fail("sso_save_failed")
		return
	}
	res := s.db.Model(&WorkspaceSSOFlow{}).Where("state_hash = ? AND verified = ?", flow.StateHash, false).Updates(map[string]any{
		"verified":    true,
		"email":       email,
		"subject":     idToken.Subject,
		"finish_hash": sessionHashToken(finishCode),
	})
	if res.Error != nil {
		fail("sso_save_failed")
		return
	}
	if res.RowsAffected != 1 {
		fail("sso_state_invalid")
		return
	}
	returnToApp(w, r, flow.ReturnTo, "code", finishCode)
}

// returnToApp sends the browser back to the app that started a sign-in, with one
// value added to the return address. A finished sign-in carries a one-time code that
// only the browser that signed in receives, so somebody who sends their own sign-in
// link to another person cannot collect that person's session. The state stays out of
// the address: the app that started the sign-in is the only one that needs it.
func returnToApp(w http.ResponseWriter, r *http.Request, returnTo, key, value string) {
	target, err := url.Parse(returnTo)
	if err != nil || !ssoReturnAllowed(returnTo) {
		accountWriteError(w, http.StatusBadRequest, "return_address_refused", "The return address is not allowed.")
		return
	}
	query := target.Query()
	query.Set(key, value)
	target.RawQuery = query.Encode()
	w.Header().Set("Cache-Control", "no-store")
	w.Header().Set("Referrer-Policy", "no-referrer")
	http.Redirect(w, r, target.String(), http.StatusSeeOther)
}

const ssoReturnMax = 2048

// ssoReturnAllowed checks the address the company sign-in redirects to after the
// callback: the server's own address, a loopback address with an explicit port
// (desktop apps), or the syncter:// app scheme (phones).
func ssoReturnAllowed(raw string) bool {
	if raw == "" || len(raw) > ssoReturnMax {
		return false
	}
	u, err := url.Parse(raw)
	if err != nil || u.User != nil || u.Host == "" || u.Fragment != "" {
		return false
	}
	if u.Scheme == "syncter" {
		return true
	}
	if u.Scheme == "http" {
		port, err := strconv.Atoi(u.Port())
		host := strings.ToLower(u.Hostname())
		if err == nil && port > 0 && port <= 65535 && (host == "127.0.0.1" || host == "localhost") {
			return true
		}
	}
	base, err := accountPublicBaseURL()
	if err != nil {
		return false
	}
	public, err := url.Parse(base)
	return err == nil && u.Scheme == public.Scheme && strings.EqualFold(u.Host, public.Host)
}

// ssoRequiredForEmail reports whether a workspace that requires company sign-in
// has verified the email's domain. Password sign-up and reset stop for such
// addresses.
func (s *SyncServer) ssoRequiredForEmail(email string) (bool, error) {
	domain := emailDomainOf(email)
	if domain == "" {
		return false, nil
	}
	var count int64
	err := s.db.Table("workspace_domains").
		Joins("JOIN workspace_sso_configs ON workspace_sso_configs.workspace_id = workspace_domains.workspace_id").
		Where("workspace_domains.domain = ? AND workspace_domains.verified = ?", domain, true).
		Where("workspace_sso_configs.require_sign_in = ?", true).
		Count(&count).Error
	return count > 0, err
}

// refuseIfSSORequiredForEmail answers a password sign-up or reset for an address
// on an enforced domain. It returns true when the request was refused.
func (s *SyncServer) refuseIfSSORequiredForEmail(w http.ResponseWriter, email string) bool {
	required, err := s.ssoRequiredForEmail(email)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "sso_check_failed", "Failed to check workspace rules")
		return true
	}
	if required {
		accountWriteError(w, http.StatusForbidden, "sso_required", ssoRequiredMessage)
		return true
	}
	return false
}

// workspaceOwnsDomain reports whether the workspace has the domain verified.
func (s *SyncServer) workspaceOwnsDomain(workspaceID, domain string) (bool, error) {
	var count int64
	err := s.db.Model(&WorkspaceDomain{}).
		Where("workspace_id = ? AND domain = ? AND verified = ?", workspaceID, domain, true).
		Count(&count).Error
	return count > 0, err
}

// handleSSOComplete turns a verified company sign-in into a device session. The
// flow is single use. An account is created for a first-time person, and team
// auto-join runs in the same transaction.
func (s *SyncServer) handleSSOComplete(w http.ResponseWriter, r *http.Request) {
	if !s.accountCheckRateLimit("sso-complete:ip:"+accountRateKey(r), ssoCompleteLimit, time.Minute) {
		accountWriteError(w, http.StatusTooManyRequests, "rate_limited", "Too many requests")
		return
	}
	var req struct {
		State string `json:"state"`
		// Code is the one-time code the browser brought back. See returnToApp.
		Code     string             `json:"code"`
		Device   deviceRegistration `json:"device"`
		DeviceID string             `json:"deviceId"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "Invalid request")
		return
	}
	deviceName, message := validateDeviceRegistration(req.Device)
	if message != "" {
		accountWriteDeviceError(w, message)
		return
	}
	if req.State == "" {
		accountWriteError(w, http.StatusBadRequest, "sso_state_invalid", "state is required.")
		return
	}

	var flow WorkspaceSSOFlow
	err := s.db.First(&flow, "state_hash = ?", sessionHashToken(req.State)).Error
	if errors.Is(err, gorm.ErrRecordNotFound) {
		accountWriteError(w, http.StatusBadRequest, "sso_state_invalid", "This sign-in is unknown or already used.")
		return
	}
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "sso_save_failed", "Failed to read company sign-in.")
		return
	}
	if time.Now().After(flow.ExpiresAt) {
		accountWriteError(w, http.StatusGone, "sso_expired", "This sign-in expired. Start again.")
		return
	}
	if !flow.Verified || !accountSecretsEqual(flow.FinishHash, sessionHashToken(req.Code)) {
		accountWriteError(w, http.StatusBadRequest, "sso_state_invalid", "This sign-in is unknown or already used.")
		return
	}

	// An existing account is checked before the flow is used up, so a refusal
	// (device limit, web app blocked) leaves the sign-in open for another try.
	var returning *Device
	existing, err := s.accountFindUserByEmail(flow.Email)
	if err == nil {
		returning = s.returningBrowser(existing.ID, req.Device, req.DeviceID)
		if status, code, message := s.accountDeviceRefusal(existing, req.Device, returning); status != 0 {
			accountWriteError(w, status, code, message)
			return
		}
	} else if !errors.Is(err, gorm.ErrRecordNotFound) {
		accountWriteError(w, http.StatusInternalServerError, "account_read_failed", "Failed to read account")
		return
	}

	var user *User
	var autoJoin *ssoAutoJoinResult
	firstProof, twoStepRemoved := false, false
	err = s.db.Transaction(func(tx *gorm.DB) error {
		res := tx.Where("state_hash = ? AND verified = ?", flow.StateHash, true).Delete(&WorkspaceSSOFlow{})
		if res.Error != nil {
			return res.Error
		}
		if res.RowsAffected != 1 {
			return errSSOFlowUsed
		}
		account, err := ssoAccountFor(tx, flow.Email, time.Now())
		if err != nil {
			return err
		}
		if !account.EmailVerified {
			firstProof = true
			if twoStepRemoved, err = ssoClaimAccount(tx, account, time.Now()); err != nil {
				return err
			}
		}
		policy, err := s.loadWorkspacePolicyFrom(tx, flow.WorkspaceID)
		if err != nil {
			return err
		}
		joined, err := s.ssoAutoJoin(tx, flow.WorkspaceID, account, policy)
		if err != nil {
			return err
		}
		user = account
		autoJoin = joined
		return nil
	})
	if errors.Is(err, errSSOFlowUsed) {
		accountWriteError(w, http.StatusConflict, "sso_state_invalid", "This sign-in was already used.")
		return
	}
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "account_write_failed", "Failed to create account")
		return
	}
	if firstProof {
		s.accountAddressProven(user.ID, s.cityFor(r), twoStepRemoved)
	}

	session, err := s.registerDeviceSession(r, user, req.Device, deviceName, returning)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "token_failed", "Failed to generate token")
		return
	}
	s.logAction(user.ID, "sso_sign_in", "Signed in with company sign-in on a device")
	response := map[string]any{"session": session, "autoJoin": nil}
	if autoJoin != nil {
		response["autoJoin"] = autoJoin
	}
	accountWriteJSON(w, http.StatusOK, response)
}

var errSSOFlowUsed = errors.New("sso flow already used")

// ssoClaimAccount gives an account whose address nobody had confirmed to the person
// company sign-in vouched for. The provider verified the address. The password of
// whoever signed up stops working, so the account is like one company sign-in made.
func ssoClaimAccount(tx *gorm.DB, user *User, now time.Time) (twoStepRemoved bool, err error) {
	if twoStepRemoved, err = proveAddressTx(tx, user.ID, false, now); err != nil {
		return false, err
	}
	if err := tx.Model(&User{}).Where("id = ?", user.ID).Updates(map[string]any{
		"sign_in_key_hash": "",
		"kdf_salt":         "",
		"kdf_params":       "",
	}).Error; err != nil {
		return false, err
	}
	return twoStepRemoved, tx.First(user, "id = ?", user.ID).Error
}

// ssoAccountFor returns the account for a verified company email, creating it
// without a password when none exists.
func ssoAccountFor(tx *gorm.DB, email string, now time.Time) (*User, error) {
	var user User
	err := tx.Where("lower(email) = ?", email).First(&user).Error
	if err == nil {
		return &user, nil
	}
	if !errors.Is(err, gorm.ErrRecordNotFound) {
		return nil, err
	}
	user = User{
		ID:              uuid.NewString(),
		Email:           email,
		EmailVerified:   true,
		EmailVerifiedAt: &now,
		CreatedAt:       now,
		UpdatedAt:       now,
	}
	if err := tx.Create(&user).Error; err != nil {
		return nil, err
	}
	return &user, nil
}

// ssoAutoJoinResult tells the app which membership the sign-in created.
type ssoAutoJoinResult struct {
	WorkspaceID string `json:"workspaceId"`
	Status      string `json:"status"`
}

// ssoAutoJoinStatus is the membership status a company sign-in gives a new
// member. Off gives "". Approve once, and the admin approval team key mode, wait
// for an admin. Automatic joins at once; team keys then follow the team key
// mode (see the workspace key rules).
func ssoAutoJoinStatus(policy workspacePolicy) string {
	switch {
	case policy.SSOAutoJoin == "off" || policy.SSOAutoJoin == "":
		return ""
	case policy.SSOAutoJoin == "approve_once" || policy.TeamKeyMode == "admin_approval":
		return workspaceStatusPending
	default:
		return workspaceStatusActive
	}
}

// ssoAutoJoin adds an account that company sign-in vouched for. An existing
// membership of any status is left alone; an invite still goes through accept. Somebody
// who was removed is not added again.
func (s *SyncServer) ssoAutoJoin(tx *gorm.DB, workspaceID string, user *User, policy workspacePolicy) (*ssoAutoJoinResult, error) {
	status := ssoAutoJoinStatus(policy)
	if status == "" {
		return nil, nil
	}
	_, found, err := loadWorkspaceMembershipFrom(tx, workspaceID, user.ID)
	if err != nil || found {
		return nil, err
	}
	removed, err := s.workspaceRemoved(tx, workspaceID, user.Email)
	if err != nil || removed {
		return nil, err
	}
	if err := tx.Create(&WorkspaceMember{
		ID:          uuid.NewString(),
		WorkspaceID: workspaceID,
		UserID:      user.ID,
		Role:        workspaceRoleMember,
		Status:      status,
	}).Error; err != nil {
		return nil, err
	}
	return &ssoAutoJoinResult{WorkspaceID: workspaceID, Status: status}, nil
}

// accountSSORequired reports whether a password sign-in must be refused: the
// account is an active member of a workspace that requires company sign-in and
// whose verified domain matches the account's email.
func (s *SyncServer) accountSSORequired(user *User) (bool, error) {
	domain := emailDomainOf(user.Email)
	if domain == "" {
		return false, nil
	}
	var count int64
	err := s.db.Table("workspace_members").
		Joins("JOIN workspace_domains ON workspace_domains.workspace_id = workspace_members.workspace_id").
		Joins("JOIN workspace_sso_configs ON workspace_sso_configs.workspace_id = workspace_members.workspace_id").
		Where("workspace_members.user_id = ? AND workspace_members.status = ?", user.ID, workspaceStatusActive).
		Where("workspace_domains.domain = ? AND workspace_domains.verified = ?", domain, true).
		Where("workspace_sso_configs.require_sign_in = ?", true).
		Count(&count).Error
	return count > 0, err
}

// refuseIfSSORequired answers a password sign-in that company sign-in replaces.
// It returns true when the sign-in was refused.
func (s *SyncServer) refuseIfSSORequired(w http.ResponseWriter, user *User) bool {
	required, err := s.accountSSORequired(user)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "sso_check_failed", "Failed to check workspace rules")
		return true
	}
	if required {
		accountWriteError(w, http.StatusForbidden, "sso_required", ssoRequiredMessage)
		return true
	}
	return false
}
