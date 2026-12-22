package account

import (
	"net/http"
	"strings"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/keystore"
	"github.com/SyncterOrg/Syncter/go/internal/vault"
)

// signInAs signs s in with the test password.
func signInAs(f *fakeServer, s *Service, email string) (SignInResult, error) {
	return s.SignIn(SignInInput{Email: email, Password: testPassword, DeviceName: "Mac", Platform: "macos", ServerURL: f.url()})
}

// After the server ended the session, the keys on this device keep working and the
// same account signs in on top of them.
func TestSignInAgainAfterTheSessionEnded(t *testing.T) {
	f := newFakeServer(t)
	a, _ := newTestDevice(t, f)
	const email = "again@example.com"
	signUpAndSetup(t, f, a, email)
	store := keystore.NewWithSource(a.vaultOrNil, KeySource(a))
	addKey(t, a, "backup-1", "k1")
	mustOK(t, store.PutSettings("backup-1", keystore.BackupSettings{Name: "Documents", Path: "/x"}))
	addKeyOffline(t, a, "offline-backup", "only-key").backOnline(a)
	oldID := a.keyDeviceID()
	f.endSessions()

	_, err := a.RefreshSession()
	mustErr(t, err, "session_ended")
	status, err := a.Status()
	mustOK(t, err)
	if !status.SignedIn || !status.SessionExpired || status.Email != email || !status.BundleOpen {
		t.Fatalf("status after the session ended = %+v", status)
	}
	got, err := KeySource(a).Read("", true)
	mustOK(t, err)
	if ids := liveIDs(got); len(ids) != 2 {
		t.Fatalf("keys after the session ended = %v, want both", ids)
	}
	addKey(t, a, "later-backup", "k3")

	// Another account would replace the keys, so it is refused.
	other, _ := newTestDevice(t, f)
	signUpAndSetup(t, f, other, "someone-else@example.com")
	_, err = signInAs(f, a, "someone-else@example.com")
	mustErr(t, err, "different_account")
	_, err = a.SignUp(SignUpInput{Email: "third@example.com", Password: testPassword, DeviceName: "Mac", Platform: "macos", ServerURL: f.url()})
	mustErr(t, err, "different_account")
	// So is a sign-out: it would delete keys that are only here.
	_, err = a.SignOutThisDevice()
	mustErr(t, err, "keys_not_moved")

	res, err := signInAs(f, a, email)
	mustOK(t, err)
	if res.BundleOpen == nil || !*res.BundleOpen {
		t.Fatalf("sign-in result = %+v, want open keys", res)
	}
	status, err = a.Status()
	mustOK(t, err)
	if status.SessionExpired || a.keyDeviceID() == oldID {
		t.Fatalf("status after signing in again = %+v", status)
	}
	wantKeys(t, a, "backup-1", "later-backup", "offline-backup")
	// The backup settings follow the device to its new ID.
	mustOK(t, store.PutSettings("backup-1", keystore.BackupSettings{Name: "Papers", Path: "/x"}))
	f.mu.Lock()
	revoked := f.devices[oldID].revoked
	f.mu.Unlock()
	if !revoked {
		t.Fatal("the device's earlier entry is still in the device list")
	}
}

// A refresh token that ran out ends the session like the server's own order does.
func TestExpiredRefreshTokenKeepsTheKeys(t *testing.T) {
	f := newFakeServer(t)
	a, _ := newTestDevice(t, f)
	const email = "ran-out@example.com"
	signUpAndSetup(t, f, a, email)
	addKey(t, a, "backup-1", "k1")
	f.mu.Lock()
	for _, d := range f.devices {
		d.refresh = "replaced"
		d.history = map[string]time.Time{}
	}
	f.mu.Unlock()
	a.access, a.accessExp = "", 0
	setCopyAge(t, a, time.Now().Add(-time.Hour))
	got, err := KeySource(a).Read("", false)
	mustOK(t, err)
	if ids := liveIDs(got); len(ids) != 1 {
		t.Fatalf("keys = %v, want backup-1", ids)
	}
	_, err = signInAs(f, a, email)
	mustOK(t, err)
	wantKeys(t, a, "backup-1")
}

// Only the server's order to wipe removes the keys, and nothing brings them back.
func TestWipeOrderIsFinal(t *testing.T) {
	f := newFakeServer(t)
	a, _ := newTestDevice(t, f)
	signUpAndSetup(t, f, a, "wipe@example.com")
	addKey(t, a, "backup-1", "k1")
	st, err := a.loadState()
	mustOK(t, err)
	f.mu.Lock()
	f.devices[st.DeviceID].wipe = true
	f.mu.Unlock()
	mustErr(t, a.UpdateBundle(func(*Bundle) error { return nil }), "device_wipe_required")

	// A pass that read the state before the wipe saves it afterwards.
	mustErr(t, a.saveState(st), "not_signed_in")
	left, err := a.loadState()
	mustOK(t, err)
	cp, err := a.copyLoad()
	mustOK(t, err)
	if left != nil || cp != nil {
		t.Fatal("keys are on the device after a wipe")
	}
}

// One renewal reply is lost, then the laptop sleeps past the server's reuse window.
func TestLostRenewalReplyThenSleepKeepsTheKeys(t *testing.T) {
	f := newFakeServer(t)
	a, _ := newTestDevice(t, f)
	const email = "sleep@example.com"
	signUpAndSetup(t, f, a, email)
	addKey(t, a, "backup-1", "k1")
	a.retryFor = 0
	f.mu.Lock()
	f.refreshLost = 1
	f.mu.Unlock()
	if _, err := a.RefreshSession(); err == nil {
		t.Fatal("the reply was not lost")
	}
	f.mu.Lock()
	f.now = func() time.Time { return time.Now().Add(2 * time.Minute) }
	f.mu.Unlock()
	_, err := a.RefreshSession()
	mustErr(t, err, "session_ended")
	_, err = signInAs(f, a, email)
	mustOK(t, err)
	wantKeys(t, a, "backup-1")
}

// An error page of a proxy says nothing about the keys, so it counts as no connection.
func TestProxyErrorPageCountsAsOffline(t *testing.T) {
	for _, status := range []int{http.StatusBadGateway, http.StatusServiceUnavailable, http.StatusTooManyRequests, http.StatusOK} {
		f := newFakeServer(t)
		a, _ := newTestDevice(t, f)
		a.retryFor = 50 * time.Millisecond
		signUpAndSetup(t, f, a, "proxy@example.com")
		addKey(t, a, "backup-1", "k1")
		setCopyAge(t, a, time.Now().Add(-time.Hour))
		l := putOn(a)
		l.set(func(l *line) { l.status = status })
		if _, err := KeySource(a).Read("", false); err != nil {
			t.Errorf("status %d: key read: %v", status, err)
		}
		addKey(t, a, "backup-2", "k2")
		l.backOnline(a)
		wantKeys(t, a, "backup-1", "backup-2")
	}
}

// With the real retry window, key lookups without a connection answer at once, and
// only the first one tries the server.
func TestOfflineKeyLookupsAreQuick(t *testing.T) {
	f := newFakeServer(t)
	a, v := newTestDevice(t, f)
	signUpAndSetup(t, f, a, "quick@example.com")
	addKey(t, a, "backup-1", "k1")
	b := NewService(v)
	setCopyAge(t, b, time.Now().Add(-time.Hour))
	l := putOn(b)
	l.set(func(l *line) { l.down = true })
	store := keystore.NewWithSource(b.vaultOrNil, KeySource(b))
	start := time.Now()
	for range 5 {
		_, err := store.Password("backup-1")
		mustOK(t, err)
	}
	if took := time.Since(start); took > 5*time.Second {
		t.Fatalf("five lookups took %s", took)
	}
	if l.calls != 1 {
		t.Fatalf("five lookups tried the server %d times, want once", l.calls)
	}
	// A call that has no answer here still tries.
	if _, err := b.ListDevices(); err == nil || l.calls != 2 {
		t.Fatalf("listing the devices tried the server %d times in all, want 2", l.calls)
	}
}

// secondProcess opens the vault of a device again, as the command line tool does next
// to the app.
func secondProcess(t *testing.T, v *vault.Vault) *Service {
	t.Helper()
	w, err := vault.UnlockWithKey(v.Path, testVaultKey)
	mustOK(t, err)
	s := NewService(w)
	s.retryEvery, s.retryFor = 5*time.Millisecond, time.Second
	return s
}

// A second process that saves what it learned must not write its older token back.
func TestTwoProcessesKeepOneSession(t *testing.T) {
	f := newFakeServer(t)
	app, v := newTestDevice(t, f)
	signUpAndSetup(t, f, app, "two@example.com")
	daemon := secondProcess(t, v)
	st, err := daemon.loadState()
	mustOK(t, err)
	_, err = app.RefreshSession()
	mustOK(t, err)
	st.DeviceNames = map[string]string{"dev-1": "Phone"}
	mustOK(t, daemon.saveState(st))

	f.mu.Lock()
	f.now = func() time.Time { return time.Now().Add(2 * time.Minute) }
	f.mu.Unlock()
	_, err = app.RefreshSession()
	mustOK(t, err)
	left, err := app.loadState()
	mustOK(t, err)
	if left.DeviceNames["dev-1"] != "Phone" {
		t.Fatal("the renewal dropped what the other process saved")
	}
	_, err = daemon.RefreshSession()
	mustOK(t, err)
}

// Both processes find an old access token at the same time. Each renewal uses the
// token the other one just saved.
func TestTwoProcessesRenewAtTheSameTime(t *testing.T) {
	f := newFakeServer(t)
	app, v := newTestDevice(t, f)
	signUpAndSetup(t, f, app, "race@example.com")
	daemon := secondProcess(t, v)
	// Any token used twice ends the session.
	f.mu.Lock()
	var clock time.Duration
	f.now = func() time.Time { clock += 2 * time.Minute; return time.Now().Add(clock) }
	f.mu.Unlock()
	errs := make(chan error, 2)
	for _, s := range []*Service{app, daemon} {
		go func() {
			for range 10 {
				if _, err := s.RefreshSession(); err != nil && codeOf(err) != "challenge_invalid" {
					errs <- err
					return
				}
			}
			errs <- nil
		}()
	}
	for range 2 {
		mustOK(t, <-errs)
	}
}

// The password was right but the next request failed. The sign-in stands, and the
// person opens the keys with the password.
func TestSignInStandsWhenOnlyTheKeysDidNotOpen(t *testing.T) {
	f := newFakeServer(t)
	const email = "half@example.com"
	a, _ := newTestDevice(t, f)
	signUpAndSetup(t, f, a, email)
	addKey(t, a, "backup-1", "k1")
	b, _ := newTestDevice(t, f)
	b.retryFor = 50 * time.Millisecond
	l := putOn(b)
	l.set(func(l *line) {
		l.drop = func(req *http.Request) bool { return strings.HasSuffix(req.URL.Path, "/accounts/keys") }
	})
	res, err := signInAs(f, b, email)
	mustOK(t, err)
	if res.Status != "signed_in" || res.BundleOpen == nil || *res.BundleOpen {
		t.Fatalf("sign-in result = %+v, want signed in with closed keys", res)
	}
	status, err := b.Status()
	mustOK(t, err)
	if status.WaitingForDevices {
		t.Fatal("the app would say that it waits for another device")
	}
	l.backOnline(b)
	mustOK(t, b.UnlockWithPassword(testPassword))
	wantKeys(t, b, "backup-1")
}

// A sign-up that stopped at the code goes away when the person signs up or in with
// another address.
func TestUnfinishedSignUpDoesNotBlockAnother(t *testing.T) {
	f := newFakeServer(t)
	const email = "right@example.com"
	other, _ := newTestDevice(t, f)
	signUpAndSetup(t, f, other, email)
	signUp := func(s *Service, email string) error {
		_, err := s.SignUp(SignUpInput{Email: email, Password: testPassword, DeviceName: "Mac", Platform: "macos", ServerURL: f.url()})
		return err
	}
	a, v := newTestDevice(t, f)
	mustOK(t, signUp(a, "tpyo@example.com"))

	// Without a connection the first account stays: the server would not let it in again.
	l := putOn(a)
	l.set(func(l *line) { l.down = true })
	mustErr(t, signUp(a, "typo@example.com"), "network_error")
	if st, err := a.loadState(); err != nil || st == nil {
		t.Fatalf("the unfinished sign-up is gone: %v", err)
	}
	l.backOnline(a)
	mustOK(t, signUp(a, "typo@example.com"))

	mustOK(t, v.EditData(func(d *vault.Data) error {
		d.BackupKeys["backup-1"] = "made-before"
		return nil
	}))
	// Signing out is possible too, and leaves the keys made without an account.
	_, err := a.SignOutThisDevice()
	mustOK(t, err)
	mustOK(t, signUp(a, "typo-2@example.com"))
	_, err = signInAs(f, a, email)
	mustOK(t, err)
	wantKeys(t, a, "backup-1")
}
