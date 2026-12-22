package account

import (
	"net/http"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/keystore"
)

// forgetDevices takes the devices out of the server's database, as a restore from an
// older backup does.
func (f *fakeServer) forgetDevices() {
	f.mu.Lock()
	defer f.mu.Unlock()
	clear(f.devices)
	for _, u := range f.users {
		u.devices = nil
	}
}

// loseEverything empties the server's database.
func (f *fakeServer) loseEverything() {
	f.forgetDevices()
	f.mu.Lock()
	defer f.mu.Unlock()
	clear(f.users)
	clear(f.usersByID)
}

// giveTeam puts a workspace with one backup key on s, as a team pass leaves it.
func giveTeam(t *testing.T, s *Service, backup string) {
	t.Helper()
	teamKey, err := randomBytes(teamKeyBytes)
	mustOK(t, err)
	mustOK(t, s.UpdateBundle(func(b *Bundle) error {
		b.TeamKeys["ws"] = b64(teamKey)
		return nil
	}))
	team := emptyTeamBundle()
	putBackupKey(&team, backup, "team-key")
	sealed, err := encodeBundle(teamKey, team)
	mustOK(t, err)
	st, err := s.loadState()
	mustOK(t, err)
	st.WorkspaceCache = map[string]cachedWorkspace{"ws": {Generation: 3, KeyGeneration: 1, Ciphertext: sealed}}
	mustOK(t, s.saveState(st))
}

// The server runs on an older copy of its database, and another device has written to it
// since. It is ahead of this device by its counter, but it lacks the newest key.
func TestSignInAgainBringsNewerKeysToARestoredServer(t *testing.T) {
	f := newFakeServer(t)
	a, _ := newTestDevice(t, f)
	const email = "restored-since@example.com"
	signUpAndSetup(t, f, a, email)
	addKey(t, a, "backup-1", "k1")
	f.mu.Lock()
	snap := *f.users[email].bundle
	f.mu.Unlock()
	addKey(t, a, "backup-2", "k2")
	f.mu.Lock()
	*f.users[email].bundle = snap
	f.mu.Unlock()
	f.forgetDevices()
	b, _ := newTestDevice(t, f)
	signInPassword(t, f, b, email)
	addKey(t, b, "other-1", "k3")
	addKey(t, b, "other-2", "k4")

	_, err := a.RefreshSession()
	mustErr(t, err, "session_ended")
	_, err = signInAs(f, a, email)
	mustOK(t, err)
	wantKeys(t, a, "backup-1", "backup-2", "other-1", "other-2")
}

// After a long pause the server no longer keeps the marker of what was deleted
// meanwhile. The old copy here does not bring it back.
func TestSignInAfterALongPauseKeepsDeletedKeysDeleted(t *testing.T) {
	f := newFakeServer(t)
	a, _ := newTestDevice(t, f)
	const email = "long-pause@example.com"
	signUpAndSetup(t, f, a, email)
	addKey(t, a, "backup-1", "k1")
	addKey(t, a, "deleted", "k2")
	b, _ := newTestDevice(t, f)
	signInPassword(t, f, b, email)
	mustOK(t, b.UpdateBundle(func(b *Bundle) error {
		delete(b.BackupKeys, "deleted")
		return nil
	}))
	setCopyAge(t, a, time.Now().Add(-keystore.MarkerTTL-time.Hour))
	f.endSessions()

	_, err := a.RefreshSession()
	mustErr(t, err, "session_ended")
	_, err = signInAs(f, a, email)
	mustOK(t, err)
	wantKeys(t, a, "backup-1")
}

// The server lost its database. The person makes the account again with the same address,
// and every device that still has keys gives them back when it signs in.
func TestAccountMadeAgainGetsItsKeysBack(t *testing.T) {
	const email = "made-again@example.com"
	for name, makeAgain := range map[string]func(t *testing.T, f *fakeServer){
		"with new keys": func(t *testing.T, f *fakeServer) {
			c, _ := newTestDevice(t, f)
			signUpAndSetup(t, f, c, email)
			for _, id := range []string{"new-1", "new-2", "new-3", "new-4"} {
				addKey(t, c, id, "k")
			}
			mustOK(t, c.UpdateBundle(func(b *Bundle) error {
				clear(b.BackupKeys)
				return nil
			}))
		},
		"without keys yet": func(t *testing.T, f *fakeServer) {
			c, _ := newTestDevice(t, f)
			_, err := c.SignUp(SignUpInput{Email: email, Password: testPassword, DeviceName: "Mac", Platform: "macos", ServerURL: f.url()})
			mustOK(t, err)
			f.mu.Lock()
			f.users[email].verified = true
			f.mu.Unlock()
		},
	} {
		t.Run(name, func(t *testing.T) {
			f := newFakeServer(t)
			a, _ := newTestDevice(t, f)
			signUpAndSetup(t, f, a, email)
			addKey(t, a, "backup-1", "k1")
			giveTeam(t, a, "team-backup")
			f.loseEverything()
			_, err := a.RefreshSession()
			mustErr(t, err, "session_ended")
			_, err = signInAs(f, a, email)
			mustErr(t, err, "invalid_credentials")
			got, err := KeySource(a).Read("", true)
			mustOK(t, err)
			if ids := liveIDs(got); len(ids) != 1 {
				t.Fatalf("keys while the server has no account = %v, want backup-1", ids)
			}

			makeAgain(t, f)
			_, err = signInAs(f, a, email)
			mustOK(t, err)
			wantKeys(t, a, "backup-1", "team-backup")
			if st, err := a.loadState(); err != nil || st.UserID != f.users[email].id {
				t.Fatalf("this device still has the account id of the lost server: %v", err)
			}
		})
	}
}

// The account is made again from the device that still has the keys. They answer the whole
// time, also while the new account waits for its email code.
func TestSignUpAgainOnTheDeviceThatKeptTheKeys(t *testing.T) {
	f := newFakeServer(t)
	a, _ := newTestDevice(t, f)
	const email = "same-device@example.com"
	signUpAndSetup(t, f, a, email)
	addKey(t, a, "backup-1", "k1")
	giveTeam(t, a, "team-backup")
	f.loseEverything()
	_, err := a.RefreshSession()
	mustErr(t, err, "session_ended")

	again := SignUpInput{Email: "Same-Device@example.com", Password: testPassword, DeviceName: "Mac", Platform: "macos", ServerURL: f.url()}
	_, err = a.SignUp(again)
	mustOK(t, err)
	setCopyAge(t, a, time.Now().Add(-time.Hour))
	got, err := KeySource(a).Read("", true)
	mustOK(t, err)
	if ids := liveIDs(got); len(ids) != 1 {
		t.Fatalf("keys before the code = %v, want backup-1", ids)
	}
	addKey(t, a, "before-code", "k2")
	_, err = a.SignOutThisDevice()
	mustErr(t, err, "keys_not_moved")

	res, err := a.ConfirmEmail(fakeSignUpCode)
	mustOK(t, err)
	if !res.SetupDone || res.RecoveryKey == "" {
		t.Fatalf("confirm result = %+v, want a new recovery key", res)
	}
	wantKeys(t, a, "backup-1", "before-code", "team-backup")
	b, _ := newTestDevice(t, f)
	signInPassword(t, f, b, email)
	wantKeys(t, b, "backup-1", "before-code", "team-backup")
}

// The server was restored while this device stays signed in. The first thing it learns is
// that the workspace is not there: the backup keys of the workspace still stay.
func TestPassAfterARestoreKeepsTheKeysOfALostWorkspace(t *testing.T) {
	f := newFakeServer(t)
	a, _ := newTestDevice(t, f)
	const email = "pass-restored@example.com"
	signUpAndSetup(t, f, a, email)
	f.mu.Lock()
	snap := *f.users[email].bundle
	f.mu.Unlock()
	giveTeam(t, a, "team-backup")
	f.mu.Lock()
	*f.users[email].bundle = snap
	f.mu.Unlock()
	a.http = &http.Client{Transport: &fakeTeams{}, Timeout: clientTimeout}
	res, err := a.SyncWorkspaces()
	mustOK(t, err)
	if len(res.Removed) != 1 || len(res.RemovedBackupIDs) != 0 {
		t.Fatalf("pass result = %+v, want the workspace gone and its backup kept", res)
	}
	wantKeys(t, a, "team-backup")
}
