package main

import (
	"encoding/base64"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/pquerna/otp/totp"
)

// startOverTestAccount is an account with a bundle, a recovery copy and a device
// copy for its phone.
type startOverTestAccount struct {
	s       *accountTestServer
	token   string
	phoneID string
	email   string
	key     string
}

func newStartOverTestAccount(t *testing.T, email string) startOverTestAccount {
	t.Helper()
	s := newAccountTestServer(t)
	key, _, session := s.keysTestAccount(t, email)
	token := sessionString(t, session, "accessToken")
	phoneID := sessionDeviceID(t, session)
	accountTestExpectStatus(t, s.putBundleForTest(t, token, 0), http.StatusOK)
	accountTestExpectStatus(t, s.putCopyForTest(t, token, map[string]any{"kind": "device", "subject": phoneID}), http.StatusOK)
	return startOverTestAccount{s: s, token: token, phoneID: phoneID, email: email, key: key}
}

// requestCode asks for the start-over email code and returns the code it was sent.
func (a startOverTestAccount) requestCode(t *testing.T) string {
	t.Helper()
	a.s.clearCooldowns()
	accountTestExpectStatus(t, accountTestDo(t, a.s.mux, http.MethodPost, "/api/v1/accounts/keys/start-over/code", nil, a.token), http.StatusOK)
	return a.s.mailer.LastCode(accountOTPPurposeStartOver)
}

// startOverBody builds a start-over request with fresh keys and a device copy for the phone.
func (a startOverTestAccount) startOverBody(t *testing.T, code string) map[string]any {
	t.Helper()
	return map[string]any{
		"code":             code,
		"ciphertext":       []byte("fresh-bundle"),
		"accountPublicKey": keysTestBytes(t, 32),
		"recoveryCopy":     map[string]any{"wrappedKey": base64.StdEncoding.EncodeToString([]byte("fresh-recovery"))},
		"copies": []map[string]any{
			{"kind": "device", "subject": a.phoneID, "wrappedKey": keysTestBytes(t, 48)},
		},
	}
}

func (a startOverTestAccount) startOver(t *testing.T, body map[string]any) *httptest.ResponseRecorder {
	t.Helper()
	return accountTestDo(t, a.s.mux, http.MethodPost, "/api/v1/accounts/keys/start-over", body, a.token)
}

func TestStartOverKeepsPreviousKeysAndCreatesNewOnes(t *testing.T) {
	a := newStartOverTestAccount(t, "start-over@example.com")
	oldRecovery := base64.StdEncoding.EncodeToString([]byte("old-recovery"))
	accountTestExpectStatus(t, a.s.putCopyForTest(t, a.token, map[string]any{
		"kind": "recovery", "wrappedKey": oldRecovery,
	}), http.StatusOK)

	code := a.requestCode(t)
	started := a.startOver(t, a.startOverBody(t, code))
	accountTestExpectStatus(t, started, http.StatusOK)
	if accountTestMap(t, started)["generation"] != float64(2) {
		t.Fatalf("start over generation: %s", started.Body.String())
	}

	// The live bundle and its copies are the new ones.
	live := accountTestMap(t, accountTestDo(t, a.s.mux, http.MethodGet, "/api/v1/accounts/keys", nil, a.token))
	bundle := live["bundle"].(map[string]any)
	if bundle["generation"] != float64(2) || bundle["ciphertext"] != base64.StdEncoding.EncodeToString([]byte("fresh-bundle")) {
		t.Fatalf("live bundle after start over = %v", bundle)
	}
	if live["deviceCopy"] == nil {
		t.Fatalf("calling device lost its copy: %v", live)
	}
	recovery := accountTestMap(t, accountTestDo(t, a.s.mux, http.MethodGet, "/api/v1/accounts/keys/copies/recovery", nil, a.token))
	if recovery["copy"].(map[string]any)["wrappedKey"] != base64.StdEncoding.EncodeToString([]byte("fresh-recovery")) {
		t.Fatalf("recovery copy after start over = %v", recovery)
	}

	// The old bundle and its copies stay readable as previous keys.
	previous := accountTestMap(t, accountTestDo(t, a.s.mux, http.MethodGet, "/api/v1/accounts/keys/previous", nil, a.token))["previous"].([]any)
	if len(previous) != 1 {
		t.Fatalf("previous keys = %d, want 1", len(previous))
	}
	old := previous[0].(map[string]any)
	if old["generation"] != float64(1) || old["ciphertext"] != base64.StdEncoding.EncodeToString([]byte("opaque-bundle-ciphertext")) {
		t.Fatalf("previous bundle = %v", old)
	}
	var sawOldRecovery, sawDevice bool
	for _, raw := range old["copies"].([]any) {
		copy := raw.(map[string]any)
		if copy["kind"] == "recovery" && copy["wrappedKey"] == oldRecovery {
			sawOldRecovery = true
		}
		if copy["kind"] == "device" && copy["subject"] == a.phoneID {
			sawDevice = true
		}
	}
	if !sawOldRecovery || !sawDevice {
		t.Fatalf("previous copies lost: %v", old["copies"])
	}
}

func TestStartOverNeedsFreshEmailCodeAndTwoFactor(t *testing.T) {
	a := newStartOverTestAccount(t, "start-over-2fa@example.com")
	secret := enableTestTOTP(t, a.s, a.token)

	code := a.requestCode(t)
	missingFactor := a.startOver(t, a.startOverBody(t, code))
	accountTestExpectStatus(t, missingFactor, http.StatusUnauthorized)
	if accountTestMap(t, missingFactor)["code"] != "mfa_required" {
		t.Fatalf("no authenticator code: %s", missingFactor.Body.String())
	}

	// A wrong authenticator code is refused.
	wrong := a.startOverBody(t, code)
	wrong["mfaMethod"] = "totp"
	wrong["mfaCode"] = "000000"
	accountTestExpectStatus(t, a.startOver(t, wrong), http.StatusUnauthorized)

	// A wrong email code is refused.
	bad := a.startOverBody(t, "00000000")
	bad["mfaMethod"] = "totp"
	bad["mfaCode"] = "000000"
	accountTestExpectStatus(t, a.startOver(t, bad), http.StatusUnauthorized)

	totpCode, err := totp.GenerateCode(secret, time.Now())
	if err != nil {
		t.Fatal(err)
	}
	good := a.startOverBody(t, code)
	good["mfaMethod"] = "totp"
	good["mfaCode"] = totpCode
	started := a.startOver(t, good)
	accountTestExpectStatus(t, started, http.StatusOK)
	if accountTestMap(t, started)["generation"] != float64(2) {
		t.Fatalf("start over with two-factor answered 200 without new keys: %s", started.Body.String())
	}
	live := accountTestMap(t, accountTestDo(t, a.s.mux, http.MethodGet, "/api/v1/accounts/keys", nil, a.token))
	if live["bundle"].(map[string]any)["ciphertext"] != base64.StdEncoding.EncodeToString([]byte("fresh-bundle")) {
		t.Fatalf("start over with two-factor kept the old bundle: %v", live["bundle"])
	}

	// The email code is single use.
	accountTestExpectStatus(t, a.startOver(t, good), http.StatusUnauthorized)
}

func TestStartOverRefusesWhileAnotherDeviceHoldsItsCopy(t *testing.T) {
	a := newStartOverTestAccount(t, "start-over-laptop@example.com")
	laptop := newSessionTestDevice(t, "Laptop")
	laptopSession := a.s.loginForTest(t, a.email, laptop, a.key)
	laptopID := sessionDeviceID(t, laptopSession)
	accountTestExpectStatus(t, a.s.putCopyForTest(t, a.token, map[string]any{"kind": "device", "subject": laptopID}), http.StatusOK)

	code := a.requestCode(t)
	held := a.startOver(t, a.startOverBody(t, code))
	accountTestExpectStatus(t, held, http.StatusConflict)
	if accountTestMap(t, held)["code"] != "other_device_signed_in" {
		t.Fatalf("laptop still signed in: %s", held.Body.String())
	}

	// Signing the laptop out ends its copy; then Start over goes through.
	accountTestExpectStatus(t, accountTestDo(t, a.s.mux, http.MethodPost, "/api/v1/accounts/devices/"+laptopID+"/sign-out", nil, a.token), http.StatusOK)
	code = a.requestCode(t)
	accountTestExpectStatus(t, a.startOver(t, a.startOverBody(t, code)), http.StatusOK)
}

func TestStartOverNeedsRecoveryCopyAndADeviceCopyForThisDevice(t *testing.T) {
	a := newStartOverTestAccount(t, "start-over-copies@example.com")

	code := a.requestCode(t)
	noRecovery := a.startOverBody(t, code)
	delete(noRecovery, "recoveryCopy")
	accountTestExpectStatus(t, a.startOver(t, noRecovery), http.StatusBadRequest)

	noDevice := a.startOverBody(t, code)
	noDevice["copies"] = []map[string]any{}
	deviceMissing := a.startOver(t, noDevice)
	accountTestExpectStatus(t, deviceMissing, http.StatusBadRequest)
	if accountTestMap(t, deviceMissing)["code"] != "device_copy_required" {
		t.Fatalf("missing device copy: %s", deviceMissing.Body.String())
	}

	// The email code was not used by the refused attempts.
	accountTestExpectStatus(t, a.startOver(t, a.startOverBody(t, code)), http.StatusOK)
}

func TestStartOverRemovesTheAccountsTeamKeyCopies(t *testing.T) {
	a := newStartOverTestAccount(t, "start-over-team@example.com")
	owner := workspaceTestUser{email: a.email, token: a.token, userID: a.userIDForTest(t)}
	id := a.s.createWorkspaceForTest(t, owner, "Team after start over")
	keys := "/api/v1/workspaces/" + id + "/keys"
	accountTestExpectStatus(t, accountTestDo(t, a.s.mux, http.MethodPut, keys, map[string]any{"ciphertext": []byte("team"), "generation": 0}, a.token), http.StatusOK)
	accountTestExpectStatus(t, accountTestDo(t, a.s.mux, http.MethodPut, keys+"/copies", map[string]any{"userId": owner.userID, "wrappedKey": keysTestBytes(t, 48), "keyGeneration": 1}, a.token), http.StatusOK)
	if a.s.teamCopyCountForTest(t, id, owner.userID) != 1 {
		t.Fatalf("team copy not written")
	}

	code := a.requestCode(t)
	accountTestExpectStatus(t, a.startOver(t, a.startOverBody(t, code)), http.StatusOK)
	if a.s.teamCopyCountForTest(t, id, owner.userID) != 0 {
		t.Fatalf("team copy locked to the old account key survived start over")
	}
}

func (a startOverTestAccount) userIDForTest(t *testing.T) string {
	t.Helper()
	var user User
	if err := a.s.db.First(&user, "email = ?", a.email).Error; err != nil {
		t.Fatalf("find user: %v", err)
	}
	return user.ID
}

// Previous bundles are never removed, so starting over has a limit. A refused request
// changes nothing and does not spend the code.
func TestStartOverIsLimitedPerDay(t *testing.T) {
	a := newStartOverTestAccount(t, "start-over-limit@example.com")
	for range startOversPerDay {
		a.s.resetRateLimits()
		accountTestExpectStatus(t, a.startOver(t, a.startOverBody(t, a.requestCode(t))), http.StatusOK)
	}
	a.s.resetRateLimits()
	body := a.startOverBody(t, a.requestCode(t))
	accountTestExpectStatus(t, a.startOver(t, body), http.StatusTooManyRequests)

	var kept []KeyBundleArchive
	if err := a.s.db.Order("archived_at").Find(&kept).Error; err != nil || len(kept) != startOversPerDay {
		t.Fatalf("previous bundles = %d, err = %v, want %d", len(kept), err, startOversPerDay)
	}
	if err := a.s.db.Model(&KeyBundleArchive{}).Where("id = ?", kept[0].ID).Update("archived_at", time.Now().Add(-25*time.Hour)).Error; err != nil {
		t.Fatal(err)
	}
	accountTestExpectStatus(t, a.startOver(t, body), http.StatusOK)
}

func TestStartOverRefusesALongListOfCopies(t *testing.T) {
	a := newStartOverTestAccount(t, "start-over-copies@example.com")
	body := a.startOverBody(t, a.requestCode(t))
	copies := body["copies"].([]map[string]any)
	for len(copies) <= maxStartOverCopies {
		copies = append(copies, copies[0])
	}
	body["copies"] = copies
	accountTestExpectStatus(t, a.startOver(t, body), http.StatusBadRequest)
}

func TestPreviousKeysAreListedNewestFirst(t *testing.T) {
	a := newStartOverTestAccount(t, "start-over-twice@example.com")
	list := func() []any {
		t.Helper()
		recorder := accountTestDo(t, a.s.mux, http.MethodGet, "/api/v1/accounts/keys/previous", nil, a.token)
		accountTestExpectStatus(t, recorder, http.StatusOK)
		if got := recorder.Header().Get("Cache-Control"); got != "no-store" {
			t.Fatalf("Cache-Control = %q", got)
		}
		return accountTestMap(t, recorder)["previous"].([]any)
	}
	if got := list(); len(got) != 0 {
		t.Fatalf("previous keys before a start over = %v", got)
	}
	for range 2 {
		accountTestExpectStatus(t, a.startOver(t, a.startOverBody(t, a.requestCode(t))), http.StatusOK)
	}
	previous := list()
	if len(previous) != 2 {
		t.Fatalf("previous keys = %d, want 2", len(previous))
	}
	for i, generation := range []float64{2, 1} {
		if got := previous[i].(map[string]any); got["generation"] != generation || len(got["copies"].([]any)) == 0 {
			t.Fatalf("previous keys %d = %v, want generation %v with its copies", i, got, generation)
		}
	}
}
