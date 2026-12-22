package main

import (
	"net/http"
	"testing"
	"time"
)

// resetForTest sets a new password with an emailed code and returns the sign-in key.
func (s *accountTestServer) resetForTest(t *testing.T, email string, extra map[string]any) string {
	t.Helper()
	s.clearCooldowns()
	s.resetRateLimits()
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/password/reset/code", map[string]any{"email": email}, ""), http.StatusOK)
	key := sessionTestSignInKey(t)
	body := map[string]any{"email": email, "code": s.mailer.LastCode(accountOTPPurposePasswordReset), "signInKey": key, "kdf": sessionTestKDF(t)}
	for name, value := range extra {
		body[name] = value
	}
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/password/reset", body, ""), http.StatusOK)
	return key
}

// A person who never confirmed the address and lost the first device gets in with a
// reset. The device from before is signed out, and not told to wipe itself.
func TestResetClaimsAnUnconfirmedAccount(t *testing.T) {
	s := newAccountTestServer(t)
	const email = "claim@example.com"
	first := newSessionTestDevice(t, "First phone")
	session := s.signUpForTest(t, email, first, sessionTestSignInKey(t))
	early := sessionString(t, session, "accessToken")

	key := s.resetForTest(t, email, nil)

	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodGet, "/api/v1/accounts/devices", nil, early), http.StatusUnauthorized)
	renewal := s.refreshForTest(t, sessionDeviceID(t, session), sessionString(t, session, "refreshToken"), first)
	accountTestExpectStatus(t, renewal, http.StatusUnauthorized)
	if code := accountTestMap(t, renewal)["code"]; code == "device_wipe_required" {
		t.Fatal("the first device is told to wipe itself")
	}

	signedIn := s.loginForTest(t, email, newSessionTestDevice(t, "New phone"), key)
	if signedIn["emailVerified"] != true {
		t.Fatalf("address not proven by the reset: %v", signedIn)
	}
	accountTestExpectStatus(t, s.putBundleForTest(t, sessionString(t, signedIn, "accessToken"), 0), http.StatusOK)
	if s.mailer.LastAlert(alertEarlierDevicesSignedOut) == nil {
		t.Fatal("nobody was told that the earlier devices are signed out")
	}
}

// A reset on a confirmed account signs nobody out and says nothing about it.
func TestResetKeepsSessionsOfAConfirmedAccount(t *testing.T) {
	s := newAccountTestServer(t)
	_, _, session := s.keysTestAccount(t, "confirmed@example.com")
	token := sessionString(t, session, "accessToken")
	accountTestExpectStatus(t, s.putBundleForTest(t, token, 0), http.StatusOK)

	s.resetForTest(t, "confirmed@example.com", nil)

	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodGet, "/api/v1/accounts/devices", nil, token), http.StatusOK)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodGet, "/api/v1/accounts/keys", nil, token), http.StatusOK)
	if s.mailer.LastAlert(alertEarlierDevicesSignedOut) != nil {
		t.Fatal("an ordinary reset says that devices were signed out")
	}
}

// What the first person set up cannot keep the owner of the mailbox out.
func TestFirstProofEndsAnEarlierTwoStep(t *testing.T) {
	s := newAccountTestServer(t)
	const email = "early-two-step@example.com"
	session := s.signUpForTest(t, email, newSessionTestDevice(t, "Early"), sessionTestSignInKey(t))
	early := sessionString(t, session, "accessToken")
	enableTestTOTP(t, s, early)

	key := s.resetForTest(t, email, map[string]any{"mfaMethod": "email"})

	signedIn := s.loginForTest(t, email, newSessionTestDevice(t, "Owner"), key)
	status := accountTestMap(t, accountTestDo(t, s.mux, http.MethodGet, "/api/v1/auth/mfa", nil, sessionString(t, signedIn, "accessToken")))
	if status["totpEnabled"] != false {
		t.Fatalf("the earlier authenticator still counts: %v", status)
	}
}

// A passkey from before the proof is a second step too, so it goes as well.
func TestFirstProofRemovesAnEarlierPasskey(t *testing.T) {
	s := newPasskeyTestServer(t)
	const email = "early-passkey@example.com"
	session := s.signUpForTest(t, email, newSessionTestDevice(t, "Early"), sessionTestSignInKey(t))
	s.registerPasskeyForTest(t, sessionString(t, session, "accessToken"), "passkey", "Early", "", newPasskeyTestKey())

	key := s.resetForTest(t, email, map[string]any{"mfaMethod": "email"})

	signedIn := s.loginForTest(t, email, newSessionTestDevice(t, "Owner"), key)
	list := accountTestMap(t, accountTestDo(t, s.mux, http.MethodGet, "/api/v1/accounts/passkeys", nil, sessionString(t, signedIn, "accessToken")))
	if rows, ok := list["passkeys"].([]any); !ok || len(rows) != 0 {
		t.Fatalf("the earlier passkey is still there: %v", list)
	}
	if s.mailer.LastAlert(alertTwoFactorChanged) == nil {
		t.Fatal("nobody was told that the second step is off")
	}
}

// An account whose person proved two-step during the reset keeps it.
func TestFirstProofKeepsATwoStepThatWasPassed(t *testing.T) {
	s := newAccountTestServer(t)
	const email = "own-two-step@example.com"
	session := s.signUpForTest(t, email, newSessionTestDevice(t, "Mine"), sessionTestSignInKey(t))
	enableTestTOTP(t, s, sessionString(t, session, "accessToken"))
	user, err := s.accountFindUserByEmail(email)
	if err != nil {
		t.Fatal(err)
	}
	codes, err := s.accountCreateRecoveryCodes(user.ID)
	if err != nil {
		t.Fatal(err)
	}

	s.resetForTest(t, email, map[string]any{"mfaMethod": "recovery_code", "mfaCode": codes[0]})

	var factor MFAFactor
	if err := s.db.First(&factor, "user_id = ?", user.ID).Error; err != nil || !factor.TOTPEnabled {
		t.Fatalf("authenticator on = %v, err = %v", factor.TOTPEnabled, err)
	}
}

// Somebody who signed up early with a colleague's address gets nothing of the
// colleague's team account.
func TestCompanySignInEndsSessionsFromBeforeTheProof(t *testing.T) {
	s, resolver := ssoTestServer(t)
	idp := newSSOFakeIdP(t)
	owner := s.workspaceTestUser(t, "owner@acme.test")
	id := s.ssoSetupForTest(t, resolver, owner, idp, "Acme", "acme.test")
	s.setPolicyForTest(t, owner, id, func(p map[string]any) { p["ssoAutoJoin"] = "automatic" })
	s.forgetSignUpLimit()
	earlyKey := sessionTestSignInKey(t)
	early := sessionString(t, s.signUpForTest(t, "new.hire@acme.test", newSessionTestDevice(t, "Early"), earlyKey), "accessToken")

	completed := s.ssoSignInForTest(t, idp, "new.hire@acme.test", ssoIdentity{verified: ssoBool(true)}, newSessionTestDevice(t, "New hire"))
	accountTestExpectStatus(t, completed, http.StatusOK)
	token := sessionString(t, accountTestMap(t, completed)["session"].(map[string]any), "accessToken")

	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodGet, "/api/v1/workspaces", nil, early), http.StatusUnauthorized)
	accountTestExpectStatus(t, s.putBundleForTest(t, early, 0), http.StatusUnauthorized)
	s.resetRateLimits()
	again := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/login",
		map[string]any{"email": "new.hire@acme.test", "signInKey": earlyKey, "device": newSessionTestDevice(t, "Early").reg}, "")
	if again.Code == http.StatusOK {
		t.Fatalf("the earlier password still signs in: %s", again.Body.String())
	}
	accountTestExpectStatus(t, s.putBundleForTest(t, token, 0), http.StatusOK)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodGet, "/api/v1/workspaces/"+id, nil, token), http.StatusOK)

	// A second company sign-in proves nothing new, so it signs nobody out.
	accountTestExpectStatus(t, s.ssoSignInForTest(t, idp, "new.hire@acme.test", ssoIdentity{verified: ssoBool(true)}, newSessionTestDevice(t, "Laptop")), http.StatusOK)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodGet, "/api/v1/accounts/devices", nil, token), http.StatusOK)
}

// An account from before device sign-in keys has no key hash. A reset lets it in.
func TestResetWorksForAnAccountWithoutASignInKey(t *testing.T) {
	s := newAccountTestServer(t)
	const email = "from-before@example.com"
	if err := s.db.Create(&User{ID: "from-before", Email: email, EmailVerified: true, CreatedAt: time.Now()}).Error; err != nil {
		t.Fatal(err)
	}
	key := s.resetForTest(t, email, nil)
	s.loginForTest(t, email, newSessionTestDevice(t, "Phone"), key)
}

// An account made with a social provider signs in there; a reset sets no password on it.
func TestResetLeavesAProviderAccountAlone(t *testing.T) {
	s := newAccountTestServer(t)
	const email = "provider-only@example.com"
	if err := s.db.Create(&User{ID: "provider-only", Email: email, EmailVerified: true}).Error; err != nil {
		t.Fatal(err)
	}
	if err := s.db.Create(&SocialIdentity{ID: "identity", UserID: "provider-only", Provider: "google", Subject: "sub", EmailVerified: true}).Error; err != nil {
		t.Fatal(err)
	}
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/password/reset/code", map[string]any{"email": email}, ""), http.StatusOK)
	if code := s.mailer.LastCode(accountOTPPurposePasswordReset); code != "" {
		t.Fatal("a reset code went to an account without a password")
	}
}
