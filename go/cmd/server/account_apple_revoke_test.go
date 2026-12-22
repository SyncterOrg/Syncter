package main

import (
	"bytes"
	"encoding/json"
	"log"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/google/uuid"
)

const appleTestRefreshToken = "apple-refresh-123"

// appleRevokeTestServer is a fake Apple revoke endpoint. It records each form and
// answers with status.
type appleRevokeTestServer struct {
	server *httptest.Server
	mu     sync.Mutex
	status int
	forms  []url.Values
}

func newAppleRevokeTestServer(t *testing.T) *appleRevokeTestServer {
	t.Helper()
	fake := &appleRevokeTestServer{status: http.StatusOK}
	fake.server = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodPost || r.URL.Path != "/auth/revoke" {
			http.NotFound(w, r)
			return
		}
		if err := r.ParseForm(); err != nil {
			http.Error(w, "form", http.StatusBadRequest)
			return
		}
		fake.mu.Lock()
		defer fake.mu.Unlock()
		fake.forms = append(fake.forms, r.PostForm)
		w.WriteHeader(fake.status)
	}))
	t.Cleanup(fake.server.Close)
	t.Setenv("APPLE_REVOKE_ENDPOINT", fake.server.URL+"/auth/revoke")
	return fake
}

func (f *appleRevokeTestServer) setStatus(status int) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.status = status
}

func (f *appleRevokeTestServer) recorded() []url.Values {
	f.mu.Lock()
	defer f.mu.Unlock()
	return append([]url.Values(nil), f.forms...)
}

// appleSignInTestSetup returns a server with Apple configured against fakes. Apple
// returns refreshToken on the exchange.
func appleSignInTestSetup(t *testing.T, refreshToken string) (*accountTestServer, *accountTestOIDCProvider, *appleRevokeTestServer) {
	t.Helper()
	ts := deleteTestServer(t)
	fake := newAccountTestOIDCProvider(t)
	fake.setRefreshToken(refreshToken)
	socialTestUseOIDC(t, "apple", fake)
	revoke := newAppleRevokeTestServer(t)
	return ts, fake, revoke
}

// appleAccountForTest signs in with Apple on a new device and returns the account,
// its device id and the device.
func appleAccountForTest(t *testing.T, ts *accountTestServer, fake *accountTestOIDCProvider) (*User, string, sessionTestDevice, string) {
	t.Helper()
	device := newSessionTestDevice(t, "Phone")
	session := socialSignInForTest(t, ts, "apple", fake, device)
	user, err := ts.accountFindUserByEmail(fake.email)
	if err != nil {
		t.Fatalf("apple user: %v", err)
	}
	return user, deviceIDForUser(t, ts, user.ID), device, sessionString(t, session, "accessToken")
}

func appleIdentityForTest(t *testing.T, ts *accountTestServer, userID string) SocialIdentity {
	t.Helper()
	var identity SocialIdentity
	if err := ts.db.First(&identity, "user_id = ? AND provider = ?", userID, "apple").Error; err != nil {
		t.Fatalf("apple identity: %v", err)
	}
	return identity
}

func appleRevocationCountForTest(t *testing.T, ts *accountTestServer) int64 {
	t.Helper()
	var n int64
	if err := ts.db.Model(&AppleRevocation{}).Count(&n).Error; err != nil {
		t.Fatal(err)
	}
	return n
}

func TestAppleSignInKeepsRefreshTokenEncrypted(t *testing.T) {
	ts, fake, _ := appleSignInTestSetup(t, appleTestRefreshToken)
	user, _, _, _ := appleAccountForTest(t, ts, fake)

	identity := appleIdentityForTest(t, ts, user.ID)
	if identity.AppleRevokeToken == "" {
		t.Fatal("no Apple token kept")
	}
	if strings.Contains(identity.AppleRevokeToken, appleTestRefreshToken) {
		t.Fatal("Apple token is stored in plain text")
	}
	plain, err := ts.decryptString(identity.AppleRevokeToken)
	if err != nil || plain != appleTestRefreshToken {
		t.Fatalf("decrypted token = %q, %v", plain, err)
	}
	if identity.AppleRevokeHint != "refresh_token" {
		t.Fatalf("hint = %q, want refresh_token", identity.AppleRevokeHint)
	}

	// A later Apple sign-in replaces the kept token.
	fake.setRefreshToken("apple-refresh-456")
	socialSignInForTest(t, ts, "apple", fake, newSessionTestDevice(t, "Laptop"))
	identity = appleIdentityForTest(t, ts, user.ID)
	if plain, _ := ts.decryptString(identity.AppleRevokeToken); plain != "apple-refresh-456" {
		t.Fatalf("token after second sign-in = %q, want the new one", plain)
	}
}

func TestAppleSignInKeepsAccessTokenOnlyWithoutRefreshToken(t *testing.T) {
	ts, fake, _ := appleSignInTestSetup(t, "")
	user, _, _, _ := appleAccountForTest(t, ts, fake)

	identity := appleIdentityForTest(t, ts, user.ID)
	plain, _ := ts.decryptString(identity.AppleRevokeToken)
	if plain != "test-access-token" || identity.AppleRevokeHint != "access_token" {
		t.Fatalf("kept (%q, %q), want the access token", plain, identity.AppleRevokeHint)
	}
}

func TestAppleDeleteRevokesKeptToken(t *testing.T) {
	ts, fake, revoke := appleSignInTestSetup(t, appleTestRefreshToken)
	_, deviceID, device, token := appleAccountForTest(t, ts, fake)

	recorder := ts.deleteAccountSigned(t, token, deviceID, device)
	accountTestExpectStatus(t, recorder, http.StatusOK)

	forms := revoke.recorded()
	if len(forms) != 1 {
		t.Fatalf("revoke requests = %d, want 1", len(forms))
	}
	form := forms[0]
	if form.Get("client_id") != "test-client" || form.Get("client_secret") != "test-secret" ||
		form.Get("token") != appleTestRefreshToken || form.Get("token_type_hint") != "refresh_token" {
		t.Fatalf("revoke form = %v", form)
	}
	if n := appleRevocationCountForTest(t, ts); n != 0 {
		t.Fatalf("pending revocations = %d after a successful revoke, want 0", n)
	}
	if got := socialCountAccounts(t, ts, fake.email); got != 0 {
		t.Fatalf("account still exists")
	}
}

func TestAppleFailedRevokeStaysPendingAndDeletionStands(t *testing.T) {
	ts, fake, revoke := appleSignInTestSetup(t, appleTestRefreshToken)
	_, deviceID, device, token := appleAccountForTest(t, ts, fake)

	revoke.setStatus(http.StatusInternalServerError)
	recorder := ts.deleteAccountSigned(t, token, deviceID, device)
	accountTestExpectStatus(t, recorder, http.StatusOK)
	if got := socialCountAccounts(t, ts, fake.email); got != 0 {
		t.Fatalf("account still exists after failed revoke")
	}

	var pending []AppleRevocation
	if err := ts.db.Find(&pending).Error; err != nil || len(pending) != 1 {
		t.Fatalf("pending = %d, %v; want one row", len(pending), err)
	}
	if pending[0].Attempts != 1 || !pending[0].NextTryAt.After(time.Now().Add(50*time.Minute)) {
		t.Fatalf("attempts %d, next try %s; want 1 and about an hour away", pending[0].Attempts, pending[0].NextTryAt)
	}

	// The periodic pass sends it once Apple answers again.
	revoke.setStatus(http.StatusOK)
	if err := ts.db.Model(&AppleRevocation{}).Where("id = ?", pending[0].ID).
		Update("next_try_at", time.Now().Add(-time.Minute)).Error; err != nil {
		t.Fatal(err)
	}
	ts.sweepAppleRevocations()
	forms := revoke.recorded()
	if len(forms) != 2 || forms[1].Get("token") != appleTestRefreshToken {
		t.Fatalf("revoke requests = %d, want the retry with the kept token", len(forms))
	}
	if n := appleRevocationCountForTest(t, ts); n != 0 {
		t.Fatalf("pending revocations = %d after the retry, want 0", n)
	}
}

func TestAppleRevocationGivesUpAfterSevenDays(t *testing.T) {
	ts := deleteTestServer(t)
	revoke := newAppleRevokeTestServer(t)
	socialTestUseOIDC(t, "apple", newAccountTestOIDCProvider(t))
	revoke.setStatus(http.StatusInternalServerError)

	old, err := ts.encryptString("apple-refresh-old")
	if err != nil {
		t.Fatal(err)
	}
	now := time.Now()
	rows := []AppleRevocation{
		{ID: uuid.NewString(), Token: old, Hint: "refresh_token", NextTryAt: now.Add(-time.Hour), CreatedAt: now.Add(-8 * 24 * time.Hour)},
		{ID: uuid.NewString(), Token: old, Hint: "refresh_token", NextTryAt: now.Add(-time.Hour), CreatedAt: now.Add(-6 * 24 * time.Hour)},
	}
	for i := range rows {
		if err := ts.db.Create(&rows[i]).Error; err != nil {
			t.Fatal(err)
		}
	}

	ts.sweepAppleRevocations()

	var left []AppleRevocation
	if err := ts.db.Find(&left).Error; err != nil {
		t.Fatal(err)
	}
	if len(left) != 1 || left[0].ID != rows[1].ID || left[0].Attempts != 1 {
		t.Fatalf("left = %+v; want only the six-day-old row, after one attempt", left)
	}
	if forms := revoke.recorded(); len(forms) != 1 {
		t.Fatalf("revoke requests = %d, want 1 (the expired row is not sent)", len(forms))
	}
}

func TestAppleNoTokenInLogsOrResponses(t *testing.T) {
	var logs bytes.Buffer
	previous := log.Writer()
	log.SetOutput(&logs)
	t.Cleanup(func() { log.SetOutput(previous) })

	ts, fake, revoke := appleSignInTestSetup(t, appleTestRefreshToken)
	revoke.setStatus(http.StatusInternalServerError)
	device := newSessionTestDevice(t, "Phone")
	session := socialSignInForTest(t, ts, "apple", fake, device)
	sessionJSON, _ := json.Marshal(session)

	user, err := ts.accountFindUserByEmail(fake.email)
	if err != nil {
		t.Fatal(err)
	}
	recorder := ts.deleteAccountSigned(t, sessionString(t, session, "accessToken"), deviceIDForUser(t, ts, user.ID), device)
	accountTestExpectStatus(t, recorder, http.StatusOK)
	ts.sweepAppleRevocations()

	for name, text := range map[string]string{
		"logs":            logs.String(),
		"sign-in session": string(sessionJSON),
		"delete response": recorder.Body.String(),
	} {
		if strings.Contains(text, appleTestRefreshToken) {
			t.Fatalf("%s contains the Apple token", name)
		}
	}
	if !strings.Contains(logs.String(), "[apple-revoke] attempt 1 failed") {
		t.Fatalf("expected the failed attempt in the log, got %q", logs.String())
	}
}

func TestAppleNotConfiguredKeepsAndSendsNothing(t *testing.T) {
	ts, fake, revoke := appleSignInTestSetup(t, appleTestRefreshToken)
	_, deviceID, device, token := appleAccountForTest(t, ts, fake)

	// Apple sign-in is switched off before the account is deleted.
	t.Setenv("APPLE_CLIENT_ID", "")
	t.Setenv("APPLE_CLIENT_SECRET", "")
	recorder := ts.deleteAccountSigned(t, token, deviceID, device)
	accountTestExpectStatus(t, recorder, http.StatusOK)

	if forms := revoke.recorded(); len(forms) != 0 {
		t.Fatalf("revoke requests = %d, want none", len(forms))
	}
	if n := appleRevocationCountForTest(t, ts); n != 0 {
		t.Fatalf("pending revocations = %d, want none", n)
	}
}
