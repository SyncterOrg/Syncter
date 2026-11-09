package main

import (
	"encoding/json"
	"net/http"
	"testing"
	"time"

	"golang.org/x/crypto/bcrypt"
)

func TestEmailVerificationLifecycle(t *testing.T) {
	ts := newAccountTestServer(t)

	signup := accountTestDo(t, ts.mux, http.MethodPost, "/api/v1/auth/signup", map[string]string{
		"email":    "verify@example.com",
		"password": "correct horse battery",
	}, "")
	accountTestExpectStatus(t, signup, http.StatusCreated)
	auth := accountTestDecode[AuthResponse](t, signup)

	var user User
	if err := ts.db.First(&user, "id = ?", auth.UserID).Error; err != nil {
		t.Fatal(err)
	}
	if user.EmailVerified {
		t.Fatal("new signup must not be email-verified")
	}

	send := accountTestDo(t, ts.mux, http.MethodPost, "/api/v1/auth/email/verify/send", map[string]any{}, auth.Token)
	accountTestExpectStatus(t, send, http.StatusOK)
	code := ts.mailer.LastCode(accountOTPPurposeEmailVerify)
	if len(code) != accountOTPLength {
		t.Fatalf("verification OTP = %q", code)
	}

	var otp AccountOTP
	if err := ts.db.Where("user_id = ? AND purpose = ?", user.ID, accountOTPPurposeEmailVerify).
		Order("created_at DESC").First(&otp).Error; err != nil {
		t.Fatal(err)
	}
	if otp.CodeHash == code || otp.Salt == "" {
		t.Fatal("email verification OTP must be salted and hashed")
	}

	verify := accountTestDo(t, ts.mux, http.MethodPost, "/api/v1/auth/email/verify", map[string]any{"code": code}, auth.Token)
	accountTestExpectStatus(t, verify, http.StatusOK)
	if body := accountTestDecode[accountGenericResponse](t, verify); !body.Verified {
		t.Fatalf("verification response: %s", verify.Body.String())
	}

	if err := ts.db.First(&user, "id = ?", auth.UserID).Error; err != nil {
		t.Fatal(err)
	}
	if !user.EmailVerified || user.EmailVerifiedAt == nil {
		t.Fatal("email was not marked verified")
	}

	alreadySend := accountTestDo(t, ts.mux, http.MethodPost, "/api/v1/auth/email/verify/send", map[string]any{}, auth.Token)
	accountTestExpectStatus(t, alreadySend, http.StatusOK)
	if body := accountTestDecode[accountGenericResponse](t, alreadySend); !body.AlreadyVerified {
		t.Fatalf("expected alreadyVerified: %s", alreadySend.Body.String())
	}

	alreadyVerify := accountTestDo(t, ts.mux, http.MethodPost, "/api/v1/auth/email/verify", map[string]any{"code": "12345678"}, auth.Token)
	accountTestExpectStatus(t, alreadyVerify, http.StatusOK)
	if body := accountTestDecode[accountGenericResponse](t, alreadyVerify); !body.AlreadyVerified {
		t.Fatalf("expected alreadyVerified: %s", alreadyVerify.Body.String())
	}
}

func TestPasswordResetLifecycleAndVaultUntouched(t *testing.T) {
	ts := newAccountTestServer(t)
	user, token := ts.createUser(t, "reset@example.com", "old password 123")

	vaultBefore := accountTestDo(t, ts.mux, http.MethodPut, "/api/v1/vault", map[string]any{
		"vault":      map[string]any{"cipherText": "unchanged"},
		"generation": 3,
	}, token)
	accountTestExpectStatus(t, vaultBefore, http.StatusOK)

	request := accountTestDo(t, ts.mux, http.MethodPost, "/api/v1/auth/password/reset/request", map[string]any{
		"email": "reset@example.com",
	}, "")
	accountTestExpectStatus(t, request, http.StatusOK)
	requestBody := accountTestDecode[accountGenericResponse](t, request)
	if !requestBody.Success || requestBody.Message == "" {
		t.Fatalf("unexpected generic reset response: %s", request.Body.String())
	}
	code := ts.mailer.LastCode(accountOTPPurposePasswordReset)
	if len(code) != accountOTPLength {
		t.Fatalf("reset OTP = %q", code)
	}

	// A too-short password is rejected before the code is consumed.
	weak := accountTestDo(t, ts.mux, http.MethodPost, "/api/v1/auth/password/reset", map[string]any{
		"email":    user.Email,
		"code":     code,
		"password": "short",
	}, "")
	accountTestExpectStatus(t, weak, http.StatusBadRequest)

	reset := accountTestDo(t, ts.mux, http.MethodPost, "/api/v1/auth/password/reset", map[string]any{
		"email":    user.Email,
		"code":     code,
		"password": "new password 456",
	}, "")
	accountTestExpectStatus(t, reset, http.StatusOK)
	var resetBody map[string]any
	_ = json.Unmarshal(reset.Body.Bytes(), &resetBody)
	if _, ok := resetBody["token"]; ok {
		t.Fatal("password reset must not return an auth token")
	}

	oldLogin := accountTestDo(t, ts.mux, http.MethodPost, "/api/v1/auth/login", map[string]any{
		"email":    user.Email,
		"password": "old password 123",
	}, "")
	accountTestExpectStatus(t, oldLogin, http.StatusUnauthorized)

	newLogin := accountTestDo(t, ts.mux, http.MethodPost, "/api/v1/auth/login", map[string]any{
		"email":    user.Email,
		"password": "new password 456",
	}, "")
	accountTestExpectStatus(t, newLogin, http.StatusOK)
	if auth := accountTestDecode[AuthResponse](t, newLogin); auth.Token == "" {
		t.Fatal("expected token for new password")
	}

	// The server password reset does not change vault ciphertext.
	vaultAfter := accountTestDo(t, ts.mux, http.MethodGet, "/api/v1/vault", nil, token)
	accountTestExpectStatus(t, vaultAfter, http.StatusOK)
	var vaultBody struct {
		Vault      map[string]any `json:"vault"`
		Generation int64          `json:"generation"`
	}
	if err := json.Unmarshal(vaultAfter.Body.Bytes(), &vaultBody); err != nil {
		t.Fatal(err)
	}
	if vaultBody.Generation != 3 || vaultBody.Vault["cipherText"] != "unchanged" {
		t.Fatalf("vault changed after password reset: %s", vaultAfter.Body.String())
	}

	// The reset code is single-use.
	reuse := accountTestDo(t, ts.mux, http.MethodPost, "/api/v1/auth/password/reset", map[string]any{
		"email":    user.Email,
		"code":     code,
		"password": "another password 789",
	}, "")
	accountTestExpectStatus(t, reuse, http.StatusBadRequest)
}

func TestPasswordResetRequestDoesNotEnumerateUsers(t *testing.T) {
	ts := newAccountTestServer(t)
	_, _ = ts.createUser(t, "known@example.com", "old password 123")

	known := accountTestDo(t, ts.mux, http.MethodPost, "/api/v1/auth/password/reset/request", map[string]any{
		"email": "known@example.com",
	}, "")
	accountTestExpectStatus(t, known, http.StatusOK)
	knownBody := accountTestDecode[accountGenericResponse](t, known)
	if ts.mailer.Count(accountOTPPurposePasswordReset) != 1 {
		t.Fatal("expected reset email for known user")
	}

	unknown := accountTestDo(t, ts.mux, http.MethodPost, "/api/v1/auth/password/reset/request", map[string]any{
		"email": "missing@example.com",
	}, "")
	accountTestExpectStatus(t, unknown, http.StatusOK)
	unknownBody := accountTestDecode[accountGenericResponse](t, unknown)
	if unknownBody.Message != knownBody.Message || !unknownBody.Success {
		t.Fatalf("unknown-email response differs: %s vs %s", unknown.Body.String(), known.Body.String())
	}
	if ts.mailer.Count(accountOTPPurposePasswordReset) != 1 {
		t.Fatal("unknown email must not send a code")
	}
}

func TestPasswordResetPurposeBindingAndAttempts(t *testing.T) {
	ts := newAccountTestServer(t)
	user, token := ts.createUser(t, "binding@example.com", "old password 123")

	// Create an email-verification code, then try to use it for reset.
	verifySend := accountTestDo(t, ts.mux, http.MethodPost, "/api/v1/auth/email/verify/send", map[string]any{}, token)
	accountTestExpectStatus(t, verifySend, http.StatusOK)
	verifyCode := ts.mailer.LastCode(accountOTPPurposeEmailVerify)

	request := accountTestDo(t, ts.mux, http.MethodPost, "/api/v1/auth/password/reset/request", map[string]any{
		"email": user.Email,
	}, "")
	accountTestExpectStatus(t, request, http.StatusOK)

	mismatch := accountTestDo(t, ts.mux, http.MethodPost, "/api/v1/auth/password/reset", map[string]any{
		"email":    user.Email,
		"code":     verifyCode,
		"password": "new password 456",
	}, "")
	accountTestExpectStatus(t, mismatch, http.StatusBadRequest)
	if code := accountTestMap(t, mismatch)["code"]; code != "invalid_code" {
		t.Fatalf("purpose mismatch code = %#v", code)
	}

	// Replace the attempt-incremented code, then exhaust a fresh one.
	ts.clearCooldowns()
	requestAgain := accountTestDo(t, ts.mux, http.MethodPost, "/api/v1/auth/password/reset/request", map[string]any{
		"email": user.Email,
	}, "")
	accountTestExpectStatus(t, requestAgain, http.StatusOK)

	// Five wrong attempts exhaust the reset code.
	for i := 0; i < accountOTPMaxAttempts; i++ {
		attempt := accountTestDo(t, ts.mux, http.MethodPost, "/api/v1/auth/password/reset", map[string]any{
			"email":    user.Email,
			"code":     "00000000",
			"password": "new password 456",
		}, "")
		if i < accountOTPMaxAttempts-1 {
			accountTestExpectStatus(t, attempt, http.StatusBadRequest)
		} else {
			accountTestExpectStatus(t, attempt, http.StatusTooManyRequests)
		}
	}

	exhausted := accountTestDo(t, ts.mux, http.MethodPost, "/api/v1/auth/password/reset", map[string]any{
		"email":    user.Email,
		"code":     "00000000",
		"password": "new password 456",
	}, "")
	accountTestExpectStatus(t, exhausted, http.StatusTooManyRequests)
}

func TestPasswordResetExpiredCode(t *testing.T) {
	ts := newAccountTestServer(t)
	user, _ := ts.createUser(t, "expired-reset@example.com", "old password 123")

	request := accountTestDo(t, ts.mux, http.MethodPost, "/api/v1/auth/password/reset/request", map[string]any{
		"email": user.Email,
	}, "")
	accountTestExpectStatus(t, request, http.StatusOK)
	code := ts.mailer.LastCode(accountOTPPurposePasswordReset)

	ts.db.Model(&AccountOTP{}).
		Where("user_id = ? AND purpose = ? AND consumed_at IS NULL", user.ID, accountOTPPurposePasswordReset).
		Update("expires_at", time.Now().Add(-time.Minute))

	expired := accountTestDo(t, ts.mux, http.MethodPost, "/api/v1/auth/password/reset", map[string]any{
		"email":    user.Email,
		"code":     code,
		"password": "new password 456",
	}, "")
	accountTestExpectStatus(t, expired, http.StatusBadRequest)
	if code := accountTestMap(t, expired)["code"]; code != "code_expired" {
		t.Fatalf("expired code = %#v", code)
	}

	// The password was not changed.
	var stored User
	if err := ts.db.First(&stored, "id = ?", user.ID).Error; err != nil {
		t.Fatal(err)
	}
	if bcrypt.CompareHashAndPassword([]byte(stored.Password), []byte("old password 123")) != nil {
		t.Fatal("password changed despite expired code")
	}
}

func TestEmailVerificationRequiresAuth(t *testing.T) {
	ts := newAccountTestServer(t)
	rec := accountTestDo(t, ts.mux, http.MethodPost, "/api/v1/auth/email/verify/send", map[string]any{}, "")
	accountTestExpectStatus(t, rec, http.StatusUnauthorized)
}
