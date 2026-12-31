package main

import (
	"context"
	"errors"
	"log"
	"net"
	"net/http"
	"os"
	"os/signal"
	"strings"
	"sync"
	"syscall"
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
	// KDFSalt, KDFParams and SignInKeyHash belong to the device-derived sign-in
	// key flow. Accounts made by social or company sign-in leave them empty.
	KDFSalt       string `json:"-"`
	KDFParams     string `json:"-"`
	SignInKeyHash string `json:"-"`
	// ShareTermsAt is when the account agreed to the rules for shares, and
	// SharingStoppedAt when the operator turned its sharing off.
	ShareTermsAt     *time.Time `json:"-"`
	SharingStoppedAt *time.Time `json:"-"`
}

type AccessLog struct {
	ID        string    `gorm:"primaryKey" json:"id"`
	UserID    string    `gorm:"index" json:"-"`
	Action    string    `json:"action"` // login, sync, backup, etc.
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
	// limitsPrunedAt is when rateLimiter and otpCooldowns were last pruned. mu guards it.
	limitsPrunedAt time.Time
	// background counts the work inBackground started.
	background sync.WaitGroup
	// uploads is the share storage being filled now, in bytes by owner. mu guards it.
	uploads map[string]int64
}

type RateLimiter struct {
	requests []time.Time
	// expiresAt is when the entry no longer counts.
	expiresAt time.Time
}

// ============================================================================
// MAIN
// ============================================================================

// SQLite keeps a time as text with its zone and compares the text, so every time
// has to be in one zone. A server in another zone, or a clock change there, would
// otherwise end sign-ins and clean up hours off.
func init() { time.Local = time.UTC }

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

	if err := createTables(db); err != nil {
		log.Fatalf("Failed to create tables: %v", err)
	}

	if len(os.Args) > 1 {
		os.Exit(runSharingCommand(db, os.Args[1:]))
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
	dataKey := strings.TrimSpace(os.Getenv("DATA_ENCRYPTION_KEY"))
	if dataKey == "" {
		// The key falls back to JWT_SECRET. Changing JWT_SECRET later would then make
		// every stored secret unreadable, so only development may leave it out.
		if os.Getenv("SYNCTER_INSECURE_DEV_DEFAULTS") != "1" && !accountIsDevOrTest() {
			log.Fatalf("DATA_ENCRYPTION_KEY is required (generate one with `openssl rand -base64 32`).")
		}
		log.Printf("WARNING: DATA_ENCRYPTION_KEY is unset; stored secrets are locked with JWT_SECRET")
	}
	server.initDataEncryptionKey(dataKey)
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
	// Docker and systemd stop the server with SIGTERM.
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	server.startWorkspaceDomainRechecks(ctx)

	// Setup routes
	mux := http.NewServeMux()
	server.registerRoutes(mux)
	server.startCleanup(ctx)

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
		// endpoints stream large bodies; JSON bodies have apiRequestBodyTime.
		ReadHeaderTimeout: 10 * time.Second,
		IdleTimeout:       2 * time.Minute,
	}
	listener, err := net.Listen("tcp", httpServer.Addr)
	if err != nil {
		log.Fatalf("Server error: %v", err)
	}
	if err := server.serve(ctx, httpServer, listener, shutdownGrace); err != nil {
		log.Fatalf("Server error: %v", err)
	}
	if sqlDB, err := db.DB(); err == nil {
		_ = sqlDB.Close()
	}
}

// shutdownGrace is how long running requests and mails may take after the stop
// signal. Compose kills the container after 30 seconds.
const shutdownGrace = 25 * time.Second

// serve answers requests until ctx ends. Then it takes no new ones and lets the
// running requests and the background work finish within grace.
func (s *SyncServer) serve(ctx context.Context, httpServer *http.Server, listener net.Listener, grace time.Duration) error {
	failed := make(chan error, 1)
	go func() { failed <- httpServer.Serve(listener) }()
	select {
	case err := <-failed:
		return err
	case <-ctx.Done():
	}

	log.Printf("Stopping: waiting for running requests")
	graceCtx, cancel := context.WithTimeout(context.Background(), grace)
	defer cancel()
	if err := httpServer.Shutdown(graceCtx); err != nil {
		log.Printf("Stopping with requests still running: %v", err)
		_ = httpServer.Close()
	}
	done := make(chan struct{})
	go func() {
		s.background.Wait()
		close(done)
	}()
	select {
	case <-done:
	case <-graceCtx.Done():
	}
	return nil
}

// registerRoutes wires every API route and the embedded web app. Tests build the
// same router.
func (s *SyncServer) registerRoutes(mux *http.ServeMux) {
	// Auth endpoints
	mux.HandleFunc("POST /api/v1/oauth/start", s.corsMiddleware(s.optionalAuth(s.handleStartOAuth)))
	mux.HandleFunc("POST /api/v1/oauth/exchange", s.corsMiddleware(s.optionalAuth(s.handleExchangeOAuth)))
	mux.HandleFunc("POST /api/v1/oauth/refresh", s.corsMiddleware(s.handleRefreshOAuth))

	// Account, MFA, email verification/reset, and social sign-in.
	s.registerAccountRoutes(mux)

	s.registerShareRoutes(mux)

	// Health check
	mux.HandleFunc("GET /api/v1/health", s.corsMiddleware(s.handleHealth))
	registerAppLinkRoutes(mux)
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
		w.Header().Set("Access-Control-Allow-Methods", "GET, POST, PUT, PATCH, DELETE, OPTIONS")
		w.Header().Set("Access-Control-Allow-Headers", "Content-Type, Authorization")
		w.Header().Set("Content-Type", "application/json")
		w.Header().Set("X-Content-Type-Options", "nosniff")

		if r.Method == http.MethodOptions {
			w.WriteHeader(http.StatusNoContent)
			return
		}

		// Cap request bodies so a client cannot make a handler buffer
		// unbounded JSON in memory. Share uploads stream to disk under their
		// own (much larger) limit.
		if r.Body != nil && r.Body != http.NoBody && !isShareContentUpload(r) {
			r.Body = http.MaxBytesReader(w, r.Body, maxAPIRequestBodyBytes)
			// The server clears the deadline before the next request on the connection.
			err := http.NewResponseController(w).SetReadDeadline(time.Now().Add(apiRequestBodyTime))
			if err != nil && !errors.Is(err, http.ErrNotSupported) {
				log.Printf("set the time limit of a request body failed: %v", err)
			}
		}

		next.ServeHTTP(w, r)
	})
}

// maxAPIRequestBodyBytes bounds JSON request bodies. It comfortably fits the
// largest legitimate payloads (restore selections, synced settings).
const maxAPIRequestBodyBytes = 8 << 20

// apiRequestBodyTime is how long a JSON body may take to arrive, so a client that sends
// it byte by byte cannot keep its connection for ever. A variable for the tests.
var apiRequestBodyTime = 2 * time.Minute

func isShareContentUpload(r *http.Request) bool {
	return r.Method == http.MethodPut &&
		strings.HasPrefix(r.URL.Path, "/api/v1/shares/") &&
		strings.HasSuffix(r.URL.Path, "/content")
}

// optionalAuth adds the caller's account when the request carries a valid session.
// Without one the request goes on as nobody's.
func (s *SyncServer) optionalAuth(next http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		token := r.Header.Get("Authorization")
		if strings.HasPrefix(token, "Bearer ") {
			claims := &Claims{}
			if _, err := jwt.ParseWithClaims(token[7:], claims, func(token *jwt.Token) (interface{}, error) {
				return []byte(s.jwtSecret), nil
			}); err == nil {
				allowed, err := s.deviceClaimsAllowed(claims)
				if err != nil {
					accountWriteError(w, http.StatusInternalServerError, "session_check_failed", sessionCheckFailedMessage)
					return
				}
				if allowed {
					ctx := context.WithValue(r.Context(), "userID", claims.UserID)
					ctx = context.WithValue(ctx, "email", claims.Email)
					ctx = context.WithValue(ctx, "deviceID", claims.DeviceID)
					r = r.WithContext(ctx)
				}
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
