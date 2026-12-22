package accounts

import (
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/account"
	"github.com/pquerna/otp/totp"
)

// tapAnswerable finds the first sign-in tap on the approver's list.
func tapAnswerable(t *testing.T, approver device) account.Approval {
	t.Helper()
	list, err := approver.svc.ApprovalList()
	must(t, err)
	for _, a := range list {
		if a.Kind == "sign_in" {
			return a
		}
	}
	t.Fatal("no sign-in tap on the approver's list")
	return account.Approval{}
}

// wrongNumber returns a number from the list that is not right.
func wrongNumber(a account.Approval, right string) string {
	for _, n := range a.Numbers {
		if n != right {
			return n
		}
	}
	return ""
}

// TestSignInTapAgainstRealServer runs the tap sign-in on real servers: a device
// with the device step on, a wrong number that ends one tap, a right number that
// finishes the next, and the one-time use of the approval.
func TestSignInTapAgainstRealServer(t *testing.T) {
	root, logs := startServer(t, buildServer(t))
	const email = "tap@example.com"
	owner := signedUp(t, root, logs, email)

	// A second device must be able to answer taps before the step can turn on.
	other := newDevice(t)
	signInOn(t, other, root, email, accountPassword)

	st, err := owner.svc.TwoStepDeviceEnable("")
	must(t, err)
	if !st.DeviceEnabled {
		t.Fatalf("device step after enable = %+v", st)
	}

	c := newDevice(t)
	res := signInOn(t, c, root, email, accountPassword)
	if res.Status != "mfa_required" || !containsAll(res.Methods, "device") {
		t.Fatalf("sign-in with device step = %+v, want mfa_required with device", res)
	}

	// Wrong number: the tap ends and the refused sign-in is recorded.
	tap, err := c.svc.SignInRequestTap()
	must(t, err)
	if len(tap.Number) != 2 {
		t.Fatalf("tap number = %q, want 2 digits", tap.Number)
	}
	waiting, err := c.svc.SignInTapStatus()
	must(t, err)
	if waiting.Status != "waiting" {
		t.Fatalf("tap status before answer = %q", waiting.Status)
	}
	a := tapAnswerable(t, owner)
	if !containsAll(a.Numbers, tap.Number) {
		t.Fatalf("right number %s not in %v", tap.Number, a.Numbers)
	}
	denied, err := owner.svc.ApprovalRespond(a.ID, wrongNumber(a, tap.Number), false)
	must(t, err)
	if denied != "denied" {
		t.Fatalf("wrong number answered %q, want denied", denied)
	}
	end, err := c.svc.SignInTapStatus()
	must(t, err)
	if end.Status != "denied" {
		t.Fatalf("tap status after wrong number = %q, want denied", end.Status)
	}

	// Right number: the next tap finishes once, and only once.
	tap, err = c.svc.SignInRequestTap()
	must(t, err)
	a = tapAnswerable(t, owner)
	approved, err := owner.svc.ApprovalRespond(a.ID, tap.Number, false)
	must(t, err)
	if approved != "approved" {
		t.Fatalf("right number answered %q, want approved", approved)
	}
	st2, err := c.svc.SignInTapStatus()
	must(t, err)
	if st2.Status != "approved" {
		t.Fatalf("tap status after right number = %q", st2.Status)
	}
	done, err := c.svc.SignInMFA("", "device")
	must(t, err)
	if done.Status != "signed_in" {
		t.Fatalf("tap sign-in = %+v, want signed_in", done)
	}
	again := newDevice(t)
	_ = signInOn(t, again, root, email, accountPassword)
	_, err = again.svc.SignInMFA("", "device")
	if err == nil {
		t.Fatal("an approved tap finished a second sign-in")
	}
}

// TestTwoStepSettingsOffViaEngineAgainstRealServer turns the device step off with an
// authenticator code, through the engine, and checks the status.
func TestTwoStepSettingsOffViaEngineAgainstRealServer(t *testing.T) {
	root, logs := startServer(t, buildServer(t))
	const email = "tap-off@example.com"
	owner := signedUp(t, root, logs, email)
	other := newDevice(t)
	signInOn(t, other, root, email, accountPassword)

	_, err := owner.svc.TwoStepDeviceEnable("")
	must(t, err)
	// The device step is on, so another one needs a code.
	_, err = owner.svc.TwoStepAppSetup("")
	wantCode(t, err, "second_step_required")
	_, err = owner.svc.TwoStepEmailSend()
	must(t, err)
	setup, err := owner.svc.TwoStepAppSetup(waitCode(t, logs, email, "mfa_email"))
	must(t, err)
	if setup.Secret == "" {
		t.Fatal("authenticator setup returned no secret")
	}
	_, err = owner.svc.TwoStepAppEnable(totpNow(t, setup.Secret))
	must(t, err)

	off, err := owner.svc.TwoStepDeviceDisable(totpNow(t, setup.Secret))
	must(t, err)
	if off.DeviceEnabled || !off.TOTPEnabled {
		t.Fatalf("status after device off = %+v, want device off and app on", off)
	}
	// The present authenticator code is used up, so this takes the next one.
	next, err := totp.GenerateCode(setup.Secret, time.Now().Add(30*time.Second))
	must(t, err)
	_, err = owner.svc.TwoStepDeviceEnable(next)
	must(t, err)
	_, err = owner.svc.TwoStepDeviceDisable("000000")
	wantCode(t, err, "invalid_code")
}
