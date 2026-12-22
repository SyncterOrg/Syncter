package accounts

import (
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/account"
)

const (
	resetAccountPassword = "reset password 2026"
	changedPassword      = "changed password 2026"
)

// opened reports whether a sign-in opened the keys on its device.
func opened(res account.SignInResult) bool {
	return res.BundleOpen != nil && *res.BundleOpen
}

// signInOn signs a new device in and returns the result.
func signInOn(t *testing.T, d device, root, email, password string) account.SignInResult {
	t.Helper()
	res, err := d.svc.SignIn(account.SignInInput{
		Email: email, Password: password, DeviceName: "Handover test", Platform: "linux", ServerURL: root,
	})
	must(t, err)
	return res
}

// TestKeyHandoverAfterResetAgainstRealServer runs the reset flow end to end:
// the reset removes the password copy, the new device waits, another device of
// the account hands its keys over without asking, the new device opens the
// keys and makes a password copy, an alert lists the handover, "This wasn't
// me" signs the new device out, and a password change works.
func TestKeyHandoverAfterResetAgainstRealServer(t *testing.T) {
	root, logs := startServer(t, buildServer(t))
	const email = "handover@example.com"

	owner := signedUp(t, root, logs, email)
	keeper := newDevice(t)
	if res := signInOn(t, keeper, root, email, accountPassword); !opened(res) {
		t.Fatal("second device did not open the keys with the password")
	}

	// Reset: the email code, no session, no password copy left.
	_, err := owner.svc.RequestPasswordReset(email, root)
	must(t, err)
	must(t, owner.svc.ResetPassword(account.ResetPasswordInput{
		Email: email, Code: waitCode(t, logs, email, "password_reset"), Password: resetAccountPassword, ServerURL: root,
	}))

	// The new device signs in with the new password: it cannot open the keys
	// yet and waits for another device.
	newcomer := newDevice(t)
	if res := signInOn(t, newcomer, root, email, resetAccountPassword); opened(res) {
		t.Fatal("new device opened the keys before any handover")
	}
	if st := status(t, newcomer); !st.WaitingForDevices || st.BundleOpen {
		t.Fatalf("new device status = %+v, want waiting for devices", st)
	}

	// The owner's pass sends the keys to the waiting device with no question.
	pass, err := owner.svc.Pass()
	must(t, err)
	if pass.HandedOver != 1 {
		t.Fatalf("handed over = %d, want 1", pass.HandedOver)
	}

	// The new device's pass takes the keys and makes its password copy.
	_, err = newcomer.svc.Pass()
	must(t, err)
	if st := status(t, newcomer); !st.BundleOpen || st.WaitingForDevices {
		t.Fatalf("new device after handover = %+v, want keys open", st)
	}
	fifth := newDevice(t)
	if res := signInOn(t, fifth, root, email, resetAccountPassword); !opened(res) {
		t.Fatal("password copy missing after handover: sign-in with the new password did not open the keys")
	}

	// The keeper lists the handover alert and answers "This wasn't me".
	var handoverID string
	for _, d := range []device{keeper, owner} {
		list, err := d.svc.Alerts()
		must(t, err)
		for _, a := range list.Alerts {
			if a.Kind == "keys_handed_over" && a.RefID != "" {
				handoverID = a.RefID
			}
		}
		if handoverID != "" {
			break
		}
	}
	if handoverID == "" {
		t.Fatal("no keys_handed_over alert with a handover id")
	}
	marked, err := keeper.svc.MarkAlertsRead(nil)
	must(t, err)
	if marked < 1 {
		t.Fatalf("marked read = %d, want at least 1", marked)
	}
	list, err := keeper.svc.Alerts()
	must(t, err)
	if list.UnreadCount != 0 {
		t.Fatalf("unread after mark = %d", list.UnreadCount)
	}
	if _, err := keeper.svc.HandoverNotMe(handoverID); err != nil {
		t.Fatalf("This wasn't me: %v", err)
	}
	// The newcomer is signed out: its next pass fails and it cannot open keys.
	if _, err := newcomer.svc.Pass(); err == nil {
		t.Fatal("pass succeeded on a device that was signed out")
	}
	if st := status(t, newcomer); st.SignedIn || st.BundleOpen {
		t.Fatalf("signed-out device status = %+v", st)
	}
	wantCode(t, newcomer.svc.Unlock(), "not_signed_in")

	// Password change sends the bundle generation and keeps this device working.
	must(t, owner.svc.ChangePassword(resetAccountPassword, changedPassword))
	sixth := newDevice(t)
	if res := signInOn(t, sixth, root, email, changedPassword); !opened(res) {
		t.Fatal("sign-in with the changed password did not open the keys")
	}
}
