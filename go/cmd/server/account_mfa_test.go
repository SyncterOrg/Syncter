package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/pquerna/otp/totp"
)

func enableTestTOTP(t *testing.T, ts *accountTestServer, token string) string {
	t.Helper()
	setup := accountTestDo(t, ts.mux, http.MethodPost, "/api/v1/auth/mfa/totp/setup", map[string]any{}, token)
	accountTestExpectStatus(t, setup, http.StatusOK)
	var setupBody mfaSetupResponse
	if err := json.Unmarshal(setup.Body.Bytes(), &setupBody); err != nil {
		t.Fatal(err)
	}
	if setupBody.Secret == "" || setupBody.OTPAuthURL == "" {
		t.Fatalf("unexpected TOTP setup response: %s", setup.Body.String())
	}
	code, err := totp.GenerateCode(setupBody.Secret, time.Now())
	if err != nil {
		t.Fatal(err)
	}
	enable := accountTestDo(t, ts.mux, http.MethodPost, "/api/v1/auth/mfa/totp/enable", map[string]any{"code": code}, token)
	accountTestExpectStatus(t, enable, http.StatusOK)
	return setupBody.Secret
}

// beginMFAChallenge signs the account in with its sign-in key on a new device and
// returns the two-step challenge. The account's email is marked confirmed, because a
// sign-in on a second device needs that.
// secondStepCodeForTest asks for the emailed code that a change to the second steps takes.
func (s *accountTestServer) secondStepCodeForTest(t *testing.T, token string) string {
	t.Helper()
	s.clearCooldowns()
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/auth/mfa/email/send", map[string]any{}, token), http.StatusOK)
	return s.mailer.LastCode(accountOTPPurposeMFAEmail)
}

func beginMFAChallenge(t *testing.T, ts *accountTestServer, email string) mfaChallengeResponse {
	t.Helper()
	ts.markVerifiedForTest(t, email)
	login := accountTestDo(t, ts.mux, http.MethodPost, "/api/v1/accounts/login", map[string]any{
		"email":     email,
		"signInKey": ts.keyFor(t, email),
		"device":    newSessionTestDevice(t, "Laptop").reg,
	}, "")
	accountTestExpectStatus(t, login, http.StatusOK)
	var challenge mfaChallengeResponse
	if err := json.Unmarshal(login.Body.Bytes(), &challenge); err != nil {
		t.Fatal(err)
	}
	if !challenge.MFARequired || challenge.ChallengeToken == "" {
		t.Fatalf("expected MFA challenge, got %s", login.Body.String())
	}
	return challenge
}

func TestMFAOffLoginResponseUnchanged(t *testing.T) {
	ts := newAccountTestServer(t)
	_, _ = ts.createUser(t, "plain@example.com")
	ts.markVerifiedForTest(t, "plain@example.com")

	login := accountTestDo(t, ts.mux, http.MethodPost, "/api/v1/accounts/login", map[string]any{
		"email":     "plain@example.com",
		"signInKey": ts.keyFor(t, "plain@example.com"),
		"device":    newSessionTestDevice(t, "Phone").reg,
	}, "")
	accountTestExpectStatus(t, login, http.StatusOK)

	var response map[string]any
	if err := json.Unmarshal(login.Body.Bytes(), &response); err != nil {
		t.Fatal(err)
	}
	if session, ok := response["session"].(map[string]any); !ok || session["accessToken"] == "" {
		t.Fatalf("expected normal login session, got %s", login.Body.String())
	}
	if _, ok := response["mfaRequired"]; ok {
		t.Fatalf("normal login must not include mfaRequired: %s", login.Body.String())
	}
}

func TestTOTPLifecycleAndLoginChallenge(t *testing.T) {
	ts := newAccountTestServer(t)
	user, token := ts.createUser(t, "totp@example.com")

	status := accountTestDo(t, ts.mux, http.MethodGet, "/api/v1/auth/mfa", nil, token)
	accountTestExpectStatus(t, status, http.StatusOK)
	var statusBody mfaStatusResponse
	if err := json.Unmarshal(status.Body.Bytes(), &statusBody); err != nil {
		t.Fatal(err)
	}
	if statusBody.Enabled {
		t.Fatalf("MFA should start disabled: %s", status.Body.String())
	}

	secret := enableTestTOTP(t, ts, token)

	var factor MFAFactor
	if err := ts.db.Where("user_id = ?", user.ID).First(&factor).Error; err != nil {
		t.Fatal(err)
	}
	if factor.TOTPSecretEncrypted == "" || factor.TOTPSecretEncrypted == secret {
		t.Fatal("TOTP secret must be encrypted at rest")
	}
	decrypted, err := ts.decryptString(factor.TOTPSecretEncrypted)
	if err != nil || decrypted != secret {
		t.Fatalf("TOTP secret did not round-trip: %v", err)
	}

	challenge := beginMFAChallenge(t, ts, user.Email)
	if !accountContainsString(challenge.Methods, "totp") {
		t.Fatalf("methods = %#v, want totp", challenge.Methods)
	}
	body := accountTestMap(t, accountTestDo(t, ts.mux, http.MethodPost, "/api/v1/accounts/login/mfa", map[string]any{"device": newSessionTestDevice(t, "Phone").reg,
		"challengeToken": challenge.ChallengeToken,
		"code":           "000000",
		"method":         "totp",
	}, ""))
	if _, exists := body["token"]; exists {
		t.Fatal("MFA challenge response must not include a token")
	}

	wrong := accountTestDo(t, ts.mux, http.MethodPost, "/api/v1/accounts/login/mfa", map[string]any{"device": newSessionTestDevice(t, "Phone").reg,
		"challengeToken": challenge.ChallengeToken,
		"code":           "000000",
		"method":         "totp",
	}, "")
	accountTestExpectStatus(t, wrong, http.StatusUnauthorized)

	code, err := totp.GenerateCode(secret, time.Now())
	if err != nil {
		t.Fatal(err)
	}
	success := accountTestDo(t, ts.mux, http.MethodPost, "/api/v1/accounts/login/mfa", map[string]any{"device": newSessionTestDevice(t, "Phone").reg,
		"challengeToken": challenge.ChallengeToken,
		"code":           code,
		"method":         "totp",
	}, "")
	accountTestExpectStatus(t, success, http.StatusOK)
	session, ok := accountTestMap(t, success)["session"].(map[string]any)
	if !ok || sessionString(t, session, "accessToken") == "" || session["userId"] != user.ID {
		t.Fatalf("unexpected MFA login response: %s", success.Body.String())
	}

	// Challenge is single-use.
	replay := accountTestDo(t, ts.mux, http.MethodPost, "/api/v1/accounts/login/mfa", map[string]any{"device": newSessionTestDevice(t, "Phone").reg,
		"challengeToken": challenge.ChallengeToken,
		"code":           code,
		"method":         "totp",
	}, "")
	accountTestExpectStatus(t, replay, http.StatusUnauthorized)

	// A code that signed somebody in is used up, also for turning the step off.
	accountTestExpectStatus(t, accountTestDo(t, ts.mux, http.MethodPost, "/api/v1/auth/mfa/totp/disable",
		map[string]any{"code": code}, token), http.StatusUnauthorized)

	// Disabling TOTP requires a valid code and restores normal login.
	disableCode, err := totp.GenerateCode(secret, time.Now().Add(30*time.Second))
	if err != nil {
		t.Fatal(err)
	}
	disable := accountTestDo(t, ts.mux, http.MethodPost, "/api/v1/auth/mfa/totp/disable", map[string]any{
		"code": disableCode,
	}, token)
	accountTestExpectStatus(t, disable, http.StatusOK)
	var disabled mfaStatusResponse
	if err := json.Unmarshal(disable.Body.Bytes(), &disabled); err != nil {
		t.Fatal(err)
	}
	if disabled.Enabled || disabled.TOTPEnabled {
		t.Fatalf("TOTP should be disabled: %s", disable.Body.String())
	}

	normal := accountTestDo(t, ts.mux, http.MethodPost, "/api/v1/accounts/login", map[string]any{
		"email":     user.Email,
		"signInKey": ts.keyFor(t, user.Email),
		"device":    newSessionTestDevice(t, "Laptop").reg,
	}, "")
	accountTestExpectStatus(t, normal, http.StatusOK)
	var normalBody map[string]any
	_ = json.Unmarshal(normal.Body.Bytes(), &normalBody)
	if normalBody["session"] == nil || normalBody["mfaRequired"] != nil {
		t.Fatalf("expected normal login after disabling MFA: %s", normal.Body.String())
	}
}

func TestMFAChallengeExpiryAndAttemptLimit(t *testing.T) {
	ts := newAccountTestServer(t)
	user, token := ts.createUser(t, "limits@example.com")
	_ = enableTestTOTP(t, ts, token)

	challenge := beginMFAChallenge(t, ts, user.Email)
	for i := 0; i < mfaChallengeMaxAttempts; i++ {
		fail := accountTestDo(t, ts.mux, http.MethodPost, "/api/v1/accounts/login/mfa", map[string]any{"device": newSessionTestDevice(t, "Phone").reg,
			"challengeToken": challenge.ChallengeToken,
			"code":           "000000",
			"method":         "totp",
		}, "")
		accountTestExpectStatus(t, fail, http.StatusUnauthorized)
	}
	exhausted := accountTestDo(t, ts.mux, http.MethodPost, "/api/v1/accounts/login/mfa", map[string]any{"device": newSessionTestDevice(t, "Phone").reg,
		"challengeToken": challenge.ChallengeToken,
		"code":           "000000",
		"method":         "totp",
	}, "")
	accountTestExpectStatus(t, exhausted, http.StatusUnauthorized)
	if code := accountTestMap(t, exhausted)["code"]; code != "invalid_challenge" {
		t.Fatalf("exhausted challenge code = %#v", code)
	}

	expiring := beginMFAChallenge(t, ts, user.Email)
	if err := ts.db.Model(&MFAChallenge{}).Where("id = ?", sessionHashToken(expiring.ChallengeToken)).
		Update("expires_at", time.Now().Add(-time.Second)).Error; err != nil {
		t.Fatalf("expire challenge: %v", err)
	}

	expired := accountTestDo(t, ts.mux, http.MethodPost, "/api/v1/accounts/login/mfa", map[string]any{"device": newSessionTestDevice(t, "Phone").reg,
		"challengeToken": expiring.ChallengeToken,
		"code":           "000000",
		"method":         "totp",
	}, "")
	accountTestExpectStatus(t, expired, http.StatusUnauthorized)
	if code := accountTestMap(t, expired)["code"]; code != "invalid_challenge" {
		t.Fatalf("expired challenge code = %#v", code)
	}
}

func TestEmailMFALifecycleAndPurposeBinding(t *testing.T) {
	ts := newAccountTestServer(t)
	user, token := ts.createUser(t, "email-mfa@example.com")

	send := accountTestDo(t, ts.mux, http.MethodPost, "/api/v1/auth/mfa/email/send", map[string]any{}, token)
	accountTestExpectStatus(t, send, http.StatusOK)
	code := ts.mailer.LastCode(accountOTPPurposeMFAEmail)
	if len(code) != accountOTPLength {
		t.Fatalf("email OTP = %q, want %d digits", code, accountOTPLength)
	}

	var otp AccountOTP
	if err := ts.db.Where("user_id = ? AND purpose = ?", user.ID, accountOTPPurposeMFAEmail).
		Order("created_at DESC").First(&otp).Error; err != nil {
		t.Fatal(err)
	}
	if otp.CodeHash == code || otp.Salt == "" {
		t.Fatal("email OTP must be salted and hashed at rest")
	}
	if time.Until(otp.ExpiresAt) > accountOTPTTL+time.Minute {
		t.Fatalf("OTP expiry too far in the future: %v", otp.ExpiresAt)
	}

	// Immediate resend is rate-limited.
	again := accountTestDo(t, ts.mux, http.MethodPost, "/api/v1/auth/mfa/email/send", map[string]any{}, token)
	accountTestExpectStatus(t, again, http.StatusTooManyRequests)

	enable := accountTestDo(t, ts.mux, http.MethodPost, "/api/v1/auth/mfa/email/enable", map[string]any{"code": code}, token)
	accountTestExpectStatus(t, enable, http.StatusOK)
	var enabled mfaStatusResponse
	if err := json.Unmarshal(enable.Body.Bytes(), &enabled); err != nil {
		t.Fatal(err)
	}
	if !enabled.Enabled || !enabled.EmailEnabled {
		t.Fatalf("email MFA should be enabled: %s", enable.Body.String())
	}

	challenge := beginMFAChallenge(t, ts, user.Email)
	if !accountContainsString(challenge.Methods, "email") {
		t.Fatalf("methods = %#v, want email", challenge.Methods)
	}

	ts.clearCooldowns()
	sendForLogin := accountTestDo(t, ts.mux, http.MethodPost, "/api/v1/auth/mfa/email/send", map[string]any{
		"challengeToken": challenge.ChallengeToken,
	}, "")
	accountTestExpectStatus(t, sendForLogin, http.StatusOK)
	loginCode := ts.mailer.LastCode(accountOTPPurposeMFAEmail)

	success := accountTestDo(t, ts.mux, http.MethodPost, "/api/v1/accounts/login/mfa", map[string]any{"device": newSessionTestDevice(t, "Phone").reg,
		"challengeToken": challenge.ChallengeToken,
		"code":           loginCode,
		"method":         "email",
	}, "")
	accountTestExpectStatus(t, success, http.StatusOK)
	if session, ok := accountTestMap(t, success)["session"].(map[string]any); !ok || sessionString(t, session, "accessToken") == "" {
		t.Fatal("expected a session after email MFA")
	}

	// An email-verification code must not satisfy the mfa_email purpose.
	ts.clearCooldowns()
	// A code of another purpose must not pass the MFA step.
	verifyCode, err := ts.accountCreateOTP(user.ID, accountOTPPurposeSignupVerify)
	if err != nil {
		t.Fatal(err)
	}

	secondChallenge := beginMFAChallenge(t, ts, user.Email)
	purposeMismatch := accountTestDo(t, ts.mux, http.MethodPost, "/api/v1/accounts/login/mfa", map[string]any{"device": newSessionTestDevice(t, "Phone").reg,
		"challengeToken": secondChallenge.ChallengeToken,
		"code":           verifyCode,
		"method":         "email",
	}, "")
	accountTestExpectStatus(t, purposeMismatch, http.StatusUnauthorized)
	if code := accountTestMap(t, purposeMismatch)["code"]; code != "invalid_code" {
		t.Fatalf("purpose mismatch code = %#v", code)
	}
}

func TestEmailMFAExpiredCode(t *testing.T) {
	ts := newAccountTestServer(t)
	user, token := ts.createUser(t, "expired-mfa@example.com")

	send := accountTestDo(t, ts.mux, http.MethodPost, "/api/v1/auth/mfa/email/send", map[string]any{}, token)
	accountTestExpectStatus(t, send, http.StatusOK)
	code := ts.mailer.LastCode(accountOTPPurposeMFAEmail)
	enable := accountTestDo(t, ts.mux, http.MethodPost, "/api/v1/auth/mfa/email/enable", map[string]any{"code": code}, token)
	accountTestExpectStatus(t, enable, http.StatusOK)

	challenge := beginMFAChallenge(t, ts, user.Email)
	ts.clearCooldowns()
	sendForLogin := accountTestDo(t, ts.mux, http.MethodPost, "/api/v1/auth/mfa/email/send", map[string]any{
		"challengeToken": challenge.ChallengeToken,
	}, "")
	accountTestExpectStatus(t, sendForLogin, http.StatusOK)
	loginCode := ts.mailer.LastCode(accountOTPPurposeMFAEmail)

	ts.db.Model(&AccountOTP{}).
		Where("user_id = ? AND purpose = ? AND consumed_at IS NULL", user.ID, accountOTPPurposeMFAEmail).
		Update("expires_at", time.Now().Add(-time.Minute))

	expired := accountTestDo(t, ts.mux, http.MethodPost, "/api/v1/accounts/login/mfa", map[string]any{"device": newSessionTestDevice(t, "Phone").reg,
		"challengeToken": challenge.ChallengeToken,
		"code":           loginCode,
		"method":         "email",
	}, "")
	accountTestExpectStatus(t, expired, http.StatusBadRequest)
	if code := accountTestMap(t, expired)["code"]; code != "code_expired" {
		t.Fatalf("expired code = %#v", code)
	}
}

func TestRecoveryCodesSingleUseAndRegeneration(t *testing.T) {
	ts := newAccountTestServer(t)
	user, token := ts.createUser(t, "recovery@example.com")
	_ = enableTestTOTP(t, ts, token)

	regenerate := accountTestDo(t, ts.mux, http.MethodPost, "/api/v1/auth/mfa/recovery-codes/regenerate",
		map[string]any{"code": ts.secondStepCodeForTest(t, token)}, token)
	accountTestExpectStatus(t, regenerate, http.StatusOK)
	var codes mfaRecoveryCodesResponse
	if err := json.Unmarshal(regenerate.Body.Bytes(), &codes); err != nil {
		t.Fatal(err)
	}
	if len(codes.RecoveryCodes) != accountRecoveryCodeCount {
		t.Fatalf("recovery code count = %d", len(codes.RecoveryCodes))
	}
	seen := make(map[string]bool)
	for _, code := range codes.RecoveryCodes {
		if code == "" || seen[code] {
			t.Fatalf("duplicate/empty recovery code: %q", code)
		}
		seen[code] = true
	}

	var stored []MFARecoveryCode
	if err := ts.db.Where("user_id = ?", user.ID).Find(&stored).Error; err != nil {
		t.Fatal(err)
	}
	if len(stored) != accountRecoveryCodeCount {
		t.Fatalf("stored recovery code count = %d", len(stored))
	}
	for _, row := range stored {
		for _, code := range codes.RecoveryCodes {
			if row.CodeHash == code {
				t.Fatal("recovery code stored in plaintext")
			}
		}
		if row.Salt == "" {
			t.Fatal("recovery code missing salt")
		}
	}

	challenge := beginMFAChallenge(t, ts, user.Email)
	if !accountContainsString(challenge.Methods, "recovery_code") {
		t.Fatalf("methods = %#v, want recovery_code", challenge.Methods)
	}
	use := accountTestDo(t, ts.mux, http.MethodPost, "/api/v1/accounts/login/mfa", map[string]any{"device": newSessionTestDevice(t, "Phone").reg,
		"challengeToken": challenge.ChallengeToken,
		"code":           strings.ToLower(codes.RecoveryCodes[0]),
		"method":         "recovery_code",
	}, "")
	accountTestExpectStatus(t, use, http.StatusOK)

	reuseChallenge := beginMFAChallenge(t, ts, user.Email)
	reuse := accountTestDo(t, ts.mux, http.MethodPost, "/api/v1/accounts/login/mfa", map[string]any{"device": newSessionTestDevice(t, "Phone").reg,
		"challengeToken": reuseChallenge.ChallengeToken,
		"code":           codes.RecoveryCodes[0],
		"method":         "recovery_code",
	}, "")
	accountTestExpectStatus(t, reuse, http.StatusUnauthorized)

	status := accountTestDo(t, ts.mux, http.MethodGet, "/api/v1/auth/mfa", nil, token)
	accountTestExpectStatus(t, status, http.StatusOK)
	var statusBody mfaStatusResponse
	if err := json.Unmarshal(status.Body.Bytes(), &statusBody); err != nil {
		t.Fatal(err)
	}
	if statusBody.RecoveryCodesRemaining != accountRecoveryCodeCount-1 {
		t.Fatalf("remaining recovery codes = %d", statusBody.RecoveryCodesRemaining)
	}

	// Regenerating invalidates the old set.
	regenerate2 := accountTestDo(t, ts.mux, http.MethodPost, "/api/v1/auth/mfa/recovery-codes/regenerate",
		map[string]any{"code": ts.secondStepCodeForTest(t, token)}, token)
	accountTestExpectStatus(t, regenerate2, http.StatusOK)
	var codes2 mfaRecoveryCodesResponse
	if err := json.Unmarshal(regenerate2.Body.Bytes(), &codes2); err != nil {
		t.Fatal(err)
	}

	oldChallenge := beginMFAChallenge(t, ts, user.Email)
	oldCode := accountTestDo(t, ts.mux, http.MethodPost, "/api/v1/accounts/login/mfa", map[string]any{"device": newSessionTestDevice(t, "Phone").reg,
		"challengeToken": oldChallenge.ChallengeToken,
		"code":           codes.RecoveryCodes[1],
		"method":         "recovery_code",
	}, "")
	accountTestExpectStatus(t, oldCode, http.StatusUnauthorized)

	newChallenge := beginMFAChallenge(t, ts, user.Email)
	newCode := accountTestDo(t, ts.mux, http.MethodPost, "/api/v1/accounts/login/mfa", map[string]any{"device": newSessionTestDevice(t, "Phone").reg,
		"challengeToken": newChallenge.ChallengeToken,
		"code":           codes2.RecoveryCodes[0],
		"method":         "recovery_code",
	}, "")
	accountTestExpectStatus(t, newCode, http.StatusOK)
}

func TestMFARequiresEnabledMethodForRecoveryRegeneration(t *testing.T) {
	ts := newAccountTestServer(t)
	_, token := ts.createUser(t, "no-mfa@example.com")

	rec := accountTestDo(t, ts.mux, http.MethodPost, "/api/v1/auth/mfa/recovery-codes/regenerate", map[string]any{}, token)
	accountTestExpectStatus(t, rec, http.StatusBadRequest)
	if code := accountTestMap(t, rec)["code"]; code != "mfa_not_enabled" {
		t.Fatalf("code = %#v", code)
	}
}

func TestEmailMFAAttemptLimit(t *testing.T) {
	ts := newAccountTestServer(t)
	user, token := ts.createUser(t, "email-attempts@example.com")

	send := accountTestDo(t, ts.mux, http.MethodPost, "/api/v1/auth/mfa/email/send", map[string]any{}, token)
	accountTestExpectStatus(t, send, http.StatusOK)
	enable := accountTestDo(t, ts.mux, http.MethodPost, "/api/v1/auth/mfa/email/enable", map[string]any{
		"code": ts.mailer.LastCode(accountOTPPurposeMFAEmail),
	}, token)
	accountTestExpectStatus(t, enable, http.StatusOK)

	challenge := beginMFAChallenge(t, ts, user.Email)
	ts.clearCooldowns()
	sendForLogin := accountTestDo(t, ts.mux, http.MethodPost, "/api/v1/auth/mfa/email/send", map[string]any{
		"challengeToken": challenge.ChallengeToken,
	}, "")
	accountTestExpectStatus(t, sendForLogin, http.StatusOK)

	for i := 0; i < accountOTPMaxAttempts; i++ {
		attempt := accountTestDo(t, ts.mux, http.MethodPost, "/api/v1/accounts/login/mfa", map[string]any{"device": newSessionTestDevice(t, "Phone").reg,
			"challengeToken": challenge.ChallengeToken,
			"code":           "00000000",
			"method":         "email",
		}, "")
		if i < accountOTPMaxAttempts-1 {
			accountTestExpectStatus(t, attempt, http.StatusUnauthorized)
		} else {
			accountTestExpectStatus(t, attempt, http.StatusTooManyRequests)
		}
	}

	exhausted := accountTestDo(t, ts.mux, http.MethodPost, "/api/v1/accounts/login/mfa", map[string]any{"device": newSessionTestDevice(t, "Phone").reg,
		"challengeToken": challenge.ChallengeToken,
		"code":           "00000000",
		"method":         "email",
	}, "")
	accountTestExpectStatus(t, exhausted, http.StatusUnauthorized)
	if code := accountTestMap(t, exhausted)["code"]; code != "invalid_challenge" {
		t.Fatalf("exhausted challenge code = %#v", code)
	}
}

// The emailed code is the way back in for somebody who lost the authenticator. It is
// offered last, also when it was never turned on.
func TestEmailedCodeSignsInWithoutTheAuthenticator(t *testing.T) {
	a := newPasswordTestAccount(t, "lost-authenticator@example.com")
	a.enableTOTP(t)
	a.fresh()
	device := newSessionTestDevice(t, "New")
	login := accountTestMap(t, accountTestDo(t, a.s.mux, http.MethodPost, "/api/v1/accounts/login",
		map[string]any{"email": a.email, "signInKey": a.key, "device": device.reg}, ""))
	if got := stringsJoinAny(login["methods"]); got != "totp,email" {
		t.Fatalf("methods = %s, want totp first and email last", got)
	}
	accountTestExpectStatus(t, accountTestDo(t, a.s.mux, http.MethodPost, "/api/v1/auth/mfa/email/send",
		map[string]any{"challengeToken": login["challengeToken"]}, ""), http.StatusOK)
	accountTestExpectStatus(t, accountTestDo(t, a.s.mux, http.MethodPost, "/api/v1/accounts/login/mfa", map[string]any{
		"challengeToken": login["challengeToken"], "method": "email",
		"code": a.s.mailer.LastCode(accountOTPPurposeMFAEmail), "device": device.reg}, ""), http.StatusOK)

	// The settings screen still shows only what is turned on.
	status := accountTestMap(t, accountTestDo(t, a.s.mux, http.MethodGet, "/api/v1/auth/mfa", nil, a.phoneToken))
	if stringsJoinAny(status["methods"]) != "totp" || status["emailEnabled"] != false {
		t.Fatalf("status = %v", status)
	}
}

// Any second step can turn another one off, so a lost one can be removed. A session
// alone cannot.
func TestAnySecondStepTurnsAnotherOff(t *testing.T) {
	a := newPasswordTestAccount(t, "swap-step@example.com")
	a.enableTOTP(t)
	const disable = "/api/v1/auth/mfa/totp/disable"
	refused := accountTestDo(t, a.s.mux, http.MethodPost, disable, map[string]any{}, a.phoneToken)
	accountTestExpectStatus(t, refused, http.StatusForbidden)
	if accountTestMap(t, refused)["code"] != "second_step_required" {
		t.Fatalf("turning off with the session alone: %s", refused.Body.String())
	}
	accountTestExpectStatus(t, accountTestDo(t, a.s.mux, http.MethodPost, disable,
		map[string]any{"code": a.s.secondStepCodeForTest(t, a.phoneToken)}, a.phoneToken), http.StatusOK)

	a.enableTOTP(t)
	made := accountTestDo(t, a.s.mux, http.MethodPost, "/api/v1/auth/mfa/recovery-codes/regenerate",
		map[string]any{"code": a.s.secondStepCodeForTest(t, a.phoneToken)}, a.phoneToken)
	accountTestExpectStatus(t, made, http.StatusOK)
	recovery := accountTestMap(t, made)["recoveryCodes"].([]any)[0]
	accountTestExpectStatus(t, accountTestDo(t, a.s.mux, http.MethodPost, disable, map[string]any{"code": recovery}, a.phoneToken), http.StatusOK)
}

// The first second step turns on with the session alone. Another one needs a code from
// a step that is on, so a person at an open device cannot add a step of their own.
func TestAnotherSecondStepNeedsACode(t *testing.T) {
	const base = "/api/v1/auth/mfa"
	passkey := map[string]any{"kind": "passkey", "name": "Phone"}
	for _, c := range []struct {
		name, path string
		body       map[string]any
		first      func(t *testing.T, s *accountTestServer, token string)
		methods    string
	}{
		{"authenticator", base + "/totp/setup", nil, func(t *testing.T, s *accountTestServer, token string) {
			accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, base+"/email/enable",
				map[string]any{"code": s.secondStepCodeForTest(t, token)}, token), http.StatusOK)
		}, "email"},
		{"device", base + "/device/enable", nil, func(t *testing.T, s *accountTestServer, token string) {
			enableTestTOTP(t, s, token)
		}, "totp,email"},
		{"passkey", "/api/v1/accounts/passkeys/register/begin", passkey, func(t *testing.T, s *accountTestServer, token string) {
			enableTestTOTP(t, s, token)
		}, "totp,email"},
		{"second passkey", "/api/v1/accounts/passkeys/register/begin", passkey, func(t *testing.T, s *accountTestServer, token string) {
			s.registerPasskeyForTest(t, token, "passkey", "First", "", newPasskeyTestKey())
		}, "email"},
	} {
		t.Run(c.name, func(t *testing.T) {
			s := newPasskeyTestServer(t)
			key, _, phone := s.keysTestAccount(t, "another-step@example.com")
			token := sessionString(t, phone, "accessToken")
			s.loginForTest(t, "another-step@example.com", newSessionTestDevice(t, "Laptop"), key)
			c.first(t, s, token)
			ask := func(code string) *httptest.ResponseRecorder {
				body := map[string]any{"code": code}
				for name, value := range c.body {
					body[name] = value
				}
				return accountTestDo(t, s.mux, http.MethodPost, c.path, body, token)
			}
			before := accountTestDo(t, s.mux, http.MethodGet, base, nil, token).Body.String()

			refused := ask("")
			accountTestExpectStatus(t, refused, http.StatusForbidden)
			if body := accountTestMap(t, refused); body["code"] != "second_step_required" || stringsJoinAny(body["methods"]) != c.methods {
				t.Fatalf("without a code = %v, want second_step_required with %s", body, c.methods)
			}
			accountTestExpectStatus(t, ask("000000"), http.StatusUnauthorized)
			if after := accountTestDo(t, s.mux, http.MethodGet, base, nil, token).Body.String(); after != before {
				t.Fatalf("a refused step changed the account: %s, was %s", after, before)
			}

			code := s.secondStepCodeForTest(t, token)
			accountTestExpectStatus(t, ask(code), http.StatusOK)
			accountTestExpectStatus(t, ask(code), http.StatusUnauthorized) // used up
		})
	}
}

// The authenticator's setup is the change that needs the code. The new authenticator's
// own first code then turns it on.
func TestAuthenticatorAfterTheEmailStep(t *testing.T) {
	a := newPasswordTestAccount(t, "app-second@example.com")
	const base = "/api/v1/auth/mfa"
	enable := func(secret string) *httptest.ResponseRecorder {
		code, err := totp.GenerateCode(secret, time.Now())
		if err != nil {
			t.Fatal(err)
		}
		return accountTestDo(t, a.s.mux, http.MethodPost, base+"/totp/enable", map[string]any{"code": code}, a.phoneToken)
	}
	setup := func(body map[string]any) string {
		answer := accountTestDo(t, a.s.mux, http.MethodPost, base+"/totp/setup", body, a.phoneToken)
		accountTestExpectStatus(t, answer, http.StatusOK)
		return accountTestMap(t, answer)["secret"].(string)
	}
	// A secret from before the email step was on was handed out without a code.
	early := setup(nil)
	accountTestExpectStatus(t, accountTestDo(t, a.s.mux, http.MethodPost, base+"/email/enable",
		map[string]any{"code": a.s.secondStepCodeForTest(t, a.phoneToken)}, a.phoneToken), http.StatusOK)
	refused := enable(early)
	accountTestExpectStatus(t, refused, http.StatusBadRequest)
	if code := accountTestMap(t, refused)["code"]; code != "totp_setup_required" {
		t.Fatalf("turning on an early secret = %v, want totp_setup_required", code)
	}

	accountTestExpectStatus(t, enable(setup(map[string]any{"code": a.s.secondStepCodeForTest(t, a.phoneToken)})), http.StatusOK)
}

// The emailed code that turns the email step on counts against the same limit as every
// other code once two-step is on.
func TestEmailStepAfterAnotherIsLimited(t *testing.T) {
	a := newPasswordTestAccount(t, "email-second@example.com")
	a.enableTOTP(t)
	enable := func(code string) int {
		return accountTestDo(t, a.s.mux, http.MethodPost, "/api/v1/auth/mfa/email/enable", map[string]any{"code": code}, a.phoneToken).Code
	}
	for range mfaSettingsCodeLimit {
		if got := enable("000000"); got != http.StatusBadRequest {
			t.Fatalf("a wrong code = %d, want 400", got)
		}
	}
	if got := enable(a.s.secondStepCodeForTest(t, a.phoneToken)); got != http.StatusTooManyRequests {
		t.Fatalf("answer after %d wrong codes = %d, want 429", mfaSettingsCodeLimit, got)
	}
}

func TestSecondStepCodesAreLimited(t *testing.T) {
	a := newPasswordTestAccount(t, "guess-step@example.com")
	a.enableTOTP(t)
	last := 0
	for range mfaSettingsCodeLimit + 1 {
		last = accountTestDo(t, a.s.mux, http.MethodPost, "/api/v1/auth/mfa/totp/disable", map[string]any{"code": "000000"}, a.phoneToken).Code
	}
	if last != http.StatusTooManyRequests {
		t.Fatalf("answer after %d wrong codes = %d, want 429", mfaSettingsCodeLimit, last)
	}
}

// A database that does not answer must not let somebody in without the second step.
func TestSignInStopsWhenTheSecondStepCannotBeRead(t *testing.T) {
	a := newPasswordTestAccount(t, "unread-step@example.com")
	a.fresh()
	if err := a.s.db.Migrator().DropTable(&PasskeyCredential{}); err != nil {
		t.Fatal(err)
	}
	login := accountTestDo(t, a.s.mux, http.MethodPost, "/api/v1/accounts/login",
		map[string]any{"email": a.email, "signInKey": a.key, "device": newSessionTestDevice(t, "New").reg}, "")
	accountTestExpectStatus(t, login, http.StatusInternalServerError)
}

// Each sign-in with the password gives a new challenge with new tries, from any address.
// The codes count for the account too. The emailed code stays the owner's way in.
func TestSecondStepAtSignInIsLimitedPerAccount(t *testing.T) {
	ts := newAccountTestServer(t)
	user, token := ts.createUser(t, "guess-sign-in@example.com")
	ts.markVerifiedForTest(t, user.Email)
	secret := enableTestTOTP(t, ts, token)
	device := newSessionTestDevice(t, "Laptop").reg
	answer := func(network int, method, code string) *httptest.ResponseRecorder {
		t.Helper()
		from := func(path string, body map[string]any) *httptest.ResponseRecorder {
			raw, err := json.Marshal(body)
			if err != nil {
				t.Fatal(err)
			}
			request := httptest.NewRequest(http.MethodPost, path, bytes.NewReader(raw))
			request.RemoteAddr = fmt.Sprintf("[2001:db8:1:%x::1]:4000", network)
			recorder := httptest.NewRecorder()
			ts.mux.ServeHTTP(recorder, request)
			return recorder
		}
		login := from("/api/v1/accounts/login", map[string]any{"email": user.Email, "signInKey": ts.keyFor(t, user.Email), "device": device})
		accountTestExpectStatus(t, login, http.StatusOK)
		challenge := accountTestMap(t, login)["challengeToken"].(string)
		if method == "email" {
			accountTestExpectStatus(t, from("/api/v1/auth/mfa/email/send", map[string]any{"challengeToken": challenge}), http.StatusOK)
			code = ts.mailer.LastCode(accountOTPPurposeMFAEmail)
		}
		return from("/api/v1/accounts/login/mfa", map[string]any{"challengeToken": challenge, "method": method, "code": code, "device": device})
	}

	for i := range mfaSettingsCodeLimit {
		accountTestExpectStatus(t, answer(i, "totp", "000000"), http.StatusUnauthorized)
	}
	code, err := totp.GenerateCode(secret, time.Now().Add(30*time.Second))
	if err != nil {
		t.Fatal(err)
	}
	blocked := answer(100, "totp", code)
	accountTestExpectStatus(t, blocked, http.StatusTooManyRequests)
	if got := accountTestMap(t, blocked)["code"]; got != "too_many_attempts" {
		t.Fatalf("code = %v, want too_many_attempts", got)
	}
	accountTestExpectStatus(t, answer(101, "email", ""), http.StatusOK)
}

// Two devices can change two second steps at the same moment.
func TestSavingOneSecondStepLeavesTheOthers(t *testing.T) {
	s := newAccountTestServer(t)
	user := s.workspaceTestUser(t, "two-steps-at-once@example.com")
	if err := s.accountSaveMFAFactor(&MFAFactor{UserID: user.userID}, nil); err != nil {
		t.Fatal(err)
	}
	load := func() *MFAFactor {
		t.Helper()
		factor, err := s.accountLoadMFAFactor(user.userID)
		if err != nil {
			t.Fatal(err)
		}
		return factor
	}
	first, second := load(), load()
	first.TOTPSecretEncrypted, first.TOTPEnabled = "sealed", true
	if err := s.accountSaveMFAFactor(first, mfaTOTPColumns); err != nil {
		t.Fatal(err)
	}
	second.EmailEnabled = true
	if err := s.accountSaveMFAFactor(second, mfaEmailColumns); err != nil {
		t.Fatal(err)
	}
	if got := load(); !got.TOTPEnabled || got.TOTPSecretEncrypted != "sealed" || !got.EmailEnabled {
		t.Fatalf("second steps = %+v, want both on", got)
	}
	// Turning a step off is saved too.
	third := load()
	third.EmailEnabled = false
	if err := s.accountSaveMFAFactor(third, mfaEmailColumns); err != nil {
		t.Fatal(err)
	}
	if got := load(); got.EmailEnabled || !got.TOTPEnabled {
		t.Fatalf("second steps = %+v, want only the authenticator", got)
	}
}
