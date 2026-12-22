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
	"gorm.io/gorm"
)

// ============================================================================
// MODELS
// ============================================================================

type User struct {
	ID              string     `gorm:"primaryKey" json:"id"`
	Email           string     `gorm:"uniqueIndex" json:"email"`
	EmailVerified   bool       `gorm:"default:false" json:"email_verified"`
	EmailVerifiedAt *time.Time `json:"email_verified_at,omitempty"`
	CreatedAt       time.Time  `json:"created_at"`
	UpdatedAt       time.Time  `json:"updated_at"`
	LastSyncAt      *time.Time `json:"last_sync_at"`
	// KDFSalt, KDFParams and SignInKeyHash belong to the device-derived sign-in
	// key flow. Accounts created through the old password flow leave them empty.
	KDFSalt       string `json:"-"`
	KDFParams     string `json:"-"`
	SignInKeyHash string `json:"-"`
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
	// DeviceID is set on every session's access token (15 minutes). A token
	// without it is refused.
	DeviceID string `json:"did,omitempty"`
	jwt.RegisteredClaims
}

// ============================================================================
// REQUEST/RESPONSE TYPES
// ============================================================================

// ============================================================================
// SERVER
// ============================================================================

type SyncServer struct {
	db                *gorm.DB
	jwtSecret         string
	dataEncryptionKey []byte
	rateLimiter       map[string]*RateLimiter
	oauthSessions     map[string]oauthPendingSession
	otpCooldowns      map[string]time.Time
	mailer            accountOTPMailer
	// keyWriteMax is SYNC_SERVER_KEY_WRITE_LIMIT; 0 means the default.
	keyWriteMax int
	cities      cityResolver
	// txtResolver checks email domain verification records; nil uses DNS.
	txtResolver workspaceDNSResolver
	mu          sync.RWMutex
}

type RateLimiter struct {
	requests []time.Time
}

// ============================================================================
// MAIN
// ============================================================================

func main() {
	// Distroless images have no wget/curl; Docker probes health through the binary.
	if len(os.Args) > 1 && os.Args[1] == "healthcheck" {
		os.Exit(runHealthcheck())
	}

	// Initialize database (PostgreSQL when DATABASE_URL is set, otherwise SQLite)
	db, err := openDatabase()
	if err != nil {
		log.Fatalf("Failed to connect to database: %v", err)
	}

	// Auto-migrate tables
	if err := autoMigrateCore(db); err != nil {
		log.Fatalf("Failed to migrate tables: %v", err)
	}
	if err := migrateAccountModels(db); err != nil {
		log.Fatalf("Failed to migrate account tables: %v", err)
	}

	// Create server
	server := &SyncServer{
		db:            db,
		jwtSecret:     os.Getenv("JWT_SECRET"),
		rateLimiter:   make(map[string]*RateLimiter),
		oauthSessions: make(map[string]oauthPendingSession),
		cities:        openCityResolver(),
	}

	if strings.TrimSpace(server.jwtSecret) == "" {
		// A built-in default would let anyone forge session tokens and would
		// also become the data encryption key (see initDataEncryptionKey).
		// Local development can opt in explicitly.
		if os.Getenv("SYNCTER_INSECURE_DEV_DEFAULTS") != "1" {
			log.Fatalf("JWT_SECRET is required (generate one with `openssl rand -base64 32`); set SYNCTER_INSECURE_DEV_DEFAULTS=1 only for local development")
		}
		log.Printf("WARNING: JWT_SECRET is unset; using an insecure development default (SYNCTER_INSECURE_DEV_DEFAULTS=1)")
		server.jwtSecret = "your-secret-key-change-in-production"
	}
	server.initDataEncryptionKey(os.Getenv("DATA_ENCRYPTION_KEY"))
	if err := validateAccountPublicBaseURL(os.Getenv("SYNC_SERVER_PUBLIC_URL")); err != nil {
		log.Fatalf("%v", err)
	}
	keyWriteMax, err := accountKeyWriteLimitFromEnv()
	if err != nil {
		log.Fatalf("%v", err)
	}
	server.keyWriteMax = keyWriteMax
	if _, err := accountPublicBaseURL(); err != nil {
		log.Printf("WARNING: %v; invite links and company sign-in stay off until it is set", err)
	}
	server.startWorkspaceDomainRechecks(context.Background())

	// Setup routes
	mux := http.NewServeMux()
	server.registerRoutes(mux)
	server.startShareCleanup()

	// Start server
	port := os.Getenv("PORT")
	if port == "" {
		port = "8080"
	}

	log.Printf("🚀 Sync server starting on port %s", port)
	httpServer := &http.Server{
		Addr:    ":" + port,
		Handler: server.apiCORSMiddleware(mux),
		// Bound how long a client may take to send headers and how long idle
		// keep-alive connections stay open, so slow or stalled clients cannot
		// exhaust connections. Read/write timeouts are left unset because some
		// endpoints stream large bodies.
		ReadHeaderTimeout: 10 * time.Second,
		IdleTimeout:       2 * time.Minute,
	}
	if err := httpServer.ListenAndServe(); err != nil {
		log.Fatalf("Server error: %v", err)
	}
}

// registerRoutes wires every API route and the embedded web app. Tests build the
// same router, so a removed route can be checked against the real table.
func (s *SyncServer) registerRoutes(mux *http.ServeMux) {
	// Auth endpoints
	mux.HandleFunc("POST /api/v1/oauth/start", s.corsMiddleware(s.optionalAuth(s.handleStartOAuth)))
	mux.HandleFunc("POST /api/v1/oauth/exchange", s.corsMiddleware(s.optionalAuth(s.handleExchangeOAuth)))
	mux.HandleFunc("POST /api/v1/oauth/refresh", s.corsMiddleware(s.optionalAuth(s.handleRefreshOAuth)))
	mux.HandleFunc("GET /api/v1/oauth/providers/{provider}/custom-app", s.corsMiddleware(s.requireAuth(s.handleGetCustomOAuthApp)))
	mux.HandleFunc("PUT /api/v1/oauth/providers/{provider}/custom-app", s.corsMiddleware(s.requireAuth(s.handlePutCustomOAuthApp)))
	mux.HandleFunc("DELETE /api/v1/oauth/providers/{provider}/custom-app", s.corsMiddleware(s.requireAuth(s.handleDeleteCustomOAuthApp)))

	// Account, MFA, email verification/reset, and social sign-in.
	s.registerAccountRoutes(mux)

	s.registerShareRoutes(mux)
	s.registerEmbeddedLocalRepositoryRoutes(mux)

	// Health check
	mux.HandleFunc("GET /api/v1/health", s.corsMiddleware(s.handleHealth))
	s.registerEmbeddedWebHandlers(mux)
}

// ============================================================================
// MIDDLEWARE
// ============================================================================

func (s *SyncServer) corsMiddleware(next http.HandlerFunc) http.HandlerFunc {
	return s.apiCORSMiddleware(next).ServeHTTP
}

// apiCORSMiddleware sits outside the method-aware ServeMux so browser OPTIONS
// preflights are answered before patterns such as "POST /api/v1/accounts/signup"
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

		// Cap request bodies so a client cannot make a handler buffer
		// unbounded JSON in memory. Share uploads stream to disk under their
		// own (much larger) limit.
		if r.Body != nil && r.Body != http.NoBody && !isShareContentUpload(r) {
			r.Body = http.MaxBytesReader(w, r.Body, maxAPIRequestBodyBytes)
		}

		next.ServeHTTP(w, r)
	})
}

// maxAPIRequestBodyBytes bounds JSON request bodies. It comfortably fits the
// largest legitimate payloads (restore selections, synced settings).
const maxAPIRequestBodyBytes = 8 << 20

func isShareContentUpload(r *http.Request) bool {
	return r.Method == http.MethodPut &&
		strings.HasPrefix(r.URL.Path, "/api/v1/shares/") &&
		strings.HasSuffix(r.URL.Path, "/content")
}

func (s *SyncServer) optionalAuth(next http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		token := r.Header.Get("Authorization")
		if strings.HasPrefix(token, "Bearer ") {
			claims := &Claims{}
			if _, err := jwt.ParseWithClaims(token[7:], claims, func(token *jwt.Token) (interface{}, error) {
				return []byte(s.jwtSecret), nil
			}); err == nil && s.deviceClaimsAllowed(claims) {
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

		if err != nil || claims.DeviceID == "" {
			http.Error(w, `{"error":"Invalid token"}`, http.StatusUnauthorized)
			return
		}
		if status, code, message := s.checkDeviceClaims(claims); status != 0 {
			accountWriteError(w, status, code, message)
			return
		}

		// Add user info to context
		ctx := context.WithValue(r.Context(), "userID", claims.UserID)
		ctx = context.WithValue(ctx, "email", claims.Email)
		ctx = context.WithValue(ctx, "deviceID", claims.DeviceID)

		next(w, r.WithContext(ctx))
	}
}

// runHealthcheck asks the local server for its health endpoint and returns the
// process exit code: 0 when healthy, 1 otherwise.
func runHealthcheck() int {
	port := os.Getenv("PORT")
	if port == "" {
		port = "8080"
	}
	client := &http.Client{Timeout: 3 * time.Second}
	resp, err := client.Get("http://127.0.0.1:" + port + "/api/v1/health")
	if err != nil {
		return 1
	}
	resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return 1
	}
	return 0
}
