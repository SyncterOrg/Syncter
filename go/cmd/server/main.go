package main

import (
	"context"
	"log"
	"net/http"
	"os"
	"strings"
	"sync"
	"time"

	"github.com/golang-jwt/jwt/v4"
	"gorm.io/driver/sqlite"
	"gorm.io/gorm"
)

// ============================================================================
// MODELS
// ============================================================================

type User struct {
	ID              string     `gorm:"primaryKey" json:"id"`
	Email           string     `gorm:"uniqueIndex" json:"email"`
	Password        string     `json:"-"` // Never exposed
	EmailVerified   bool       `gorm:"default:false" json:"email_verified"`
	EmailVerifiedAt *time.Time `json:"email_verified_at,omitempty"`
	CreatedAt       time.Time  `json:"created_at"`
	UpdatedAt       time.Time  `json:"updated_at"`
	LastSyncAt      *time.Time `json:"last_sync_at"`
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
	mfaChallenges     map[string]*mfaLoginChallenge
	otpCooldowns      map[string]time.Time
	socialStates      map[string]*socialLoginState
	mailer            accountOTPMailer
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
	dbPath := strings.TrimSpace(os.Getenv("DB_PATH"))
	if dbPath == "" {
		dbPath = "sync.db"
	}
	db, err := gorm.Open(sqlite.Open(dbPath), &gorm.Config{})
	if err != nil {
		log.Fatalf("Failed to connect to database: %v", err)
	}

	// Auto-migrate tables
	db.AutoMigrate(&User{}, &RepositoryData{}, &UserSettings{}, &AccessLog{}, &OAuthProviderCredential{}, &SyncDocument{}, &Share{}, &UserShareKey{})
	if err := migrateAccountModels(db); err != nil {
		log.Fatalf("Failed to migrate account tables: %v", err)
	}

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
	if err := server.autoMigrateRecovery(); err != nil {
		log.Fatalf("Failed to migrate recovery tables: %v", err)
	}

	// Setup routes
	mux := http.NewServeMux()

	// Auth endpoints
	mux.HandleFunc("POST /api/v1/auth/signup", server.corsMiddleware(server.handleSignup))
	mux.HandleFunc("POST /api/v1/auth/login", server.corsMiddleware(server.handleLogin))
	mux.HandleFunc("POST /api/v1/auth/refresh", server.corsMiddleware(server.requireAuth(server.handleRefresh)))
	mux.HandleFunc("POST /api/v1/oauth/start", server.corsMiddleware(server.optionalAuth(server.handleStartOAuth)))
	mux.HandleFunc("POST /api/v1/oauth/exchange", server.corsMiddleware(server.optionalAuth(server.handleExchangeOAuth)))
	mux.HandleFunc("POST /api/v1/oauth/refresh", server.corsMiddleware(server.optionalAuth(server.handleRefreshOAuth)))
	mux.HandleFunc("GET /api/v1/oauth/providers/{provider}/custom-app", server.corsMiddleware(server.requireAuth(server.handleGetCustomOAuthApp)))
	mux.HandleFunc("PUT /api/v1/oauth/providers/{provider}/custom-app", server.corsMiddleware(server.requireAuth(server.handlePutCustomOAuthApp)))
	mux.HandleFunc("DELETE /api/v1/oauth/providers/{provider}/custom-app", server.corsMiddleware(server.requireAuth(server.handleDeleteCustomOAuthApp)))

	// Account, vault, MFA, email verification/reset, and social sign-in.
	server.registerAccountRoutes(mux)
	server.registerRecoveryRoutes(mux)

	// Sync endpoints
	mux.HandleFunc("POST /api/v1/sync", server.corsMiddleware(server.requireAuth(server.handleSync)))
	mux.HandleFunc("GET /api/v1/sync", server.corsMiddleware(server.requireAuth(server.handleGetSync)))
	server.registerSyncDocumentRoutes(mux)
	server.registerShareRoutes(mux)
	server.startShareCleanup()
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
	if err := http.ListenAndServe(":"+port, server.apiCORSMiddleware(mux)); err != nil {
		log.Fatalf("Server error: %v", err)
	}
}

// ============================================================================
// MIDDLEWARE
// ============================================================================

func (s *SyncServer) corsMiddleware(next http.HandlerFunc) http.HandlerFunc {
	return s.apiCORSMiddleware(next).ServeHTTP
}

// apiCORSMiddleware sits outside the method-aware ServeMux so browser OPTIONS
// preflights are answered before patterns such as "POST /api/v1/auth/signup"
// can reject them. Non-API routes keep their own content types unchanged.
func (s *SyncServer) apiCORSMiddleware(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if len(r.URL.Path) < len("/api/") || r.URL.Path[:len("/api/")] != "/api/" {
			next.ServeHTTP(w, r)
			return
		}

		w.Header().Set("Access-Control-Allow-Origin", "*")
		w.Header().Set("Access-Control-Allow-Methods", "GET, POST, PUT, DELETE, OPTIONS")
		w.Header().Set("Access-Control-Allow-Headers", "Content-Type, Authorization, X-Restic-Device-ID")
		w.Header().Set("Content-Type", "application/json")

		if r.Method == http.MethodOptions {
			w.WriteHeader(http.StatusNoContent)
			return
		}

		next.ServeHTTP(w, r)
	})
}

func (s *SyncServer) optionalAuth(next http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		token := r.Header.Get("Authorization")
		if strings.HasPrefix(token, "Bearer ") {
			claims := &Claims{}
			if _, err := jwt.ParseWithClaims(token[7:], claims, func(token *jwt.Token) (interface{}, error) {
				return []byte(s.jwtSecret), nil
			}); err == nil {
				ctx := context.WithValue(r.Context(), "userID", claims.UserID)
				ctx = context.WithValue(ctx, "email", claims.Email)
				r = r.WithContext(ctx)
			}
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
