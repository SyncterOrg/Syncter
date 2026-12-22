package main

import (
	"bytes"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"net/url"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"golang.org/x/crypto/bcrypt"
	"gorm.io/driver/sqlite"
	"gorm.io/gorm"
)

type accountTestMessage struct {
	To        string
	Purpose   string
	Code      string
	Inviter   string
	Workspace string
	Subject   string
	Body      string
}

type accountTestMailer struct {
	mu       sync.Mutex
	messages []accountTestMessage
}

// SendAlert records an alert mail under the purpose "alert:<kind>".
func (m *accountTestMailer) SendAlert(to, kind, subject, body string) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.messages = append(m.messages, accountTestMessage{To: to, Purpose: "alert:" + kind, Subject: subject, Body: body})
	return nil
}

// LastAlert returns the most recent alert mail of kind, or nil.
func (m *accountTestMailer) LastAlert(kind string) *accountTestMessage {
	m.mu.Lock()
	defer m.mu.Unlock()
	for i := len(m.messages) - 1; i >= 0; i-- {
		if m.messages[i].Purpose == "alert:"+kind {
			message := m.messages[i]
			return &message
		}
	}
	return nil
}

func (m *accountTestMailer) SendOTP(to, purpose, code string) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.messages = append(m.messages, accountTestMessage{To: to, Purpose: purpose, Code: code})
	return nil
}

// SendInvite records the invite token as the code, so tests accept it with LastCode.
func (m *accountTestMailer) SendInvite(to, inviter, workspace, token string) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.messages = append(m.messages, accountTestMessage{To: to, Purpose: accountOTPPurposeWorkspaceInvite, Code: token, Inviter: inviter, Workspace: workspace})
	return nil
}

// LastInvite returns the most recent invite mail, or nil.
func (m *accountTestMailer) LastInvite() *accountTestMessage {
	m.mu.Lock()
	defer m.mu.Unlock()
	for i := len(m.messages) - 1; i >= 0; i-- {
		if m.messages[i].Purpose == accountOTPPurposeWorkspaceInvite {
			message := m.messages[i]
			return &message
		}
	}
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
	// signInKeys keeps each createUser account's sign-in key by email, so a test
	// can sign the account in again.
	signInKeys map[string]string
	// finishCodes holds the one-time code each browser sign-in brought back, by state.
	finishCodes map[string]string
}

const accountTestReturnTo = "http://127.0.0.1:51234/done"

// browserCallbackForTest opens the provider's redirect as the browser does. It keeps
// the one-time code for the completion call and returns the error code, or "".
func (s *accountTestServer) browserCallbackForTest(t *testing.T, state string, request *http.Request) string {
	t.Helper()
	recorder := httptest.NewRecorder()
	s.mux.ServeHTTP(recorder, request)
	accountTestExpectStatus(t, recorder, http.StatusSeeOther)
	location, err := url.Parse(recorder.Header().Get("Location"))
	if err != nil {
		t.Fatalf("parse Location: %v", err)
	}
	if got := location.Scheme + "://" + location.Host + location.Path; got != accountTestReturnTo {
		t.Fatalf("redirect to %s", got)
	}
	if strings.Contains(location.RawQuery, state) {
		t.Fatal("the return address carries the state")
	}
	if code := location.Query().Get("code"); code != "" {
		s.finishCodes[state] = code
	}
	return location.Query().Get("error")
}

func newAccountTestServer(t *testing.T) *accountTestServer {
	t.Helper()
	t.Setenv("APP_ENV", "test")
	t.Setenv("SMTP_HOST", "")

	db, err := gorm.Open(sqlite.Open(filepath.Join(t.TempDir(), "account-test.db")), &gorm.Config{})
	if err != nil {
		t.Fatalf("open sqlite: %v", err)
	}
	return newAccountTestServerWithDB(t, db)
}

// newAccountTestServerWithDB builds the account routes on db. The caller owns
// the schema; this migrates the core and account tables into it.
func newAccountTestServerWithDB(t *testing.T, db *gorm.DB) *accountTestServer {
	t.Helper()
	t.Setenv("APP_ENV", "test")
	t.Setenv("SMTP_HOST", "")

	if err := db.AutoMigrate(&User{}, &AccessLog{}); err != nil {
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
		otpCooldowns:  make(map[string]time.Time),
		mailer:        mailer,
	}
	server.initDataEncryptionKey("test-data-encryption-key")
	setTestSignInKeyCost(t)

	mux := http.NewServeMux()
	server.registerAccountRoutes(mux)

	t.Cleanup(func() {
		if sqlDB, err := db.DB(); err == nil {
			_ = sqlDB.Close()
		}
	})

	return &accountTestServer{SyncServer: server, mux: mux, mailer: mailer, signInKeys: map[string]string{}, finishCodes: map[string]string{}}
}

func (s *accountTestServer) clearCooldowns() {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.otpCooldowns = make(map[string]time.Time)
}

// createUser makes an account through the sign-up flow on a new device and
// returns the account with its access token. Its sign-in key is kept for keyFor.
func (s *accountTestServer) createUser(t *testing.T, email string) (*User, string) {
	t.Helper()
	key := sessionTestSignInKey(t)
	s.forgetSignUpLimit()
	session := s.signUpForTest(t, email, newSessionTestDevice(t, "Phone"), key)
	s.signInKeys[normalizeAccountEmail(email)] = key
	user, err := s.accountFindUserByEmail(email)
	if err != nil {
		t.Fatalf("created user not found: %v", err)
	}
	return user, sessionString(t, session, "accessToken")
}

// keyFor returns the sign-in key createUser gave the account.
func (s *accountTestServer) keyFor(t *testing.T, email string) string {
	t.Helper()
	key, ok := s.signInKeys[normalizeAccountEmail(email)]
	if !ok {
		t.Fatalf("no sign-in key for %s; create the account with createUser", email)
	}
	return key
}

// markVerifiedForTest confirms an account's email directly, for tests that sign
// in on a second device without running the code flow.
func (s *accountTestServer) markVerifiedForTest(t *testing.T, email string) {
	t.Helper()
	if err := s.db.Model(&User{}).Where("lower(email) = ?", normalizeAccountEmail(email)).
		Updates(map[string]any{"email_verified": true, "email_verified_at": time.Now()}).Error; err != nil {
		t.Fatalf("mark verified: %v", err)
	}
}

// forgetSignUpLimit lets a test create several accounts from the one test address.
func (s *accountTestServer) forgetSignUpLimit() {
	s.mu.Lock()
	defer s.mu.Unlock()
	for key := range s.rateLimiter {
		if strings.HasPrefix(key, "account-signup:") {
			delete(s.rateLimiter, key)
		}
	}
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

// setTestSignInKeyCost lowers the sign-in key bcrypt cost for the duration of a test.
func setTestSignInKeyCost(t *testing.T) {
	t.Helper()
	previous := accountSignInKeyCost
	accountSignInKeyCost = bcrypt.MinCost
	t.Cleanup(func() { accountSignInKeyCost = previous })
}
