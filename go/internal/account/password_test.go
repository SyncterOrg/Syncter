package account

import "testing"

const (
	changedPassword = "a changed password 2026"
	resetPassword   = "a reset password 2026"
)

func TestChangePasswordReplacesSignInKeyAndCopy(t *testing.T) {
	f := newFakeServer(t)
	email := "change@example.com"
	a, _ := newTestDevice(t, f)
	signUpAndSetup(t, f, a, email)

	mustErr(t, a.ChangePassword("not the password at all", changedPassword), "password_wrong")
	mustErr(t, a.ChangePassword(testPassword, "too short"), "password_too_short")
	mustErr(t, a.ChangePassword("", changedPassword), "password_required")
	mustOK(t, a.ChangePassword(testPassword, changedPassword))

	b, _ := newTestDevice(t, f)
	_, err := b.SignIn(SignInInput{Email: email, Password: testPassword, DeviceName: "Old Phone", ServerURL: f.url()})
	mustErr(t, err, "invalid_credentials")

	res, err := b.SignIn(SignInInput{Email: email, Password: changedPassword, DeviceName: "New Phone", ServerURL: f.url()})
	mustOK(t, err)
	if res.Status != "signed_in" || res.BundleOpen == nil || !*res.BundleOpen {
		t.Fatalf("sign-in with the new password = %+v, want the bundle open", res)
	}
}

func TestChangePasswordNeedsSession(t *testing.T) {
	f := newFakeServer(t)
	a, _ := newTestDevice(t, f)
	mustErr(t, a.ChangePassword(testPassword, changedPassword), "not_signed_in")
}

func TestResetPasswordThenApprovalAndPasswordCopy(t *testing.T) {
	f := newFakeServer(t)
	email := "reset@example.com"
	a, _ := newTestDevice(t, f)
	signUpAndSetup(t, f, a, email)

	_, err := a.RequestPasswordReset(email, f.url())
	mustOK(t, err)
	mustErr(t, a.ResetPassword(ResetPasswordInput{Email: email, Code: "000000", Password: resetPassword, ServerURL: f.url()}), "invalid_code")
	mustErr(t, a.ResetPassword(ResetPasswordInput{Email: email, Code: fakeResetCode, Password: "too short", ServerURL: f.url()}), "password_too_short")
	mustOK(t, a.ResetPassword(ResetPasswordInput{Email: email, Code: fakeResetCode, Password: resetPassword, ServerURL: f.url()}))

	// The password copy was locked with the old password, so the new password
	// signs in but does not open the bundle.
	b, _ := newTestDevice(t, f)
	res, err := b.SignIn(SignInInput{Email: email, Password: resetPassword, DeviceName: "Phone", ServerURL: f.url()})
	mustOK(t, err)
	if res.BundleOpen == nil || *res.BundleOpen {
		t.Fatalf("sign-in after reset opened the bundle without a copy: %+v", res)
	}

	// The keys come back by approval from the signed-in device.
	req, err := b.RequestApproval()
	mustOK(t, err)
	list, err := a.ApprovalList()
	mustOK(t, err)
	if len(list) != 1 {
		t.Fatalf("approval list = %d items, want 1", len(list))
	}
	status, err := a.ApprovalRespond(list[0].ID, req.Number, false)
	mustOK(t, err)
	if status != "approved" {
		t.Fatalf("respond status = %q", status)
	}
	got, err := b.ApprovalStatus(req.ApprovalID)
	mustOK(t, err)
	if !got.BundleOpen {
		t.Fatal("approved device did not open the bundle")
	}

	// Opening the keys made a password copy for the new password.
	c, _ := newTestDevice(t, f)
	res, err = c.SignIn(SignInInput{Email: email, Password: resetPassword, DeviceName: "Tablet", ServerURL: f.url()})
	mustOK(t, err)
	if res.BundleOpen == nil || !*res.BundleOpen {
		t.Fatalf("sign-in after the new password copy = %+v, want the bundle open", res)
	}
}

func TestResetPasswordRecoveryKeyPathAfterReset(t *testing.T) {
	f := newFakeServer(t)
	email := "reset-recovery@example.com"
	a, _ := newTestDevice(t, f)
	recovery := signUpAndSetup(t, f, a, email)

	_, err := a.RequestPasswordReset(email, f.url())
	mustOK(t, err)
	mustOK(t, a.ResetPassword(ResetPasswordInput{Email: email, Code: fakeResetCode, Password: resetPassword, ServerURL: f.url()}))

	b, _ := newTestDevice(t, f)
	_, err = b.SignIn(SignInInput{Email: email, Password: resetPassword, DeviceName: "Phone", ServerURL: f.url()})
	mustOK(t, err)
	mustOK(t, b.UnlockWithRecoveryKey(recovery))
	if !b.BundleOpen() {
		t.Fatal("recovery key did not open the bundle")
	}
	c, _ := newTestDevice(t, f)
	res, err := c.SignIn(SignInInput{Email: email, Password: resetPassword, DeviceName: "Tablet", ServerURL: f.url()})
	mustOK(t, err)
	if res.BundleOpen == nil || !*res.BundleOpen {
		t.Fatal("the new password signs in but does not open the keys")
	}
}

func TestResetNeedsSecondFactorWhenOn(t *testing.T) {
	f := newFakeServer(t)
	email := "reset-mfa@example.com"
	a, _ := newTestDevice(t, f)
	signUpAndSetup(t, f, a, email)
	f.mu.Lock()
	f.users[email].mfaOn = true
	f.mu.Unlock()

	_, err := a.RequestPasswordReset(email, f.url())
	mustOK(t, err)
	err = a.ResetPassword(ResetPasswordInput{Email: email, Code: fakeResetCode, Password: resetPassword, ServerURL: f.url()})
	mustErr(t, err, "mfa_required")
	err = a.ResetPassword(ResetPasswordInput{Email: email, Code: fakeResetCode, Password: resetPassword, ServerURL: f.url(), MFAMethod: "totp", MFACode: "000000"})
	mustErr(t, err, "invalid_code")
	f.mu.Lock()
	f.users[email].resetCode = fakeResetCode
	f.mu.Unlock()
	mustOK(t, a.ResetPassword(ResetPasswordInput{Email: email, Code: fakeResetCode, Password: resetPassword, ServerURL: f.url(), MFAMethod: "totp", MFACode: fakeMFACode}))
}

func TestResetRequestIsTheSameForUnknownEmail(t *testing.T) {
	f := newFakeServer(t)
	a, _ := newTestDevice(t, f)
	res, err := a.RequestPasswordReset("nobody@example.com", f.url())
	mustOK(t, err)
	if res.ExpiresIn != 600 {
		t.Fatalf("expiresIn = %d, want 600", res.ExpiresIn)
	}
}
