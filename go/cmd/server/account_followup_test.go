package main

import (
	"net/http"
	"testing"

	"gorm.io/gorm"
)

// A device signed out by its own hand leaves the Devices list of the account.
func TestSelfSignOutLeavesDeviceList(t *testing.T) {
	s := newAccountTestServer(t)
	key, _, phoneSession := s.keysTestAccount(t, "list-self@example.com")
	phoneToken := sessionString(t, phoneSession, "accessToken")
	phoneID := sessionDeviceID(t, phoneSession)
	laptop := newSessionTestDevice(t, "Laptop")
	laptopToken := sessionString(t, s.loginForTest(t, "list-self@example.com", laptop, key), "accessToken")

	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodGet, "/api/v1/accounts/devices", nil, laptopToken), http.StatusOK)
	before := accountTestMap(t, accountTestDo(t, s.mux, http.MethodGet, "/api/v1/accounts/devices", nil, laptopToken))["devices"].([]any)
	if len(before) != 2 {
		t.Fatalf("devices before sign-out = %d, want 2", len(before))
	}

	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/session/sign-out", nil, phoneToken), http.StatusOK)
	after := accountTestMap(t, accountTestDo(t, s.mux, http.MethodGet, "/api/v1/accounts/devices", nil, laptopToken))["devices"].([]any)
	if len(after) != 1 {
		t.Fatalf("devices after self sign-out = %d, want 1", len(after))
	}
	for _, device := range after {
		if device.(map[string]any)["id"] == phoneID {
			t.Fatalf("signed-out device still listed")
		}
	}
}

// Device approvals are rate limited per IP: five requests a minute.
func TestDeviceApprovalCreateIsRateLimited(t *testing.T) {
	s := newAccountTestServer(t)
	_, _, session := s.keysTestAccount(t, "approval-rate@example.com")
	token := sessionString(t, session, "accessToken")
	for i := 0; i < deviceApprovalCreateLimit; i++ {
		accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/device-approvals", nil, token), http.StatusNotFound)
	}
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/device-approvals", nil, token), http.StatusTooManyRequests)
}

// Key bundle and copy writes are rate limited per IP: 30 a minute.
func TestKeyWritesAreRateLimited(t *testing.T) {
	s := newAccountTestServer(t)
	_, _, session := s.keysTestAccount(t, "key-rate@example.com")
	token := sessionString(t, session, "accessToken")
	for i := 0; i < s.keyWriteLimit(); i++ {
		accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPut, "/api/v1/accounts/keys",
			map[string]any{"ciphertext": []byte{}, "generation": 0}, token), http.StatusBadRequest)
	}
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPut, "/api/v1/accounts/keys",
		map[string]any{"ciphertext": []byte{}, "generation": 0}, token), http.StatusTooManyRequests)
}

// MFA sign-in challenges live in the database, so a second server on the same
// database can complete them.
func TestMFAChallengeSharedAcrossInstances(t *testing.T) {
	s := newAccountTestServer(t)
	key, _, session := s.keysTestAccount(t, "mfa-shared@example.com")
	userID := session["userId"].(string)
	if err := s.db.Create(&MFAFactor{ID: userID + "-factor", UserID: userID, EmailEnabled: true}).Error; err != nil {
		t.Fatalf("enable MFA: %v", err)
	}
	login := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/login", map[string]any{
		"email":     "mfa-shared@example.com",
		"signInKey": key,
		"device":    newSessionTestDevice(t, "Laptop").reg,
	}, "")
	accountTestExpectStatus(t, login, http.StatusOK)
	token := accountTestMap(t, login)["challengeToken"].(string)

	other := newAccountTestServerWithDB(t, s.db)
	if _, ok := other.accountPeekMFAChallenge(token); !ok {
		t.Fatalf("second instance cannot see the MFA challenge")
	}
	var stored int64
	s.db.Model(&MFAChallenge{}).Where("id = ?", sessionHashToken(token)).Count(&stored)
	if stored != 1 {
		t.Fatalf("challenge rows = %d, want 1 (stored by hash)", stored)
	}
}

// A sign-up whose session cannot be issued leaves no account behind.
func TestSignUpLeavesNoAccountWhenSessionFails(t *testing.T) {
	s := newAccountTestServer(t)
	callback := "test:fail-device-update"
	if err := s.db.Callback().Update().Before("gorm:update").Register(callback, func(db *gorm.DB) {
		if _, ok := db.Statement.Model.(*Device); ok {
			db.AddError(gorm.ErrInvalidDB)
		}
	}); err != nil {
		t.Fatalf("register failing callback: %v", err)
	}
	t.Cleanup(func() { _ = s.db.Callback().Update().Remove(callback) })

	recorder := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/signup", map[string]any{
		"email":     "no-session@example.com",
		"signInKey": sessionTestSignInKey(t),
		"kdf":       sessionTestKDF(t),
		"device":    newSessionTestDevice(t, "Phone").reg,
	}, "")
	accountTestExpectStatus(t, recorder, http.StatusInternalServerError)
	if accountTestMap(t, recorder)["code"] != "token_failed" {
		t.Fatalf("sign-up without session: %s", recorder.Body.String())
	}
	var users, devices int64
	s.db.Model(&User{}).Where("email = ?", "no-session@example.com").Count(&users)
	s.db.Model(&Device{}).Count(&devices)
	if users != 0 || devices != 0 {
		t.Fatalf("failed sign-up left %d users and %d devices", users, devices)
	}
}
