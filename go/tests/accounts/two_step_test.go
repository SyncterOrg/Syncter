package accounts

import (
	"encoding/json"
	"net/http"
	"testing"
	"time"

	"github.com/pquerna/otp/totp"
)

// accountOTPSendCooldown is the server's wait between two sign-in code sends
// for one account.
const accountOTPSendCooldown = 61 * time.Second

// postJSON calls a server route with the device's session token and wants 200.
func postJSON(t *testing.T, target, token string, in any) []byte {
	t.Helper()
	status, body := call(t, http.MethodPost, target, token, in)
	if status != http.StatusOK {
		t.Fatalf("POST %s: status %d: %s", target, status, body)
	}
	return body
}

// containsAll reports whether every want value is in got.
func containsAll(got []string, want ...string) bool {
	for _, w := range want {
		found := false
		for _, g := range got {
			if g == w {
				found = true
				break
			}
		}
		if !found {
			return false
		}
	}
	return true
}

// TestTwoStepSettingsApplyToAccountSignInAgainstRealServer turns on each second
// factor through the existing /api/v1/auth/mfa routes with the account session
// token from AccountAccessToken, then checks that account sign-in asks for it
// and accepts the code.
func TestTwoStepSettingsApplyToAccountSignInAgainstRealServer(t *testing.T) {
	root, logs := startServer(t, buildServer(t))
	const email = "two-step@example.com"
	owner := signedUp(t, root, logs, email)
	access, err := owner.svc.AccessToken()
	must(t, err)
	if access.AccessToken == "" {
		t.Fatal("empty access token")
	}
	token := access.AccessToken

	// Authenticator app.
	var setup struct {
		Secret string `json:"secret"`
	}
	must(t, json.Unmarshal(postJSON(t, root+"/api/v1/auth/mfa/totp/setup", token, nil), &setup))
	if setup.Secret == "" {
		t.Fatal("TOTP setup returned no secret")
	}
	postJSON(t, root+"/api/v1/auth/mfa/totp/enable", token, map[string]string{"code": totpNow(t, setup.Secret)})

	b := newDevice(t)
	res := signInOn(t, b, root, email, accountPassword)
	if res.Status != "mfa_required" || !containsAll(res.Methods, "totp") {
		t.Fatalf("sign-in after TOTP on = %+v, want mfa_required with totp", res)
	}
	done, err := b.svc.SignInMFA(totpNow(t, setup.Secret), "totp")
	must(t, err)
	if done.Status != "signed_in" || !opened(done) {
		t.Fatalf("TOTP sign-in = %+v, want signed in with the keys open", done)
	}

	// Recovery codes: one works once, then it is refused.
	var codes struct {
		RecoveryCodes []string `json:"recoveryCodes"`
	}
	// The sign-in used the present authenticator code up, so this takes the next one.
	next, err := totp.GenerateCode(setup.Secret, time.Now().Add(30*time.Second))
	must(t, err)
	must(t, json.Unmarshal(postJSON(t, root+"/api/v1/auth/mfa/recovery-codes/regenerate", token, map[string]string{"code": next}), &codes))
	if len(codes.RecoveryCodes) == 0 {
		t.Fatal("no recovery codes returned")
	}
	c := newDevice(t)
	res = signInOn(t, c, root, email, accountPassword)
	if res.Status != "mfa_required" || !containsAll(res.Methods, "totp", "recovery_code") {
		t.Fatalf("sign-in after recovery codes = %+v, want mfa_required with recovery_code", res)
	}
	done, err = c.svc.SignInMFA(codes.RecoveryCodes[0], "recovery_code")
	must(t, err)
	if done.Status != "signed_in" {
		t.Fatalf("recovery code sign-in = %+v", done)
	}
	d := newDevice(t)
	signInOn(t, d, root, email, accountPassword)
	_, err = d.svc.SignInMFA(codes.RecoveryCodes[0], "recovery_code")
	wantCode(t, err, "invalid_code")

	// Email: the code is sent with the session, then the sign-in sends its own.
	postJSON(t, root+"/api/v1/auth/mfa/email/send", token, nil)
	enableCode := waitCode(t, logs, email, "mfa_email")
	postJSON(t, root+"/api/v1/auth/mfa/email/enable", token, map[string]string{"code": enableCode})

	e := newDevice(t)
	res = signInOn(t, e, root, email, accountPassword)
	if res.Status != "mfa_required" || !containsAll(res.Methods, "email") {
		t.Fatalf("sign-in after email on = %+v, want mfa_required with email", res)
	}
	// The server allows one sign-in code send per 60 seconds for each account.
	time.Sleep(accountOTPSendCooldown)
	_, err = e.svc.SignInSendEmailCode()
	must(t, err)
	done, err = e.svc.SignInMFA(waitCodeAfter(t, logs, email, "mfa_email", enableCode), "email")
	must(t, err)
	if done.Status != "signed_in" || !opened(done) {
		t.Fatalf("email sign-in = %+v, want signed in with the keys open", done)
	}
}

// TestAnotherSecondStepNeedsACodeAgainstRealServer turns the authenticator on with the
// session alone. The device step and a passkey then need a code, and a code works once.
func TestAnotherSecondStepNeedsACodeAgainstRealServer(t *testing.T) {
	root, logs := startServerWithEnv(t, buildServer(t), "SYNC_SERVER_PUBLIC_URL="+passkeyOrigin)
	const email = "another-step@example.com"
	owner := signedUp(t, root, logs, email)
	other := newDevice(t)
	signInOn(t, other, root, email, accountPassword)

	setup, err := owner.svc.TwoStepAppSetup("")
	must(t, err)
	_, err = owner.svc.TwoStepAppEnable(totpNow(t, setup.Secret))
	must(t, err)

	adds := map[string]func(code string) error{
		"device": func(code string) error {
			_, err := owner.svc.TwoStepDeviceEnable(code)
			return err
		},
		"passkey": func(code string) error {
			_, err := owner.svc.PasskeyRegisterBegin("passkey", "Phone", code)
			return err
		},
	}
	for name, add := range adds {
		t.Logf("adding a %s", name)
		wantCode(t, add(""), "second_step_required")
		wantCode(t, add("000000"), "invalid_code")
	}
	st, err := owner.svc.TwoStepStatus()
	must(t, err)
	if st.DeviceEnabled || containsAll(st.Methods, "passkey") {
		t.Fatalf("a refused step is on: %+v", st)
	}

	code := totpNow(t, setup.Secret)
	must(t, adds["device"](code))
	wantCode(t, adds["passkey"](code), "invalid_code") // used up
	next, err := totp.GenerateCode(setup.Secret, time.Now().Add(30*time.Second))
	must(t, err)
	must(t, adds["passkey"](next))
}

// totpNow returns the authenticator code for secret at the current time.
func totpNow(t *testing.T, secret string) string {
	t.Helper()
	code, err := totp.GenerateCode(secret, time.Now())
	must(t, err)
	return code
}
