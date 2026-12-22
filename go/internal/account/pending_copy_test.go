package account

import (
	"encoding/json"
	"maps"
	"net/http"
	"strings"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/vault"
)

// wantKeys checks which backup keys s reads and that the server has them too.
func wantKeys(t *testing.T, s *Service, ids ...string) {
	t.Helper()
	got, err := KeySource(s).Read("", true)
	mustOK(t, err)
	if have := strings.Join(liveIDs(got), " "); have != strings.Join(ids, " ") {
		t.Fatalf("this device reads the keys [%s], want %v", have, ids)
	}
	b, err := s.freshBundle()
	mustOK(t, err)
	if have := strings.Join(liveIDs(keysOf(b)), " "); have != strings.Join(ids, " ") {
		t.Fatalf("the server has the keys [%s], want %v", have, ids)
	}
	if pendingCopy(t, s) {
		t.Fatal("the copy still waits to be sent")
	}
}

// runPass runs an account pass. The fake server has no handovers or workspaces, so the
// pass itself reports an error after its first steps.
func runPass(s *Service) { _, _ = s.Pass() }

func TestDeviceHasACopyRightAfterSignUp(t *testing.T) {
	f := newFakeServer(t)
	a, _ := newTestDevice(t, f)
	signUpAndSetup(t, f, a, "first-copy@example.com")
	l := addKeyOffline(t, a, "first-backup", "k1")
	l.backOnline(a)
	wantKeys(t, a, "first-backup")
}

// A key made offline reaches the account when the app starts again with a connection,
// whatever opens the keys first.
func TestKeyMadeOfflineSurvivesARestart(t *testing.T) {
	for name, open := range map[string]func(s *Service) error{
		"pass":     func(s *Service) error { runPass(s); return nil },
		"unlock":   (*Service).Unlock,
		"key read": func(s *Service) error { _, err := KeySource(s).Read("", true); return err },
	} {
		t.Run(name, func(t *testing.T) {
			f := newFakeServer(t)
			a, v := newTestDevice(t, f)
			signUpAndSetup(t, f, a, "restart@example.com")
			addKeyOffline(t, a, "offline-backup", "only-key")

			b := NewService(v)
			mustOK(t, open(b))
			wantKeys(t, b, "offline-backup")
		})
	}
}

// A pass on a device with open keys sends what waits, without a key read.
func TestPassSendsPendingKeys(t *testing.T) {
	f := newFakeServer(t)
	a, _ := newTestDevice(t, f)
	signUpAndSetup(t, f, a, "pass-sends@example.com")
	l := addKeyOffline(t, a, "offline-backup", "only-key")
	l.backOnline(a)
	runPass(a)
	if pendingCopy(t, a) {
		t.Fatal("the key still waits after a pass")
	}
	wantKeys(t, a, "offline-backup")
}

// The first request after an outage may still fail while the next one works. A write
// that gets through takes the waiting keys along.
func TestWriteAfterAFailedFlushTakesPendingKeysAlong(t *testing.T) {
	f := newFakeServer(t)
	a, _ := newTestDevice(t, f)
	signUpAndSetup(t, f, a, "flaky@example.com")
	l := addKeyOffline(t, a, "offline-backup", "only-key")
	l.backOnline(a)
	first := true
	l.set(func(l *line) {
		l.drop = func(*http.Request) bool {
			d := first
			first = false
			return d
		}
	})
	addKey(t, a, "second-backup", "k2")
	a.lastFailedContact = time.Time{}
	wantKeys(t, a, "offline-backup", "second-backup")

	// Every other write to the bundle takes them along as well.
	l.set(func(l *line) { l.down = true })
	addKey(t, a, "third-backup", "k3")
	l.backOnline(a)
	mustOK(t, a.UpdateBundle(func(b *Bundle) error { return nil }))
	wantKeys(t, a, "offline-backup", "second-backup", "third-backup")
}

func TestBundleWriteIsInTheCopyAtOnce(t *testing.T) {
	f := newFakeServer(t)
	a, _ := newTestDevice(t, f)
	signUpAndSetup(t, f, a, "write-copy@example.com")
	mustOK(t, a.UpdateBundle(func(b *Bundle) error {
		putBackupKey(b, "brought-back", "k1")
		return nil
	}))
	before := keyReadCount(f)
	got, err := KeySource(a).Read("", false)
	mustOK(t, err)
	if ids := liveIDs(got); len(ids) != 1 || keyReadCount(f) != before {
		t.Fatalf("read after a bundle write = %v, want the new key from the copy", ids)
	}
}

// A server restored from an older backup is behind this device. The device writes its
// newer keys back.
func TestServerRestoredFromOlderBackupGetsNewerKeysBack(t *testing.T) {
	f := newFakeServer(t)
	a, _ := newTestDevice(t, f)
	const email = "restored-server@example.com"
	signUpAndSetup(t, f, a, email)
	addKey(t, a, "backup-1", "k1")
	f.mu.Lock()
	snap := *f.users[email].bundle
	f.mu.Unlock()
	addKey(t, a, "backup-2", "k2")
	addKey(t, a, "backup-3", "k3")
	f.mu.Lock()
	*f.users[email].bundle = snap
	f.mu.Unlock()
	wantKeys(t, a, "backup-1", "backup-2", "backup-3")
}

// startOverElsewhere gives the account fresh keys from a second device, when no other
// device has a copy of the old ones. It returns the new recovery key.
func startOverElsewhere(t *testing.T, f *fakeServer, email string) string {
	t.Helper()
	f.dropWorkingCopies(email)
	b, _ := newTestDevice(t, f)
	signInPassword(t, f, b, email)
	return startOver(t, b)
}

// dropWorkingCopies removes the password copy and every device copy of an account.
func (f *fakeServer) dropWorkingCopies(email string) {
	f.mu.Lock()
	defer f.mu.Unlock()
	for name := range f.users[email].copies {
		if name != "recovery|" {
			delete(f.users[email].copies, name)
		}
	}
}

func startOver(t *testing.T, s *Service) string {
	t.Helper()
	_, err := s.StartOverCode()
	mustOK(t, err)
	res, err := s.StartOver(StartOverInput{Code: fakeStartOverCode})
	mustOK(t, err)
	return res.RecoveryKey
}

// Another device started over while this one was offline. This device's keys do not
// open the account any more, but a key made here meanwhile still reaches it.
func TestKeyMadeOfflineSurvivesFreshAccountKeys(t *testing.T) {
	f := newFakeServer(t)
	a, v := newTestDevice(t, f)
	const email = "fresh-keys@example.com"
	signUpAndSetup(t, f, a, email)
	addKeyOffline(t, a, "offline-backup", "only-key")
	recovery := startOverElsewhere(t, f, email)

	b := NewService(v)
	_, err := b.Pass()
	mustErr(t, err, "bundle_locked")
	mustOK(t, b.UnlockWithRecoveryKey(recovery))
	wantKeys(t, b, "offline-backup")
}

// The server's backup may be from before the account got fresh keys. The device copy
// there opens the older bundle, and the newer keys here go into it.
func TestServerRestoredFromBeforeFreshKeysGetsNewerKeysBack(t *testing.T) {
	f := newFakeServer(t)
	a, v := newTestDevice(t, f)
	const email = "restored-key@example.com"
	signUpAndSetup(t, f, a, email)
	addKey(t, a, "backup-1", "k1")
	f.mu.Lock()
	u := f.users[email]
	bundle, copies := *u.bundle, maps.Clone(u.copies)
	f.mu.Unlock()
	recovery := startOverElsewhere(t, f, email)
	b := NewService(v)
	mustOK(t, b.UnlockWithRecoveryKey(recovery))
	addKey(t, b, "backup-2", "k2")
	f.mu.Lock()
	*u.bundle, u.copies = bundle, copies
	f.mu.Unlock()

	c := NewService(v)
	runPass(c)
	wantKeys(t, c, "backup-1", "backup-2")
}

// A copy with unsent changes that no key opens any more is put aside, not deleted.
func TestCopyThatNoKeyOpensIsPutAside(t *testing.T) {
	f := newFakeServer(t)
	a, v := newTestDevice(t, f)
	const email = "aside@example.com"
	signUpAndSetup(t, f, a, email)
	addKeyOffline(t, a, "offline-backup", "only-key")
	cp, err := a.copyLoad()
	mustOK(t, err)
	startOverElsewhere(t, f, email)
	f.dropWorkingCopies(email)

	b := NewService(v)
	startOver(t, b)
	addKey(t, b, "new-backup", "k2")
	wantKeys(t, b, "new-backup")
	raw, _ := v.Setting(settingUnreadCopies)
	kept, err := json.Marshal(raw)
	mustOK(t, err)
	if !strings.Contains(string(kept), cp.Ciphertext) {
		t.Fatal("the copy with an unsent key was deleted")
	}
}

func TestSignOutRefusedWhileAKeyIsOnlyHere(t *testing.T) {
	f := newFakeServer(t)
	a, _ := newTestDevice(t, f)
	signUpAndSetup(t, f, a, "sign-out-pending@example.com")
	l := addKeyOffline(t, a, "offline-backup", "only-key")
	_, err := a.SignOutThisDevice()
	mustErr(t, err, "keys_not_moved")
	if n, err := a.KeysOnlyHere(); err != nil || n != 1 {
		t.Fatalf("keys only here = %d, %v, want 1", n, err)
	}
	if !pendingCopy(t, a) {
		t.Fatal("the refused sign-out dropped the key")
	}

	// With a connection the sign-out sends it first.
	l.backOnline(a)
	_, err = a.SignOutThisDevice()
	mustOK(t, err)
	b, _ := newTestDevice(t, f)
	signInPassword(t, f, b, "sign-out-pending@example.com")
	wantKeys(t, b, "offline-backup")
}

// Entries of a workspace that the restored server no longer knows move to the
// personal bundle: their workspace has no bundle to go to.
func TestRestoredServerWithoutTheWorkspaceKeepsItsBackupKeys(t *testing.T) {
	f := newFakeServer(t)
	a, _ := newTestDevice(t, f)
	const email = "restored-team@example.com"
	signUpAndSetup(t, f, a, email)
	f.mu.Lock()
	snap := *f.users[email].bundle
	f.mu.Unlock()
	teamKey, err := randomBytes(teamKeyBytes)
	mustOK(t, err)
	mustOK(t, a.UpdateBundle(func(b *Bundle) error {
		b.TeamKeys = map[string]string{"ws": b64(teamKey)}
		return nil
	}))
	team := emptyTeamBundle()
	putBackupKey(&team, "team-backup", "k1")
	sealed, err := encodeBundle(teamKey, team)
	mustOK(t, err)
	st, err := a.loadState()
	mustOK(t, err)
	st.WorkspaceCache = map[string]cachedWorkspace{"ws": {Generation: 3, KeyGeneration: 1, Ciphertext: sealed}}
	mustOK(t, a.saveState(st))
	f.mu.Lock()
	*f.users[email].bundle = snap
	f.mu.Unlock()
	wantKeys(t, a, "team-backup")
}

// Two services on one vault stand for the app and the command line tool. Each keeps
// what the other saved.
func TestPendingKeysOfTwoProcessesBothStay(t *testing.T) {
	f := newFakeServer(t)
	app, v := newTestDevice(t, f)
	signUpAndSetup(t, f, app, "two-pending@example.com")
	w, err := vault.Open(v.Path)
	mustOK(t, err)
	mustOK(t, w.Unlock(testVaultPW))
	cli := NewService(w)
	cli.retryFor = 0
	addKeyOffline(t, cli, "from-cli", "k1")
	l := addKeyOffline(t, app, "from-app", "k2")
	l.backOnline(app)
	wantKeys(t, app, "from-app", "from-cli")
}
