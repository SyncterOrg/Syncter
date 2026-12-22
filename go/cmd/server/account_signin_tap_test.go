package main

import (
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/google/uuid"
	"github.com/pquerna/otp/totp"
)

// tapTestSetup gives an account a phone and a laptop, both signed in, with the
// device step on. A new device can then ask for a tap.
type tapTestSetup struct {
	s           *accountTestServer
	email       string
	key         string
	phoneToken  string
	laptopToken string
}

func newTapTestSetup(t *testing.T, email string) tapTestSetup {
	t.Helper()
	s := newAccountTestServer(t)
	key, _, phoneSession := s.keysTestAccount(t, email)
	laptop := newSessionTestDevice(t, "Laptop")
	laptopSession := s.loginForTest(t, email, laptop, key)
	a := tapTestSetup{
		s:           s,
		email:       email,
		key:         key,
		phoneToken:  sessionString(t, phoneSession, "accessToken"),
		laptopToken: sessionString(t, laptopSession, "accessToken"),
	}
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/auth/mfa/device/enable", map[string]any{}, a.laptopToken), http.StatusOK)
	return a
}

// challengeFor starts a sign-in on a new device and returns the challenge token.
func (a tapTestSetup) challengeFor(t *testing.T) string {
	t.Helper()
	return tapChallenge(t, a.s, a.email, a.key)
}

// tapChallenge signs in with the account's sign-in key and returns the challenge.
func tapChallenge(t *testing.T, s *accountTestServer, email, key string) string {
	t.Helper()
	s.markVerifiedForTest(t, email)
	recorder := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/login", map[string]any{
		"email":     email,
		"signInKey": key,
		"device":    newSessionTestDevice(t, "Laptop").reg,
	}, "")
	accountTestExpectStatus(t, recorder, http.StatusOK)
	body := accountTestMap(t, recorder)
	if body["mfaRequired"] != true {
		t.Fatalf("expected a two-step challenge: %s", recorder.Body.String())
	}
	return body["challengeToken"].(string)
}

// requestTap starts a tap and returns its request id and the number to show.
func (a tapTestSetup) requestTap(t *testing.T, challenge string, device sessionTestDevice) (string, string) {
	t.Helper()
	recorder := accountTestDo(t, a.s.mux, http.MethodPost, "/api/v1/accounts/login/tap", map[string]any{
		"challengeToken": challenge,
		"device":         device.reg,
	}, "")
	accountTestExpectStatus(t, recorder, http.StatusCreated)
	body := accountTestMap(t, recorder)
	return body["requestId"].(string), body["number"].(string)
}

func (a tapTestSetup) tapStatus(t *testing.T, id, challenge string) string {
	t.Helper()
	recorder := accountTestDo(t, a.s.mux, http.MethodPost, "/api/v1/accounts/login/tap/"+id+"/status", map[string]any{
		"challengeToken": challenge,
	}, "")
	accountTestExpectStatus(t, recorder, http.StatusOK)
	return accountTestMap(t, recorder)["status"].(string)
}

// answerTap answers a tap from the phone and returns the status the answer gave.
func (a tapTestSetup) answerTap(t *testing.T, id string, body map[string]any) string {
	t.Helper()
	recorder := accountTestDo(t, a.s.mux, http.MethodPost, "/api/v1/accounts/device-approvals/"+id+"/respond", body, a.phoneToken)
	accountTestExpectStatus(t, recorder, http.StatusOK)
	return accountTestMap(t, recorder)["status"].(string)
}

// completeTap calls the two-step route with the device method.
func (a tapTestSetup) completeTap(t *testing.T, challenge string, device sessionTestDevice) *httptest.ResponseRecorder {
	t.Helper()
	return accountTestDo(t, a.s.mux, http.MethodPost, "/api/v1/accounts/login/mfa", map[string]any{
		"challengeToken": challenge,
		"method":         "device",
		"device":         device.reg,
	}, "")
}

// pendingTapFromPhone returns the sign-in tap the phone's list shows, if any.
func (a tapTestSetup) pendingTapFromPhone(t *testing.T, id string) map[string]any {
	t.Helper()
	recorder := accountTestDo(t, a.s.mux, http.MethodGet, "/api/v1/accounts/device-approvals", nil, a.phoneToken)
	accountTestExpectStatus(t, recorder, http.StatusOK)
	for _, raw := range accountTestMap(t, recorder)["approvals"].([]any) {
		view := raw.(map[string]any)
		if view["id"] == id {
			return view
		}
	}
	return nil
}

func numbersOf(t *testing.T, view map[string]any) []string {
	t.Helper()
	var numbers []string
	for _, raw := range view["numbers"].([]any) {
		numbers = append(numbers, raw.(string))
	}
	return numbers
}

func TestSignInTapRightNumberCompletesOnce(t *testing.T) {
	a := newTapTestSetup(t, "tap-right@example.com")
	newDevice := newSessionTestDevice(t, "Tablet")
	challenge := a.challengeFor(t)

	id, right := a.requestTap(t, challenge, newDevice)
	if got := a.tapStatus(t, id, challenge); got != "waiting" {
		t.Fatalf("status before answer = %q", got)
	}
	view := a.pendingTapFromPhone(t, id)
	if view == nil || view["kind"] != "sign_in" || view["deviceName"] != "Tablet" {
		t.Fatalf("phone list does not show the tap: %v", view)
	}
	if numbers := numbersOf(t, view); len(numbers) != 3 || !containsNumber(numbers, right) {
		t.Fatalf("numbers %v do not include %s", numbers, right)
	}

	if got := a.answerTap(t, id, map[string]any{"number": right}); got != "approved" {
		t.Fatalf("right number answered %q", got)
	}
	if got := a.tapStatus(t, id, challenge); got != "approved" {
		t.Fatalf("status after approval = %q", got)
	}
	accountTestExpectStatus(t, a.completeTap(t, challenge, newDevice), http.StatusOK)
	// The challenge ends with the sign-in, so a repeat cannot use it again.
	accountTestExpectStatus(t, a.completeTap(t, challenge, newDevice), http.StatusUnauthorized)
}

func TestSignInTapWrongNumberOrNotMeEndsIt(t *testing.T) {
	for _, body := range []func(right string, numbers []string) map[string]any{
		func(right string, numbers []string) map[string]any {
			return map[string]any{"number": decoyFor(right, numbers)}
		},
		func(string, []string) map[string]any { return map[string]any{"notMe": true} },
	} {
		a := newTapTestSetup(t, "tap-wrong-"+time.Now().Format("150405.000000")+"@example.com")
		newDevice := newSessionTestDevice(t, "Tablet")
		challenge := a.challengeFor(t)
		id, right := a.requestTap(t, challenge, newDevice)
		numbers := numbersOf(t, a.pendingTapFromPhone(t, id))
		if got := a.answerTap(t, id, body(right, numbers)); got != "denied" {
			t.Fatalf("wrong answer gave %q", got)
		}
		if got := a.tapStatus(t, id, challenge); got != "denied" {
			t.Fatalf("status after denial = %q", got)
		}
		accountTestExpectStatus(t, a.completeTap(t, challenge, newDevice), http.StatusUnauthorized)
	}
}

func TestSignInTapApprovalWorksOnlyForItsDevice(t *testing.T) {
	a := newTapTestSetup(t, "tap-device@example.com")
	newDevice := newSessionTestDevice(t, "Tablet")
	other := newSessionTestDevice(t, "Other")
	challenge := a.challengeFor(t)
	id, right := a.requestTap(t, challenge, newDevice)
	a.answerTap(t, id, map[string]any{"number": right})

	recorder := a.completeTap(t, challenge, other)
	accountTestExpectStatus(t, recorder, http.StatusUnauthorized)
	if code := accountTestMap(t, recorder)["code"]; code != "tap_not_approved" {
		t.Fatalf("other device code = %v", code)
	}
	accountTestExpectStatus(t, a.completeTap(t, challenge, newDevice), http.StatusOK)
}

func TestSignInTapExpiresAfterFiveMinutes(t *testing.T) {
	a := newTapTestSetup(t, "tap-expiry@example.com")
	newDevice := newSessionTestDevice(t, "Tablet")
	challenge := a.challengeFor(t)
	id, right := a.requestTap(t, challenge, newDevice)
	a.s.db.Model(&SignInTap{}).Where("id = ?", id).Update("expires_at", time.Now().Add(-time.Second))

	if got := a.tapStatus(t, id, challenge); got != "expired" {
		t.Fatalf("status after expiry = %q", got)
	}
	recorder := accountTestDo(t, a.s.mux, http.MethodPost, "/api/v1/accounts/device-approvals/"+id+"/respond",
		map[string]any{"number": right}, a.phoneToken)
	accountTestExpectStatus(t, recorder, http.StatusGone)
}

func TestSignInTapLimits(t *testing.T) {
	a := newTapTestSetup(t, "tap-limits@example.com")
	newDevice := newSessionTestDevice(t, "Tablet")
	challenge := a.challengeFor(t)
	for i := 0; i < signInTapMaxPerChallenge; i++ {
		a.requestTap(t, challenge, newDevice)
	}
	recorder := accountTestDo(t, a.s.mux, http.MethodPost, "/api/v1/accounts/login/tap", map[string]any{
		"challengeToken": challenge,
		"device":         newDevice.reg,
	}, "")
	accountTestExpectStatus(t, recorder, http.StatusTooManyRequests)

	// Fill the account's hour with taps of other challenges, then ask for one more.
	user, err := a.s.accountFindUserByEmail("tap-limits@example.com")
	if err != nil {
		t.Fatal(err)
	}
	var count int64
	a.s.db.Model(&SignInTap{}).Where("user_id = ?", user.ID).Count(&count)
	for i := count; i < signInTapMaxPerAccountHour; i++ {
		a.s.db.Create(&SignInTap{
			ID: uuid.NewString(), UserID: user.ID, ChallengeID: uuid.NewString(),
			DeviceKeyHash: "x", DeviceName: "Seed", Platform: "macos", Number: "10", Choices: `["10","11","12"]`,
			Status: "denied", ExpiresAt: time.Now().Add(time.Minute), CreatedAt: time.Now(),
		})
	}
	fresh := a.challengeFor(t)
	recorder = accountTestDo(t, a.s.mux, http.MethodPost, "/api/v1/accounts/login/tap", map[string]any{
		"challengeToken": fresh,
		"device":         newDevice.reg,
	}, "")
	accountTestExpectStatus(t, recorder, http.StatusTooManyRequests)
}

// A device approval that the phone approved cannot finish a tap sign-in.
func TestDeviceApprovalCannotFinishTapSignIn(t *testing.T) {
	const email = "tap-approval@example.com"
	s := newAccountTestServer(t)
	key, _, phoneSession := s.keysTestAccount(t, email)
	phoneToken := sessionString(t, phoneSession, "accessToken")
	phoneID := sessionDeviceID(t, phoneSession)
	accountTestExpectStatus(t, s.putBundleForTest(t, phoneToken, 0), http.StatusOK)
	accountTestExpectStatus(t, s.putCopyForTest(t, phoneToken, map[string]any{"kind": "device", "subject": phoneID}), http.StatusOK)
	laptopSession := s.loginForTest(t, email, newSessionTestDevice(t, "Laptop"), key)
	laptopToken := sessionString(t, laptopSession, "accessToken")
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/auth/mfa/device/enable", map[string]any{}, laptopToken), http.StatusOK)

	a := approvalTestSetup{s: s, phoneToken: phoneToken, phoneID: phoneID, laptopToken: laptopToken}
	id, right := a.request(t)
	accountTestExpectStatus(t, a.respond(t, phoneToken, id, map[string]any{"number": right}), http.StatusOK)

	challenge := tapChallenge(t, s, email, key)
	recorder := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/login/mfa", map[string]any{
		"challengeToken": challenge,
		"method":         "device",
		"device":         newSessionTestDevice(t, "Tablet").reg,
	}, "")
	accountTestExpectStatus(t, recorder, http.StatusUnauthorized)
}

func TestSignInTapNeedsDeviceOffered(t *testing.T) {
	s := newAccountTestServer(t)
	key, _, session := s.keysTestAccount(t, "tap-none@example.com")
	enableTestTOTP(t, s, sessionString(t, session, "accessToken"))
	challenge := tapChallenge(t, s, "tap-none@example.com", key)
	recorder := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/login/tap", map[string]any{
		"challengeToken": challenge,
		"device":         newSessionTestDevice(t, "Tablet").reg,
	}, "")
	accountTestExpectStatus(t, recorder, http.StatusBadRequest)
}

func TestDeviceStepNeedsSecondDeviceAndFallsBackToEmail(t *testing.T) {
	const email = "tap-second@example.com"
	s := newAccountTestServer(t)
	key, _, phoneSession := s.keysTestAccount(t, email)
	phoneToken := sessionString(t, phoneSession, "accessToken")
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/auth/mfa/device/enable", map[string]any{}, phoneToken), http.StatusConflict)

	laptopSession := s.loginForTest(t, email, newSessionTestDevice(t, "Laptop"), key)
	laptopToken := sessionString(t, laptopSession, "accessToken")
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/auth/mfa/device/enable", map[string]any{}, laptopToken), http.StatusOK)

	// Sign both devices out: nothing can answer a tap, so the emailed code is offered.
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/session/sign-out", map[string]any{}, phoneToken), http.StatusOK)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/session/sign-out", map[string]any{}, laptopToken), http.StatusOK)
	s.markVerifiedForTest(t, email)
	login := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/login", map[string]any{
		"email":     email,
		"signInKey": key,
		"device":    newSessionTestDevice(t, "Tablet").reg,
	}, "")
	accountTestExpectStatus(t, login, http.StatusOK)
	methods := accountTestMap(t, login)["methods"].([]any)
	if len(methods) != 1 || methods[0] != "email" {
		t.Fatalf("methods with no device to answer = %v, want [email]", methods)
	}
}

func TestDeviceStepOnAndOffWithCode(t *testing.T) {
	const email = "tap-onoff@example.com"
	s := newAccountTestServer(t)
	key, _, phoneSession := s.keysTestAccount(t, email)
	phoneToken := sessionString(t, phoneSession, "accessToken")
	laptopSession := s.loginForTest(t, email, newSessionTestDevice(t, "Laptop"), key)
	laptopToken := sessionString(t, laptopSession, "accessToken")
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/auth/mfa/device/enable", map[string]any{}, laptopToken), http.StatusOK)

	status := accountTestMap(t, accountTestDo(t, s.mux, http.MethodGet, "/api/v1/auth/mfa", nil, phoneToken))
	if status["deviceEnabled"] != true || !containsAny(status["methods"], "device") {
		t.Fatalf("status after enable: %v", status)
	}

	// Turning it off needs a code from another second step: a wrong one is refused.
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/auth/mfa/device/disable",
		map[string]any{"code": "000000"}, phoneToken), http.StatusUnauthorized)

	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/auth/mfa/email/send", map[string]any{}, phoneToken), http.StatusOK)
	code := s.mailer.LastCode(accountOTPPurposeMFAEmail)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/auth/mfa/device/disable",
		map[string]any{"code": code}, phoneToken), http.StatusOK)

	status = accountTestMap(t, accountTestDo(t, s.mux, http.MethodGet, "/api/v1/auth/mfa", nil, phoneToken))
	if status["deviceEnabled"] == true || containsAny(status["methods"], "device") {
		t.Fatalf("status after disable: %v", status)
	}
}

func containsAny(values any, target string) bool {
	list, _ := values.([]any)
	for _, value := range list {
		if value == target {
			return true
		}
	}
	return false
}

// A person whose devices ran out of their sessions months ago is offered the emailed
// code, not a tap that nobody can answer.
func TestDeviceStepIsNotOfferedForDevicesWhoseSessionRanOut(t *testing.T) {
	a := newTapTestSetup(t, "tap-ran-out@example.com")
	if err := a.s.db.Model(&Device{}).Where("1 = 1").Update("refresh_expires_at", time.Now().Add(-60*24*time.Hour)).Error; err != nil {
		t.Fatal(err)
	}
	login := accountTestMap(t, accountTestDo(t, a.s.mux, http.MethodPost, "/api/v1/accounts/login", map[string]any{
		"email": a.email, "signInKey": a.key, "device": newSessionTestDevice(t, "New").reg}, ""))
	if got := stringsJoinAny(login["methods"]); got != "email" {
		t.Fatalf("methods = %s, want email", got)
	}
}

func TestSignInTapIsRateLimitedPerAddress(t *testing.T) {
	a := newTapTestSetup(t, "tap-limit@example.com")
	last := 0
	for range 40 {
		last = accountTestDo(t, a.s.mux, http.MethodPost, "/api/v1/accounts/login/tap",
			map[string]any{"challengeToken": "guess", "device": newSessionTestDevice(t, "x").reg}, "").Code
	}
	if last != http.StatusTooManyRequests {
		t.Fatalf("40 guesses in a minute: last answer = %d, want 429", last)
	}
}

func TestRecoveryCodesRegenerateNeedsCode(t *testing.T) {
	const email = "tap-codes@example.com"
	s := newAccountTestServer(t)
	key, _, session := s.keysTestAccount(t, email)
	token := sessionString(t, session, "accessToken")
	secret := enableTestTOTP(t, s, token)
	_ = key
	refused := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/auth/mfa/recovery-codes/regenerate", map[string]any{}, token)
	accountTestExpectStatus(t, refused, http.StatusForbidden)
	if body := accountTestMap(t, refused); body["code"] != "second_step_required" || stringsJoinAny(body["methods"]) != "totp,email" {
		t.Fatalf("new codes with the session alone = %v", body)
	}
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/auth/mfa/recovery-codes/regenerate",
		map[string]any{"code": "000000"}, token), http.StatusUnauthorized)
	code, err := totp.GenerateCode(secret, time.Now())
	if err != nil {
		t.Fatal(err)
	}
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/auth/mfa/recovery-codes/regenerate",
		map[string]any{"code": code}, token), http.StatusOK)
}
