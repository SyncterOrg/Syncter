package main

import (
	"crypto/ed25519"
	"crypto/rand"
	"encoding/base64"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/golang-jwt/jwt/v4"
	"gorm.io/gorm"
)

// sessionTestDevice holds the client side of one device: its Ed25519 signing key
// and the registration sent to the server.
type sessionTestDevice struct {
	signing ed25519.PrivateKey
	reg     deviceRegistration
}

func newSessionTestDevice(t *testing.T, name string) sessionTestDevice {
	t.Helper()
	public, private, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		t.Fatalf("generate signing key: %v", err)
	}
	wrapping := make([]byte, 32)
	if _, err := rand.Read(wrapping); err != nil {
		t.Fatalf("generate wrapping key: %v", err)
	}
	return sessionTestDevice{
		signing: private,
		reg: deviceRegistration{
			Name:              name,
			Platform:          "macos",
			SigningPublicKey:  base64.StdEncoding.EncodeToString(public),
			WrappingPublicKey: base64.StdEncoding.EncodeToString(wrapping),
		},
	}
}

func sessionTestSignInKey(t *testing.T) string {
	t.Helper()
	raw := make([]byte, 32)
	if _, err := rand.Read(raw); err != nil {
		t.Fatalf("generate sign-in key: %v", err)
	}
	return base64.StdEncoding.EncodeToString(raw)
}

func sessionTestKDF(t *testing.T) kdfObject {
	t.Helper()
	salt := make([]byte, 16)
	if _, err := rand.Read(salt); err != nil {
		t.Fatalf("generate salt: %v", err)
	}
	return kdfObject{
		Algorithm:   kdfAlgorithmArgon2id,
		Salt:        base64.StdEncoding.EncodeToString(salt),
		MemoryKiB:   19456,
		Iterations:  2,
		Parallelism: 1,
	}
}

// signUpForTest creates an account through the new flow and returns its session.
func (s *accountTestServer) signUpForTest(t *testing.T, email string, device sessionTestDevice, signInKey string) map[string]any {
	t.Helper()
	recorder := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/signup", map[string]any{
		"email":     email,
		"signInKey": signInKey,
		"kdf":       sessionTestKDF(t),
		"device":    device.reg,
	}, "")
	accountTestExpectStatus(t, recorder, http.StatusCreated)
	return accountTestMap(t, recorder)["session"].(map[string]any)
}

// loginForTest signs in with the new flow and returns the session.
func (s *accountTestServer) loginForTest(t *testing.T, email string, device sessionTestDevice, signInKey string) map[string]any {
	t.Helper()
	recorder := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/login", map[string]any{
		"email":     email,
		"signInKey": signInKey,
		"device":    device.reg,
	}, "")
	accountTestExpectStatus(t, recorder, http.StatusOK)
	return accountTestMap(t, recorder)["session"].(map[string]any)
}

func sessionString(t *testing.T, session map[string]any, key string) string {
	t.Helper()
	value, ok := session[key].(string)
	if !ok || value == "" {
		t.Fatalf("session %q missing: %v", key, session)
	}
	return value
}

func sessionDeviceID(t *testing.T, session map[string]any) string {
	t.Helper()
	device, ok := session["device"].(map[string]any)
	if !ok {
		t.Fatalf("session has no device: %v", session)
	}
	return device["id"].(string)
}

// refreshForTest runs the two-step device refresh: get a challenge, then sign it.
func (s *accountTestServer) refreshForTest(t *testing.T, deviceID, refreshToken string, device sessionTestDevice) *httptest.ResponseRecorder {
	t.Helper()
	challenge := s.challengeForTest(t, deviceID)
	signature := base64.StdEncoding.EncodeToString(ed25519.Sign(device.signing, []byte(sessionRefreshDomain+"\n"+deviceID+"\n"+challenge)))
	return accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/session/refresh", map[string]any{
		"deviceId":     deviceID,
		"refreshToken": refreshToken,
		"challenge":    challenge,
		"signature":    signature,
	}, "")
}

func (s *accountTestServer) challengeForTest(t *testing.T, deviceID string) string {
	t.Helper()
	recorder := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/session/challenge", map[string]any{"deviceId": deviceID}, "")
	accountTestExpectStatus(t, recorder, http.StatusOK)
	return accountTestMap(t, recorder)["challenge"].(string)
}

func (s *accountTestServer) confirmEmailForTest(t *testing.T, token string) {
	t.Helper()
	code := s.mailer.LastCode(accountOTPPurposeSignupVerify)
	recorder := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/email/confirm", map[string]any{"code": code}, token)
	accountTestExpectStatus(t, recorder, http.StatusOK)
}

func TestSignUpIssuesDeviceSessionAndSixDigitCode(t *testing.T) {
	s := newAccountTestServer(t)
	device := newSessionTestDevice(t, "Sam's MacBook Pro")
	session := s.signUpForTest(t, "Person@Example.com", device, sessionTestSignInKey(t))

	if session["emailVerified"] != false {
		t.Fatalf("new account must start unverified: %v", session)
	}
	if session["email"] != "person@example.com" {
		t.Fatalf("email not normalised: %v", session["email"])
	}
	if sessionDeviceID(t, session) == "" {
		t.Fatal("device id missing")
	}
	code := s.mailer.LastCode(accountOTPPurposeSignupVerify)
	if len(code) != 6 {
		t.Fatalf("sign-up code length = %d, want 6", len(code))
	}
	if s.mailer.Count(accountOTPPurposeSignupVerify) != 1 {
		t.Fatalf("expected exactly one sign-up code mail")
	}
}

func TestSignUpRejectsBadInputAndDuplicates(t *testing.T) {
	s := newAccountTestServer(t)
	device := newSessionTestDevice(t, "Phone")
	key := sessionTestSignInKey(t)
	badDevice := device.reg
	badDevice.Platform = "toaster"
	shortKey := base64.StdEncoding.EncodeToString([]byte("short"))
	badKDF := sessionTestKDF(t)
	badKDF.Iterations = 1

	cases := []struct {
		name   string
		body   map[string]any
		status int
		code   string
	}{
		{"no at sign", map[string]any{"email": "nope", "signInKey": key, "kdf": sessionTestKDF(t), "device": device.reg}, 400, "email_invalid"},
		{"short sign-in key", map[string]any{"email": "a@example.com", "signInKey": shortKey, "kdf": sessionTestKDF(t), "device": device.reg}, 400, "sign_in_key_invalid"},
		{"weak kdf", map[string]any{"email": "a@example.com", "signInKey": key, "kdf": badKDF, "device": device.reg}, 400, "kdf_invalid"},
		{"unknown platform", map[string]any{"email": "a@example.com", "signInKey": key, "kdf": sessionTestKDF(t), "device": badDevice}, 400, "device_invalid"},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			recorder := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/signup", tc.body, "")
			accountTestExpectStatus(t, recorder, tc.status)
			if got := accountTestMap(t, recorder)["code"]; got != tc.code {
				t.Fatalf("code = %v, want %s", got, tc.code)
			}
		})
	}

	s.signUpForTest(t, "dup@example.com", device, key)
	recorder := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/signup", map[string]any{
		"email": "DUP@example.com", "signInKey": key, "kdf": sessionTestKDF(t), "device": device.reg,
	}, "")
	accountTestExpectStatus(t, recorder, http.StatusConflict)
}

func TestKDFForUnknownEmailIsStable(t *testing.T) {
	s := newAccountTestServer(t)
	kdfFor := func(email string) map[string]any {
		recorder := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/kdf", map[string]any{"email": email}, "")
		accountTestExpectStatus(t, recorder, http.StatusOK)
		return accountTestMap(t, recorder)["kdf"].(map[string]any)
	}

	first := kdfFor("nobody@example.com")
	second := kdfFor("NOBODY@example.com")
	if first["salt"] != second["salt"] || first["salt"] == "" {
		t.Fatalf("unknown email salt is not stable: %v vs %v", first["salt"], second["salt"])
	}
	if first["algorithm"] != kdfAlgorithmArgon2id || first["memoryKiB"].(float64) != kdfDefaultMemoryKiB {
		t.Fatalf("unknown email parameters differ from defaults: %v", first)
	}

	device := newSessionTestDevice(t, "Phone")
	s.signUpForTest(t, "known@example.com", device, sessionTestSignInKey(t))
	known := kdfFor("known@example.com")
	if known["memoryKiB"].(float64) != 19456 || known["iterations"].(float64) != 2 {
		t.Fatalf("known account returned wrong stored parameters: %v", known)
	}
	if known["salt"] == first["salt"] {
		t.Fatal("known account must not get the fake salt")
	}
}

func TestEmailCodeConfirmsAndResendIsRateLimited(t *testing.T) {
	s := newAccountTestServer(t)
	device := newSessionTestDevice(t, "Phone")
	session := s.signUpForTest(t, "confirm@example.com", device, sessionTestSignInKey(t))
	token := sessionString(t, session, "accessToken")

	wrong := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/email/confirm", map[string]any{"code": "000000"}, token)
	if wrong.Code == http.StatusOK {
		t.Fatalf("wrong code accepted: %s", wrong.Body.String())
	}

	resend := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/email/code", nil, token)
	accountTestExpectStatus(t, resend, http.StatusTooManyRequests)

	s.confirmEmailForTest(t, token)
	again := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/email/confirm", map[string]any{"code": "000000"}, token)
	accountTestExpectStatus(t, again, http.StatusOK)
	if accountTestMap(t, again)["alreadyVerified"] != true {
		t.Fatalf("confirmed account should report alreadyVerified: %s", again.Body.String())
	}
}

func TestUnconfirmedAccountCannotSignInOnSecondDevice(t *testing.T) {
	s := newAccountTestServer(t)
	first := newSessionTestDevice(t, "First")
	second := newSessionTestDevice(t, "Second")
	key := sessionTestSignInKey(t)
	session := s.signUpForTest(t, "pending@example.com", first, key)

	blocked := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/login", map[string]any{
		"email": "pending@example.com", "signInKey": key, "device": second.reg,
	}, "")
	accountTestExpectStatus(t, blocked, http.StatusForbidden)
	if accountTestMap(t, blocked)["code"] != "email_unconfirmed" {
		t.Fatalf("unexpected body: %s", blocked.Body.String())
	}

	s.confirmEmailForTest(t, sessionString(t, session, "accessToken"))
	s.loginForTest(t, "pending@example.com", second, key)
}

func TestLoginRejectsWrongKeyAndUnknownEmailEquallyWithoutSecrets(t *testing.T) {
	s := newAccountTestServer(t)
	device := newSessionTestDevice(t, "Phone")
	key := sessionTestSignInKey(t)
	s.signUpForTest(t, "known2@example.com", device, key)

	wrongKey := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/login", map[string]any{
		"email": "known2@example.com", "signInKey": sessionTestSignInKey(t), "device": device.reg,
	}, "")
	unknown := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/login", map[string]any{
		"email": "ghost@example.com", "signInKey": key, "device": device.reg,
	}, "")
	accountTestExpectStatus(t, wrongKey, http.StatusUnauthorized)
	accountTestExpectStatus(t, unknown, http.StatusUnauthorized)
	if wrongKey.Body.String() != unknown.Body.String() {
		t.Fatalf("wrong key and unknown email answer differently: %q vs %q", wrongKey.Body.String(), unknown.Body.String())
	}
}

func TestLoginWithMFAEmailCompletesIntoDeviceSession(t *testing.T) {
	s := newAccountTestServer(t)
	device := newSessionTestDevice(t, "Phone")
	key := sessionTestSignInKey(t)
	session := s.signUpForTest(t, "mfa@example.com", device, key)
	s.confirmEmailForTest(t, sessionString(t, session, "accessToken"))

	user, err := s.accountFindUserByEmail("mfa@example.com")
	if err != nil {
		t.Fatalf("find user: %v", err)
	}
	if err := s.db.Create(&MFAFactor{ID: "factor-" + user.ID, UserID: user.ID, EmailEnabled: true}).Error; err != nil {
		t.Fatalf("enable email MFA: %v", err)
	}

	second := newSessionTestDevice(t, "Laptop")
	challenge := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/login", map[string]any{
		"email": "mfa@example.com", "signInKey": key, "device": second.reg,
	}, "")
	accountTestExpectStatus(t, challenge, http.StatusOK)
	challengeBody := accountTestMap(t, challenge)
	if challengeBody["mfaRequired"] != true {
		t.Fatalf("expected MFA challenge: %s", challenge.Body.String())
	}
	code, err := s.accountCreateOTP(user.ID, accountOTPPurposeMFAEmail)
	if err != nil {
		t.Fatalf("create MFA code: %v", err)
	}

	done := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/login/mfa", map[string]any{
		"challengeToken": challengeBody["challengeToken"],
		"code":           code,
		"method":         "email",
		"device":         second.reg,
	}, "")
	accountTestExpectStatus(t, done, http.StatusOK)
	newSession := accountTestMap(t, done)["session"].(map[string]any)
	if sessionDeviceID(t, newSession) == sessionDeviceID(t, session) {
		t.Fatal("MFA completion must register a new device")
	}

	replay := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/login/mfa", map[string]any{
		"challengeToken": challengeBody["challengeToken"],
		"code":           code,
		"method":         "email",
		"device":         second.reg,
	}, "")
	accountTestExpectStatus(t, replay, http.StatusUnauthorized)
}

func TestSessionRefreshLifecycle(t *testing.T) {
	s := newAccountTestServer(t)
	device := newSessionTestDevice(t, "Phone")
	session := s.signUpForTest(t, "refresh@example.com", device, sessionTestSignInKey(t))
	deviceID := sessionDeviceID(t, session)
	refreshToken := sessionString(t, session, "refreshToken")

	// Refresh works without any access token.
	first := s.refreshForTest(t, deviceID, refreshToken, device)
	accountTestExpectStatus(t, first, http.StatusOK)
	rotated := accountTestMap(t, first)
	nextRefresh := rotated["refreshToken"].(string)
	if nextRefresh == refreshToken {
		t.Fatal("refresh token was not rotated")
	}
	if _, err := s.verifyAccessTokenForTest(rotated["accessToken"].(string)); err != nil {
		t.Fatalf("new access token invalid: %v", err)
	}

	// A replay within the retry window (a network retry) gets a fresh pair.
	retry := s.refreshForTest(t, deviceID, refreshToken, device)
	accountTestExpectStatus(t, retry, http.StatusOK)
	retried := accountTestMap(t, retry)
	retriedRefresh := retried["refreshToken"].(string)

	// Once the window has passed, using a replaced token ends the session.
	s.backdateReplacedRefreshTokens(t, deviceID)
	reuse := s.refreshForTest(t, deviceID, nextRefresh, device)
	accountTestExpectStatus(t, reuse, http.StatusUnauthorized)
	if accountTestMap(t, reuse)["code"] != "session_ended" {
		t.Fatalf("reused refresh token after window: %s", reuse.Body.String())
	}
	ended := accountTestDo(t, s.mux, http.MethodGet, "/api/v1/accounts/devices", nil, retried["accessToken"].(string))
	accountTestExpectStatus(t, ended, http.StatusUnauthorized)
	if accountTestMap(t, ended)["code"] != "session_ended" {
		t.Fatalf("access token of an ended session: %s", ended.Body.String())
	}
	last := s.refreshForTest(t, deviceID, retriedRefresh, device)
	accountTestExpectStatus(t, last, http.StatusUnauthorized)
	if accountTestMap(t, last)["code"] != "session_ended" {
		t.Fatalf("refresh after session ended: %s", last.Body.String())
	}
}

// Two programs of one device renew with the same token, and the second one reads the
// device before the first one has written its new token. Both go on.
func TestTwoRenewalsAtTheSameTimeBothGoOn(t *testing.T) {
	s := newAccountTestServer(t)
	device := newSessionTestDevice(t, "Laptop")
	session := s.signUpForTest(t, "same-time@example.com", device, sessionTestSignInKey(t))
	deviceID, token := sessionDeviceID(t, session), sessionString(t, session, "refreshToken")
	var faster *httptest.ResponseRecorder
	raced := false
	if err := s.db.Callback().Update().Before("gorm:begin_transaction").Register("test:race", func(tx *gorm.DB) {
		if raced || tx.Statement.Table != "devices" {
			return
		}
		raced = true
		faster = s.refreshForTest(t, deviceID, token, device)
	}); err != nil {
		t.Fatal(err)
	}
	slower := s.refreshForTest(t, deviceID, token, device)
	accountTestExpectStatus(t, faster, http.StatusOK)
	accountTestExpectStatus(t, slower, http.StatusOK)
	next := s.refreshForTest(t, deviceID, accountTestMap(t, faster)["refreshToken"].(string), device)
	accountTestExpectStatus(t, next, http.StatusOK)
}

// A replaced token works for one minute, counted from its replacement. Using it does not
// prolong that, and it never works for another device.
func TestReplacedRefreshTokenWorksForOneMinute(t *testing.T) {
	s := newAccountTestServer(t)
	phone, laptop := newSessionTestDevice(t, "Phone"), newSessionTestDevice(t, "Laptop")
	key := sessionTestSignInKey(t)
	session := s.signUpForTest(t, "minute@example.com", phone, key)
	s.confirmEmailForTest(t, sessionString(t, session, "accessToken"))
	phoneID, old := sessionDeviceID(t, session), sessionString(t, session, "refreshToken")
	other := s.loginForTest(t, "minute@example.com", laptop, key)
	accountTestExpectStatus(t, s.refreshForTest(t, phoneID, old, phone), http.StatusOK)

	stolen := s.refreshForTest(t, sessionDeviceID(t, other), old, laptop)
	if code := accountTestMap(t, stolen)["code"]; code != "refresh_token_invalid" {
		t.Fatalf("token of another device: %s", stolen.Body.String())
	}
	accountTestExpectStatus(t, s.refreshForTest(t, sessionDeviceID(t, other), sessionString(t, other, "refreshToken"), laptop), http.StatusOK)

	s.ageReplacedRefreshTokens(t, phoneID, 55*time.Second)
	accountTestExpectStatus(t, s.refreshForTest(t, phoneID, old, phone), http.StatusOK)
	s.ageReplacedRefreshTokens(t, phoneID, 10*time.Second)
	late := s.refreshForTest(t, phoneID, old, phone)
	if code := accountTestMap(t, late)["code"]; late.Code != http.StatusUnauthorized || code != "session_ended" {
		t.Fatalf("replaced token after 65 seconds: %d %s", late.Code, late.Body.String())
	}
}

func TestSessionRefreshRejectsReusedChallengeAndBadSignature(t *testing.T) {
	s := newAccountTestServer(t)
	device := newSessionTestDevice(t, "Phone")
	session := s.signUpForTest(t, "sig@example.com", device, sessionTestSignInKey(t))
	deviceID := sessionDeviceID(t, session)
	refreshToken := sessionString(t, session, "refreshToken")

	// A signature from another key is refused, and it uses up the challenge.
	challenge := s.challengeForTest(t, deviceID)
	other := newSessionTestDevice(t, "Other")
	badSig := base64.StdEncoding.EncodeToString(ed25519.Sign(other.signing, []byte(sessionRefreshDomain+"\n"+deviceID+"\n"+challenge)))
	wrongSig := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/session/refresh", map[string]any{
		"deviceId": deviceID, "refreshToken": refreshToken, "challenge": challenge, "signature": badSig,
	}, "")
	accountTestExpectStatus(t, wrongSig, http.StatusUnauthorized)
	if accountTestMap(t, wrongSig)["code"] != "signature_invalid" {
		t.Fatalf("signature from another key: %s", wrongSig.Body.String())
	}

	// The same challenge with the right key is refused: each challenge works once.
	goodSig := base64.StdEncoding.EncodeToString(ed25519.Sign(device.signing, []byte(sessionRefreshDomain+"\n"+deviceID+"\n"+challenge)))
	reused := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/session/refresh", map[string]any{
		"deviceId": deviceID, "refreshToken": refreshToken, "challenge": challenge, "signature": goodSig,
	}, "")
	accountTestExpectStatus(t, reused, http.StatusUnauthorized)
	if accountTestMap(t, reused)["code"] != "challenge_invalid" {
		t.Fatalf("reused challenge accepted: %s", reused.Body.String())
	}

	// A challenge issued for one device cannot be used for another.
	challenge = s.challengeForTest(t, deviceID)
	goodSig = base64.StdEncoding.EncodeToString(ed25519.Sign(device.signing, []byte(sessionRefreshDomain+"\n"+deviceID+"\n"+challenge)))
	otherID := "11111111-1111-1111-1111-111111111111"
	mismatch := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/session/refresh", map[string]any{
		"deviceId": otherID, "refreshToken": refreshToken, "challenge": challenge, "signature": goodSig,
	}, "")
	accountTestExpectStatus(t, mismatch, http.StatusUnauthorized)
	if accountTestMap(t, mismatch)["code"] != "challenge_invalid" {
		t.Fatalf("challenge for another device accepted: %s", mismatch.Body.String())
	}

	// A failed attempt does not rotate the refresh token, so a fresh attempt works.
	ok := s.refreshForTest(t, deviceID, refreshToken, device)
	accountTestExpectStatus(t, ok, http.StatusOK)
}

func TestSessionRefreshRejectsExpiredChallengeAndExpiredRefreshToken(t *testing.T) {
	s := newAccountTestServer(t)
	device := newSessionTestDevice(t, "Phone")
	session := s.signUpForTest(t, "expiry@example.com", device, sessionTestSignInKey(t))
	deviceID := sessionDeviceID(t, session)
	refreshToken := sessionString(t, session, "refreshToken")

	challenge := s.challengeForTest(t, deviceID)
	if err := s.db.Model(&SessionChallenge{}).Where("id = ?", sessionHashToken(challenge)).
		Update("expires_at", time.Now().Add(-time.Second)).Error; err != nil {
		t.Fatalf("expire challenge: %v", err)
	}
	signature := base64.StdEncoding.EncodeToString(ed25519.Sign(device.signing, []byte(sessionRefreshDomain+"\n"+deviceID+"\n"+challenge)))
	expired := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/session/refresh", map[string]any{
		"deviceId": deviceID, "refreshToken": refreshToken, "challenge": challenge, "signature": signature,
	}, "")
	accountTestExpectStatus(t, expired, http.StatusUnauthorized)
	if accountTestMap(t, expired)["code"] != "challenge_invalid" {
		t.Fatalf("expired challenge accepted: %s", expired.Body.String())
	}

	if err := s.db.Model(&Device{}).Where("id = ?", deviceID).
		Update("refresh_expires_at", time.Now().Add(-time.Hour)).Error; err != nil {
		t.Fatalf("expire refresh token: %v", err)
	}
	old := s.refreshForTest(t, deviceID, refreshToken, device)
	accountTestExpectStatus(t, old, http.StatusUnauthorized)
	if accountTestMap(t, old)["code"] != "refresh_token_expired" {
		t.Fatalf("expired refresh token accepted: %s", old.Body.String())
	}
}

func (s *accountTestServer) verifyAccessTokenForTest(token string) (*Claims, error) {
	claims := &Claims{}
	_, err := jwt.ParseWithClaims(token, claims, func(*jwt.Token) (interface{}, error) {
		return []byte(s.jwtSecret), nil
	}, jwt.WithValidMethods([]string{jwt.SigningMethodHS256.Alg()}))
	return claims, err
}

func TestAccessTokenIsFifteenMinutes(t *testing.T) {
	s := newAccountTestServer(t)
	device := newSessionTestDevice(t, "Phone")
	session := s.signUpForTest(t, "ttl@example.com", device, sessionTestSignInKey(t))

	claims, err := s.verifyAccessTokenForTest(sessionString(t, session, "accessToken"))
	if err != nil {
		t.Fatalf("parse access token: %v", err)
	}
	if ttl := claims.ExpiresAt.Time.Sub(claims.IssuedAt.Time); ttl != sessionAccessTTL {
		t.Fatalf("access token lifetime = %v, want %v", ttl, sessionAccessTTL)
	}

	user, err := s.accountFindUserByEmail("ttl@example.com")
	if err != nil {
		t.Fatalf("find user: %v", err)
	}
	stale, err := s.signAccessToken(user, sessionDeviceID(t, session), time.Now().Add(-sessionAccessTTL-time.Minute))
	if err != nil {
		t.Fatalf("sign stale token: %v", err)
	}
	expired := accountTestDo(t, s.mux, http.MethodGet, "/api/v1/accounts/devices", nil, stale)
	accountTestExpectStatus(t, expired, http.StatusUnauthorized)
}

func TestDeviceListRenameAndSignOut(t *testing.T) {
	s := newAccountTestServer(t)
	phone := newSessionTestDevice(t, "Phone")
	key := sessionTestSignInKey(t)
	signUp := s.signUpForTest(t, "devices@example.com", phone, key)
	phoneID := sessionDeviceID(t, signUp)
	phoneToken := sessionString(t, signUp, "accessToken")

	laptop := newSessionTestDevice(t, "Laptop")
	s.confirmEmailForTest(t, phoneToken)
	laptopSession := s.loginForTest(t, "devices@example.com", laptop, key)
	laptopID := sessionDeviceID(t, laptopSession)
	laptopToken := sessionString(t, laptopSession, "accessToken")

	list := accountTestDo(t, s.mux, http.MethodGet, "/api/v1/accounts/devices", nil, laptopToken)
	accountTestExpectStatus(t, list, http.StatusOK)
	devices := accountTestMap(t, list)["devices"].([]any)
	if len(devices) != 2 {
		t.Fatalf("device count = %d, want 2", len(devices))
	}
	for _, raw := range devices {
		view := raw.(map[string]any)
		if view["current"] == true && view["id"] != laptopID {
			t.Fatalf("current flag on wrong device: %v", view)
		}
	}

	rename := accountTestDo(t, s.mux, http.MethodPatch, "/api/v1/accounts/devices/"+phoneID, map[string]any{"name": "  Work phone  "}, laptopToken)
	accountTestExpectStatus(t, rename, http.StatusOK)
	if name := accountTestMap(t, rename)["device"].(map[string]any)["name"]; name != "Work phone" {
		t.Fatalf("rename returned %v", name)
	}
	empty := accountTestDo(t, s.mux, http.MethodPatch, "/api/v1/accounts/devices/"+phoneID, map[string]any{"name": "   "}, laptopToken)
	accountTestExpectStatus(t, empty, http.StatusBadRequest)

	self := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/devices/"+laptopID+"/sign-out", nil, laptopToken)
	accountTestExpectStatus(t, self, http.StatusBadRequest)

	signOut := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/devices/"+phoneID+"/sign-out", nil, laptopToken)
	accountTestExpectStatus(t, signOut, http.StatusOK)

	wiped := accountTestDo(t, s.mux, http.MethodGet, "/api/v1/accounts/devices", nil, phoneToken)
	accountTestExpectStatus(t, wiped, http.StatusUnauthorized)
	if accountTestMap(t, wiped)["code"] != "device_wipe_required" {
		t.Fatalf("signed-out device request: %s", wiped.Body.String())
	}
	refresh := s.refreshForTest(t, phoneID, sessionString(t, signUp, "refreshToken"), phone)
	accountTestExpectStatus(t, refresh, http.StatusUnauthorized)
	if accountTestMap(t, refresh)["code"] != "device_wipe_required" {
		t.Fatalf("signed-out device refresh: %s", refresh.Body.String())
	}

	list = accountTestDo(t, s.mux, http.MethodGet, "/api/v1/accounts/devices", nil, laptopToken)
	if got := len(accountTestMap(t, list)["devices"].([]any)); got != 1 {
		t.Fatalf("after sign-out device count = %d, want 1", got)
	}
}

func TestDeviceCannotTouchAnotherAccountsDevice(t *testing.T) {
	s := newAccountTestServer(t)
	owner := newSessionTestDevice(t, "Owner")
	ownerSession := s.signUpForTest(t, "owner@example.com", owner, sessionTestSignInKey(t))
	ownerID := sessionDeviceID(t, ownerSession)

	intruder := newSessionTestDevice(t, "Intruder")
	intruderSession := s.signUpForTest(t, "intruder@example.com", intruder, sessionTestSignInKey(t))
	intruderToken := sessionString(t, intruderSession, "accessToken")

	rename := accountTestDo(t, s.mux, http.MethodPatch, "/api/v1/accounts/devices/"+ownerID, map[string]any{"name": "Mine"}, intruderToken)
	accountTestExpectStatus(t, rename, http.StatusNotFound)
	signOut := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/devices/"+ownerID+"/sign-out", nil, intruderToken)
	accountTestExpectStatus(t, signOut, http.StatusNotFound)
}

func TestLongDeviceNameIsRejected(t *testing.T) {
	s := newAccountTestServer(t)
	device := newSessionTestDevice(t, strings.Repeat("x", 65))
	recorder := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/signup", map[string]any{
		"email": "long@example.com", "signInKey": sessionTestSignInKey(t), "kdf": sessionTestKDF(t), "device": device.reg,
	}, "")
	accountTestExpectStatus(t, recorder, http.StatusBadRequest)
}

// A server that lost its database, or runs on an older copy of it, does not know the
// device. That is no reason to delete its keys: the session has ended.
func TestUnknownDeviceKeepsItsKeys(t *testing.T) {
	for _, lost := range []any{&Device{}, &User{}} {
		s := newAccountTestServer(t)
		device := newSessionTestDevice(t, "Phone")
		session := s.signUpForTest(t, "lost@example.com", device, sessionTestSignInKey(t))
		token, deviceID := sessionString(t, session, "accessToken"), sessionDeviceID(t, session)
		if err := s.db.Where("1 = 1").Delete(lost).Error; err != nil {
			t.Fatal(err)
		}
		answers := []*httptest.ResponseRecorder{s.refreshForTest(t, deviceID, sessionString(t, session, "refreshToken"), device)}
		if _, ok := lost.(*Device); ok {
			answers = append(answers, accountTestDo(t, s.mux, http.MethodGet, "/api/v1/accounts/devices", nil, token),
				s.deleteAccountSigned(t, token, deviceID, device))
		}
		for _, answer := range answers {
			if answer.Code != http.StatusUnauthorized || accountTestMap(t, answer)["code"] != "session_ended" {
				t.Errorf("%T lost: answer = %d %s, want session_ended", lost, answer.Code, answer.Body.String())
			}
		}

		// Without the records of deleted accounts nothing is known about the device.
		if err := s.db.Migrator().DropTable(&DeletedDevice{}); err != nil {
			t.Fatal(err)
		}
		unread := s.refreshForTest(t, deviceID, sessionString(t, session, "refreshToken"), device)
		if unread.Code != http.StatusInternalServerError {
			t.Errorf("%T lost and records unread: answer = %d %s, want a server error", lost, unread.Code, unread.Body.String())
		}
	}
}

// A wipe cannot be undone. A database that does not answer is a server error, and never
// an order to wipe.
func TestDatabaseErrorNeverAsksForAWipe(t *testing.T) {
	for _, table := range []any{&Device{}, &SessionChallenge{}, &User{}} {
		s := newAccountTestServer(t)
		device := newSessionTestDevice(t, "Phone")
		session := s.signUpForTest(t, "unread@example.com", device, sessionTestSignInKey(t))
		s.markVerifiedForTest(t, "unread@example.com")
		token, deviceID := sessionString(t, session, "accessToken"), sessionDeviceID(t, session)
		challenge := s.challengeForTest(t, deviceID)
		message := sessionRefreshDomain + "\n" + deviceID + "\n" + challenge
		body := map[string]any{
			"deviceId": deviceID, "refreshToken": sessionString(t, session, "refreshToken"), "challenge": challenge,
			"signature": base64.StdEncoding.EncodeToString(ed25519.Sign(device.signing, []byte(message))),
		}
		if err := s.db.Migrator().DropTable(table); err != nil {
			t.Fatal(err)
		}
		renewal := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/session/refresh", body, "")
		if renewal.Code != http.StatusInternalServerError || strings.Contains(renewal.Body.String(), "wipe") {
			t.Errorf("%T unread: renewal = %d %s", table, renewal.Code, renewal.Body.String())
		}
		call := accountTestDo(t, s.mux, http.MethodGet, "/api/v1/accounts/keys", nil, token)
		if strings.Contains(call.Body.String(), "wipe") {
			t.Errorf("%T unread: call = %d %s", table, call.Code, call.Body.String())
		}
	}
}

func TestSignInDuringADatabaseErrorDoesNotBlameThePassword(t *testing.T) {
	a := newPasswordTestAccount(t, "blame@example.com")
	if err := a.s.db.Migrator().DropTable(&User{}); err != nil {
		t.Fatal(err)
	}
	if got := a.signInStatus(t, a.key); got != http.StatusInternalServerError {
		t.Fatalf("sign-in = %d, want 500", got)
	}
}

// Somebody who signed up with another person's address must not get enough codes to
// guess one.
func TestSignUpCodesAreLimitedPerDay(t *testing.T) {
	s := newAccountTestServer(t)
	token := sessionString(t, s.signUpForTest(t, "guess@example.com", newSessionTestDevice(t, "Phone"), sessionTestSignInKey(t)), "accessToken")
	last := 0
	for range accountSignUpCodesPerDay + 1 {
		s.clearCooldowns()
		s.mu.Lock()
		for key := range s.rateLimiter {
			if strings.HasPrefix(key, "account-signup-code:ip:") {
				delete(s.rateLimiter, key)
			}
		}
		s.mu.Unlock()
		last = accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/email/code", map[string]any{}, token).Code
	}
	if last != http.StatusTooManyRequests {
		t.Fatalf("code %d of the day = %d, want 429", accountSignUpCodesPerDay+1, last)
	}
}

// Deleting the account and signing up again gives a new account ID, but no new codes.
func TestSignUpCodesStayLimitedAfterDeletingTheAccount(t *testing.T) {
	s := deleteTestServer(t)
	for range accountSignUpCodesPerDay + 2 {
		s.mu.Lock()
		for key := range s.rateLimiter {
			if !strings.HasPrefix(key, "signup-code-day:") {
				delete(s.rateLimiter, key)
			}
		}
		s.mu.Unlock()
		device := newSessionTestDevice(t, "Phone")
		session := s.signUpForTest(t, "victim@example.com", device, sessionTestSignInKey(t))
		accountTestExpectStatus(t, s.deleteAccountSigned(t, sessionString(t, session, "accessToken"), sessionDeviceID(t, session), device), http.StatusOK)
	}
	if sent := s.mailer.Count(accountOTPPurposeSignupVerify); sent != accountSignUpCodesPerDay {
		t.Fatalf("codes sent to one address = %d, want %d", sent, accountSignUpCodesPerDay)
	}
}

// A database that does not answer must not look like a wrong password.
func TestKDFRouteReportsADatabaseError(t *testing.T) {
	s := newAccountTestServer(t)
	if err := s.db.Migrator().DropTable(&User{}); err != nil {
		t.Fatal(err)
	}
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/kdf", map[string]any{"email": "a@example.com"}, ""), http.StatusInternalServerError)
}
