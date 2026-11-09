package main

import (
	"errors"
	"fmt"
	"log"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"time"

	"github.com/google/uuid"
	"golang.org/x/crypto/bcrypt"
	"gorm.io/gorm"
)

type socialLoginState struct {
	Provider     string
	RedirectURI  string
	CodeVerifier string
	Nonce        string
	ExpiresAt    time.Time
}

func (s *SyncServer) registerSocialRoutes(mux *http.ServeMux) {
	mux.HandleFunc("GET /api/v1/auth/social/{provider}/start", s.corsMiddleware(s.handleSocialStart))
	mux.HandleFunc("GET /api/v1/auth/social/{provider}/callback", s.corsMiddleware(s.handleSocialCallback))
}

func (s *SyncServer) handleSocialStart(w http.ResponseWriter, r *http.Request) {
	if !s.accountCheckRateLimit("social-start:ip:"+accountClientIP(r), 30, time.Minute) {
		accountWriteError(w, http.StatusTooManyRequests, "rate_limited", "Too many requests")
		return
	}

	provider := strings.ToLower(strings.TrimSpace(r.PathValue("provider")))
	cfg, err := socialConfigFor(provider)
	if err != nil {
		if errors.Is(err, errSocialProviderUnsupported) {
			accountWriteError(w, http.StatusBadRequest, "unsupported_provider", "Unsupported social provider")
			return
		}
		accountWriteError(w, http.StatusServiceUnavailable, "provider_not_configured",
			fmt.Sprintf("Social login for %s is not configured", provider))
		return
	}

	redirectURI := strings.TrimSpace(r.URL.Query().Get("redirectUri"))
	if !socialValidateRedirectURI(redirectURI) {
		accountWriteError(w, http.StatusBadRequest, "invalid_redirect_uri", "redirectUri is required and must be an absolute URI")
		return
	}
	if len(socialRedirectAllowlist()) > 0 && !socialRedirectAllowed(redirectURI) {
		accountWriteError(w, http.StatusBadRequest, "redirect_uri_not_allowed", "redirectUri is not allowlisted")
		return
	}

	authEndpoint := cfg.AuthEndpoint
	var discovery *socialOIDCDiscovery
	if cfg.Kind == socialKindOIDC {
		discovery, err = socialDiscoverOIDC(r.Context(), cfg.Issuer)
		if err != nil {
			log.Printf("social start discovery failed provider=%s: %v", provider, err)
			accountWriteError(w, http.StatusBadGateway, "provider_error", "Social provider is unavailable")
			return
		}
		if discovery.Issuer != "" && !socialIssuerMatches(cfg, discovery.Issuer) {
			accountWriteError(w, http.StatusBadGateway, "provider_error", "Social provider issuer mismatch")
			return
		}
		authEndpoint = discovery.AuthorizationEndpoint
	}
	if authEndpoint == "" {
		accountWriteError(w, http.StatusServiceUnavailable, "provider_not_configured", "Social provider is not configured")
		return
	}

	state, err := randomURLSafeToken(32)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "state_failed", "Failed to create social state")
		return
	}
	verifier, challenge, err := generatePKCEPair()
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "pkce_failed", "Failed to create PKCE challenge")
		return
	}
	nonce, err := randomURLSafeToken(32)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "nonce_failed", "Failed to create nonce")
		return
	}

	callbackURL := s.socialCallbackURL(r, provider)
	authURL, err := url.Parse(authEndpoint)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "provider_error", "Social provider is misconfigured")
		return
	}
	query := authURL.Query()
	query.Set("client_id", cfg.ClientID)
	query.Set("response_type", "code")
	query.Set("redirect_uri", callbackURL)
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

	s.socialStoreState(state, &socialLoginState{
		Provider:     provider,
		RedirectURI:  redirectURI,
		CodeVerifier: verifier,
		Nonce:        nonce,
		ExpiresAt:    time.Now().Add(10 * time.Minute),
	})

	accountWriteJSON(w, http.StatusOK, map[string]string{
		"url":   authURL.String(),
		"state": state,
	})
}

func (s *SyncServer) handleSocialCallback(w http.ResponseWriter, r *http.Request) {
	if !s.accountCheckRateLimit("social-callback:ip:"+accountClientIP(r), 30, time.Minute) {
		accountWriteError(w, http.StatusTooManyRequests, "rate_limited", "Too many requests")
		return
	}

	provider := strings.ToLower(strings.TrimSpace(r.PathValue("provider")))
	cfg, err := socialConfigFor(provider)
	if err != nil {
		if errors.Is(err, errSocialProviderUnsupported) {
			accountWriteError(w, http.StatusBadRequest, "unsupported_provider", "Unsupported social provider")
			return
		}
		accountWriteError(w, http.StatusServiceUnavailable, "provider_not_configured",
			fmt.Sprintf("Social login for %s is not configured", provider))
		return
	}

	code := strings.TrimSpace(r.URL.Query().Get("code"))
	stateToken := strings.TrimSpace(r.URL.Query().Get("state"))
	if code == "" || stateToken == "" {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "code and state are required")
		return
	}
	state, ok := s.socialConsumeState(stateToken, provider)
	if !ok {
		accountWriteError(w, http.StatusBadRequest, "invalid_state", "Social state is invalid or expired")
		return
	}

	callbackURL := s.socialCallbackURL(r, provider)
	var identity socialExternalIdentity
	if cfg.Kind == socialKindOIDC {
		discovery, err := socialDiscoverOIDC(r.Context(), cfg.Issuer)
		if err != nil {
			log.Printf("social callback discovery failed provider=%s: %v", provider, err)
			accountWriteError(w, http.StatusBadGateway, "provider_error", "Social provider is unavailable")
			return
		}
		tokens, err := socialExchangeCode(r.Context(), cfg, discovery, code, callbackURL, state.CodeVerifier)
		if err != nil {
			log.Printf("social token exchange failed provider=%s: %v", provider, err)
			accountWriteError(w, http.StatusBadGateway, "provider_error", "Social sign-in failed")
			return
		}
		identity, err = socialVerifyIDToken(r.Context(), cfg, discovery, tokens.IDToken, state.Nonce)
		if err != nil {
			log.Printf("social id_token verification failed provider=%s: %v", provider, err)
			accountWriteError(w, http.StatusBadGateway, "provider_error", "Social sign-in failed")
			return
		}
		if identity.Email == "" && tokens.AccessToken != "" {
			if info, infoErr := socialFetchUserInfo(r.Context(), discovery, tokens.AccessToken); infoErr == nil {
				if identity.Email == "" {
					identity.Email = info.Email
				}
				if !identity.EmailVerified {
					identity.EmailVerified = info.EmailVerified
				}
			}
		}
	} else {
		tokens, err := socialExchangeCode(r.Context(), cfg, nil, code, callbackURL, state.CodeVerifier)
		if err != nil {
			log.Printf("github token exchange failed: %v", err)
			accountWriteError(w, http.StatusBadGateway, "provider_error", "Social sign-in failed")
			return
		}
		identity, err = socialFetchGitHubIdentity(r.Context(), cfg, tokens.AccessToken)
		if err != nil {
			if errors.Is(err, errSocialEmailUnverified) {
				accountWriteError(w, http.StatusForbidden, "email_not_verified", "GitHub did not return a verified email")
				return
			}
			log.Printf("github profile fetch failed: %v", err)
			accountWriteError(w, http.StatusBadGateway, "provider_error", "Social sign-in failed")
			return
		}
	}

	if identity.Subject == "" {
		accountWriteError(w, http.StatusBadGateway, "provider_error", "Social provider did not return a subject")
		return
	}

	user, err := s.socialFindOrCreateUser(provider, identity.Subject, identity.Email, identity.EmailVerified)
	if err != nil {
		switch {
		case errors.Is(err, errSocialAccountExists):
			accountWriteError(w, http.StatusConflict, "account_exists",
				"An account with this email already exists. Sign in and link your social account instead.")
		case errors.Is(err, errSocialEmailUnverified):
			accountWriteError(w, http.StatusForbidden, "email_not_verified",
				"Social sign-in requires a verified email address")
		default:
			log.Printf("social account resolution failed provider=%s: %v", provider, err)
			accountWriteError(w, http.StatusInternalServerError, "social_login_failed", "Social sign-in failed")
		}
		return
	}

	token, err := s.generateToken(user)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "token_failed", "Failed to generate token")
		return
	}
	now := time.Now()
	s.db.Model(&User{}).Where("id = ?", user.ID).Update("last_sync_at", now)
	s.logAction(user.ID, accountClientIP(r), "social_login", provider)

	response := AuthResponse{
		Token:     token,
		UserID:    user.ID,
		Email:     user.Email,
		ExpiresAt: time.Now().Add(24 * time.Hour).Unix(),
	}
	if socialRedirectAllowed(state.RedirectURI) {
		socialRedirectWithToken(w, r, state.RedirectURI, response)
		return
	}
	accountWriteJSON(w, http.StatusOK, response)
}

// socialFindOrCreateUser never merges by email. An existing provider+subject
// identity wins; otherwise a verified email that already belongs to a user is
// a conflict the user must resolve by signing in and linking explicitly.
func (s *SyncServer) socialFindOrCreateUser(provider, subject, email string, emailVerified bool) (*User, error) {
	provider = strings.ToLower(strings.TrimSpace(provider))
	subject = strings.TrimSpace(subject)
	email = strings.TrimSpace(email)

	var identity SocialIdentity
	err := s.db.Where("provider = ? AND subject = ?", provider, subject).First(&identity).Error
	if err == nil {
		var user User
		if err := s.db.First(&user, "id = ?", identity.UserID).Error; err != nil {
			return nil, err
		}
		if email != "" && emailVerified && !strings.EqualFold(identity.Email, email) {
			s.db.Model(&identity).Update("email", email)
		}
		return &user, nil
	}
	if !errors.Is(err, gorm.ErrRecordNotFound) {
		return nil, err
	}

	if !emailVerified || email == "" {
		return nil, errSocialEmailUnverified
	}

	var existing User
	err = s.db.Where("lower(email) = ?", strings.ToLower(email)).First(&existing).Error
	if err == nil {
		return nil, errSocialAccountExists
	}
	if !errors.Is(err, gorm.ErrRecordNotFound) {
		return nil, err
	}

	randomPassword, err := randomURLSafeToken(32)
	if err != nil {
		return nil, err
	}
	hashedPassword, err := bcrypt.GenerateFromPassword([]byte(randomPassword), bcrypt.DefaultCost)
	if err != nil {
		return nil, err
	}

	now := time.Now()
	user := User{
		ID:              uuid.NewString(),
		Email:           email,
		Password:        string(hashedPassword),
		EmailVerified:   true,
		EmailVerifiedAt: &now,
	}
	settings := UserSettings{
		ID:               uuid.NewString(),
		UserID:           user.ID,
		Theme:            "light",
		Language:         "en",
		AutoBackup:       true,
		BackupInterval:   60,
		CompressionLevel: "auto",
		NotificationsOn:  true,
	}
	identity = SocialIdentity{
		ID:            uuid.NewString(),
		Provider:      provider,
		Subject:       subject,
		UserID:        user.ID,
		Email:         email,
		EmailVerified: true,
	}

	err = s.db.Transaction(func(tx *gorm.DB) error {
		if err := tx.Create(&user).Error; err != nil {
			return err
		}
		if err := tx.Create(&settings).Error; err != nil {
			return err
		}
		return tx.Create(&identity).Error
	})
	if err != nil {
		// A concurrent callback may have created the identity first.
		var racedIdentity SocialIdentity
		if s.db.Where("provider = ? AND subject = ?", provider, subject).First(&racedIdentity).Error == nil {
			var racedUser User
			if s.db.First(&racedUser, "id = ?", racedIdentity.UserID).Error == nil {
				return &racedUser, nil
			}
		}
		return nil, err
	}
	return &user, nil
}

func socialRedirectWithToken(w http.ResponseWriter, r *http.Request, redirectURI string, response AuthResponse) {
	parsed, err := url.Parse(redirectURI)
	if err != nil {
		accountWriteError(w, http.StatusBadRequest, "invalid_redirect_uri", "redirectUri is invalid")
		return
	}
	query := parsed.Query()
	query.Set("token", response.Token)
	query.Set("user_id", response.UserID)
	query.Set("email", response.Email)
	query.Set("expires_at", strconv.FormatInt(response.ExpiresAt, 10))
	parsed.RawQuery = query.Encode()

	w.Header().Set("Cache-Control", "no-store")
	w.Header().Set("Referrer-Policy", "no-referrer")
	http.Redirect(w, r, parsed.String(), http.StatusFound)
}

func (s *SyncServer) socialStoreState(token string, state *socialLoginState) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.socialStates == nil {
		s.socialStates = make(map[string]*socialLoginState)
	}
	now := time.Now()
	for key, candidate := range s.socialStates {
		if now.After(candidate.ExpiresAt) {
			delete(s.socialStates, key)
		}
	}
	s.socialStates[token] = state
}

func (s *SyncServer) socialConsumeState(token, provider string) (*socialLoginState, bool) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.socialStates == nil {
		return nil, false
	}
	now := time.Now()
	for key, candidate := range s.socialStates {
		if now.After(candidate.ExpiresAt) {
			delete(s.socialStates, key)
		}
	}
	state, ok := s.socialStates[token]
	if !ok || state.Provider != provider {
		return nil, false
	}
	delete(s.socialStates, token)
	copy := *state
	return &copy, true
}
