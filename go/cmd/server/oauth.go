package main

import (
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"strconv"
	"strings"
	"time"

	"crypto/rand"
	"crypto/sha256"

	"github.com/google/uuid"
	"gorm.io/gorm"
)

type OAuthProviderCredential struct {
	ID           string    `gorm:"primaryKey" json:"id"`
	UserID       string    `gorm:"uniqueIndex:idx_user_provider_app" json:"-"`
	Provider     string    `gorm:"uniqueIndex:idx_user_provider_app" json:"provider"`
	ClientID     string    `json:"-"`
	ClientSecret string    `json:"-"`
	CreatedAt    time.Time `json:"created_at"`
	UpdatedAt    time.Time `json:"updated_at"`
}

type oauthAppCredentials struct {
	ClientID     string
	ClientSecret string
	// Own is set for the person's own app, not the server's.
	Own bool
}

type oauthPendingSession struct {
	UserID       string
	Provider     string
	RedirectURI  string
	CodeVerifier string
	Credentials  oauthAppCredentials
	CreatedAt    time.Time
}

type oauthProviderSpec struct {
	AuthEndpoint  string
	TokenEndpoint string
	Scopes        string
	// OwnAppScopes replaces Scopes when the person signs in with their own app.
	OwnAppScopes string
	ExtraParams  map[string]string
}

type oauthStartRequest struct {
	Provider     string `json:"provider"`
	RedirectURI  string `json:"redirectUri"`
	ClientIDHint string `json:"clientIdHint"`
	// OwnApp is the person's choice between their own app and the server's. Without
	// it, a saved own app is used.
	OwnApp *bool `json:"useCustomProviderCredentials"`
}

type oauthStartResponse struct {
	AuthorizationURL string `json:"authorizationUrl"`
	State            string `json:"state"`
	RedirectURI      string `json:"redirectUri"`
}

type oauthExchangeRequest struct {
	Provider string `json:"provider"`
	State    string `json:"state"`
	Code     string `json:"code"`
}

type oauthRefreshRequest struct {
	Provider     string `json:"provider"`
	RefreshToken string `json:"refreshToken"`
	ClientIDHint string `json:"clientIdHint"`
}

type oauthTokenResponse struct {
	AccessToken  string `json:"accessToken"`
	RefreshToken string `json:"refreshToken,omitempty"`
	ExpiresAt    int64  `json:"expiresAt,omitempty"`
	ClientID     string `json:"clientId"`
}

type customOAuthAppRequest struct {
	ClientID     string `json:"clientId"`
	ClientSecret string `json:"clientSecret"`
}

type customOAuthAppSummary struct {
	Provider        string `json:"provider"`
	Configured      bool   `json:"configured"`
	ClientIDMask    string `json:"clientIdMask,omitempty"`
	HasClientSecret bool   `json:"hasClientSecret"`
	UpdatedAt       int64  `json:"updatedAt,omitempty"`
}

func providerOAuthSpecFor(provider string) (oauthProviderSpec, error) {
	switch provider {
	case "google":
		return oauthProviderSpec{
			AuthEndpoint: oauthEndpointFromEnv(
				"GOOGLE_OAUTH_AUTH_ENDPOINT",
				"https://accounts.google.com/o/oauth2/v2/auth",
			),
			TokenEndpoint: oauthEndpointFromEnv(
				"GOOGLE_OAUTH_TOKEN_ENDPOINT",
				"https://oauth2.googleapis.com/token",
			),
			// Access to all files is a restricted scope: Google wants a paid yearly
			// audit for it and caps an unverified app at 100 people. The server's app
			// sees only the files it makes. A person's own app needs no audit.
			Scopes:       "https://www.googleapis.com/auth/drive.file",
			OwnAppScopes: "https://www.googleapis.com/auth/drive",
			ExtraParams: map[string]string{
				"access_type": "offline",
				"prompt":      "consent",
			},
		}, nil
	case "onedrive":
		return oauthProviderSpec{
			AuthEndpoint: oauthEndpointFromEnv(
				"ONEDRIVE_OAUTH_AUTH_ENDPOINT",
				"https://login.microsoftonline.com/common/oauth2/v2.0/authorize",
			),
			TokenEndpoint: oauthEndpointFromEnv(
				"ONEDRIVE_OAUTH_TOKEN_ENDPOINT",
				"https://login.microsoftonline.com/common/oauth2/v2.0/token",
			),
			Scopes: "Files.ReadWrite offline_access User.Read",
		}, nil
	case "dropbox":
		return oauthProviderSpec{
			AuthEndpoint: oauthEndpointFromEnv(
				"DROPBOX_OAUTH_AUTH_ENDPOINT",
				"https://www.dropbox.com/oauth2/authorize",
			),
			TokenEndpoint: oauthEndpointFromEnv(
				"DROPBOX_OAUTH_TOKEN_ENDPOINT",
				"https://api.dropboxapi.com/oauth2/token",
			),
			Scopes: "account_info.read files.metadata.read files.metadata.write " +
				"files.content.read files.content.write sharing.read sharing.write",
			ExtraParams: map[string]string{
				"token_access_type":      "offline",
				"include_granted_scopes": "user",
			},
		}, nil
	default:
		return oauthProviderSpec{}, fmt.Errorf("unsupported oauth provider: %s", provider)
	}
}

func oauthEndpointFromEnv(key, fallback string) string {
	if value := strings.TrimSpace(os.Getenv(key)); value != "" {
		return value
	}
	return fallback
}

func (s *SyncServer) managedOAuthAppCredentials(provider string) (oauthAppCredentials, error) {
	switch provider {
	case "google":
		clientID := strings.TrimSpace(os.Getenv("GOOGLE_CLIENT_ID"))
		clientSecret := strings.TrimSpace(os.Getenv("GOOGLE_CLIENT_SECRET"))
		if clientID == "" {
			return oauthAppCredentials{}, errors.New("this server has no app for Google Drive; sign in with your own app")
		}
		return oauthAppCredentials{ClientID: clientID, ClientSecret: clientSecret}, nil
	case "onedrive":
		clientID := strings.TrimSpace(os.Getenv("ONEDRIVE_CLIENT_ID"))
		clientSecret := strings.TrimSpace(os.Getenv("ONEDRIVE_CLIENT_SECRET"))
		if clientID == "" {
			return oauthAppCredentials{}, errors.New("this server has no app for OneDrive; sign in with your own app")
		}
		return oauthAppCredentials{ClientID: clientID, ClientSecret: clientSecret}, nil
	case "dropbox":
		clientID := strings.TrimSpace(os.Getenv("DROPBOX_CLIENT_ID"))
		clientSecret := strings.TrimSpace(os.Getenv("DROPBOX_CLIENT_SECRET"))
		if clientID == "" {
			return oauthAppCredentials{}, errors.New("this server has no app for Dropbox; sign in with your own app")
		}
		return oauthAppCredentials{ClientID: clientID, ClientSecret: clientSecret}, nil
	default:
		return oauthAppCredentials{}, fmt.Errorf("unsupported oauth provider: %s", provider)
	}
}

// errOwnOAuthAppUnreadable means the person's own app is saved but its secret does
// not open, for example after DATA_ENCRYPTION_KEY changed.
var errOwnOAuthAppUnreadable = errors.New("your own app could not be read; enter its client ID and secret again")

// loadCustomOAuthAppCredentials reads the app the account saved for a provider. An
// error never turns into "no own app": the sign-in would then quietly use another app.
func (s *SyncServer) loadCustomOAuthAppCredentials(userID, provider string) (oauthAppCredentials, bool, error) {
	if userID == "" {
		return oauthAppCredentials{}, false, nil
	}
	var row OAuthProviderCredential
	err := s.db.Where("user_id = ? AND provider = ?", userID, provider).First(&row).Error
	if errors.Is(err, gorm.ErrRecordNotFound) {
		return oauthAppCredentials{}, false, nil
	}
	if err != nil {
		return oauthAppCredentials{}, false, errors.New("failed to read your own app")
	}

	clientID, idErr := s.decryptString(row.ClientID)
	clientSecret, secretErr := s.decryptString(row.ClientSecret)
	if idErr != nil || secretErr != nil {
		return oauthAppCredentials{}, false, errOwnOAuthAppUnreadable
	}
	if strings.TrimSpace(clientID) == "" {
		return oauthAppCredentials{}, false, nil
	}

	return oauthAppCredentials{
		ClientID:     clientID,
		ClientSecret: clientSecret,
		Own:          true,
	}, true, nil
}

// resolveOAuthAppCredentials picks the app for a storage sign-in: the account's own
// app when preferCustom is set or the client id names it, else the server's. A new
// sign-in prefers the own app. A renewal belongs to the app that made the token, so
// it goes by the client id.
func (s *SyncServer) resolveOAuthAppCredentials(
	userID, provider string,
	preferCustom bool,
	clientIDHint string,
) (oauthAppCredentials, error) {
	hint := strings.TrimSpace(clientIDHint)
	managed, managedErr := s.managedOAuthAppCredentials(provider)
	if !preferCustom && managedErr == nil && (hint == "" || hint == managed.ClientID) {
		return managed, nil
	}

	custom, hasCustom, err := s.loadCustomOAuthAppCredentials(userID, provider)
	if err != nil {
		return oauthAppCredentials{}, err
	}
	if hasCustom && (preferCustom || managedErr != nil || hint == custom.ClientID) {
		return custom, nil
	}
	return managed, managedErr
}

func randomURLSafeToken(byteCount int) (string, error) {
	bytes := make([]byte, byteCount)
	if _, err := rand.Read(bytes); err != nil {
		return "", err
	}
	return base64.RawURLEncoding.EncodeToString(bytes), nil
}

func generatePKCEPair() (string, string, error) {
	verifier, err := randomURLSafeToken(32)
	if err != nil {
		return "", "", err
	}
	sum := sha256.Sum256([]byte(verifier))
	challenge := base64.RawURLEncoding.EncodeToString(sum[:])
	return verifier, challenge, nil
}

func buildOAuthAuthorizationURL(
	provider string,
	credentials oauthAppCredentials,
	redirectURI string,
	state string,
	challenge string,
) (string, error) {
	spec, err := providerOAuthSpecFor(provider)
	if err != nil {
		return "", err
	}

	authURL, err := url.Parse(spec.AuthEndpoint)
	if err != nil {
		return "", err
	}
	params := authURL.Query()
	params.Set("client_id", credentials.ClientID)
	params.Set("response_type", "code")
	params.Set("redirect_uri", redirectURI)
	scopes := spec.Scopes
	if credentials.Own && spec.OwnAppScopes != "" {
		scopes = spec.OwnAppScopes
	}
	params.Set("scope", scopes)
	params.Set("state", state)
	params.Set("code_challenge", challenge)
	params.Set("code_challenge_method", "S256")
	for key, value := range spec.ExtraParams {
		params.Set(key, value)
	}

	authURL.RawQuery = params.Encode()
	return authURL.String(), nil
}

func decodeTokenExpiry(response map[string]any) int64 {
	rawExpiresIn, ok := response["expires_in"]
	if !ok {
		return 0
	}

	switch value := rawExpiresIn.(type) {
	case float64:
		return time.Now().Add(time.Duration(int64(value)) * time.Second).Unix()
	case int:
		return time.Now().Add(time.Duration(value) * time.Second).Unix()
	case int64:
		return time.Now().Add(time.Duration(value) * time.Second).Unix()
	case string:
		parsed, err := strconv.Atoi(strings.TrimSpace(value))
		if err != nil {
			return 0
		}
		return time.Now().Add(time.Duration(parsed) * time.Second).Unix()
	default:
		return 0
	}
}

func (s *SyncServer) exchangeOAuthToken(
	provider string,
	credentials oauthAppCredentials,
	code string,
	redirectURI string,
	codeVerifier string,
) (oauthTokenResponse, error) {
	spec, err := providerOAuthSpecFor(provider)
	if err != nil {
		return oauthTokenResponse{}, err
	}

	form := url.Values{}
	form.Set("client_id", credentials.ClientID)
	// OneDrive is registered as a public client, so Microsoft rejects a
	// client secret during the authorization-code exchange.
	if provider != "onedrive" && strings.TrimSpace(credentials.ClientSecret) != "" {
		form.Set("client_secret", credentials.ClientSecret)
	}
	form.Set("grant_type", "authorization_code")
	form.Set("code", code)
	form.Set("redirect_uri", redirectURI)
	form.Set("code_verifier", codeVerifier)

	status, body, err := postOAuthForm(spec.TokenEndpoint, form)
	if err != nil {
		return oauthTokenResponse{}, err
	}
	if status != http.StatusOK {
		return oauthTokenResponse{}, fmt.Errorf("token exchange failed (%d): %v", status, body)
	}

	accessToken, _ := body["access_token"].(string)
	refreshToken, _ := body["refresh_token"].(string)
	return oauthTokenResponse{
		AccessToken:  accessToken,
		RefreshToken: refreshToken,
		ExpiresAt:    decodeTokenExpiry(body),
		ClientID:     credentials.ClientID,
	}, nil
}

func (s *SyncServer) refreshOAuthToken(
	provider string,
	credentials oauthAppCredentials,
	refreshToken string,
) (oauthTokenResponse, error) {
	spec, err := providerOAuthSpecFor(provider)
	if err != nil {
		return oauthTokenResponse{}, err
	}

	form := url.Values{}
	form.Set("client_id", credentials.ClientID)
	if provider != "onedrive" && strings.TrimSpace(credentials.ClientSecret) != "" {
		form.Set("client_secret", credentials.ClientSecret)
	}
	form.Set("grant_type", "refresh_token")
	form.Set("refresh_token", refreshToken)

	status, body, err := postOAuthForm(spec.TokenEndpoint, form)
	if err != nil {
		return oauthTokenResponse{}, err
	}
	if status != http.StatusOK {
		return oauthTokenResponse{}, fmt.Errorf("token refresh failed (%d): %v", status, body)
	}

	accessToken, _ := body["access_token"].(string)
	nextRefreshToken, _ := body["refresh_token"].(string)
	if strings.TrimSpace(nextRefreshToken) == "" {
		nextRefreshToken = refreshToken
	}

	return oauthTokenResponse{
		AccessToken:  accessToken,
		RefreshToken: nextRefreshToken,
		ExpiresAt:    decodeTokenExpiry(body),
		ClientID:     credentials.ClientID,
	}, nil
}

const (
	oauthSessionTTL = 15 * time.Minute
	// oauthSessionsMax bounds the sign-ins in progress, which live in memory.
	oauthSessionsMax = 10000

	oauthStartLimit    = 30
	oauthExchangeLimit = 30
	// oauthRefreshLimit is higher: every cloud login of every device behind one
	// address renews about once an hour.
	oauthRefreshLimit = 120
)

// oauthHTTPClient calls the storage providers. A provider that does not answer must
// not hold the request open.
var oauthHTTPClient = &http.Client{Timeout: 30 * time.Second}

// postOAuthForm sends a token request and reads the JSON answer.
func postOAuthForm(endpoint string, form url.Values) (int, map[string]any, error) {
	response, err := oauthHTTPClient.PostForm(endpoint, form)
	if err != nil {
		return 0, nil, err
	}
	defer response.Body.Close()
	var body map[string]any
	if err := json.NewDecoder(io.LimitReader(response.Body, 1<<20)).Decode(&body); err != nil {
		return 0, nil, err
	}
	return response.StatusCode, body, nil
}

// pruneOAuthSessions removes the sign-ins nobody finished.
func (s *SyncServer) pruneOAuthSessions(now time.Time) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.pruneOAuthSessionsLocked(now)
}

func (s *SyncServer) pruneOAuthSessionsLocked(now time.Time) {
	for key, session := range s.oauthSessions {
		if now.Sub(session.CreatedAt) > oauthSessionTTL {
			delete(s.oauthSessions, key)
		}
	}
}

// oauthLimited answers 429 when this address called an OAuth route too often.
func (s *SyncServer) oauthLimited(w http.ResponseWriter, r *http.Request, route string, limit int) bool {
	if s.accountCheckRateLimit("oauth-"+route+":ip:"+accountRateKey(r), limit, time.Minute) {
		return false
	}
	accountWriteError(w, http.StatusTooManyRequests, "rate_limited", "Too many requests")
	return true
}

func maskClientID(clientID string) string {
	trimmed := strings.TrimSpace(clientID)
	if trimmed == "" {
		return ""
	}
	if len(trimmed) <= 8 {
		return trimmed
	}
	return trimmed[:4] + "..." + trimmed[len(trimmed)-4:]
}

func (s *SyncServer) handleGetCustomOAuthApp(w http.ResponseWriter, r *http.Request) {
	provider := strings.TrimSpace(r.PathValue("provider"))
	userID, _ := r.Context().Value("userID").(string)

	var row OAuthProviderCredential
	err := s.db.Where("user_id = ? AND provider = ?", userID, provider).First(&row).Error
	if errors.Is(err, gorm.ErrRecordNotFound) {
		json.NewEncoder(w).Encode(customOAuthAppSummary{Provider: provider, Configured: false})
		return
	}
	if err != nil {
		http.Error(w, `{"error":"Failed to read custom OAuth app"}`, http.StatusInternalServerError)
		return
	}

	// An app that does not open counts as not configured, so it can be saved again.
	clientID, idErr := s.decryptString(row.ClientID)
	clientSecret, secretErr := s.decryptString(row.ClientSecret)
	if idErr != nil || secretErr != nil {
		json.NewEncoder(w).Encode(customOAuthAppSummary{Provider: provider, Configured: false})
		return
	}
	json.NewEncoder(w).Encode(customOAuthAppSummary{
		Provider:        provider,
		Configured:      strings.TrimSpace(clientID) != "",
		ClientIDMask:    maskClientID(clientID),
		HasClientSecret: strings.TrimSpace(clientSecret) != "",
		UpdatedAt:       row.UpdatedAt.Unix(),
	})
}

func (s *SyncServer) handlePutCustomOAuthApp(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPut {
		http.Error(w, `{"error":"Method not allowed"}`, http.StatusMethodNotAllowed)
		return
	}

	provider := strings.TrimSpace(r.PathValue("provider"))
	userID, _ := r.Context().Value("userID").(string)

	var req customOAuthAppRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		http.Error(w, `{"error":"Invalid request"}`, http.StatusBadRequest)
		return
	}

	if strings.TrimSpace(req.ClientID) == "" {
		http.Error(w, `{"error":"clientId is required"}`, http.StatusBadRequest)
		return
	}

	encryptedClientID, err := s.encryptString(req.ClientID)
	if err != nil {
		http.Error(w, `{"error":"Failed to encrypt clientId"}`, http.StatusInternalServerError)
		return
	}
	encryptedClientSecret, err := s.encryptString(req.ClientSecret)
	if err != nil {
		http.Error(w, `{"error":"Failed to encrypt clientSecret"}`, http.StatusInternalServerError)
		return
	}

	var row OAuthProviderCredential
	result := s.db.Where("user_id = ? AND provider = ?", userID, provider).First(&row)
	if result.Error != nil && !errors.Is(result.Error, gorm.ErrRecordNotFound) {
		http.Error(w, `{"error":"Failed to save custom OAuth app"}`, http.StatusInternalServerError)
		return
	}
	if result.Error != nil {
		row = OAuthProviderCredential{
			ID:           uuid.New().String(),
			UserID:       userID,
			Provider:     provider,
			ClientID:     encryptedClientID,
			ClientSecret: encryptedClientSecret,
		}
		if err := s.db.Create(&row).Error; err != nil {
			http.Error(w, `{"error":"Failed to save custom OAuth app"}`, http.StatusInternalServerError)
			return
		}
	} else {
		updates := map[string]any{
			"client_id":     encryptedClientID,
			"client_secret": encryptedClientSecret,
		}
		if err := s.db.Model(&row).Updates(updates).Error; err != nil {
			http.Error(w, `{"error":"Failed to update custom OAuth app"}`, http.StatusInternalServerError)
			return
		}
	}

	s.logAction(userID, "save_custom_oauth_app", provider)
	json.NewEncoder(w).Encode(customOAuthAppSummary{
		Provider:        provider,
		Configured:      true,
		ClientIDMask:    maskClientID(req.ClientID),
		HasClientSecret: strings.TrimSpace(req.ClientSecret) != "",
		UpdatedAt:       time.Now().Unix(),
	})
}

func (s *SyncServer) handleDeleteCustomOAuthApp(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodDelete {
		http.Error(w, `{"error":"Method not allowed"}`, http.StatusMethodNotAllowed)
		return
	}

	provider := strings.TrimSpace(r.PathValue("provider"))
	userID, _ := r.Context().Value("userID").(string)
	if err := s.db.Where("user_id = ? AND provider = ?", userID, provider).Delete(&OAuthProviderCredential{}).Error; err != nil {
		http.Error(w, `{"error":"Failed to delete custom OAuth app"}`, http.StatusInternalServerError)
		return
	}
	s.logAction(userID, "delete_custom_oauth_app", provider)
	w.WriteHeader(http.StatusNoContent)
}

func (s *SyncServer) handleStartOAuth(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		http.Error(w, `{"error":"Method not allowed"}`, http.StatusMethodNotAllowed)
		return
	}

	if s.oauthLimited(w, r, "start", oauthStartLimit) {
		return
	}
	userID, _ := r.Context().Value("userID").(string)
	if userID == "" && r.Header.Get("Authorization") != "" {
		// The caller expects their own app. A dead session must not quietly become a
		// sign-in with the server's app.
		accountWriteError(w, http.StatusUnauthorized, "invalid_token", "Sign in to Syncter again, then connect the storage")
		return
	}
	var req oauthStartRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		http.Error(w, `{"error":"Invalid request"}`, http.StatusBadRequest)
		return
	}

	provider := strings.TrimSpace(req.Provider)
	redirectURI := strings.TrimSpace(req.RedirectURI)
	if provider == "" || redirectURI == "" {
		http.Error(w, `{"error":"provider and redirectUri are required"}`, http.StatusBadRequest)
		return
	}

	credentials, err := s.resolveOAuthAppCredentials(userID, provider, req.OwnApp == nil || *req.OwnApp, req.ClientIDHint)
	if err != nil {
		http.Error(w, fmt.Sprintf(`{"error":%q}`, err.Error()), http.StatusBadRequest)
		return
	}
	// Never fall back to the server's app: it may open less than the person expects.
	if req.OwnApp != nil && *req.OwnApp && !credentials.Own {
		accountWriteError(w, http.StatusBadRequest, "own_app_missing", "No app of your own is saved for this storage. Enter its client ID and secret.")
		return
	}

	state, err := randomURLSafeToken(16)
	if err != nil {
		http.Error(w, `{"error":"Failed to generate OAuth state"}`, http.StatusInternalServerError)
		return
	}
	verifier, challenge, err := generatePKCEPair()
	if err != nil {
		http.Error(w, `{"error":"Failed to generate PKCE challenge"}`, http.StatusInternalServerError)
		return
	}
	authorizationURL, err := buildOAuthAuthorizationURL(provider, credentials, redirectURI, state, challenge)
	if err != nil {
		http.Error(w, fmt.Sprintf(`{"error":%q}`, err.Error()), http.StatusBadRequest)
		return
	}

	s.mu.Lock()
	if len(s.oauthSessions) >= oauthSessionsMax {
		s.pruneOAuthSessionsLocked(time.Now())
	}
	if len(s.oauthSessions) >= oauthSessionsMax {
		s.mu.Unlock()
		accountWriteError(w, http.StatusServiceUnavailable, "busy", "Too many sign-ins are in progress. Try again in a few minutes.")
		return
	}
	s.oauthSessions[state] = oauthPendingSession{
		UserID:       userID,
		Provider:     provider,
		RedirectURI:  redirectURI,
		CodeVerifier: verifier,
		Credentials:  credentials,
		CreatedAt:    time.Now(),
	}
	s.mu.Unlock()

	json.NewEncoder(w).Encode(oauthStartResponse{
		AuthorizationURL: authorizationURL,
		State:            state,
		RedirectURI:      redirectURI,
	})
}

func (s *SyncServer) handleExchangeOAuth(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		http.Error(w, `{"error":"Method not allowed"}`, http.StatusMethodNotAllowed)
		return
	}

	if s.oauthLimited(w, r, "exchange", oauthExchangeLimit) {
		return
	}
	userID, _ := r.Context().Value("userID").(string)
	var req oauthExchangeRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		http.Error(w, `{"error":"Invalid request"}`, http.StatusBadRequest)
		return
	}

	state := strings.TrimSpace(req.State)
	provider := strings.TrimSpace(req.Provider)
	code := strings.TrimSpace(req.Code)
	if state == "" || provider == "" || code == "" {
		http.Error(w, `{"error":"provider, state, and code are required"}`, http.StatusBadRequest)
		return
	}

	s.mu.Lock()
	session, ok := s.oauthSessions[state]
	delete(s.oauthSessions, state)
	s.mu.Unlock()

	if !ok || time.Since(session.CreatedAt) > oauthSessionTTL || session.Provider != provider ||
		(userID != "" && session.UserID != "" && session.UserID != userID) {
		http.Error(w, `{"error":"OAuth session not found or expired"}`, http.StatusBadRequest)
		return
	}

	tokens, err := s.exchangeOAuthToken(
		provider,
		session.Credentials,
		code,
		session.RedirectURI,
		session.CodeVerifier,
	)
	if err != nil {
		http.Error(w, fmt.Sprintf(`{"error":%q}`, err.Error()), http.StatusBadGateway)
		return
	}

	json.NewEncoder(w).Encode(tokens)
}

func (s *SyncServer) handleRefreshOAuth(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		http.Error(w, `{"error":"Method not allowed"}`, http.StatusMethodNotAllowed)
		return
	}

	if s.oauthLimited(w, r, "refresh", oauthRefreshLimit) {
		return
	}
	userID, _ := r.Context().Value("userID").(string)
	var req oauthRefreshRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		http.Error(w, `{"error":"Invalid request"}`, http.StatusBadRequest)
		return
	}

	provider := strings.TrimSpace(req.Provider)
	refreshToken := strings.TrimSpace(req.RefreshToken)
	if provider == "" || refreshToken == "" {
		http.Error(w, `{"error":"provider and refreshToken are required"}`, http.StatusBadRequest)
		return
	}

	credentials, err := s.resolveOAuthAppCredentials(userID, provider, false, req.ClientIDHint)
	hint := strings.TrimSpace(req.ClientIDHint)
	if userID == "" && r.Header.Get("Authorization") != "" && hint != "" && hint != credentials.ClientID {
		// The token belongs to the person's own app, and the session that would find it
		// has ended. The provider would refuse the server's app for good.
		accountWriteError(w, http.StatusUnauthorized, "invalid_token", "Sign in to Syncter again to renew this storage sign-in")
		return
	}
	if err != nil {
		http.Error(w, fmt.Sprintf(`{"error":%q}`, err.Error()), http.StatusBadRequest)
		return
	}

	tokens, err := s.refreshOAuthToken(provider, credentials, refreshToken)
	if err != nil {
		http.Error(w, fmt.Sprintf(`{"error":%q}`, err.Error()), http.StatusBadGateway)
		return
	}

	json.NewEncoder(w).Encode(tokens)
}
