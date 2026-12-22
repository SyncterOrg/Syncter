package accounts

import (
	"encoding/json"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/account"
	"github.com/pquerna/otp/totp"
)

// TestResetWithEmailSecondStepAgainstRealServer resets the password on an
// account whose second factor is email. The reset's own email code is the
// second step: no second code is mailed, and the reset succeeds with
// mfaMethod "email".
func TestResetWithEmailSecondStepAgainstRealServer(t *testing.T) {
	root, logs := startServer(t, buildServer(t))
	const email = "reset-email@example.com"
	owner := signedUp(t, root, logs, email)
	access, err := owner.svc.AccessToken()
	must(t, err)
	postJSON(t, root+"/api/v1/auth/mfa/email/send", access.AccessToken, nil)
	postJSON(t, root+"/api/v1/auth/mfa/email/enable", access.AccessToken, map[string]string{"code": waitCode(t, logs, email, "mfa_email")})

	_, err = owner.svc.RequestPasswordReset(email, root)
	must(t, err)
	must(t, owner.svc.ResetPassword(account.ResetPasswordInput{
		Email:     email,
		Code:      waitCode(t, logs, email, "password_reset"),
		Password:  resetAccountPassword,
		ServerURL: root,
		MFAMethod: "email",
	}))

	// The new password works, and sign-in still asks for the email factor.
	d := newDevice(t)
	res := signInOn(t, d, root, email, resetAccountPassword)
	if res.Status != "mfa_required" || !containsAll(res.Methods, "email") {
		t.Fatalf("sign-in after reset = %+v, want mfa_required with email", res)
	}
}

// TestResetAndStartOverWithAuthenticatorAgainstRealServer goes through the
// app's two flows on an account with an authenticator: the first try has no
// authenticator code, and the next ones send the same email code again. Start
// over must end with keys that its new recovery key opens on another device.
func TestResetAndStartOverWithAuthenticatorAgainstRealServer(t *testing.T) {
	root, logs := startServer(t, buildServer(t))
	const email = "reset-authenticator@example.com"
	owner := signedUp(t, root, logs, email)
	ownerDevice := status(t, owner).DeviceID
	access, err := owner.svc.AccessToken()
	must(t, err)
	var setup struct {
		Secret string `json:"secret"`
	}
	must(t, json.Unmarshal(postJSON(t, root+"/api/v1/auth/mfa/totp/setup", access.AccessToken, nil), &setup))
	postJSON(t, root+"/api/v1/auth/mfa/totp/enable", access.AccessToken, map[string]string{"code": totpNow(t, setup.Secret)})

	_, err = owner.svc.RequestPasswordReset(email, root)
	must(t, err)
	reset := account.ResetPasswordInput{
		Email:     email,
		Code:      waitCode(t, logs, email, "password_reset"),
		Password:  resetAccountPassword,
		ServerURL: root,
	}
	wantCode(t, owner.svc.ResetPassword(reset), "mfa_required")
	reset.MFAMethod, reset.MFACode = "totp", "000000"
	wantCode(t, owner.svc.ResetPassword(reset), "invalid_code")
	reset.MFACode = totpNow(t, setup.Secret)
	must(t, owner.svc.ResetPassword(reset))

	b := newDevice(t)
	signInOn(t, b, root, email, resetAccountPassword)
	_, err = b.svc.SignInMFA(totpNow(t, setup.Secret), "totp")
	must(t, err)
	_, err = b.svc.SignOutDevice(ownerDevice)
	must(t, err)

	_, err = b.svc.StartOverCode()
	must(t, err)
	startOver := account.StartOverInput{Code: waitCode(t, logs, email, "start_over")}
	_, err = b.svc.StartOver(startOver)
	wantCode(t, err, "mfa_required")
	startOver.MFAMethod, startOver.MFACode = "totp", totpNow(t, setup.Secret)
	fresh, err := b.svc.StartOver(startOver)
	must(t, err)

	// The other device's sign-in used the present authenticator code up.
	next, err := totp.GenerateCode(setup.Secret, time.Now().Add(30*time.Second))
	must(t, err)
	c := newDevice(t)
	signInOn(t, c, root, email, resetAccountPassword)
	_, err = c.svc.SignInMFA(next, "totp")
	must(t, err)
	must(t, c.svc.UnlockWithRecoveryKey(fresh.RecoveryKey))
}

// TestRecoveryKeyAfterAResetMakesThePasswordOpenTheKeysAgainstRealServer resets the
// password with no other device left. The recovery key opens the keys on a new device,
// and from then on the new password opens them on every device.
func TestRecoveryKeyAfterAResetMakesThePasswordOpenTheKeysAgainstRealServer(t *testing.T) {
	root, logs := startServer(t, buildServer(t))
	const email = "reset-recovery@example.com"
	owner := newDevice(t)
	_, err := owner.svc.SignUp(account.SignUpInput{
		Email: email, Password: accountPassword, DeviceName: "Only Mac", Platform: "macos", ServerURL: root,
	})
	must(t, err)
	conf, err := owner.svc.ConfirmEmail(waitCode(t, logs, email, "signup_verify"))
	must(t, err)
	_, err = owner.svc.RequestPasswordReset(email, root)
	must(t, err)
	must(t, owner.svc.ResetPassword(account.ResetPasswordInput{
		Email: email, Code: waitCode(t, logs, email, "password_reset"), Password: resetAccountPassword, ServerURL: root,
	}))
	_, err = owner.svc.SignOutThisDevice()
	must(t, err)

	b := newDevice(t)
	if opened(signInOn(t, b, root, email, resetAccountPassword)) {
		t.Fatal("the keys are open right after the reset")
	}
	must(t, b.svc.UnlockWithRecoveryKey(conf.RecoveryKey))
	c := newDevice(t)
	if !opened(signInOn(t, c, root, email, resetAccountPassword)) {
		t.Fatal("the new password does not open the keys on another device")
	}
	must(t, b.svc.ChangePassword(resetAccountPassword, changedPassword))
}
