package main

import (
	"encoding/base64"
	"encoding/json"
	"fmt"
	"net/http"
	"net/url"
	"os"
	"strconv"
	"strings"
	"time"

	"crypto/rand"
	"crypto/sha256"

	"github.com/google/uuid"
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
	ExtraParams   map[string]string
}

type oauthStartRequest struct {
	Provider                     string `json:"provider"`
	RedirectURI                  string `json:"redirectUri"`
	UseCustomProviderCredentials bool   `json:"useCustomProviderCredentials"`
	ClientIDHint                 string `json:"clientIdHint"`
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

type mirroredRepositoryMetadata struct {
	RepositoryName     string `json:"repositoryName"`
	RepositoryPath     string `json:"repositoryPath"`
	RepositoryType     string `json:"repositoryType"`
	RepositoryPassword string `json:"repositoryPassword"`
}

func encodeMirroredRepositoryMetadata(meta mirroredRepositoryMetadata) (string, error) {
	bytes, err := json.Marshal(meta)
	if err != nil {
		return "", err
	}
	return string(bytes), nil
}

func decodeMirroredRepositoryMetadata(raw string) mirroredRepositoryMetadata {
	if strings.TrimSpace(raw) == "" {
		return mirroredRepositoryMetadata{}
	}
	var meta mirroredRepositoryMetadata
	if err := json.Unmarshal([]byte(raw), &meta); err != nil {
		return mirroredRepositoryMetadata{}
	}
	return meta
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
			Scopes: "https://www.googleapis.com/auth/drive",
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
			return oauthAppCredentials{}, fmt.Errorf("server-managed Google OAuth is not configured")
		}
		return oauthAppCredentials{ClientID: clientID, ClientSecret: clientSecret}, nil
	case "onedrive":
		clientID := strings.TrimSpace(os.Getenv("ONEDRIVE_CLIENT_ID"))
		clientSecret := strings.TrimSpace(os.Getenv("ONEDRIVE_CLIENT_SECRET"))
		if clientID == "" {
			return oauthAppCredentials{}, fmt.Errorf("server-managed OneDrive OAuth is not configured")
		}
		return oauthAppCredentials{ClientID: clientID, ClientSecret: clientSecret}, nil
	case "dropbox":
		clientID := strings.TrimSpace(os.Getenv("DROPBOX_CLIENT_ID"))
		clientSecret := strings.TrimSpace(os.Getenv("DROPBOX_CLIENT_SECRET"))
		if clientID == "" {
			return oauthAppCredentials{}, fmt.Errorf("server-managed Dropbox OAuth is not configured")
		}
		return oauthAppCredentials{ClientID: clientID, ClientSecret: clientSecret}, nil
	default:
		return oauthAppCredentials{}, fmt.Errorf("unsupported oauth provider: %s", provider)
	}
}

func (s *SyncServer) loadCustomOAuthAppCredentials(userID, provider string) (oauthAppCredentials, bool, error) {
	var row OAuthProviderCredential
	if err := s.db.Where("user_id = ? AND provider = ?", userID, provider).First(&row).Error; err != nil {
		return oauthAppCredentials{}, false, nil
	}

	clientID := s.decryptStoredString(row.ClientID)
	clientSecret := s.decryptStoredString(row.ClientSecret)
	if strings.TrimSpace(clientID) == "" {
		return oauthAppCredentials{}, false, nil
	}

	return oauthAppCredentials{
		ClientID:     clientID,
		ClientSecret: clientSecret,
	}, true, nil
}

func (s *SyncServer) resolveOAuthAppCredentials(
	userID, provider string,
	preferCustom bool,
	clientIDHint string,
) (oauthAppCredentials, error) {
	custom, hasCustom, err := s.loadCustomOAuthAppCredentials(userID, provider)
	if err != nil {
		return oauthAppCredentials{}, err
	}

	if hasCustom {
		trimmedHint := strings.TrimSpace(clientIDHint)
		if preferCustom || (trimmedHint != "" && trimmedHint == custom.ClientID) {
			return custom, nil
		}
	}

	managed, managedErr := s.managedOAuthAppCredentials(provider)
	if managedErr == nil {
		return managed, nil
	}

	if hasCustom {
		return custom, nil
	}

	return oauthAppCredentials{}, managedErr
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
	params.Set("scope", spec.Scopes)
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

	response, err := http.PostForm(spec.TokenEndpoint, form)
	if err != nil {
		return oauthTokenResponse{}, err
	}
	defer response.Body.Close()

	var body map[string]any
	if err := json.NewDecoder(response.Body).Decode(&body); err != nil {
		return oauthTokenResponse{}, err
	}

	if response.StatusCode != http.StatusOK {
		return oauthTokenResponse{}, fmt.Errorf("token exchange failed (%d): %v", response.StatusCode, body)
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

	response, err := http.PostForm(spec.TokenEndpoint, form)
	if err != nil {
		return oauthTokenResponse{}, err
	}
	defer response.Body.Close()

	var body map[string]any
	if err := json.NewDecoder(response.Body).Decode(&body); err != nil {
		return oauthTokenResponse{}, err
	}

	if response.StatusCode != http.StatusOK {
		return oauthTokenResponse{}, fmt.Errorf("token refresh failed (%d): %v", response.StatusCode, body)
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

func (s *SyncServer) cleanupExpiredOAuthSessionsLocked() {
	now := time.Now()
	for key, session := range s.oauthSessions {
		if now.Sub(session.CreatedAt) > 15*time.Minute {
			delete(s.oauthSessions, key)
		}
	}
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
	if err := s.db.Where("user_id = ? AND provider = ?", userID, provider).First(&row).Error; err != nil {
		json.NewEncoder(w).Encode(customOAuthAppSummary{Provider: provider, Configured: false})
		return
	}

	clientID := s.decryptStoredString(row.ClientID)
	clientSecret := s.decryptStoredString(row.ClientSecret)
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

	s.logAction(userID, r.RemoteAddr, "save_custom_oauth_app", provider)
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
	s.logAction(userID, r.RemoteAddr, "delete_custom_oauth_app", provider)
	w.WriteHeader(http.StatusNoContent)
}

func (s *SyncServer) handleStartOAuth(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		http.Error(w, `{"error":"Method not allowed"}`, http.StatusMethodNotAllowed)
		return
	}

	userID, _ := r.Context().Value("userID").(string)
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

	credentials, err := s.resolveOAuthAppCredentials(
		userID,
		provider,
		req.UseCustomProviderCredentials,
		req.ClientIDHint,
	)
	if err != nil {
		http.Error(w, fmt.Sprintf(`{"error":%q}`, err.Error()), http.StatusBadRequest)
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
	s.cleanupExpiredOAuthSessionsLocked()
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
	s.cleanupExpiredOAuthSessionsLocked()
	session, ok := s.oauthSessions[state]
	if ok {
		delete(s.oauthSessions, state)
	}
	s.mu.Unlock()

	if !ok || session.Provider != provider || (userID != "" && session.UserID != userID) {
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
