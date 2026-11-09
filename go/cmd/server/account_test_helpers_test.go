package main

import (
	"bytes"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"sync"
	"testing"
	"time"

	"github.com/google/uuid"
	"golang.org/x/crypto/bcrypt"
	"gorm.io/driver/sqlite"
	"gorm.io/gorm"
)

type accountTestMessage struct {
	To      string
	Purpose string
	Code    string
}

type accountTestMailer struct {
	mu       sync.Mutex
	messages []accountTestMessage
}

func (m *accountTestMailer) SendOTP(to, purpose, code string) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.messages = append(m.messages, accountTestMessage{To: to, Purpose: purpose, Code: code})
	return nil
}

func (m *accountTestMailer) LastCode(purpose string) string {
	m.mu.Lock()
	defer m.mu.Unlock()
	for i := len(m.messages) - 1; i >= 0; i-- {
		if m.messages[i].Purpose == purpose {
			return m.messages[i].Code
		}
	}
	return ""
}

func (m *accountTestMailer) Count(purpose string) int {
	m.mu.Lock()
	defer m.mu.Unlock()
	count := 0
	for _, message := range m.messages {
		if message.Purpose == purpose {
			count++
		}
	}
	return count
}

type accountTestServer struct {
	*SyncServer
	mux    *http.ServeMux
	mailer *accountTestMailer
}

func newAccountTestServer(t *testing.T) *accountTestServer {
	t.Helper()
	t.Setenv("APP_ENV", "test")
	t.Setenv("SMTP_HOST", "")
	t.Setenv("SOCIAL_REDIRECT_URIS", "")

	db, err := gorm.Open(sqlite.Open(filepath.Join(t.TempDir(), "account-test.db")), &gorm.Config{})
	if err != nil {
		t.Fatalf("open sqlite: %v", err)
	}
	if err := db.AutoMigrate(&User{}, &UserSettings{}, &AccessLog{}); err != nil {
		t.Fatalf("migrate core models: %v", err)
	}
	if err := migrateAccountModels(db); err != nil {
		t.Fatalf("migrate account models: %v", err)
	}

	mailer := &accountTestMailer{}
	server := &SyncServer{
		db:            db,
		jwtSecret:     "test-jwt-secret",
		rateLimiter:   make(map[string]*RateLimiter),
		oauthSessions: make(map[string]oauthPendingSession),
		mfaChallenges: make(map[string]*mfaLoginChallenge),
		otpCooldowns:  make(map[string]time.Time),
		socialStates:  make(map[string]*socialLoginState),
		mailer:        mailer,
	}
	server.initDataEncryptionKey("test-data-encryption-key")

	mux := http.NewServeMux()
	mux.HandleFunc("POST /api/v1/auth/signup", server.corsMiddleware(server.handleSignup))
	mux.HandleFunc("POST /api/v1/auth/login", server.corsMiddleware(server.handleLogin))
	mux.HandleFunc("POST /api/v1/auth/refresh", server.corsMiddleware(server.requireAuth(server.handleRefresh)))
	server.registerAccountRoutes(mux)

	t.Cleanup(func() {
		if sqlDB, err := db.DB(); err == nil {
			_ = sqlDB.Close()
		}
	})

	return &accountTestServer{SyncServer: server, mux: mux, mailer: mailer}
}

func (s *accountTestServer) clearCooldowns() {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.otpCooldowns = make(map[string]time.Time)
}

func (s *accountTestServer) createUser(t *testing.T, email, password string) (*User, string) {
	t.Helper()
	hash, err := bcrypt.GenerateFromPassword([]byte(password), bcrypt.MinCost)
	if err != nil {
		t.Fatalf("hash password: %v", err)
	}
	user := &User{
		ID:       uuid.NewString(),
		Email:    email,
		Password: string(hash),
	}
	if err := s.db.Create(user).Error; err != nil {
		t.Fatalf("create user: %v", err)
	}
	token, err := s.generateToken(user)
	if err != nil {
		t.Fatalf("generate token: %v", err)
	}
	return user, token
}

func accountTestDo(t *testing.T, handler http.Handler, method, path string, body any, token string) *httptest.ResponseRecorder {
	t.Helper()
	var reader io.Reader
	if body != nil {
		raw, err := json.Marshal(body)
		if err != nil {
			t.Fatalf("marshal body: %v", err)
		}
		reader = bytes.NewReader(raw)
	}
	request := httptest.NewRequest(method, "http://syncter.test"+path, reader)
	if body != nil {
		request.Header.Set("Content-Type", "application/json")
	}
	if token != "" {
		request.Header.Set("Authorization", "Bearer "+token)
	}
	recorder := httptest.NewRecorder()
	handler.ServeHTTP(recorder, request)
	return recorder
}

func accountTestDecode[T any](t *testing.T, recorder *httptest.ResponseRecorder) T {
	t.Helper()
	var value T
	if err := json.Unmarshal(recorder.Body.Bytes(), &value); err != nil {
		t.Fatalf("decode response %q: %v", recorder.Body.String(), err)
	}
	return value
}

func accountTestMap(t *testing.T, recorder *httptest.ResponseRecorder) map[string]any {
	t.Helper()
	return accountTestDecode[map[string]any](t, recorder)
}

func accountTestExpectStatus(t *testing.T, recorder *httptest.ResponseRecorder, status int) {
	t.Helper()
	if recorder.Code != status {
		t.Fatalf("status = %d, want %d; body=%s", recorder.Code, status, recorder.Body.String())
	}
}
