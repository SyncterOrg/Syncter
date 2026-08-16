// Package oauthmock implements a deterministic OAuth 2.0 authorization-code
// provider for end-to-end tests. It performs real redirects, one-time codes,
// PKCE S256 verification, refresh-token rotation, and denial responses.
package oauthmock

import (
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"html/template"
	"net/http"
	"net/url"
	"strings"
	"sync"
	"time"
)

type authorizationCode struct {
	clientID      string
	redirectURI   string
	codeChallenge string
	expiresAt     time.Time
}

type accessTokenRecord struct {
	clientID  string
	expiresAt time.Time
}

type mockFolder struct {
	ID   string
	Name string
	Path string
}

type authorizationRequest struct {
	clientID      string
	redirectURI   string
	codeChallenge string
	method        string
}

type Server struct {
	mu            sync.Mutex
	codes         map[string]authorizationCode
	authorize     map[string]authorizationRequest
	refreshTokens map[string]string
	accessTokens  map[string]accessTokenRecord
	folders       map[string][]mockFolder
	now           func() time.Time
}

func NewServer() *Server {
	return &Server{
		codes:         make(map[string]authorizationCode),
		authorize:     make(map[string]authorizationRequest),
		refreshTokens: make(map[string]string),
		accessTokens:  make(map[string]accessTokenRecord),
		folders: map[string][]mockFolder{
			"google": {
				{ID: "folder-documents", Name: "Documents", Path: "Documents"},
				{ID: "folder-photos", Name: "Photos", Path: "Photos"},
			},
			"onedrive": {
				{ID: "folder-documents", Name: "Documents", Path: "Documents"},
				{ID: "folder-photos", Name: "Photos", Path: "Photos"},
			},
			"dropbox": {
				{ID: "/Documents", Name: "Documents", Path: "/Documents"},
				{ID: "/Photos", Name: "Photos", Path: "/Photos"},
			},
		},
		now: time.Now,
	}
}

func (s *Server) Handler() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /health", func(w http.ResponseWriter, _ *http.Request) {
		w.WriteHeader(http.StatusNoContent)
	})
	mux.HandleFunc("GET /oauth/authorize", s.handleAuthorize)
	mux.HandleFunc("POST /oauth/decision", s.handleDecision)
	mux.HandleFunc("POST /oauth/token", s.handleToken)
	mux.HandleFunc("GET /v1.0/me/drive", s.authorizedJSON("onedrive", map[string]any{
		"id":        "mock-onedrive-id",
		"driveType": "personal",
	}))
	mux.HandleFunc("GET /v1.0/me/drive/root/children", s.handleOneDriveListFolders)
	mux.HandleFunc("POST /v1.0/me/drive/root/children", s.handleOneDriveCreateFolder)
	mux.HandleFunc("POST /v1.0/me/drive/items/{parentID}/children", s.handleOneDriveCreateFolder)
	mux.HandleFunc("GET /drive/v3/files", s.handleGoogleListFolders)
	mux.HandleFunc("POST /drive/v3/files", s.handleGoogleCreateFolder)
	mux.HandleFunc("POST /2/files/list_folder", s.handleDropboxListFolders)
	mux.HandleFunc("POST /2/files/create_folder_v2", s.handleDropboxCreateFolder)
	return mux
}

var consentTemplate = template.Must(template.New("consent").Parse(`<!doctype html>
<html lang="en"><head><meta name="viewport" content="width=device-width"><title>Syncter OAuth test provider</title></head>
<body><main><h1>Authorize Syncter test access</h1>
<p>Signed in as test-user@syncter.invalid</p><p id="scope">Requested scope: {{.Scope}}</p>
<form method="post" action="/oauth/decision">
{{range $key, $values := .Fields}}{{range $values}}<input type="hidden" name="{{$key}}" value="{{.}}">{{end}}{{end}}
<button type="submit" name="decision" value="approve">Authorize</button>
<button type="submit" name="decision" value="deny">Deny</button>
</form></main></body></html>`))

func (s *Server) handleAuthorize(w http.ResponseWriter, r *http.Request) {
	query := r.URL.Query()
	if query.Get("response_type") != "code" ||
		query.Get("client_id") == "" ||
		query.Get("redirect_uri") == "" ||
		query.Get("state") == "" ||
		query.Get("code_challenge") == "" ||
		query.Get("code_challenge_method") != "S256" {
		http.Error(w, "invalid authorization request", http.StatusBadRequest)
		return
	}
	s.mu.Lock()
	s.authorize[query.Get("state")] = authorizationRequest{
		clientID:      query.Get("client_id"),
		redirectURI:   query.Get("redirect_uri"),
		codeChallenge: query.Get("code_challenge"),
		method:        query.Get("code_challenge_method"),
	}
	s.mu.Unlock()
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	if err := consentTemplate.Execute(w, map[string]any{
		"Scope":  query.Get("scope"),
		"Fields": query,
	}); err != nil {
		http.Error(w, err.Error(), http.StatusInternalServerError)
	}
}

func (s *Server) handleDecision(w http.ResponseWriter, r *http.Request) {
	if err := r.ParseForm(); err != nil {
		http.Error(w, "invalid form", http.StatusBadRequest)
		return
	}
	state := r.Form.Get("state")
	s.mu.Lock()
	authorization, ok := s.authorize[state]
	if ok {
		delete(s.authorize, state)
	}
	s.mu.Unlock()
	if !ok || authorization.clientID != r.Form.Get("client_id") ||
		authorization.redirectURI != r.Form.Get("redirect_uri") ||
		authorization.codeChallenge != r.Form.Get("code_challenge") ||
		authorization.method != r.Form.Get("code_challenge_method") {
		http.Error(w, "authorization request is missing or was modified", http.StatusBadRequest)
		return
	}
	decision := r.Form.Get("decision")
	if decision != "approve" && decision != "deny" {
		http.Error(w, "decision must be approve or deny", http.StatusBadRequest)
		return
	}
	redirectURI, err := url.Parse(r.Form.Get("redirect_uri"))
	if err != nil || !redirectURI.IsAbs() {
		http.Error(w, "invalid redirect_uri", http.StatusBadRequest)
		return
	}
	query := redirectURI.Query()
	query.Set("state", state)
	if decision == "deny" {
		query.Set("error", "access_denied")
		query.Set("error_description", "The test user denied access")
	} else {
		code := randomToken("code")
		s.mu.Lock()
		s.codes[code] = authorizationCode{
			clientID:      r.Form.Get("client_id"),
			redirectURI:   r.Form.Get("redirect_uri"),
			codeChallenge: r.Form.Get("code_challenge"),
			expiresAt:     s.now().Add(90 * time.Second),
		}
		s.mu.Unlock()
		query.Set("code", code)
	}
	redirectURI.RawQuery = query.Encode()
	http.Redirect(w, r, redirectURI.String(), http.StatusFound)
}

func (s *Server) handleToken(w http.ResponseWriter, r *http.Request) {
	if err := r.ParseForm(); err != nil {
		writeOAuthError(w, http.StatusBadRequest, "invalid_request", "invalid form body")
		return
	}
	switch r.Form.Get("grant_type") {
	case "authorization_code":
		s.exchangeCode(w, r.Form)
	case "refresh_token":
		s.refresh(w, r.Form)
	default:
		writeOAuthError(w, http.StatusBadRequest, "unsupported_grant_type", "unsupported grant_type")
	}
}

func (s *Server) exchangeCode(w http.ResponseWriter, form url.Values) {
	code := form.Get("code")
	s.mu.Lock()
	record, ok := s.codes[code]
	if ok {
		delete(s.codes, code)
	}
	s.mu.Unlock()
	if !ok || s.now().After(record.expiresAt) {
		writeOAuthError(w, http.StatusBadRequest, "invalid_grant", "code is invalid, expired, or already used")
		return
	}
	challenge := sha256.Sum256([]byte(form.Get("code_verifier")))
	encodedChallenge := base64.RawURLEncoding.EncodeToString(challenge[:])
	if encodedChallenge != record.codeChallenge ||
		form.Get("client_id") != record.clientID ||
		form.Get("redirect_uri") != record.redirectURI {
		writeOAuthError(w, http.StatusBadRequest, "invalid_grant", "PKCE or client binding validation failed")
		return
	}

	refreshToken := randomToken("refresh")
	accessToken := s.issueAccessToken(record.clientID)
	s.mu.Lock()
	s.refreshTokens[refreshToken] = record.clientID
	s.mu.Unlock()
	writeJSON(w, http.StatusOK, map[string]any{
		"access_token":  accessToken,
		"refresh_token": refreshToken,
		"token_type":    "Bearer",
		"expires_in":    3600,
		"scope":         "files.readwrite offline_access",
	})
}

func (s *Server) refresh(w http.ResponseWriter, form url.Values) {
	oldToken := form.Get("refresh_token")
	s.mu.Lock()
	clientID, ok := s.refreshTokens[oldToken]
	if ok && form.Get("client_id") == clientID {
		delete(s.refreshTokens, oldToken)
	}
	s.mu.Unlock()
	if !ok || form.Get("client_id") != clientID {
		writeOAuthError(w, http.StatusBadRequest, "invalid_grant", "refresh token is invalid or rotated")
		return
	}
	nextRefreshToken := randomToken("refresh")
	accessToken := s.issueAccessToken(clientID)
	s.mu.Lock()
	s.refreshTokens[nextRefreshToken] = clientID
	s.mu.Unlock()
	writeJSON(w, http.StatusOK, map[string]any{
		"access_token":  accessToken,
		"refresh_token": nextRefreshToken,
		"token_type":    "Bearer",
		"expires_in":    3600,
	})
}

func (s *Server) authorizedJSON(provider string, value any) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if !s.validBearerFor(provider, r) {
			writeJSON(w, http.StatusUnauthorized, map[string]string{"error": "invalid_token"})
			return
		}
		writeJSON(w, http.StatusOK, value)
	}
}

func (s *Server) handleOneDriveCreateFolder(w http.ResponseWriter, r *http.Request) {
	if !s.validBearerFor("onedrive", r) {
		writeJSON(w, http.StatusUnauthorized, map[string]string{"error": "invalid_token"})
		return
	}
	var body struct {
		Name string `json:"name"`
	}
	if err := json.NewDecoder(r.Body).Decode(&body); err != nil || strings.TrimSpace(body.Name) == "" {
		writeJSON(w, http.StatusBadRequest, map[string]string{"error": "invalid_request"})
		return
	}
	folder := s.addFolder("onedrive", body.Name, body.Name)
	writeJSON(w, http.StatusCreated, map[string]any{
		"id":     folder.ID,
		"name":   folder.Name,
		"folder": map[string]any{},
	})
}

func (s *Server) handleOneDriveListFolders(w http.ResponseWriter, r *http.Request) {
	if !s.validBearerFor("onedrive", r) {
		writeJSON(w, http.StatusUnauthorized, map[string]string{"error": "invalid_token"})
		return
	}
	folders := s.snapshotFolders("onedrive")
	items := make([]map[string]any, 0, len(folders))
	for _, folder := range folders {
		items = append(items, map[string]any{
			"id": folder.ID, "name": folder.Name, "folder": map[string]any{},
		})
	}
	writeJSON(w, http.StatusOK, map[string]any{"value": items})
}

func (s *Server) handleGoogleListFolders(w http.ResponseWriter, r *http.Request) {
	if !s.validBearerFor("google", r) {
		writeJSON(w, http.StatusUnauthorized, map[string]string{"error": "invalid_token"})
		return
	}
	folders := s.snapshotFolders("google")
	items := make([]map[string]string, 0, len(folders))
	for _, folder := range folders {
		items = append(items, map[string]string{"id": folder.ID, "name": folder.Name})
	}
	writeJSON(w, http.StatusOK, map[string]any{"files": items})
}

func (s *Server) handleGoogleCreateFolder(w http.ResponseWriter, r *http.Request) {
	if !s.validBearerFor("google", r) {
		writeJSON(w, http.StatusUnauthorized, map[string]string{"error": "invalid_token"})
		return
	}
	var body struct {
		Name string `json:"name"`
	}
	if err := json.NewDecoder(r.Body).Decode(&body); err != nil || strings.TrimSpace(body.Name) == "" {
		writeJSON(w, http.StatusBadRequest, map[string]string{"error": "invalid_request"})
		return
	}
	folder := s.addFolder("google", body.Name, body.Name)
	writeJSON(w, http.StatusOK, map[string]string{"id": folder.ID, "name": folder.Name})
}

func (s *Server) handleDropboxListFolders(w http.ResponseWriter, r *http.Request) {
	if !s.validBearerFor("dropbox", r) {
		writeJSON(w, http.StatusUnauthorized, map[string]string{"error": "invalid_token"})
		return
	}
	folders := s.snapshotFolders("dropbox")
	entries := make([]map[string]string, 0, len(folders))
	for _, folder := range folders {
		entries = append(entries, map[string]string{
			".tag": "folder", "name": folder.Name, "path_display": folder.Path,
		})
	}
	writeJSON(w, http.StatusOK, map[string]any{"entries": entries})
}

func (s *Server) handleDropboxCreateFolder(w http.ResponseWriter, r *http.Request) {
	if !s.validBearerFor("dropbox", r) {
		writeJSON(w, http.StatusUnauthorized, map[string]string{"error": "invalid_token"})
		return
	}
	var body struct {
		Path string `json:"path"`
	}
	if err := json.NewDecoder(r.Body).Decode(&body); err != nil || strings.TrimSpace(body.Path) == "" {
		writeJSON(w, http.StatusBadRequest, map[string]string{"error": "invalid_request"})
		return
	}
	parts := strings.Split(strings.Trim(body.Path, "/"), "/")
	name := parts[len(parts)-1]
	folder := s.addFolder("dropbox", name, body.Path)
	writeJSON(w, http.StatusOK, map[string]any{
		"metadata": map[string]string{
			"id": folder.ID, "name": folder.Name, "path_display": folder.Path,
		},
	})
}

func (s *Server) addFolder(provider, name, path string) mockFolder {
	folder := mockFolder{ID: randomToken("folder"), Name: name, Path: path}
	if provider == "dropbox" {
		folder.ID = path
	}
	s.mu.Lock()
	s.folders[provider] = append(s.folders[provider], folder)
	s.mu.Unlock()
	return folder
}

func (s *Server) snapshotFolders(provider string) []mockFolder {
	s.mu.Lock()
	defer s.mu.Unlock()
	return append([]mockFolder(nil), s.folders[provider]...)
}

func (s *Server) issueAccessToken(clientID string) string {
	token := randomToken("access")
	s.mu.Lock()
	s.accessTokens[token] = accessTokenRecord{
		clientID:  clientID,
		expiresAt: s.now().Add(time.Hour),
	}
	s.mu.Unlock()
	return token
}

func (s *Server) validBearerFor(provider string, r *http.Request) bool {
	header := strings.TrimSpace(r.Header.Get("Authorization"))
	if !strings.HasPrefix(header, "Bearer ") {
		return false
	}
	token := strings.TrimSpace(strings.TrimPrefix(header, "Bearer "))
	if token == "" {
		return false
	}
	s.mu.Lock()
	record, ok := s.accessTokens[token]
	s.mu.Unlock()
	return ok && mockProviderForClientID(record.clientID) == provider &&
		!s.now().After(record.expiresAt)
}

func mockProviderForClientID(clientID string) string {
	switch strings.TrimSpace(clientID) {
	case "syncter-google-test-client":
		return "google"
	case "syncter-onedrive-test-client":
		return "onedrive"
	case "syncter-dropbox-test-client":
		return "dropbox"
	default:
		return ""
	}
}

func randomToken(prefix string) string {
	data := make([]byte, 18)
	if _, err := rand.Read(data); err != nil {
		panic(fmt.Sprintf("oauth mock random source failed: %v", err))
	}
	return prefix + "_" + base64.RawURLEncoding.EncodeToString(data)
}

func writeOAuthError(w http.ResponseWriter, status int, code, description string) {
	writeJSON(w, status, map[string]string{
		"error":             strings.TrimSpace(code),
		"error_description": strings.TrimSpace(description),
	})
}

func writeJSON(w http.ResponseWriter, status int, value any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(value)
}
