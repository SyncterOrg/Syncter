package main

import (
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"os"
	"strings"
	"time"

	"crypto/rand"
	"crypto/sha256"

	"github.com/SyncterOrg/Syncter/go/internal/storageauth"
)

type oauthPendingSession struct {
	UserID       string
	Provider     string
	RedirectURI  string
	CodeVerifier string
	FinishKey    string
	Credentials  storageauth.App
	CreatedAt    time.Time
}

type oauthStartRequest struct {
	Provider    string `json:"provider"`
	RedirectURI string `json:"redirectUri"`
	// FinishKey is a random secret of the app that starts. Another app on the phone can
	// catch the callback link, but only the holder of this key can finish the sign-in.
	FinishKey string `json:"finishKey"`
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
	// FinishKey repeats the key of the start. Empty when the start sent none, as older
	// apps do.
	FinishKey string `json:"finishKey"`
}

type oauthRefreshRequest struct {
	Provider     string `json:"provider"`
	RefreshToken string `json:"refreshToken"`
}

// managedOAuthAppCredentials returns the server's own app at a provider. A person's own
// app never comes here: their devices sign in with it themselves.
func (s *SyncServer) managedOAuthAppCredentials(provider string) (storageauth.App, error) {
	switch provider {
	case "google":
		clientID := strings.TrimSpace(os.Getenv("GOOGLE_CLIENT_ID"))
		clientSecret := strings.TrimSpace(os.Getenv("GOOGLE_CLIENT_SECRET"))
		if clientID == "" {
			return storageauth.App{}, errors.New("this server has no app for Google Drive; sign in with your own app")
		}
		return storageauth.App{ClientID: clientID, ClientSecret: clientSecret}, nil
	case "onedrive":
		clientID := strings.TrimSpace(os.Getenv("ONEDRIVE_CLIENT_ID"))
		clientSecret := strings.TrimSpace(os.Getenv("ONEDRIVE_CLIENT_SECRET"))
		if clientID == "" {
			return storageauth.App{}, errors.New("this server has no app for OneDrive; sign in with your own app")
		}
		return storageauth.App{ClientID: clientID, ClientSecret: clientSecret}, nil
	case "dropbox":
		clientID := strings.TrimSpace(os.Getenv("DROPBOX_CLIENT_ID"))
		clientSecret := strings.TrimSpace(os.Getenv("DROPBOX_CLIENT_SECRET"))
		if clientID == "" {
			return storageauth.App{}, errors.New("this server has no app for Dropbox; sign in with your own app")
		}
		return storageauth.App{ClientID: clientID, ClientSecret: clientSecret}, nil
	default:
		return storageauth.App{}, fmt.Errorf("unsupported oauth provider: %s", provider)
	}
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

func (s *SyncServer) handleStartOAuth(w http.ResponseWriter, r *http.Request) {
	if s.oauthLimited(w, r, "start", oauthStartLimit) {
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

	credentials, err := s.managedOAuthAppCredentials(provider)
	if err != nil {
		http.Error(w, fmt.Sprintf(`{"error":%q}`, err.Error()), http.StatusBadRequest)
		return
	}
	started, err := storageauth.Start(provider, credentials, redirectURI)
	if err != nil {
		http.Error(w, `{"error":"Failed to start the sign-in"}`, http.StatusInternalServerError)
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
	s.oauthSessions[started.State] = oauthPendingSession{
		UserID:       userID,
		Provider:     provider,
		RedirectURI:  redirectURI,
		CodeVerifier: started.Verifier,
		FinishKey:    req.FinishKey,
		Credentials:  credentials,
		CreatedAt:    time.Now(),
	}
	s.mu.Unlock()

	json.NewEncoder(w).Encode(oauthStartResponse{
		AuthorizationURL: started.AuthorizationURL,
		State:            started.State,
		RedirectURI:      redirectURI,
	})
}

func (s *SyncServer) handleExchangeOAuth(w http.ResponseWriter, r *http.Request) {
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
		(userID != "" && session.UserID != "" && session.UserID != userID) ||
		!accountSecretsEqual(session.FinishKey, req.FinishKey) {
		http.Error(w, `{"error":"OAuth session not found or expired"}`, http.StatusBadRequest)
		return
	}

	tokens, err := storageauth.Exchange(
		r.Context(),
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
	if s.oauthLimited(w, r, "refresh", oauthRefreshLimit) {
		return
	}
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

	credentials, err := s.managedOAuthAppCredentials(provider)
	if err != nil {
		http.Error(w, fmt.Sprintf(`{"error":%q}`, err.Error()), http.StatusBadRequest)
		return
	}

	tokens, err := storageauth.Renew(r.Context(), provider, credentials, refreshToken)
	if err != nil {
		http.Error(w, fmt.Sprintf(`{"error":%q}`, err.Error()), http.StatusBadGateway)
		return
	}

	json.NewEncoder(w).Encode(tokens)
}
