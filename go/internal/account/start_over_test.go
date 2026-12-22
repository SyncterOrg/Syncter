package account

import (
	"testing"
)

// deleteCopy removes one locked copy from the fake, as a sign-out or a removed
// password would.
func (f *fakeServer) deleteCopy(email, key string) {
	f.mu.Lock()
	defer f.mu.Unlock()
	delete(f.users[email].copies, key)
}

func TestStartOverOnlyWhenNoKeyOpensHere(t *testing.T) {
	f := newFakeServer(t)
	email := "start-over@example.com"
	a, _ := newTestDevice(t, f)
	oldRecovery := signUpAndSetup(t, f, a, email)
	aDevice := a.mustStatusDevice(t)

	// The first device still holds the keys, so Start over is refused.
	_, err := a.StartOver(StartOverInput{Code: fakeStartOverCode})
	mustErr(t, err, "start_over_not_needed")

	// A second device signs in and holds its own device copy.
	b, _ := newTestDevice(t, f)
	signInPassword(t, f, b, email)
	bDevice := b.mustStatusDevice(t)

	// No password copy and a device copy still on other devices: this device
	// opens nothing, but other devices hold copies, so the server refuses.
	f.deleteCopy(email, "password|")
	c, _ := newTestDevice(t, f)
	res := signInPassword(t, f, c, email)
	if res.BundleOpen == nil || *res.BundleOpen {
		t.Fatalf("third device opened the bundle without a password copy: %+v", res)
	}
	_, err = c.StartOverCode()
	mustOK(t, err)
	_, err = c.StartOver(StartOverInput{Code: "000000"})
	mustErr(t, err, "invalid_code")
	_, err = c.StartOverCode()
	mustOK(t, err)
	_, err = c.StartOver(StartOverInput{Code: fakeStartOverCode})
	mustErr(t, err, "other_device_signed_in")

	// The other devices are signed out, so their copies go.
	f.deleteCopy(email, "device|"+aDevice)
	f.deleteCopy(email, "device|"+bDevice)
	_, err = c.StartOverCode()
	mustOK(t, err)
	out, err := c.StartOver(StartOverInput{Code: fakeStartOverCode})
	mustOK(t, err)
	if out.RecoveryKey == "" || out.RecoveryKey == oldRecovery || !out.RecoveryKeyUnconfirmed {
		t.Fatalf("start over result = %+v", out)
	}
	st, err := c.Status()
	mustOK(t, err)
	if !st.BundleOpen || !st.RecoveryKeyUnconfirmed {
		t.Fatalf("status after start over = %+v", st)
	}

	// The old recovery key opens the archived bundle. The new one does not
	// open an earlier bundle.
	prev, err := c.TryPreviousRecoveryKey(oldRecovery)
	mustOK(t, err)
	if prev.ArchiveID == "" || prev.ArchivedAt == "" {
		t.Fatalf("previous keys = %+v", prev)
	}
	_, err = c.TryPreviousRecoveryKey(out.RecoveryKey)
	mustErr(t, err, "previous_keys_not_found")
	display, _, err := newRecoveryKey()
	mustOK(t, err)
	_, err = c.TryPreviousRecoveryKey(display)
	mustErr(t, err, "previous_keys_not_found")
}

func TestStartOverNeedsSession(t *testing.T) {
	f := newFakeServer(t)
	a, _ := newTestDevice(t, f)
	_, err := a.StartOver(StartOverInput{Code: fakeStartOverCode})
	mustErr(t, err, "not_signed_in")
	_, err = a.TryPreviousRecoveryKey("ABCD-EFGH")
	mustErr(t, err, "recovery_key_invalid")
}

// mustStatusDevice returns this device's id from its status.
func (s *Service) mustStatusDevice(t *testing.T) string {
	t.Helper()
	st, err := s.Status()
	mustOK(t, err)
	return st.DeviceID
}
