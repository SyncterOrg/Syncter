package account

import (
	"net/http"
	"strings"
	"testing"
)

// The server stored the first keys but its reply was lost. The next confirm finishes
// the set-up and shows a recovery key that works.
func TestSignUpFinishesAfterALostReply(t *testing.T) {
	for _, restart := range []bool{false, true} {
		f := newFakeServer(t)
		s, v := newTestDevice(t, f)
		const email = "lost-reply@example.com"
		_, err := s.SignUp(SignUpInput{Email: email, Password: testPassword, DeviceName: "Mac", Platform: "macos", ServerURL: f.url()})
		mustOK(t, err)
		f.mu.Lock()
		f.keyWritesLost = 1
		f.mu.Unlock()
		if _, err := s.ConfirmEmail(fakeSignUpCode); err == nil {
			t.Fatal("the reply was not lost")
		}
		if restart {
			s = NewService(v)
		}
		res, err := s.ConfirmEmail(fakeSignUpCode)
		mustOK(t, err)
		if !res.SetupDone || res.RecoveryKey == "" {
			t.Fatalf("second confirm = %+v, want a finished set-up and a recovery key", res)
		}
		b, _ := newTestDevice(t, f)
		if r := signInPassword(t, f, b, email); r.BundleOpen == nil || !*r.BundleOpen {
			t.Fatal("the password does not open the keys")
		}
		f.dropCopy(email, "password")
		c, _ := newTestDevice(t, f)
		signInPassword(t, f, c, email)
		mustOK(t, c.UnlockWithRecoveryKey(res.RecoveryKey))
	}
}

// The person signs in with the password instead of confirming again. The keys the
// sign-up never made are made then.
func TestSignInFinishesASignUpWithoutKeys(t *testing.T) {
	f := newFakeServer(t)
	s, _ := newTestDevice(t, f)
	const email = "no-keys@example.com"
	_, err := s.SignUp(SignUpInput{Email: email, Password: testPassword, DeviceName: "Mac", Platform: "macos", ServerURL: f.url()})
	mustOK(t, err)
	f.mu.Lock()
	f.keyWritesFail = 1
	f.mu.Unlock()
	if _, err := s.ConfirmEmail(fakeSignUpCode); err == nil {
		t.Fatal("the set-up did not fail")
	}
	b, _ := newTestDevice(t, f)
	if r := signInPassword(t, f, b, email); r.BundleOpen == nil || !*r.BundleOpen {
		t.Fatalf("sign-in = %+v, want open keys", r)
	}
	status, err := b.Status()
	mustOK(t, err)
	if !status.RecoveryKeyUnconfirmed || status.SetupPending {
		t.Fatalf("status = %+v, want a recovery key the person still has to make", status)
	}
	addKey(t, b, "backup-1", "k1")
	wantKeys(t, b, "backup-1")
}

// A renewal whose reply was lost may have replaced the saved recovery key, so the app
// must ask again.
func TestLostRecoveryKeyRenewalStaysUnconfirmed(t *testing.T) {
	f := newFakeServer(t)
	a, _ := newTestDevice(t, f)
	signUpAndSetup(t, f, a, "renewal@example.com")
	mustOK(t, a.ConfirmRecoveryKeySaved())
	unconfirmed := func() bool {
		st, err := a.Status()
		mustOK(t, err)
		return st.RecoveryKeyUnconfirmed
	}
	f.mu.Lock()
	f.bundleConflicts = 5
	f.mu.Unlock()
	_, err := a.RenewRecoveryKey()
	mustErr(t, err, "generation_conflict")
	if unconfirmed() {
		t.Fatal("the server refused the renewal, so the saved key still works")
	}
	f.mu.Lock()
	f.bundleConflicts, f.keyWritesLost = 0, 1
	f.mu.Unlock()
	if _, err := a.RenewRecoveryKey(); err == nil {
		t.Fatal("the reply was not lost")
	}
	if !unconfirmed() {
		t.Fatal("the saved recovery key no longer works and the status says all is well")
	}
}

// After a password reset the account has no password copy. The device where the person
// signed in makes it as soon as the keys open there, however they open.
func TestPasswordCopyIsMadeWhenTheKeysOpen(t *testing.T) {
	const email = "after-reset@example.com"
	hasPasswordCopy := func(f *fakeServer) bool {
		f.mu.Lock()
		defer f.mu.Unlock()
		return f.users[email].copies["password|"] != nil
	}
	t.Run("recovery key", func(t *testing.T) {
		f := newFakeServer(t)
		a, _ := newTestDevice(t, f)
		recovery := signUpAndSetup(t, f, a, email)
		f.dropCopy(email, "password")
		b, _ := newTestDevice(t, f)
		signInPassword(t, f, b, email)
		mustOK(t, b.UnlockWithRecoveryKey(recovery))
		if !hasPasswordCopy(f) {
			t.Fatal("no password copy after the recovery key opened the keys")
		}
	})
	t.Run("approval", func(t *testing.T) {
		f := newFakeServer(t)
		a, _ := newTestDevice(t, f)
		signUpAndSetup(t, f, a, email)
		f.dropCopy(email, "password")
		b, _ := newTestDevice(t, f)
		signInPassword(t, f, b, email)
		req, err := b.RequestApproval()
		mustOK(t, err)
		status, err := a.ApprovalRespond(req.ApprovalID, req.Number, false)
		mustOK(t, err)
		if status != "approved" {
			t.Fatalf("approval = %s", status)
		}
		got, err := b.ApprovalStatus(req.ApprovalID)
		mustOK(t, err)
		if !got.BundleOpen || !hasPasswordCopy(f) {
			t.Fatalf("after the approval: keys open %v, password copy %v", got.BundleOpen, hasPasswordCopy(f))
		}
	})
	t.Run("same device signs in again", func(t *testing.T) {
		f := newFakeServer(t)
		a, _ := newTestDevice(t, f)
		signUpAndSetup(t, f, a, email)
		f.dropCopy(email, "password")
		f.endSessions()
		_, err := a.RefreshSession()
		mustErr(t, err, "session_ended")
		_, err = signInAs(f, a, email)
		mustOK(t, err)
		if !hasPasswordCopy(f) {
			t.Fatal("no password copy, although this device kept the keys")
		}
	})
	// The first upload fails. A restart and a plain unlock do not lose the key for it.
	t.Run("later", func(t *testing.T) {
		f := newFakeServer(t)
		a, _ := newTestDevice(t, f)
		recovery := signUpAndSetup(t, f, a, email)
		f.dropCopy(email, "password")
		b, v := newTestDevice(t, f)
		signInPassword(t, f, b, email)
		l := putOn(b)
		l.set(func(l *line) {
			l.drop = func(req *http.Request) bool {
				return req.Method == http.MethodPut && strings.HasSuffix(req.URL.Path, "/accounts/keys/copies")
			}
		})
		mustOK(t, b.UnlockWithRecoveryKey(recovery))
		c := NewService(v)
		c.http = b.http
		mustOK(t, c.Unlock())
		l.backOnline(c)
		runPass(c)
		if !hasPasswordCopy(f) {
			t.Fatal("no password copy after the next pass")
		}
	})
}

// The key kept for a password copy is of no use after the password changed again. A
// copy made from it would not open with the password the person signs in with.
func TestKeptPasswordKeyOfAnOlderPasswordIsDropped(t *testing.T) {
	f := newFakeServer(t)
	a, _ := newTestDevice(t, f)
	const email = "older-password@example.com"
	recovery := signUpAndSetup(t, f, a, email)
	f.dropCopy(email, "password")
	b, _ := newTestDevice(t, f)
	signInPassword(t, f, b, email)
	// Another sign-in with the older password makes the copy that a change needs.
	d, _ := newTestDevice(t, f)
	signInPassword(t, f, d, email)
	mustOK(t, d.UnlockWithRecoveryKey(recovery))
	const newPassword = "a completely different password"
	mustOK(t, a.ChangePassword(testPassword, newPassword))

	mustOK(t, b.UnlockWithRecoveryKey(recovery))
	st, err := b.loadState()
	mustOK(t, err)
	if st.HandoverWait != nil {
		t.Fatal("the key of the older password is still kept")
	}
	c, _ := newTestDevice(t, f)
	res, err := c.SignIn(SignInInput{Email: email, Password: newPassword, DeviceName: "New", Platform: "macos", ServerURL: f.url()})
	mustOK(t, err)
	if res.BundleOpen == nil || !*res.BundleOpen {
		t.Fatal("the new password signs in but does not open the keys")
	}
}
