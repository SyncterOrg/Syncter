package main

import (
	"context"
	"encoding/json"
	"fmt"
	"log"
	"net/http"
	"os"
	"sync"
	"time"

	"github.com/golang-jwt/jwt/v4"
	"github.com/google/uuid"
	"golang.org/x/crypto/bcrypt"
	"gorm.io/driver/sqlite"
	"gorm.io/gorm"
)

// ============================================================================
// MODELS
// ============================================================================

type User struct {
	ID         string     `gorm:"primaryKey" json:"id"`
	Email      string     `gorm:"uniqueIndex" json:"email"`
	Password   string     `json:"-"` // Never exposed
	CreatedAt  time.Time  `json:"created_at"`
	UpdatedAt  time.Time  `json:"updated_at"`
	LastSyncAt *time.Time `json:"last_sync_at"`
}

type RepositoryData struct {
	ID                 string    `gorm:"primaryKey" json:"id"`
	UserID             string    `gorm:"index" json:"-"`
	RepositoryID       string    `json:"repository_id"`
	ProviderID         string    `json:"provider_id"`
	Provider           string    `json:"provider"`      // Google, Dropbox, etc.
	OAuthToken         string    `json:"-"`             // Encrypted
	RefreshToken       string    `json:"-"`             // Encrypted
	RcloneConfig       string    `json:"-"`             // Encrypted Rclone config
	BackupConfig       string    `json:"backup_config"` // JSON
	RepositoryMeta     string    `json:"-"`
	Version            int       `gorm:"default:1" json:"version"`
	LastWriterDeviceID string    `json:"last_writer_device_id"`
	CreatedAt          time.Time `json:"created_at"`
	UpdatedAt          time.Time `json:"updated_at"`
	User               User      `gorm:"foreignKey:UserID"`
}

type UserSettings struct {
	ID               string    `gorm:"primaryKey" json:"id"`
	UserID           string    `gorm:"uniqueIndex" json:"-"`
	Theme            string    `json:"theme"`    // light/dark
	Language         string    `json:"language"` // en/es/etc
	AutoBackup       bool      `json:"auto_backup"`
	BackupInterval   int       `json:"backup_interval"` // minutes
	CompressionLevel string    `json:"compression_level"`
	NotificationsOn  bool      `json:"notifications_on"`
	BiometricEnabled bool      `json:"biometric_enabled"`
	CreatedAt        time.Time `json:"created_at"`
	UpdatedAt        time.Time `json:"updated_at"`
	User             User      `gorm:"foreignKey:UserID"`
}

type AccessLog struct {
	ID        string    `gorm:"primaryKey" json:"id"`
	UserID    string    `gorm:"index" json:"-"`
	Action    string    `json:"action"` // login, sync, backup, etc.
	IP        string    `json:"ip"`
	Details   string    `json:"details"`
	CreatedAt time.Time `json:"created_at"`
	User      User      `gorm:"foreignKey:UserID"`
}

// ============================================================================
// JWT CLAIMS
// ============================================================================

type Claims struct {
	UserID string `json:"user_id"`
	Email  string `json:"email"`
	jwt.RegisteredClaims
}

// ============================================================================
// REQUEST/RESPONSE TYPES
// ============================================================================

type SignupRequest struct {
	Email    string `json:"email"`
	Password string `json:"password"`
}

type LoginRequest struct {
	Email    string `json:"email"`
	Password string `json:"password"`
}

type AuthResponse struct {
	Token     string `json:"token"`
	UserID    string `json:"user_id"`
	Email     string `json:"email"`
	ExpiresAt int64  `json:"expires_at"`
}

type SyncRequest struct {
	Repositories []RepositoryData `json:"repositories"`
	Settings     UserSettings     `json:"settings"`
	Timestamp    int64            `json:"timestamp"`
}

type SyncResponse struct {
	Success bool        `json:"success"`
	Message string      `json:"message"`
	Data    interface{} `json:"data,omitempty"`
}

// ============================================================================
// SERVER
// ============================================================================

type SyncServer struct {
	db                *gorm.DB
	jwtSecret         string
	dataEncryptionKey []byte
	rateLimiter       map[string]*RateLimiter
	oauthSessions     map[string]oauthPendingSession
	mu                sync.RWMutex
}

type RateLimiter struct {
	requests []time.Time
}

// ============================================================================
// MAIN
// ============================================================================

func main() {
	// Initialize database
	db, err := gorm.Open(sqlite.Open("sync.db"), &gorm.Config{})
	if err != nil {
		log.Fatalf("Failed to connect to database: %v", err)
	}

	// Auto-migrate tables
	db.AutoMigrate(&User{}, &RepositoryData{}, &UserSettings{}, &AccessLog{}, &OAuthProviderCredential{}, &SyncDocument{})

	// Create server
	server := &SyncServer{
		db:            db,
		jwtSecret:     os.Getenv("JWT_SECRET"),
		rateLimiter:   make(map[string]*RateLimiter),
		oauthSessions: make(map[string]oauthPendingSession),
	}

	if server.jwtSecret == "" {
		server.jwtSecret = "your-secret-key-change-in-production"
	}
	server.initDataEncryptionKey(os.Getenv("DATA_ENCRYPTION_KEY"))

	// Setup routes
	mux := http.NewServeMux()

	// Auth endpoints
	mux.HandleFunc("POST /api/v1/auth/signup", server.corsMiddleware(server.handleSignup))
	mux.HandleFunc("POST /api/v1/auth/login", server.corsMiddleware(server.handleLogin))
	mux.HandleFunc("POST /api/v1/auth/refresh", server.corsMiddleware(server.requireAuth(server.handleRefresh)))
	mux.HandleFunc("POST /api/v1/oauth/start", server.corsMiddleware(server.requireAuth(server.handleStartOAuth)))
	mux.HandleFunc("POST /api/v1/oauth/exchange", server.corsMiddleware(server.requireAuth(server.handleExchangeOAuth)))
	mux.HandleFunc("POST /api/v1/oauth/refresh", server.corsMiddleware(server.requireAuth(server.handleRefreshOAuth)))
	mux.HandleFunc("GET /api/v1/oauth/providers/{provider}/custom-app", server.corsMiddleware(server.requireAuth(server.handleGetCustomOAuthApp)))
	mux.HandleFunc("PUT /api/v1/oauth/providers/{provider}/custom-app", server.corsMiddleware(server.requireAuth(server.handlePutCustomOAuthApp)))
	mux.HandleFunc("DELETE /api/v1/oauth/providers/{provider}/custom-app", server.corsMiddleware(server.requireAuth(server.handleDeleteCustomOAuthApp)))

	// Sync endpoints
	mux.HandleFunc("POST /api/v1/sync", server.corsMiddleware(server.requireAuth(server.handleSync)))
	mux.HandleFunc("GET /api/v1/sync", server.corsMiddleware(server.requireAuth(server.handleGetSync)))
	server.registerSyncDocumentRoutes(mux)
	server.registerEmbeddedLocalRepositoryRoutes(mux)

	// Repository endpoints
	mux.HandleFunc("GET /api/v1/repositories", server.corsMiddleware(server.requireAuth(server.handleGetRepositories)))
	mux.HandleFunc("POST /api/v1/repositories", server.corsMiddleware(server.requireAuth(server.handleCreateRepository)))
	mux.HandleFunc("PUT /api/v1/repositories/{id}", server.corsMiddleware(server.requireAuth(server.handleUpdateRepository)))
	mux.HandleFunc("DELETE /api/v1/repositories/{id}", server.corsMiddleware(server.requireAuth(server.handleDeleteRepository)))

	// Settings endpoints
	mux.HandleFunc("GET /api/v1/settings", server.corsMiddleware(server.requireAuth(server.handleGetSettings)))
	mux.HandleFunc("PUT /api/v1/settings", server.corsMiddleware(server.requireAuth(server.handleUpdateSettings)))

	// OAuth credential mirror endpoints (device-to-device sync only)
	// POST writes after local storage succeeds; GET is used only during new-device onboarding.
	mux.HandleFunc("POST /api/v1/repositories/credentials", server.corsMiddleware(server.requireAuth(server.handleStoreOAuthCredentials)))
	mux.HandleFunc("GET /api/v1/repositories/credentials", server.corsMiddleware(server.requireAuth(server.handleGetOAuthCredentials)))
	mux.HandleFunc("DELETE /api/v1/repositories/credentials/{remoteName}", server.corsMiddleware(server.requireAuth(server.handleDeleteOAuthCredentials)))

	// Health check
	mux.HandleFunc("GET /api/v1/health", server.corsMiddleware(server.handleHealth))
	server.registerEmbeddedWebHandlers(mux)

	// Start server
	port := os.Getenv("PORT")
	if port == "" {
		port = "8080"
	}

	log.Printf("🚀 Sync server starting on port %s", port)
	if err := http.ListenAndServe(":"+port, mux); err != nil {
		log.Fatalf("Server error: %v", err)
	}
}

// ============================================================================
// MIDDLEWARE
// ============================================================================

func (s *SyncServer) corsMiddleware(next http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Access-Control-Allow-Origin", "*")
		w.Header().Set("Access-Control-Allow-Methods", "GET, POST, PUT, DELETE, OPTIONS")
		w.Header().Set("Access-Control-Allow-Headers", "Content-Type, Authorization, X-Restic-Device-ID")
		w.Header().Set("Content-Type", "application/json")

		if r.Method == http.MethodOptions {
			w.WriteHeader(http.StatusOK)
			return
		}

		next(w, r)
	}
}

func (s *SyncServer) requireAuth(next http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		// Extract token from header
		token := r.Header.Get("Authorization")
		if token == "" || len(token) < 7 || token[:7] != "Bearer " {
			http.Error(w, `{"error":"Missing or invalid token"}`, http.StatusUnauthorized)
			return
		}

		token = token[7:]

		// Verify token
		claims := &Claims{}
		_, err := jwt.ParseWithClaims(token, claims, func(token *jwt.Token) (interface{}, error) {
			return []byte(s.jwtSecret), nil
		})

		if err != nil {
			http.Error(w, `{"error":"Invalid token"}`, http.StatusUnauthorized)
			return
		}

		// Add user info to context
		ctx := context.WithValue(r.Context(), "userID", claims.UserID)
		ctx = context.WithValue(ctx, "email", claims.Email)

		next(w, r.WithContext(ctx))
	}
}

// ============================================================================
// AUTH HANDLERS
// ============================================================================

func (s *SyncServer) handleSignup(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		http.Error(w, `{"error":"Method not allowed"}`, http.StatusMethodNotAllowed)
		return
	}

	var req SignupRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		http.Error(w, `{"error":"Invalid request"}`, http.StatusBadRequest)
		return
	}

	// Validate input
	if req.Email == "" || req.Password == "" {
		http.Error(w, `{"error":"Email and password required"}`, http.StatusBadRequest)
		return
	}

	// Check if user exists
	var existingUser User
	if err := s.db.Where("email = ?", req.Email).First(&existingUser).Error; err == nil {
		http.Error(w, `{"error":"User already exists"}`, http.StatusConflict)
		return
	}

	// Hash password
	hashedPassword, err := bcrypt.GenerateFromPassword([]byte(req.Password), bcrypt.DefaultCost)
	if err != nil {
		http.Error(w, `{"error":"Internal server error"}`, http.StatusInternalServerError)
		return
	}

	// Create user
	user := User{
		ID:       uuid.New().String(),
		Email:    req.Email,
		Password: string(hashedPassword),
	}

	if err := s.db.Create(&user).Error; err != nil {
		http.Error(w, `{"error":"Failed to create user"}`, http.StatusInternalServerError)
		return
	}

	// Create default settings
	settings := UserSettings{
		ID:               uuid.New().String(),
		UserID:           user.ID,
		Theme:            "light",
		Language:         "en",
		AutoBackup:       true,
		BackupInterval:   60,
		CompressionLevel: "auto",
		NotificationsOn:  true,
	}
	s.db.Create(&settings)

	// Generate token
	token, err := s.generateToken(&user)
	if err != nil {
		http.Error(w, `{"error":"Failed to generate token"}`, http.StatusInternalServerError)
		return
	}

	// Log action
	s.logAction(user.ID, r.RemoteAddr, "signup", "User registered")

	resp := AuthResponse{
		Token:     token,
		UserID:    user.ID,
		Email:     user.Email,
		ExpiresAt: time.Now().Add(24 * time.Hour).Unix(),
	}

	w.WriteHeader(http.StatusCreated)
	json.NewEncoder(w).Encode(resp)
}

func (s *SyncServer) handleLogin(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		http.Error(w, `{"error":"Method not allowed"}`, http.StatusMethodNotAllowed)
		return
	}

	// Rate limiting
	if !s.checkRateLimit(r.RemoteAddr) {
		http.Error(w, `{"error":"Too many requests"}`, http.StatusTooManyRequests)
		return
	}

	var req LoginRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		http.Error(w, `{"error":"Invalid request"}`, http.StatusBadRequest)
		return
	}

	// Find user
	var user User
	if err := s.db.Where("email = ?", req.Email).First(&user).Error; err != nil {
		http.Error(w, `{"error":"Invalid credentials"}`, http.StatusUnauthorized)
		return
	}

	// Verify password
	if err := bcrypt.CompareHashAndPassword([]byte(user.Password), []byte(req.Password)); err != nil {
		http.Error(w, `{"error":"Invalid credentials"}`, http.StatusUnauthorized)
		return
	}

	// Generate token
	token, err := s.generateToken(&user)
	if err != nil {
		http.Error(w, `{"error":"Failed to generate token"}`, http.StatusInternalServerError)
		return
	}

	// Update last sync
	now := time.Now()
	s.db.Model(&user).Update("last_sync_at", now)

	// Log action
	s.logAction(user.ID, r.RemoteAddr, "login", "User logged in")

	resp := AuthResponse{
		Token:     token,
		UserID:    user.ID,
		Email:     user.Email,
		ExpiresAt: time.Now().Add(24 * time.Hour).Unix(),
	}

	json.NewEncoder(w).Encode(resp)
}

func (s *SyncServer) handleRefresh(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		http.Error(w, `{"error":"Method not allowed"}`, http.StatusMethodNotAllowed)
		return
	}

	userID := r.Context().Value("userID").(string)
	email := r.Context().Value("email").(string)

	// Generate new token
	user := &User{ID: userID, Email: email}
	token, err := s.generateToken(user)
	if err != nil {
		http.Error(w, `{"error":"Failed to generate token"}`, http.StatusInternalServerError)
		return
	}

	resp := AuthResponse{
		Token:     token,
		UserID:    userID,
		Email:     email,
		ExpiresAt: time.Now().Add(24 * time.Hour).Unix(),
	}

	json.NewEncoder(w).Encode(resp)
}

// ============================================================================
// SYNC HANDLERS
// ============================================================================

func (s *SyncServer) handleSync(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		http.Error(w, `{"error":"Method not allowed"}`, http.StatusMethodNotAllowed)
		return
	}

	userID := r.Context().Value("userID").(string)

	var req SyncRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		http.Error(w, `{"error":"Invalid request"}`, http.StatusBadRequest)
		return
	}

	// Save repositories
	for _, repo := range req.Repositories {
		repo.UserID = userID
		if repo.ID == "" {
			repo.ID = uuid.New().String()
		}
		s.db.Save(&repo)
	}

	// Save settings
	req.Settings.UserID = userID
	if req.Settings.ID == "" {
		req.Settings.ID = uuid.New().String()
	}
	s.db.Save(&req.Settings)

	// Update last sync
	s.db.Model(&User{}).Where("id = ?", userID).Update("last_sync_at", time.Now())

	// Log action
	s.logAction(userID, r.RemoteAddr, "sync", fmt.Sprintf("Synced %d repositories", len(req.Repositories)))

	resp := SyncResponse{
		Success: true,
		Message: "Sync successful",
	}

	json.NewEncoder(w).Encode(resp)
}

func (s *SyncServer) handleGetSync(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		http.Error(w, `{"error":"Method not allowed"}`, http.StatusMethodNotAllowed)
		return
	}

	userID := r.Context().Value("userID").(string)

	// Get repositories
	var repos []RepositoryData
	s.db.Where("user_id = ?", userID).Find(&repos)

	// Get settings
	var settings UserSettings
	s.db.Where("user_id = ?", userID).First(&settings)

	data := map[string]interface{}{
		"repositories": repos,
		"settings":     settings,
	}

	resp := SyncResponse{
		Success: true,
		Data:    data,
	}

	json.NewEncoder(w).Encode(resp)
}

// ============================================================================
// REPOSITORY HANDLERS
// ============================================================================

func (s *SyncServer) handleGetRepositories(w http.ResponseWriter, r *http.Request) {
	userID := r.Context().Value("userID").(string)

	var repos []RepositoryData
	s.db.Where("user_id = ?", userID).Find(&repos)

	json.NewEncoder(w).Encode(repos)
}

func (s *SyncServer) handleCreateRepository(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		http.Error(w, `{"error":"Method not allowed"}`, http.StatusMethodNotAllowed)
		return
	}

	userID := r.Context().Value("userID").(string)

	var repo RepositoryData
	if err := json.NewDecoder(r.Body).Decode(&repo); err != nil {
		http.Error(w, `{"error":"Invalid request"}`, http.StatusBadRequest)
		return
	}

	repo.ID = uuid.New().String()
	repo.UserID = userID

	if err := s.db.Create(&repo).Error; err != nil {
		http.Error(w, `{"error":"Failed to create repository"}`, http.StatusInternalServerError)
		return
	}

	w.WriteHeader(http.StatusCreated)
	json.NewEncoder(w).Encode(repo)
}

func (s *SyncServer) handleUpdateRepository(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPut {
		http.Error(w, `{"error":"Method not allowed"}`, http.StatusMethodNotAllowed)
		return
	}

	userID := r.Context().Value("userID").(string)
	repoID := r.PathValue("id")

	var repo RepositoryData
	if err := json.NewDecoder(r.Body).Decode(&repo); err != nil {
		http.Error(w, `{"error":"Invalid request"}`, http.StatusBadRequest)
		return
	}

	// Verify ownership
	var existing RepositoryData
	if err := s.db.Where("id = ? AND user_id = ?", repoID, userID).First(&existing).Error; err != nil {
		http.Error(w, `{"error":"Repository not found"}`, http.StatusNotFound)
		return
	}

	repo.ID = repoID
	repo.UserID = userID

	if err := s.db.Save(&repo).Error; err != nil {
		http.Error(w, `{"error":"Failed to update repository"}`, http.StatusInternalServerError)
		return
	}

	json.NewEncoder(w).Encode(repo)
}

func (s *SyncServer) handleDeleteRepository(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodDelete {
		http.Error(w, `{"error":"Method not allowed"}`, http.StatusMethodNotAllowed)
		return
	}

	userID := r.Context().Value("userID").(string)
	repoID := r.PathValue("id")

	// Verify ownership
	var repo RepositoryData
	if err := s.db.Where("id = ? AND user_id = ?", repoID, userID).First(&repo).Error; err != nil {
		http.Error(w, `{"error":"Repository not found"}`, http.StatusNotFound)
		return
	}

	if err := s.db.Delete(&repo).Error; err != nil {
		http.Error(w, `{"error":"Failed to delete repository"}`, http.StatusInternalServerError)
		return
	}

	w.WriteHeader(http.StatusNoContent)
}

// ============================================================================
// SETTINGS HANDLERS
// ============================================================================

func (s *SyncServer) handleGetSettings(w http.ResponseWriter, r *http.Request) {
	userID := r.Context().Value("userID").(string)

	var settings UserSettings
	if err := s.db.Where("user_id = ?", userID).First(&settings).Error; err != nil {
		http.Error(w, `{"error":"Settings not found"}`, http.StatusNotFound)
		return
	}

	json.NewEncoder(w).Encode(settings)
}

func (s *SyncServer) handleUpdateSettings(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPut {
		http.Error(w, `{"error":"Method not allowed"}`, http.StatusMethodNotAllowed)
		return
	}

	userID := r.Context().Value("userID").(string)

	var settings UserSettings
	if err := json.NewDecoder(r.Body).Decode(&settings); err != nil {
		http.Error(w, `{"error":"Invalid request"}`, http.StatusBadRequest)
		return
	}

	settings.UserID = userID

	if err := s.db.Save(&settings).Error; err != nil {
		http.Error(w, `{"error":"Failed to update settings"}`, http.StatusInternalServerError)
		return
	}

	json.NewEncoder(w).Encode(settings)
}

// ============================================================================
// OAUTH CREDENTIAL MIRROR HANDLERS
// ============================================================================

type storeOAuthCredentialsRequest struct {
	Provider              string `json:"provider"`
	RemoteName            string `json:"remoteName"`
	RcloneConfig          string `json:"rcloneConfig"`
	OAuthToken            string `json:"oauthToken"`
	RefreshToken          string `json:"refreshToken"`
	RepositoryName        string `json:"repositoryName"`
	RepositoryPath        string `json:"repositoryPath"`
	RepositoryType        string `json:"repositoryType"`
	RepositoryPassword    string `json:"repositoryPassword"`
	BackupConfig          any    `json:"backupConfig"`
	EncryptedRcloneConfig string `json:"encryptedRcloneConfig"`
	EncryptedOAuthToken   string `json:"encryptedOAuthToken"`
	EncryptedRefreshToken string `json:"encryptedRefreshToken"`
}

func (s *SyncServer) handleStoreOAuthCredentials(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		http.Error(w, `{"error":"Method not allowed"}`, http.StatusMethodNotAllowed)
		return
	}

	userID, ok := r.Context().Value("userID").(string)
	if !ok || userID == "" {
		http.Error(w, `{"error":"Unauthorized"}`, http.StatusUnauthorized)
		return
	}

	var req storeOAuthCredentialsRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		http.Error(w, `{"error":"Invalid request body"}`, http.StatusBadRequest)
		return
	}

	if req.Provider == "" || req.RemoteName == "" {
		http.Error(w, `{"error":"provider and remoteName are required"}`, http.StatusBadRequest)
		return
	}

	rcloneConfigRaw := req.RcloneConfig
	if rcloneConfigRaw == "" {
		rcloneConfigRaw = req.EncryptedRcloneConfig
	}
	oauthTokenRaw := req.OAuthToken
	if oauthTokenRaw == "" {
		oauthTokenRaw = req.EncryptedOAuthToken
	}
	refreshTokenRaw := req.RefreshToken
	if refreshTokenRaw == "" {
		refreshTokenRaw = req.EncryptedRefreshToken
	}
	metadataRaw, err := encodeMirroredRepositoryMetadata(mirroredRepositoryMetadata{
		RepositoryName:     req.RepositoryName,
		RepositoryPath:     req.RepositoryPath,
		RepositoryType:     req.RepositoryType,
		RepositoryPassword: req.RepositoryPassword,
	})
	if err != nil {
		http.Error(w, `{"error":"Failed to encode repository metadata"}`, http.StatusInternalServerError)
		return
	}

	backupConfigRaw := ""
	if req.BackupConfig != nil {
		encodedBackupConfig, err := json.Marshal(req.BackupConfig)
		if err != nil {
			http.Error(w, `{"error":"Failed to encode backup metadata"}`, http.StatusInternalServerError)
			return
		}
		backupConfigRaw = string(encodedBackupConfig)
	}

	encryptedRcloneConfig, err := s.encryptString(rcloneConfigRaw)
	if err != nil {
		http.Error(w, `{"error":"Failed to encrypt rcloneConfig"}`, http.StatusInternalServerError)
		return
	}
	encryptedOAuthToken, err := s.encryptString(oauthTokenRaw)
	if err != nil {
		http.Error(w, `{"error":"Failed to encrypt oauthToken"}`, http.StatusInternalServerError)
		return
	}
	encryptedRefreshToken, err := s.encryptString(refreshTokenRaw)
	if err != nil {
		http.Error(w, `{"error":"Failed to encrypt refreshToken"}`, http.StatusInternalServerError)
		return
	}
	encryptedMetadata, err := s.encryptString(metadataRaw)
	if err != nil {
		http.Error(w, `{"error":"Failed to encrypt repository metadata"}`, http.StatusInternalServerError)
		return
	}

	deviceID := r.Header.Get("X-Restic-Device-ID")

	var existing RepositoryData
	result := s.db.Where("user_id = ? AND provider_id = ?", userID, req.RemoteName).First(&existing)

	if result.Error != nil {
		row := RepositoryData{
			ID:                 uuid.New().String(),
			UserID:             userID,
			RepositoryID:       uuid.New().String(),
			ProviderID:         req.RemoteName,
			Provider:           req.Provider,
			OAuthToken:         encryptedOAuthToken,
			RefreshToken:       encryptedRefreshToken,
			RcloneConfig:       encryptedRcloneConfig,
			RepositoryMeta:     encryptedMetadata,
			BackupConfig:       backupConfigRaw,
			Version:            1,
			LastWriterDeviceID: deviceID,
		}
		if err := s.db.Create(&row).Error; err != nil {
			http.Error(w, `{"error":"Failed to store credentials"}`, http.StatusInternalServerError)
			return
		}
	} else {
		updates := map[string]interface{}{
			"provider":              req.Provider,
			"o_auth_token":          encryptedOAuthToken,
			"refresh_token":         encryptedRefreshToken,
			"rclone_config":         encryptedRcloneConfig,
			"repository_meta":       encryptedMetadata,
			"version":               existing.Version + 1,
			"last_writer_device_id": deviceID,
		}
		if req.BackupConfig != nil {
			updates["backup_config"] = backupConfigRaw
		}
		if err := s.db.Model(&existing).Updates(updates).Error; err != nil {
			http.Error(w, `{"error":"Failed to update credentials"}`, http.StatusInternalServerError)
			return
		}
	}

	s.logAction(userID, r.RemoteAddr, "store_oauth_credentials", req.Provider+"/"+req.RemoteName)
	json.NewEncoder(w).Encode(SyncResponse{Success: true, Message: "Credentials stored"})
}

// handleGetOAuthCredentials returns all RepositoryData rows owned by the authenticated user.
// Used exclusively during new-device onboarding to replay local state.
func (s *SyncServer) handleGetOAuthCredentials(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		http.Error(w, `{"error":"Method not allowed"}`, http.StatusMethodNotAllowed)
		return
	}

	userID, ok := r.Context().Value("userID").(string)
	if !ok || userID == "" {
		http.Error(w, `{"error":"Unauthorized"}`, http.StatusUnauthorized)
		return
	}

	var rows []RepositoryData
	if err := s.db.Where("user_id = ?", userID).Find(&rows).Error; err != nil {
		http.Error(w, `{"error":"Failed to fetch credentials"}`, http.StatusInternalServerError)
		return
	}

	type credentialSummary struct {
		Provider           string `json:"provider"`
		RemoteName         string `json:"remoteName"`
		RcloneConfig       string `json:"rcloneConfig"`
		OAuthToken         string `json:"oauthToken"`
		RefreshToken       string `json:"refreshToken"`
		RepositoryName     string `json:"repositoryName"`
		RepositoryPath     string `json:"repositoryPath"`
		RepositoryType     string `json:"repositoryType"`
		RepositoryPassword string `json:"repositoryPassword"`
		BackupConfig       any    `json:"backupConfig,omitempty"`
		Version            int    `json:"version"`
		UpdatedAt          int64  `json:"updatedAt"`
		LastWriterDeviceID string `json:"lastWriterDeviceId"`
	}

	summaries := make([]credentialSummary, 0, len(rows))
	for _, row := range rows {
		metadata := decodeMirroredRepositoryMetadata(s.decryptStoredString(row.RepositoryMeta))
		var backupConfig any
		if row.BackupConfig != "" {
			var decoded any
			if err := json.Unmarshal([]byte(row.BackupConfig), &decoded); err == nil {
				backupConfig = decoded
			}
		}
		summaries = append(summaries, credentialSummary{
			Provider:           row.Provider,
			RemoteName:         row.ProviderID,
			RcloneConfig:       s.decryptStoredString(row.RcloneConfig),
			OAuthToken:         s.decryptStoredString(row.OAuthToken),
			RefreshToken:       s.decryptStoredString(row.RefreshToken),
			RepositoryName:     metadata.RepositoryName,
			RepositoryPath:     metadata.RepositoryPath,
			RepositoryType:     metadata.RepositoryType,
			RepositoryPassword: metadata.RepositoryPassword,
			BackupConfig:       backupConfig,
			Version:            row.Version,
			UpdatedAt:          row.UpdatedAt.Unix(),
			LastWriterDeviceID: row.LastWriterDeviceID,
		})
	}

	data := map[string]interface{}{"credentials": summaries}
	json.NewEncoder(w).Encode(SyncResponse{Success: true, Data: data})
}

func (s *SyncServer) handleDeleteOAuthCredentials(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodDelete {
		http.Error(w, `{"error":"Method not allowed"}`, http.StatusMethodNotAllowed)
		return
	}

	userID, ok := r.Context().Value("userID").(string)
	if !ok || userID == "" {
		http.Error(w, `{"error":"Unauthorized"}`, http.StatusUnauthorized)
		return
	}

	remoteName := r.PathValue("remoteName")
	if remoteName == "" {
		http.Error(w, `{"error":"remoteName is required"}`, http.StatusBadRequest)
		return
	}

	if err := s.db.Where("user_id = ? AND provider_id = ?", userID, remoteName).Delete(&RepositoryData{}).Error; err != nil {
		http.Error(w, `{"error":"Failed to delete mirrored repository"}`, http.StatusInternalServerError)
		return
	}

	s.logAction(userID, r.RemoteAddr, "delete_oauth_credentials", remoteName)
	w.WriteHeader(http.StatusNoContent)
}

// ============================================================================
// HEALTH CHECK
// ============================================================================

func (s *SyncServer) handleHealth(w http.ResponseWriter, r *http.Request) {
	resp := map[string]interface{}{
		"status":    "ok",
		"timestamp": time.Now(),
	}
	json.NewEncoder(w).Encode(resp)
}

// ============================================================================
// HELPERS
// ============================================================================

func (s *SyncServer) generateToken(user *User) (string, error) {
	claims := Claims{
		UserID: user.ID,
		Email:  user.Email,
		RegisteredClaims: jwt.RegisteredClaims{
			ExpiresAt: jwt.NewNumericDate(time.Now().Add(24 * time.Hour)),
			IssuedAt:  jwt.NewNumericDate(time.Now()),
		},
	}

	token := jwt.NewWithClaims(jwt.SigningMethodHS256, claims)
	return token.SignedString([]byte(s.jwtSecret))
}

func (s *SyncServer) checkRateLimit(ip string) bool {
	s.mu.Lock()
	defer s.mu.Unlock()

	limiter, exists := s.rateLimiter[ip]
	if !exists {
		limiter = &RateLimiter{requests: []time.Time{}}
		s.rateLimiter[ip] = limiter
	}

	now := time.Now()
	// Remove requests older than 1 minute
	validRequests := []time.Time{}
	for _, t := range limiter.requests {
		if now.Sub(t) < time.Minute {
			validRequests = append(validRequests, t)
		}
	}

	if len(validRequests) >= 10 { // Max 10 requests per minute
		return false
	}

	limiter.requests = append(validRequests, now)
	return true
}

func (s *SyncServer) logAction(userID, ip, action, details string) {
	log := AccessLog{
		ID:      uuid.New().String(),
		UserID:  userID,
		Action:  action,
		IP:      ip,
		Details: details,
	}
	s.db.Create(&log)
}
