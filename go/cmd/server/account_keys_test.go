package main

import (
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"
)

// keysTestAccount signs up on a phone, confirms the email and returns the sign-in
// key, the phone's device and its session.
func (s *accountTestServer) keysTestAccount(t *testing.T, email string) (string, sessionTestDevice, map[string]any) {
	t.Helper()
	key := sessionTestSignInKey(t)
	device := newSessionTestDevice(t, "Phone")
	session := s.signUpForTest(t, email, device, key)
	s.confirmEmailForTest(t, sessionString(t, session, "accessToken"))
	return key, device, session
}

func keysTestBytes(t *testing.T, size int) string {
	t.Helper()
	raw := make([]byte, size)
	if _, err := rand.Read(raw); err != nil {
		t.Fatalf("random bytes: %v", err)
	}
	return base64.StdEncoding.EncodeToString(raw)
}

// putBundleForTest writes the bundle. The first write must carry the account public
// key and a recovery copy, so the helper always sends both.
func (s *accountTestServer) putBundleForTest(t *testing.T, token string, generation int64) *httptest.ResponseRecorder {
	t.Helper()
	return accountTestDo(t, s.mux, http.MethodPut, "/api/v1/accounts/keys", map[string]any{
		"ciphertext":       []byte("opaque-bundle-ciphertext"),
		"generation":       generation,
		"accountPublicKey": keysTestBytes(t, 32),
		"recoveryCopy":     map[string]any{"wrappedKey": keysTestBytes(t, 48)},
	}, token)
}

func (s *accountTestServer) putCopyForTest(t *testing.T, token string, body map[string]any) *httptest.ResponseRecorder {
	t.Helper()
	if _, ok := body["wrappedKey"]; !ok {
		body["wrappedKey"] = keysTestBytes(t, 48)
	}
	return accountTestDo(t, s.mux, http.MethodPut, "/api/v1/accounts/keys/copies", body, token)
}

func TestKeyBundleRequiresConfirmedEmail(t *testing.T) {
	s := newAccountTestServer(t)
	device := newSessionTestDevice(t, "Phone")
	key := sessionTestSignInKey(t)
	session := s.signUpForTest(t, "unconfirmed-keys@example.com", device, key)
	token := sessionString(t, session, "accessToken")

	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodGet, "/api/v1/accounts/keys", nil, token), http.StatusForbidden)
	accountTestExpectStatus(t, s.putBundleForTest(t, token, 0), http.StatusForbidden)
	accountTestExpectStatus(t, s.putCopyForTest(t, token, map[string]any{"kind": "recovery"}), http.StatusForbidden)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodGet, "/api/v1/accounts/keys/copies/password", nil, token), http.StatusForbidden)
}

func TestKeyBundleCompareAndSet(t *testing.T) {
	s := newAccountTestServer(t)
	_, _, session := s.keysTestAccount(t, "cas@example.com")
	token := sessionString(t, session, "accessToken")

	missing := accountTestDo(t, s.mux, http.MethodGet, "/api/v1/accounts/keys", nil, token)
	accountTestExpectStatus(t, missing, http.StatusNotFound)
	if accountTestMap(t, missing)["code"] != "bundle_not_found" {
		t.Fatalf("no bundle: %s", missing.Body.String())
	}

	created := s.putBundleForTest(t, token, 0)
	accountTestExpectStatus(t, created, http.StatusOK)
	if gen := accountTestMap(t, created)["generation"]; gen != float64(1) {
		t.Fatalf("first generation = %v, want 1", gen)
	}

	read := accountTestDo(t, s.mux, http.MethodGet, "/api/v1/accounts/keys", nil, token)
	accountTestExpectStatus(t, read, http.StatusOK)
	bundle := accountTestMap(t, read)["bundle"].(map[string]any)
	if bundle["generation"] != float64(1) || bundle["ciphertext"] != base64.StdEncoding.EncodeToString([]byte("opaque-bundle-ciphertext")) {
		t.Fatalf("bundle read back wrong: %v", bundle)
	}
	if accountTestMap(t, read)["deviceCopy"] != nil {
		t.Fatalf("device copy before approval: %s", read.Body.String())
	}

	// A write that names an old generation is refused and told the current one.
	stale := s.putBundleForTest(t, token, 0)
	accountTestExpectStatus(t, stale, http.StatusConflict)
	body := accountTestMap(t, stale)
	if body["code"] != "generation_conflict" || body["generation"] != float64(1) {
		t.Fatalf("stale write: %s", stale.Body.String())
	}

	accountTestExpectStatus(t, s.putBundleForTest(t, token, 1), http.StatusOK)
	accountTestExpectStatus(t, s.putBundleForTest(t, token, 1), http.StatusConflict)
	if gen := accountTestMap(t, s.putBundleForTest(t, token, 2))["generation"]; gen != float64(3) {
		t.Fatalf("generation after second write = %v, want 3", gen)
	}
}

func TestKeyCopiesOfEachKind(t *testing.T) {
	s := newAccountTestServer(t)
	_, _, session := s.keysTestAccount(t, "copies@example.com")
	token := sessionString(t, session, "accessToken")
	deviceID := sessionDeviceID(t, session)
	accountTestExpectStatus(t, s.putBundleForTest(t, token, 0), http.StatusOK)

	kdf := sessionTestKDF(t)
	accountTestExpectStatus(t, s.putCopyForTest(t, token, map[string]any{"kind": "password", "kdf": kdf}), http.StatusOK)
	accountTestExpectStatus(t, s.putCopyForTest(t, token, map[string]any{"kind": "recovery"}), http.StatusOK)
	accountTestExpectStatus(t, s.putCopyForTest(t, token, map[string]any{"kind": "device", "subject": deviceID}), http.StatusOK)
	accountTestExpectStatus(t, s.putCopyForTest(t, token, map[string]any{
		"kind": "passkey", "subject": "cred-passkey-1", "salt": keysTestBytes(t, 32),
	}), http.StatusOK)
	accountTestExpectStatus(t, s.putCopyForTest(t, token, map[string]any{
		"kind": "security_key", "subject": "cred-key-1", "salt": keysTestBytes(t, 32),
	}), http.StatusOK)

	// A second passkey is a second copy, not a replacement.
	accountTestExpectStatus(t, s.putCopyForTest(t, token, map[string]any{
		"kind": "passkey", "subject": "cred-passkey-2", "salt": keysTestBytes(t, 32),
	}), http.StatusOK)

	pw := accountTestDo(t, s.mux, http.MethodGet, "/api/v1/accounts/keys/copies/password", nil, token)
	accountTestExpectStatus(t, pw, http.StatusOK)
	view := accountTestMap(t, pw)["copy"].(map[string]any)
	kdfView := view["kdf"].(map[string]any)
	if kdfView["salt"] != kdf.Salt || kdfView["memoryKiB"] != float64(kdf.MemoryKiB) {
		t.Fatalf("password copy kdf: %v", kdfView)
	}

	pk := accountTestDo(t, s.mux, http.MethodGet, "/api/v1/accounts/keys/copies/passkey?subject=cred-passkey-2", nil, token)
	accountTestExpectStatus(t, pk, http.StatusOK)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodGet, "/api/v1/accounts/keys/copies/passkey", nil, token), http.StatusBadRequest)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodGet, "/api/v1/accounts/keys/copies/passkey?subject=missing", nil, token), http.StatusNotFound)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodGet, "/api/v1/accounts/keys/copies/device", nil, token), http.StatusBadRequest)

	// The device copy shows up in the bundle read for this device.
	read := accountTestMap(t, accountTestDo(t, s.mux, http.MethodGet, "/api/v1/accounts/keys", nil, token))
	if read["deviceCopy"] == nil {
		t.Fatalf("device copy missing from bundle read: %v", read)
	}

	// Replacing a password copy keeps one row per account.
	replaced := s.putCopyForTest(t, token, map[string]any{"kind": "password", "kdf": sessionTestKDF(t)})
	accountTestExpectStatus(t, replaced, http.StatusOK)
}

func TestKeyCopyValidation(t *testing.T) {
	s := newAccountTestServer(t)
	_, _, session := s.keysTestAccount(t, "validate@example.com")
	token := sessionString(t, session, "accessToken")

	// No bundle yet: copies cannot be added.
	noBundle := s.putCopyForTest(t, token, map[string]any{"kind": "recovery"})
	accountTestExpectStatus(t, noBundle, http.StatusNotFound)
	if accountTestMap(t, noBundle)["code"] != "bundle_not_found" {
		t.Fatalf("copy without bundle: %s", noBundle.Body.String())
	}
	accountTestExpectStatus(t, s.putBundleForTest(t, token, 0), http.StatusOK)

	cases := []struct {
		name   string
		body   map[string]any
		status int
		code   string
	}{
		{"unknown kind", map[string]any{"kind": "sms"}, http.StatusBadRequest, "kind_invalid"},
		{"password without kdf", map[string]any{"kind": "password"}, http.StatusBadRequest, "kdf_invalid"},
		{"passkey without salt", map[string]any{"kind": "passkey", "subject": "c"}, http.StatusBadRequest, "salt_invalid"},
		{"passkey without credential id", map[string]any{"kind": "passkey", "salt": keysTestBytes(t, 32)}, http.StatusBadRequest, "subject_invalid"},
		{"device copy for unknown device", map[string]any{"kind": "device", "subject": "00000000-0000-0000-0000-000000000000"}, http.StatusNotFound, "device_not_found"},
		{"wrapped key not base64", map[string]any{"kind": "recovery", "wrappedKey": "%%%"}, http.StatusBadRequest, "wrapped_key_invalid"},
	}
	for _, tc := range cases {
		recorder := s.putCopyForTest(t, token, tc.body)
		accountTestExpectStatus(t, recorder, tc.status)
		if accountTestMap(t, recorder)["code"] != tc.code {
			t.Fatalf("%s: %s", tc.name, recorder.Body.String())
		}
	}
}

func TestLastKeyCopyCannotBeDeleted(t *testing.T) {
	s := newAccountTestServer(t)
	_, _, session := s.keysTestAccount(t, "last-copy@example.com")
	token := sessionString(t, session, "accessToken")
	accountTestExpectStatus(t, s.putBundleForTest(t, token, 0), http.StatusOK)

	// The recovery copy is created with the bundle and can never be deleted.
	refused := accountTestDo(t, s.mux, http.MethodDelete, "/api/v1/accounts/keys/copies/recovery", nil, token)
	accountTestExpectStatus(t, refused, http.StatusConflict)
	if accountTestMap(t, refused)["code"] != "recovery_copy_required" {
		t.Fatalf("deleting recovery copy: %s", refused.Body.String())
	}

	accountTestExpectStatus(t, s.putCopyForTest(t, token, map[string]any{"kind": "password", "kdf": sessionTestKDF(t)}), http.StatusOK)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodDelete, "/api/v1/accounts/keys/copies/password", nil, token), http.StatusOK)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodDelete, "/api/v1/accounts/keys/copies/password", nil, token), http.StatusNotFound)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodDelete, "/api/v1/accounts/keys/copies/passkey", nil, token), http.StatusBadRequest)
}

func TestRecoveryCopyIsRequiredToCreateBundle(t *testing.T) {
	s := newAccountTestServer(t)
	_, _, session := s.keysTestAccount(t, "bundle-recovery@example.com")
	token := sessionString(t, session, "accessToken")

	noRecovery := accountTestDo(t, s.mux, http.MethodPut, "/api/v1/accounts/keys", map[string]any{
		"ciphertext":       []byte("opaque-bundle-ciphertext"),
		"generation":       0,
		"accountPublicKey": keysTestBytes(t, 32),
	}, token)
	accountTestExpectStatus(t, noRecovery, http.StatusBadRequest)
	if accountTestMap(t, noRecovery)["code"] != "recovery_copy_required" {
		t.Fatalf("first write without recovery copy: %s", noRecovery.Body.String())
	}
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodGet, "/api/v1/accounts/keys", nil, token), http.StatusNotFound)

	noPublicKey := accountTestDo(t, s.mux, http.MethodPut, "/api/v1/accounts/keys", map[string]any{
		"ciphertext":   []byte("opaque-bundle-ciphertext"),
		"generation":   0,
		"recoveryCopy": map[string]any{"wrappedKey": keysTestBytes(t, 48)},
	}, token)
	accountTestExpectStatus(t, noPublicKey, http.StatusBadRequest)
	if accountTestMap(t, noPublicKey)["code"] != "account_key_invalid" {
		t.Fatalf("first write without account key: %s", noPublicKey.Body.String())
	}

	accountTestExpectStatus(t, s.putBundleForTest(t, token, 0), http.StatusOK)
	read := accountTestMap(t, accountTestDo(t, s.mux, http.MethodGet, "/api/v1/accounts/keys", nil, token))
	bundle, _ := read["bundle"].(map[string]any)
	if bundle["accountPublicKey"] == "" || bundle["accountPublicKey"] == nil {
		t.Fatalf("bundle has no account public key: %v", read)
	}
	var recovery int64
	s.db.Model(&KeyCopy{}).Where("kind = ?", keyCopyRecovery).Count(&recovery)
	if recovery != 1 {
		t.Fatalf("recovery copies stored = %d, want 1", recovery)
	}
}

func TestRecoveryCopyCanBeReplacedNotDeleted(t *testing.T) {
	s := newAccountTestServer(t)
	_, _, session := s.keysTestAccount(t, "replace-recovery@example.com")
	token := sessionString(t, session, "accessToken")
	accountTestExpectStatus(t, s.putBundleForTest(t, token, 0), http.StatusOK)

	accountTestExpectStatus(t, s.putCopyForTest(t, token, map[string]any{"kind": "recovery"}), http.StatusOK)
	var count int64
	s.db.Model(&KeyCopy{}).Where("kind = ?", keyCopyRecovery).Count(&count)
	if count != 1 {
		t.Fatalf("replacing recovery copy made %d rows, want 1", count)
	}
	refused := accountTestDo(t, s.mux, http.MethodDelete, "/api/v1/accounts/keys/copies/recovery", nil, token)
	accountTestExpectStatus(t, refused, http.StatusConflict)
	if accountTestMap(t, refused)["code"] != "recovery_copy_required" {
		t.Fatalf("deleting recovery copy: %s", refused.Body.String())
	}
}

func TestRemoteSignOutDeletesDeviceCopy(t *testing.T) {
	s := newAccountTestServer(t)
	key, _, phoneSession := s.keysTestAccount(t, "remote-copy@example.com")
	phoneToken := sessionString(t, phoneSession, "accessToken")
	phoneID := sessionDeviceID(t, phoneSession)
	accountTestExpectStatus(t, s.putBundleForTest(t, phoneToken, 0), http.StatusOK)
	accountTestExpectStatus(t, s.putCopyForTest(t, phoneToken, map[string]any{"kind": "device", "subject": phoneID}), http.StatusOK)
	accountTestExpectStatus(t, s.putCopyForTest(t, phoneToken, map[string]any{"kind": "recovery"}), http.StatusOK)

	laptop := newSessionTestDevice(t, "Laptop")
	laptopToken := sessionString(t, s.loginForTest(t, "remote-copy@example.com", laptop, key), "accessToken")

	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/devices/"+phoneID+"/sign-out", nil, laptopToken), http.StatusOK)

	var count int64
	s.db.Model(&KeyCopy{}).Where("user_id = ? AND kind = ? AND subject = ?", phoneSession["userId"], keyCopyDevice, phoneID).Count(&count)
	if count != 0 {
		t.Fatalf("device copy of signed-out device still stored")
	}
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodGet, "/api/v1/accounts/keys/copies/recovery", nil, laptopToken), http.StatusOK)
}

func TestSelfSignOutEndsSessionAndDeletesDeviceCopy(t *testing.T) {
	s := newAccountTestServer(t)
	_, phone, session := s.keysTestAccount(t, "self-sign-out@example.com")
	token := sessionString(t, session, "accessToken")
	deviceID := sessionDeviceID(t, session)
	refreshToken := sessionString(t, session, "refreshToken")
	accountTestExpectStatus(t, s.putBundleForTest(t, token, 0), http.StatusOK)
	accountTestExpectStatus(t, s.putCopyForTest(t, token, map[string]any{"kind": "device", "subject": deviceID}), http.StatusOK)
	accountTestExpectStatus(t, s.putCopyForTest(t, token, map[string]any{"kind": "recovery"}), http.StatusOK)

	signOut := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/session/sign-out", nil, token)
	accountTestExpectStatus(t, signOut, http.StatusOK)

	var device Device
	if err := s.db.First(&device, "id = ?", deviceID).Error; err != nil {
		t.Fatalf("load device: %v", err)
	}
	// Revoked without wipe: the device leaves the Devices list and clears its own keys.
	if device.WipePending || !device.Revoked {
		t.Fatalf("self sign-out wipe or revoke: wipe=%v revoked=%v", device.WipePending, device.Revoked)
	}
	var count int64
	s.db.Model(&KeyCopy{}).Where("kind = ? AND subject = ?", keyCopyDevice, deviceID).Count(&count)
	if count != 0 {
		t.Fatalf("device copy still stored after self sign-out")
	}

	ended := accountTestDo(t, s.mux, http.MethodGet, "/api/v1/accounts/keys", nil, token)
	accountTestExpectStatus(t, ended, http.StatusUnauthorized)
	if accountTestMap(t, ended)["code"] != "session_ended" {
		t.Fatalf("access token after self sign-out: %s", ended.Body.String())
	}
	refresh := s.refreshForTest(t, deviceID, refreshToken, phone)
	accountTestExpectStatus(t, refresh, http.StatusUnauthorized)
	if accountTestMap(t, refresh)["code"] != "session_ended" {
		t.Fatalf("refresh after self sign-out: %s", refresh.Body.String())
	}
}

// backdateReplacedRefreshTokens moves every replaced refresh token past the retry
// window, so the next use of one of them counts as reuse.
func (s *accountTestServer) backdateReplacedRefreshTokens(t *testing.T, deviceID string) {
	t.Helper()
	s.ageReplacedRefreshTokens(t, deviceID, sessionRefreshRetryWindow+time.Second)
}

// ageReplacedRefreshTokens makes every replaced refresh token of a device older by d.
func (s *accountTestServer) ageReplacedRefreshTokens(t *testing.T, deviceID string, d time.Duration) {
	t.Helper()
	var device Device
	if err := s.db.First(&device, "id = ?", deviceID).Error; err != nil {
		t.Fatalf("load device: %v", err)
	}
	list := decodeReplacedRefreshTokens(device.RefreshTokenHistory)
	if len(list) == 0 {
		t.Fatal("no replaced refresh tokens recorded")
	}
	for i := range list {
		list[i].ReplacedAt -= int64(d)
	}
	encoded, err := json.Marshal(list)
	if err != nil {
		t.Fatalf("encode history: %v", err)
	}
	if err := s.db.Model(&Device{}).Where("id = ?", deviceID).
		Update("refresh_token_history", string(encoded)).Error; err != nil {
		t.Fatalf("backdate history: %v", err)
	}
}
