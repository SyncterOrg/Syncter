package main

import (
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/pquerna/otp/totp"
)

// passwordTestAccount is an email account with a key bundle and a password copy.
// The phone is the device that holds the keys.
type passwordTestAccount struct {
	s          *accountTestServer
	email      string
	key        string
	phone      sessionTestDevice
	phoneToken string
	phoneID    string
}

func newPasswordTestAccount(t *testing.T, email string) passwordTestAccount {
	t.Helper()
	s := newAccountTestServer(t)
	key, phone, session := s.keysTestAccount(t, email)
	token := sessionString(t, session, "accessToken")
	accountTestExpectStatus(t, s.putBundleForTest(t, token, 0), http.StatusOK)
	accountTestExpectStatus(t, s.putCopyForTest(t, token, map[string]any{
		"kind": keyCopyPassword,
		"kdf":  sessionTestKDF(t),
	}), http.StatusOK)
	return passwordTestAccount{
		s:          s,
		email:      email,
		key:        key,
		phone:      phone,
		phoneToken: token,
		phoneID:    sessionDeviceID(t, session),
	}
}

// fresh clears cooldowns and rate limits, so one test can make many calls.
func (a passwordTestAccount) fresh() {
	a.s.clearCooldowns()
	a.s.resetRateLimits()
}

// signIn signs in on a new laptop with key and returns the session.
func (a passwordTestAccount) signIn(t *testing.T, name, key string) (sessionTestDevice, map[string]any) {
	t.Helper()
	a.fresh()
	device := newSessionTestDevice(t, name)
	return device, a.s.loginForTest(t, a.email, device, key)
}

// signInStatus tries a sign-in key and returns the HTTP status.
func (a passwordTestAccount) signInStatus(t *testing.T, key string) int {
	t.Helper()
	a.fresh()
	device := newSessionTestDevice(t, "Probe")
	recorder := accountTestDo(t, a.s.mux, http.MethodPost, "/api/v1/accounts/login", map[string]any{
		"email":     a.email,
		"signInKey": key,
		"device":    device.reg,
	}, "")
	return recorder.Code
}

// requestResetCode asks for a reset code and returns the code that was emailed.
func (a passwordTestAccount) requestResetCode(t *testing.T) string {
	t.Helper()
	a.fresh()
	recorder := accountTestDo(t, a.s.mux, http.MethodPost, "/api/v1/accounts/password/reset/code",
		map[string]any{"email": a.email}, "")
	accountTestExpectStatus(t, recorder, http.StatusOK)
	return a.s.mailer.LastCode(accountOTPPurposePasswordReset)
}

func (a passwordTestAccount) reset(t *testing.T, body map[string]any) *httptest.ResponseRecorder {
	t.Helper()
	a.fresh()
	return accountTestDo(t, a.s.mux, http.MethodPost, "/api/v1/accounts/password/reset", body, "")
}

func (a passwordTestAccount) resetBody(t *testing.T, code, newKey string) map[string]any {
	t.Helper()
	return map[string]any{"email": a.email, "code": code, "signInKey": newKey, "kdf": sessionTestKDF(t)}
}

// passwordCopyForTest returns the stored password copy, or nil when there is none.
func (a passwordTestAccount) passwordCopyForTest(t *testing.T, token string) map[string]any {
	t.Helper()
	a.fresh()
	recorder := accountTestDo(t, a.s.mux, http.MethodGet, "/api/v1/accounts/keys/copies/password", nil, token)
	if recorder.Code == http.StatusNotFound {
		return nil
	}
	accountTestExpectStatus(t, recorder, http.StatusOK)
	return accountTestMap(t, recorder)["copy"].(map[string]any)
}

func (a passwordTestAccount) enableTOTP(t *testing.T) string {
	t.Helper()
	a.fresh()
	return enableTestTOTP(t, a.s, a.phoneToken)
}

func TestPasswordChangeSwapsKeyAndCopyTogether(t *testing.T) {
	a := newPasswordTestAccount(t, "change@example.com")
	newKey := sessionTestSignInKey(t)
	wrapped := keysTestBytes(t, 48)

	a.fresh()
	accountTestExpectStatus(t, accountTestDo(t, a.s.mux, http.MethodPost, "/api/v1/accounts/password/change", map[string]any{
		"currentSignInKey": a.key,
		"signInKey":        newKey,
		"kdf":              sessionTestKDF(t),
		"passwordCopy":     map[string]any{"wrappedKey": wrapped},
		"generation":       int64(1),
	}, a.phoneToken), http.StatusOK)

	if got := a.signInStatus(t, a.key); got != http.StatusUnauthorized {
		t.Fatalf("old key sign-in status = %d, want 401", got)
	}
	a.signIn(t, "Laptop", newKey)

	copyView := a.passwordCopyForTest(t, a.phoneToken)
	if copyView == nil || copyView["wrappedKey"] != wrapped {
		t.Fatalf("password copy not replaced: %v", copyView)
	}
}

func TestPasswordChangeRefusesWrongKeyAndStaleGeneration(t *testing.T) {
	a := newPasswordTestAccount(t, "refuse-change@example.com")
	newKey := sessionTestSignInKey(t)
	body := func(current string, generation *int64) map[string]any {
		values := map[string]any{
			"currentSignInKey": current,
			"signInKey":        newKey,
			"kdf":              sessionTestKDF(t),
			"passwordCopy":     map[string]any{"wrappedKey": keysTestBytes(t, 48)},
		}
		if generation != nil {
			values["generation"] = *generation
		}
		return values
	}

	a.fresh()
	accountTestExpectStatus(t, accountTestDo(t, a.s.mux, http.MethodPost, "/api/v1/accounts/password/change",
		body(sessionTestSignInKey(t), nil), a.phoneToken), http.StatusBadRequest)
	current := int64(1)
	a.fresh()
	accountTestExpectStatus(t, accountTestDo(t, a.s.mux, http.MethodPost, "/api/v1/accounts/password/change",
		body(sessionTestSignInKey(t), &current), a.phoneToken), http.StatusUnauthorized)

	stale := int64(7)
	a.fresh()
	recorder := accountTestDo(t, a.s.mux, http.MethodPost, "/api/v1/accounts/password/change", body(a.key, &stale), a.phoneToken)
	accountTestExpectStatus(t, recorder, http.StatusConflict)
	if generation := accountTestMap(t, recorder)["generation"]; generation != float64(1) {
		t.Fatalf("conflict generation = %v, want 1", generation)
	}

	if got := a.signInStatus(t, a.key); got != http.StatusOK {
		t.Fatalf("old key after refused changes = %d, want 200", got)
	}
	if a.s.mailer.LastAlert(alertPasswordChanged) != nil {
		t.Fatal("refused change sent a password changed alert")
	}
}

func TestPasswordChangeSignsNobodyOut(t *testing.T) {
	a := newPasswordTestAccount(t, "nobody-out@example.com")
	laptop, session := a.signIn(t, "Laptop", a.key)
	laptopToken := sessionString(t, session, "accessToken")
	laptopID := sessionDeviceID(t, session)
	refresh := sessionString(t, session, "refreshToken")

	a.fresh()
	accountTestExpectStatus(t, accountTestDo(t, a.s.mux, http.MethodPost, "/api/v1/accounts/password/change", map[string]any{
		"currentSignInKey": a.key,
		"signInKey":        sessionTestSignInKey(t),
		"kdf":              sessionTestKDF(t),
		"passwordCopy":     map[string]any{"wrappedKey": keysTestBytes(t, 48)},
		"generation":       int64(1),
	}, a.phoneToken), http.StatusOK)

	accountTestExpectStatus(t, a.s.refreshForTest(t, laptopID, refresh, laptop), http.StatusOK)
	a.fresh()
	accountTestExpectStatus(t, accountTestDo(t, a.s.mux, http.MethodGet, "/api/v1/accounts/devices", nil, laptopToken), http.StatusOK)
	accountTestExpectStatus(t, accountTestDo(t, a.s.mux, http.MethodGet, "/api/v1/accounts/devices", nil, a.phoneToken), http.StatusOK)
}

func TestPasswordResetWithEmailCodeReplacesKeyAndDropsPasswordCopy(t *testing.T) {
	a := newPasswordTestAccount(t, "reset@example.com")
	code := a.requestResetCode(t)
	newKey := sessionTestSignInKey(t)

	recorder := a.reset(t, a.resetBody(t, code, newKey))
	accountTestExpectStatus(t, recorder, http.StatusOK)
	if _, signedIn := accountTestMap(t, recorder)["session"]; signedIn {
		t.Fatal("reset must not sign in")
	}

	if got := a.signInStatus(t, a.key); got != http.StatusUnauthorized {
		t.Fatalf("old key after reset = %d, want 401", got)
	}
	if got := a.signInStatus(t, newKey); got != http.StatusOK {
		t.Fatalf("new key after reset = %d, want 200", got)
	}
	if copyView := a.passwordCopyForTest(t, a.phoneToken); copyView != nil {
		t.Fatalf("old password copy still stored: %v", copyView)
	}
	if a.s.mailer.LastAlert(alertRecoveryFinished) == nil {
		t.Fatal("reset sent no recovery finished alert")
	}
}

func TestPasswordResetRefusesWrongCodeAndKeepsOldKey(t *testing.T) {
	a := newPasswordTestAccount(t, "bad-code@example.com")
	a.requestResetCode(t)

	a.fresh()
	body := a.resetBody(t, "000000", sessionTestSignInKey(t))
	accountTestExpectStatus(t, a.reset(t, body), http.StatusBadRequest)
	if got := a.signInStatus(t, a.key); got != http.StatusOK {
		t.Fatalf("old key after wrong code = %d, want 200", got)
	}
}

func TestPasswordResetCodeAnswersTheSameForEveryAddress(t *testing.T) {
	a := newPasswordTestAccount(t, "known-reset@example.com")

	a.fresh()
	accountTestExpectStatus(t, accountTestDo(t, a.s.mux, http.MethodPost, "/api/v1/accounts/password/reset/code",
		map[string]any{"email": "nobody-here@example.com"}, ""), http.StatusOK)
	if a.s.mailer.Count(accountOTPPurposePasswordReset) != 0 {
		t.Fatal("unknown address received a reset code")
	}

	a.requestResetCode(t)
	// A second request inside the cooldown still answers the same and sends nothing.
	accountTestExpectStatus(t, accountTestDo(t, a.s.mux, http.MethodPost, "/api/v1/accounts/password/reset/code",
		map[string]any{"email": a.email}, ""), http.StatusOK)
	if a.s.mailer.Count(accountOTPPurposePasswordReset) != 1 {
		t.Fatalf("reset code mails = %d, want 1", a.s.mailer.Count(accountOTPPurposePasswordReset))
	}
}

func TestPasswordResetNeedsTheSecondFactorWhenOn(t *testing.T) {
	a := newPasswordTestAccount(t, "reset-2fa@example.com")
	secret := a.enableTOTP(t)

	code := a.requestResetCode(t)
	newKey := sessionTestSignInKey(t)
	body := a.resetBody(t, code, newKey)
	recorder := a.reset(t, body)
	accountTestExpectStatus(t, recorder, http.StatusUnauthorized)
	if got := accountTestMap(t, recorder)["code"]; got != "mfa_required" {
		t.Fatalf("code = %v, want mfa_required", got)
	}

	// The same email code still works: a missing or wrong second factor does not
	// use it up, so the person is not asked for a new email.
	body["mfaMethod"] = "totp"
	body["mfaCode"] = "000000"
	accountTestExpectStatus(t, a.reset(t, body), http.StatusUnauthorized)

	totpCode, err := totp.GenerateCode(secret, time.Now())
	if err != nil {
		t.Fatal(err)
	}
	body["mfaCode"] = totpCode
	accountTestExpectStatus(t, a.reset(t, body), http.StatusOK)
	// The person signs in right after it, while the authenticator still shows the same
	// code. A sign-in uses the code up.
	for i, want := range []int{http.StatusOK, http.StatusUnauthorized} {
		a.fresh()
		device := newSessionTestDevice(t, "New phone").reg
		login := accountTestDo(t, a.s.mux, http.MethodPost, "/api/v1/accounts/login",
			map[string]any{"email": a.email, "signInKey": newKey, "device": device}, "")
		accountTestExpectStatus(t, login, http.StatusOK)
		signIn := accountTestDo(t, a.s.mux, http.MethodPost, "/api/v1/accounts/login/mfa", map[string]any{
			"challengeToken": accountTestMap(t, login)["challengeToken"], "method": "totp", "code": totpCode, "device": device}, "")
		if signIn.Code != want {
			t.Fatalf("sign-in %d with the reset's code = %d, want %d", i+1, signIn.Code, want)
		}
	}

	// A finished reset uses the email code up.
	accountTestExpectStatus(t, a.reset(t, body), http.StatusBadRequest)
}

func TestPasswordResetLimitsSecondFactorTriesPerEmailCode(t *testing.T) {
	a := newPasswordTestAccount(t, "reset-2fa-limit@example.com")
	a.enableTOTP(t)

	body := a.resetBody(t, a.requestResetCode(t), sessionTestSignInKey(t))
	body["mfaMethod"] = "totp"
	body["mfaCode"] = "000000"
	for range accountOTPMaxAttempts {
		accountTestExpectStatus(t, a.reset(t, body), http.StatusUnauthorized)
	}
	accountTestExpectStatus(t, a.reset(t, body), http.StatusTooManyRequests)
	if got := a.signInStatus(t, a.key); got != http.StatusOK {
		t.Fatalf("old key after refused resets = %d, want 200", got)
	}
}

func TestPasswordResetWithEmailAsTheOnlySecondFactorNeedsNoMethod(t *testing.T) {
	a := newPasswordTestAccount(t, "reset-email-2fa@example.com")
	var user User
	if err := a.s.db.First(&user, "email = ?", a.email).Error; err != nil {
		t.Fatal(err)
	}
	if err := a.s.accountSaveMFAFactor(&MFAFactor{UserID: user.ID, EmailEnabled: true}, mfaEmailColumns); err != nil {
		t.Fatal(err)
	}

	accountTestExpectStatus(t, a.reset(t, a.resetBody(t, a.requestResetCode(t), sessionTestSignInKey(t))), http.StatusOK)
}

func TestPasswordResetEmailCodeIsTheTwoFactorBackup(t *testing.T) {
	a := newPasswordTestAccount(t, "reset-backup@example.com")
	a.enableTOTP(t)

	code := a.requestResetCode(t)
	newKey := sessionTestSignInKey(t)
	body := a.resetBody(t, code, newKey)
	body["mfaMethod"] = "email"
	accountTestExpectStatus(t, a.reset(t, body), http.StatusOK)
	if got := a.signInStatus(t, newKey); got != http.StatusOK {
		t.Fatalf("new key after email backup reset = %d, want 200", got)
	}
}

func TestPasswordResetIsLimitedPerAddress(t *testing.T) {
	a := newPasswordTestAccount(t, "reset-limit@example.com")
	a.fresh()
	body := a.resetBody(t, "00000000", sessionTestSignInKey(t))
	body["email"] = "nobody@example.com"
	for i := range 21 {
		answer := accountTestDo(t, a.s.mux, http.MethodPost, "/api/v1/accounts/password/reset", body, "")
		want := http.StatusBadRequest
		if i == 20 {
			want = http.StatusTooManyRequests
		}
		accountTestExpectStatus(t, answer, want)
	}
}

// Anybody can ask for reset codes for somebody else. That must not push the other alerts
// out of the list.
func TestRepeatedResetCodesGiveOneAlertADay(t *testing.T) {
	a := newPasswordTestAccount(t, "reset-alerts@example.com")
	for range 3 {
		a.s.clearCooldowns()
		accountTestExpectStatus(t, accountTestDo(t, a.s.mux, http.MethodPost, "/api/v1/accounts/password/reset/code",
			map[string]any{"email": a.email}, ""), http.StatusOK)
	}
	a.s.background.Wait()
	if codes := a.s.mailer.Count(accountOTPPurposePasswordReset); codes != 3 {
		t.Fatalf("codes sent = %d, want 3", codes)
	}
	var alerts int64
	if err := a.s.db.Model(&AccountAlert{}).Where("kind = ?", alertRecoveryStarted).Count(&alerts).Error; err != nil {
		t.Fatal(err)
	}
	if alerts != 1 {
		t.Fatalf("alerts = %d, want 1", alerts)
	}
}
