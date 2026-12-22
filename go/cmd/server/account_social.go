package main

import (
	"encoding/json"
	"errors"
	"log"
	"net/http"
	"net/url"
	"strings"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"
)

// Social sign-in for accounts works like company sign-in: the app starts a flow,
// opens the browser, gets a one-time code back and calls complete. A provider's identity (provider plus
// subject) signs in to its account. A social sign-in never joins an existing
// account by email, because a provider's email claim is not proof enough.

const socialAccountExistsMessage = "You already have a Syncter account with this email. Sign in the way you did before."

var errSocialFlowUsed = errors.New("social flow already used")

func (s *SyncServer) registerSocialRoutes(mux *http.ServeMux) {
	mux.HandleFunc("GET /api/v1/accounts/social/providers", s.corsMiddleware(s.handleSocialProviders))
	mux.HandleFunc("POST /api/v1/accounts/social/start", s.corsMiddleware(s.handleSocialStart))
	// The provider redirects the browser here, so the callback is not a CORS
	// request. Apple posts the form back (form_post).
	mux.HandleFunc("GET /api/v1/accounts/social/{provider}/callback", s.handleSocialCallback)
	mux.HandleFunc("POST /api/v1/accounts/social/{provider}/callback", s.handleSocialCallback)
	mux.HandleFunc("POST /api/v1/accounts/social/complete", s.corsMiddleware(s.handleSocialComplete))
}

// writeSocialProviderError answers an unknown or unconfigured provider.
func writeSocialProviderError(w http.ResponseWriter, err error, provider string) {
	if errors.Is(err, errSocialProviderUnsupported) {
		accountWriteError(w, http.StatusBadRequest, "unsupported_provider", "Unsupported social provider")
		return
	}
	accountWriteError(w, http.StatusServiceUnavailable, "provider_not_configured",
		"Social sign-in for "+provider+" is not configured")
}

func (s *SyncServer) handleSocialProviders(w http.ResponseWriter, r *http.Request) {
	accountWriteJSON(w, http.StatusOK, map[string]any{"providers": socialConfiguredProviders()})
}

func (s *SyncServer) handleSocialStart(w http.ResponseWriter, r *http.Request) {
	if !s.accountCheckRateLimit("social-start:ip:"+accountRateKey(r), ssoStartLimit, time.Minute) {
		accountWriteError(w, http.StatusTooManyRequests, "rate_limited", "Too many requests")
		return
	}
	var req struct {
		Provider string `json:"provider"`
		ReturnTo string `json:"returnTo"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "Invalid request")
		return
	}
	provider := strings.ToLower(strings.TrimSpace(req.Provider))
	cfg, err := socialConfigFor(provider)
	if err != nil {
		writeSocialProviderError(w, err, provider)
		return
	}
	returnTo := strings.TrimSpace(req.ReturnTo)
	if !ssoReturnAllowed(returnTo) {
		accountWriteError(w, http.StatusBadRequest, "return_address_refused", "The return address is not allowed.")
		return
	}
	callback, err := socialCallbackURL(provider)
	if err != nil {
		accountWriteError(w, http.StatusServiceUnavailable, "public_address_missing", "The server's public address is not set.")
		return
	}

	authEndpoint := cfg.AuthEndpoint
	if cfg.Kind == socialKindOIDC {
		discovery, err := socialDiscoverOIDC(r.Context(), cfg.Issuer)
		if err != nil {
			log.Printf("social start discovery failed provider=%s: %v", provider, err)
			accountWriteError(w, http.StatusBadGateway, "provider_unavailable", "Social sign-in is unavailable right now.")
			return
		}
		if discovery.Issuer != "" && !socialIssuerMatches(cfg, discovery.Issuer) {
			log.Printf("social start issuer mismatch provider=%s", provider)
			accountWriteError(w, http.StatusBadGateway, "provider_unavailable", "Social sign-in is unavailable right now.")
			return
		}
		authEndpoint = discovery.AuthorizationEndpoint
	}
	authURL, err := url.Parse(authEndpoint)
	if err != nil || authEndpoint == "" {
		accountWriteError(w, http.StatusServiceUnavailable, "provider_not_configured", "Social sign-in is not configured for this provider")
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
	verifier, challenge, err := generatePKCEPair()
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "token_failed", "Failed to generate token")
		return
	}
	encryptedVerifier, err := s.encryptString(verifier)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "token_failed", "Failed to generate token")
		return
	}

	query := authURL.Query()
	query.Set("client_id", cfg.ClientID)
	query.Set("response_type", "code")
	query.Set("redirect_uri", callback)
	query.Set("scope", strings.Join(cfg.Scopes, " "))
	query.Set("state", state)
	query.Set("code_challenge", challenge)
	query.Set("code_challenge_method", "S256")
	if cfg.Kind == socialKindOIDC {
		query.Set("nonce", nonce)
	}
	for key, value := range cfg.ExtraAuthParams {
		query.Set(key, value)
	}
	authURL.RawQuery = query.Encode()

	now := time.Now()
	// Expired flows are dropped when a new one starts, so the table stays small.
	s.db.Where("expires_at < ?", now).Delete(&SocialSignInFlow{})
	flow := SocialSignInFlow{
		StateHash: sessionHashToken(state),
		Provider:  provider,
		Nonce:     nonce,
		Verifier:  encryptedVerifier,
		ReturnTo:  returnTo,
		ExpiresAt: now.Add(ssoFlowTTL),
		CreatedAt: now,
	}
	if err := s.db.Create(&flow).Error; err != nil {
		accountWriteError(w, http.StatusInternalServerError, "social_save_failed", "Failed to start social sign-in.")
		return
	}

	accountWriteJSON(w, http.StatusOK, map[string]any{
		"state":            state,
		"authorizationUrl": authURL.String(),
		"expiresIn":        int(ssoFlowTTL.Seconds()),
	})
}

// handleSocialCallback exchanges the code, verifies the identity and stores it on
// the flow. The app's completion call turns that into a session.
func (s *SyncServer) handleSocialCallback(w http.ResponseWriter, r *http.Request) {
	if !s.accountCheckRateLimit("social-callback:ip:"+accountRateKey(r), ssoCallbackLimit, time.Minute) {
		accountWriteError(w, http.StatusTooManyRequests, "rate_limited", "Too many requests")
		return
	}
	provider := strings.ToLower(strings.TrimSpace(r.PathValue("provider")))
	cfg, err := socialConfigFor(provider)
	if err != nil {
		writeSocialProviderError(w, err, provider)
		return
	}
	r.Body = http.MaxBytesReader(w, r.Body, 64<<10)
	if err := r.ParseForm(); err != nil {
		accountWriteError(w, http.StatusBadRequest, "social_callback_invalid", "The provider sent an invalid answer.")
		return
	}
	state, code, denied := r.FormValue("state"), r.FormValue("code"), r.FormValue("error") != ""
	if state == "" && denied {
		accountWriteError(w, http.StatusBadRequest, "social_denied", "Social sign-in was cancelled or refused.")
		return
	}
	if state == "" || (code == "" && !denied) {
		accountWriteError(w, http.StatusBadRequest, "social_callback_invalid", "state and code are required.")
		return
	}

	var flow SocialSignInFlow
	err = s.db.First(&flow, "state_hash = ?", sessionHashToken(state)).Error
	if errors.Is(err, gorm.ErrRecordNotFound) || (err == nil && (flow.Verified || flow.Provider != provider)) {
		accountWriteError(w, http.StatusBadRequest, "social_state_invalid", "This sign-in is unknown or already used.")
		return
	}
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "social_save_failed", "Failed to read social sign-in.")
		return
	}
	// The browser goes back to the app with every answer from here on.
	fail := func(code string) { returnToApp(w, r, flow.ReturnTo, "error", code) }
	if denied {
		fail("social_denied")
		return
	}
	if time.Now().After(flow.ExpiresAt) {
		fail("social_expired")
		return
	}
	verifier, err := s.decryptString(flow.Verifier)
	if err != nil {
		fail("social_save_failed")
		return
	}
	callback, err := socialCallbackURL(provider)
	if err != nil {
		fail("public_address_missing")
		return
	}

	var identity socialExternalIdentity
	var revokeToken, revokeHint string
	if cfg.Kind == socialKindOIDC {
		discovery, err := socialDiscoverOIDC(r.Context(), cfg.Issuer)
		if err != nil {
			log.Printf("social callback discovery failed provider=%s: %v", provider, err)
			fail("provider_unavailable")
			return
		}
		tokens, err := socialExchangeCode(r.Context(), cfg, discovery, code, callback, verifier)
		if err != nil {
			log.Printf("social token exchange failed provider=%s: %v", provider, err)
			fail("provider_error")
			return
		}
		if provider == socialProviderApple {
			revokeToken, revokeHint = appleRevokeTokenFor(tokens)
		}
		identity, err = socialVerifyIDToken(r.Context(), cfg, discovery, tokens.IDToken, flow.Nonce)
		if err != nil {
			log.Printf("social id_token verification failed provider=%s: %v", provider, err)
			fail("provider_error")
			return
		}
		if identity.Email == "" && tokens.AccessToken != "" && discovery.UserinfoEndpoint != "" {
			if info, infoErr := socialFetchUserInfo(r.Context(), discovery, tokens.AccessToken); infoErr == nil {
				identity.Email = info.Email
				identity.EmailVerified = identity.EmailVerified || info.EmailVerified
			}
		}
	} else {
		tokens, err := socialExchangeCode(r.Context(), cfg, nil, code, callback, verifier)
		if err != nil {
			log.Printf("github token exchange failed: %v", err)
			fail("provider_error")
			return
		}
		identity, err = socialFetchGitHubIdentity(r.Context(), cfg, tokens.AccessToken)
		if err != nil {
			log.Printf("github profile fetch failed: %v", err)
			fail("provider_error")
			return
		}
	}
	if identity.Subject == "" {
		fail("provider_error")
		return
	}

	finishCode, err := randomURLSafeToken(32)
	if err != nil {
		fail("social_save_failed")
		return
	}
	encryptedRevoke, err := s.encryptString(revokeToken)
	if err != nil {
		fail("social_save_failed")
		return
	}
	res := s.db.Model(&SocialSignInFlow{}).
		Where("state_hash = ? AND verified = ?", flow.StateHash, false).
		Updates(map[string]any{
			"verified":           true,
			"subject":            identity.Subject,
			"email":              identity.Email,
			"email_verified":     identity.EmailVerified,
			"finish_hash":        sessionHashToken(finishCode),
			"apple_revoke_token": encryptedRevoke,
			"apple_revoke_hint":  revokeHint,
		})
	if res.Error != nil {
		fail("social_save_failed")
		return
	}
	if res.RowsAffected != 1 {
		fail("social_state_invalid")
		return
	}
	returnToApp(w, r, flow.ReturnTo, "code", finishCode)
}

// handleSocialComplete turns a verified social sign-in into a device session, or
// into a two-step challenge when the account has two-step sign-in on.
func (s *SyncServer) handleSocialComplete(w http.ResponseWriter, r *http.Request) {
	if !s.accountCheckRateLimit("social-complete:ip:"+accountRateKey(r), ssoCompleteLimit, time.Minute) {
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
		accountWriteError(w, http.StatusBadRequest, "social_state_invalid", "state is required.")
		return
	}

	var flow SocialSignInFlow
	err := s.db.First(&flow, "state_hash = ?", sessionHashToken(req.State)).Error
	if errors.Is(err, gorm.ErrRecordNotFound) {
		accountWriteError(w, http.StatusBadRequest, "social_state_invalid", "This sign-in is unknown or already used.")
		return
	}
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "social_save_failed", "Failed to read social sign-in.")
		return
	}
	if time.Now().After(flow.ExpiresAt) {
		accountWriteError(w, http.StatusGone, "social_expired", "This sign-in expired. Start again.")
		return
	}
	if !flow.Verified || !accountSecretsEqual(flow.FinishHash, sessionHashToken(req.Code)) {
		accountWriteError(w, http.StatusBadRequest, "social_state_invalid", "This sign-in is unknown or already used.")
		return
	}

	identity, err := s.socialIdentityFor(flow.Provider, flow.Subject)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "account_read_failed", "Failed to read account")
		return
	}
	if identity != nil {
		s.socialSignInKnown(w, r, &flow, identity, req.Device, deviceName, req.DeviceID)
		return
	}
	s.socialSignUpNew(w, r, &flow, req.Device, deviceName)
}

// socialIdentityFor returns the account linked to a provider identity, or nil.
func (s *SyncServer) socialIdentityFor(provider, subject string) (*SocialIdentity, error) {
	var identity SocialIdentity
	err := s.db.Where("provider = ? AND subject = ?", provider, subject).First(&identity).Error
	if errors.Is(err, gorm.ErrRecordNotFound) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	return &identity, nil
}

// socialConsumeFlow uses up a verified flow. A second use finds no row.
func socialConsumeFlow(tx *gorm.DB, stateHash string) error {
	res := tx.Where("state_hash = ? AND verified = ?", stateHash, true).Delete(&SocialSignInFlow{})
	if res.Error != nil {
		return res.Error
	}
	if res.RowsAffected != 1 {
		return errSocialFlowUsed
	}
	return nil
}

// socialSignInKnown signs in the account linked to the identity. It checks the
// same rules as a password sign-in; a refusal leaves the flow open for another try.
func (s *SyncServer) socialSignInKnown(w http.ResponseWriter, r *http.Request, flow *SocialSignInFlow,
	identity *SocialIdentity, reg deviceRegistration, deviceName, deviceID string) {
	user, err := s.accountLoadUserByID(identity.UserID)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "account_read_failed", "Failed to read account")
		return
	}
	if s.refuseIfSSORequired(w, user) {
		return
	}
	returning := s.returningBrowser(user.ID, reg, deviceID)
	if s.accountNeedsEmailConfirmation(user, returning) {
		accountWriteError(w, http.StatusForbidden, "email_unconfirmed", "Confirm your email address before signing in on another device")
		return
	}

	factor, err := s.accountLoadMFAFactor(user.ID)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "mfa_read_failed", "Failed to read MFA status")
		return
	}
	on, err := s.accountTwoStepOn(user.ID, factor)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "mfa_read_failed", "Failed to read MFA status")
		return
	}
	if on {
		methods, err := s.accountSignInMFAMethods(user.ID, factor)
		if err != nil {
			accountWriteError(w, http.StatusInternalServerError, "mfa_read_failed", "Failed to read MFA status")
			return
		}
		if err := socialConsumeFlow(s.db, flow.StateHash); err != nil {
			accountWriteError(w, http.StatusConflict, "social_state_invalid", "This sign-in was already used.")
			return
		}
		s.socialKeepAppleToken(identity.ID, flow)
		challengeToken, err := s.accountCreateMFAChallenge(user, methods)
		if err != nil {
			accountWriteError(w, http.StatusInternalServerError, "mfa_challenge_failed", "Failed to create MFA challenge")
			return
		}
		s.logAction(user.ID, "mfa_challenge", "Social sign-in verified; MFA challenge issued")
		accountWriteJSON(w, http.StatusOK, mfaChallengeResponse{
			MFARequired:    true,
			ChallengeToken: challengeToken,
			Methods:        methods,
			ExpiresIn:      int(mfaChallengeTTL.Seconds()),
		})
		return
	}

	if status, code, message := s.accountDeviceRefusal(user, reg, returning); status != 0 {
		accountWriteError(w, status, code, message)
		return
	}
	if err := socialConsumeFlow(s.db, flow.StateHash); err != nil {
		accountWriteError(w, http.StatusConflict, "social_state_invalid", "This sign-in was already used.")
		return
	}
	s.socialKeepAppleToken(identity.ID, flow)
	session, err := s.registerDeviceSession(r, user, reg, deviceName, returning)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "token_failed", "Failed to generate token")
		return
	}
	s.logAction(user.ID, "social_sign_in", "Signed in with a social account on a device")
	accountWriteJSON(w, http.StatusOK, map[string]any{"session": session})
}

// socialSignUpNew creates the account for an identity nobody has used yet. An
// account with the same email is never joined; the person signs in the way they
// did before.
func (s *SyncServer) socialSignUpNew(w http.ResponseWriter, r *http.Request, flow *SocialSignInFlow,
	reg deviceRegistration, deviceName string) {
	email := normalizeAccountEmail(flow.Email)
	if email == "" {
		accountWriteError(w, http.StatusForbidden, "social_email_missing", "The provider sent no email address.")
		return
	}
	if s.refuseIfSSORequiredForEmail(w, email) {
		return
	}
	// signInIfLinked signs in the account this identity already made. A concurrent
	// completion can commit that account between two checks, so a taken email is
	// looked at again together with the identity.
	signInIfLinked := func() bool {
		identity, err := s.socialIdentityFor(flow.Provider, flow.Subject)
		if err != nil || identity == nil {
			return false
		}
		s.socialSignInKnown(w, r, flow, identity, reg, deviceName, "")
		return true
	}
	if _, err := s.accountFindUserByEmail(email); err == nil {
		if signInIfLinked() {
			return
		}
		accountWriteError(w, http.StatusConflict, "account_exists", socialAccountExistsMessage)
		return
	} else if !errors.Is(err, gorm.ErrRecordNotFound) {
		accountWriteError(w, http.StatusInternalServerError, "account_read_failed", "Failed to read account")
		return
	}

	// The provider's verified flag decides the account's verified state. Without
	// it the account gets the usual sign-up code.
	verified := flow.EmailVerified
	now := time.Now()
	user := User{ID: uuid.NewString(), Email: email, EmailVerified: verified}
	if verified {
		user.EmailVerifiedAt = &now
	}
	var session sessionResponse
	err := s.db.Transaction(func(tx *gorm.DB) error {
		if err := socialConsumeFlow(tx, flow.StateHash); err != nil {
			return err
		}
		if err := tx.Create(&user).Error; err != nil {
			return err
		}
		device, err := createDevice(tx, user.ID, deviceName, reg)
		if err != nil {
			return err
		}
		identity := SocialIdentity{
			ID:               uuid.NewString(),
			Provider:         flow.Provider,
			Subject:          flow.Subject,
			UserID:           user.ID,
			Email:            email,
			EmailVerified:    verified,
			AppleRevokeToken: flow.AppleRevokeToken,
			AppleRevokeHint:  flow.AppleRevokeHint,
		}
		if err := tx.Create(&identity).Error; err != nil {
			return err
		}
		session, err = s.issueDeviceSessionTx(tx, r, &user, device)
		return err
	})
	if err != nil {
		if errors.Is(err, errSocialFlowUsed) {
			accountWriteError(w, http.StatusConflict, "social_state_invalid", "This sign-in was already used.")
			return
		}
		if signInIfLinked() {
			return
		}
		if _, lookupErr := s.accountFindUserByEmail(email); lookupErr == nil {
			accountWriteError(w, http.StatusConflict, "account_exists", socialAccountExistsMessage)
			return
		}
		log.Printf("social account create failed: %v", err)
		accountWriteError(w, http.StatusInternalServerError, "account_write_failed", "Failed to create account")
		return
	}

	if !verified {
		s.accountSendSignUpCode(&user)
	}
	s.logAction(user.ID, "social_sign_in", "Account created with a social sign-in on a device")
	accountWriteJSON(w, http.StatusOK, map[string]any{"session": session})
}
