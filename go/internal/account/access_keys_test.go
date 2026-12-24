package account

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"slices"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/backend"
	"github.com/SyncterOrg/Syncter/go/internal/keystore"
	"github.com/SyncterOrg/Syncter/go/internal/resticops"
	"github.com/restic/restic/pkg/client_adapter"
)

// ownDiskStorage opens the repositories these tests make, on this machine.
// A backup with a connection has no login here, so it is unreachable.
func ownDiskStorage(ctx context.Context, set keystore.BackupSettings) (*backend.RcloneBackend, error) {
	if set.Connection != "" {
		return nil, errors.New("no login for this storage")
	}
	return backend.NewRcloneBackend(ctx, "local", set.Path)
}

// makeRepo makes a restic repository in a new folder, opened with pw.
func makeRepo(t *testing.T, pw string) string {
	t.Helper()
	dir := t.TempDir()
	be, err := backend.NewRcloneBackend(context.Background(), "local", dir)
	mustOK(t, err)
	_, err = resticops.InitRepository(context.Background(), be, pw)
	mustOK(t, err)
	return dir
}

// openRepo opens the repository in dir with pw, or fails the test.
func openRepo(t *testing.T, dir, pw string) *client_adapter.Repository {
	t.Helper()
	be, err := backend.NewRcloneBackend(context.Background(), "local", dir)
	mustOK(t, err)
	repo, err := resticops.OpenRepository(context.Background(), be, pw, resticops.OpenOptions{})
	mustOK(t, err)
	return repo
}

// canOpen reports whether pw opens the repository in dir.
func canOpen(t *testing.T, dir, pw string) bool {
	t.Helper()
	be, err := backend.NewRcloneBackend(context.Background(), "local", dir)
	mustOK(t, err)
	_, err = resticops.OpenRepository(context.Background(), be, pw, resticops.OpenOptions{})
	return err == nil
}

// keyCount is how many password keys the repository in dir holds.
func keyCount(t *testing.T, dir, pw string) int {
	t.Helper()
	repo := openRepo(t, dir, pw)
	keys, err := client_adapter.ListRepositoryKeys(context.Background(), repo)
	mustOK(t, err)
	return len(keys)
}

// addRepoKey adds a password key to the repository in dir, as a person does by hand.
func addRepoKey(t *testing.T, dir, pw, extra string) {
	t.Helper()
	repo := openRepo(t, dir, pw)
	_, err := client_adapter.AddRepositoryKey(context.Background(), repo, extra, "", "")
	mustOK(t, err)
}

// setBackup writes a personal backup into the open bundle of s: its settings
// and its access key, both changed at at (Unix ms). An empty owner means no owner.
func setBackup(t *testing.T, s *Service, id, dir, owner, pw string, at int64) {
	t.Helper()
	mustOK(t, s.UpdateBundle(func(b *Bundle) error {
		raw, err := json.Marshal(keystore.BackupSettings{
			Name: id, OwnerDeviceID: owner, Path: dir, StorageType: "local",
			SourceFolders: []string{},
		})
		if err != nil {
			return err
		}
		b.BackupSettings.Put(id, raw, at)
		pwRaw, err := json.Marshal(pw)
		if err != nil {
			return err
		}
		b.BackupKeys.Put(id, pwRaw, at)
		return nil
	}))
}

// signOutAt sets the account's sign-out time in s's open bundle.
func signOutAt(t *testing.T, s *Service, at int64) {
	t.Helper()
	mustOK(t, s.UpdateBundle(func(b *Bundle) error {
		b.SignedOutAt = at
		return nil
	}))
}

// freshKey reads backup id's access key from the server.
func freshKey(t *testing.T, s *Service, id string) string {
	t.Helper()
	b, err := s.freshBundle()
	mustOK(t, err)
	return accessKeyOf(b, id)
}

// waitUntil polls ok until it holds, or fails the test after a minute.
func waitUntil(t *testing.T, what string, ok func() bool) {
	t.Helper()
	deadline := time.Now().Add(time.Minute)
	for !ok() {
		if time.Now().After(deadline) {
			t.Fatalf("timed out waiting for: %s", what)
		}
		time.Sleep(50 * time.Millisecond)
	}
}

// TestStaleKeysAreThoseOlderThanSignOutWithSettings checks the time rule and the
// reachability rule on a bundle, without storage.
func TestStaleKeysAreThoseOlderThanSignOutWithSettings(t *testing.T) {
	const signOut = int64(5_000)
	b, err := newBundle()
	mustOK(t, err)
	b.SignedOutAt = signOut
	mine := keystore.BackupSettings{Name: "mine", OwnerDeviceID: "dev-a", StorageType: "local", Path: "/a"}
	theirs := keystore.BackupSettings{Name: "theirs", OwnerDeviceID: "dev-b", StorageType: "local", Path: "/b"}
	cloud := keystore.BackupSettings{Name: "cloud", OwnerDeviceID: "dev-b", Connection: "tok-1", Path: "/c"}
	putSettings := func(id string, set keystore.BackupSettings) {
		raw, _ := json.Marshal(set)
		b.BackupSettings.Put(id, raw, 1)
	}
	putSettings("old-mine", mine)
	putSettings("old-theirs", theirs)
	putSettings("old-cloud", cloud)
	putBackupKeyAt(&b, "old-mine", "pw-1", signOut-1)
	putBackupKeyAt(&b, "old-theirs", "pw-2", signOut-1)
	putBackupKeyAt(&b, "old-cloud", "pw-3", signOut-1)
	putBackupKeyAt(&b, "new-mine", "pw-4", signOut+1)
	putBackupKeyAt(&b, "no-settings", "pw-5", signOut-1)
	if got := staleAccessKeyIDs(b); len(got) != 3 || got[0] != "old-cloud" || got[1] != "old-mine" || got[2] != "old-theirs" {
		t.Fatalf("stale keys = %v, want the three old backups with settings", got)
	}
	if n := pendingAccessKeyCount(b); n != 3 {
		t.Fatalf("pending count = %d, want 3", n)
	}
	// Device dev-a replaces its own backup and the cloud one. It leaves the
	// backup on dev-b's own disk for dev-b.
	jobs := dueAccessKeys(b, "dev-a")
	if len(jobs) != 2 || jobs[0].id != "old-cloud" || jobs[1].id != "old-mine" {
		t.Fatalf("due jobs for dev-a = %+v", jobs)
	}
	b.SignedOutAt = 0
	if n := pendingAccessKeyCount(b); n != 0 {
		t.Fatalf("no sign-out: pending count = %d, want 0", n)
	}
}

func TestSignOutMarkCoversKeysFromClocksRunningAhead(t *testing.T) {
	b, err := newBundle()
	mustOK(t, err)
	// A key written by a device whose clock runs ahead of this one.
	putBackupKeyAt(&b, "ahead", "pw-1", 9_000)
	raw, _ := json.Marshal(keystore.BackupSettings{Name: "ahead", Connection: "tok-1", Path: "/a"})
	b.BackupSettings.Put("ahead", raw, 1)
	mustOK(t, signOutMark(5_000)(&b))
	if b.SignedOutAt <= 9_000 {
		t.Fatalf("sign-out mark = %d, want newer than every key", b.SignedOutAt)
	}
	if got := staleAccessKeyIDs(b); len(got) != 1 || got[0] != "ahead" {
		t.Fatalf("stale keys = %v, want the key from the fast clock", got)
	}
	// A later, smaller mark never lowers it.
	before := b.SignedOutAt
	mustOK(t, signOutMark(1_000)(&b))
	if b.SignedOutAt != before {
		t.Fatalf("sign-out mark went from %d to %d", before, b.SignedOutAt)
	}
}

// putBackupKeyAt sets a backup key in b as a change at at (Unix ms).
func putBackupKeyAt(b *Bundle, id, password string, at int64) {
	raw, _ := json.Marshal(password)
	b.BackupKeys.Put(id, raw, at)
}

// TestMergeTakesNewerSignOutTime checks that the sign-out time merges by the newer value.
func TestMergeTakesNewerSignOutTime(t *testing.T) {
	remote, err := newBundle()
	mustOK(t, err)
	remote.SignedOutAt = 9_000
	local := Bundle{SignedOutAt: 12_000}
	mustOK(t, mergeInto(local)(&remote))
	if remote.SignedOutAt != 12_000 {
		t.Fatalf("merged sign-out time = %d, want the newer 12000", remote.SignedOutAt)
	}
	local.SignedOutAt = 1
	mustOK(t, mergeInto(local)(&remote))
	if remote.SignedOutAt != 12_000 {
		t.Fatalf("an older local time lowered the sign-out time to %d", remote.SignedOutAt)
	}
}

// TestSignOutReplacesReachableKeysAgainstRealRepositories signs another device
// out. The background pass replaces the access key of a backup this device can
// reach, removes the key a person added by hand, and leaves only the new key.
func TestSignOutReplacesReachableKeysAgainstRealRepositories(t *testing.T) {
	f := newFakeServer(t)
	const email = "keys-sign-out@example.com"
	a, _ := newTestDevice(t, f)
	signUpAndSetup(t, f, a, email)
	b, _ := newTestDevice(t, f)
	signInPassword(t, f, b, email)
	a.SetBackupStorage(ownDiskStorage)

	dir := makeRepo(t, "old-key")
	addRepoKey(t, dir, "old-key", "hand-key")
	setBackup(t, a, "backup-1", dir, a.keyDeviceID(), "old-key", 1_000)

	if _, err := a.SignOutDevice(b.keyDeviceID()); err != nil {
		t.Fatal(err)
	}
	waitUntil(t, "the backup's key is replaced", func() bool {
		st, err := a.Status()
		return err == nil && st.AccessKeysPending == 0
	})
	// The background pass still removes the old keys. This one waits until it has ended.
	mustOK(t, a.rotateAccessKeys())

	pw := freshKey(t, a, "backup-1")
	if pw == "" || pw == "old-key" {
		t.Fatal("access key was not replaced")
	}
	if !canOpen(t, dir, pw) {
		t.Fatal("the new key does not open the repository")
	}
	if canOpen(t, dir, "old-key") || canOpen(t, dir, "hand-key") {
		t.Fatal("an old key still opens the repository")
	}
	if n := keyCount(t, dir, pw); n != 1 {
		t.Fatalf("repository holds %d password keys, want 1", n)
	}
}

// TestBackupLockedElsewhereWaitsForNextPass holds the repository's lock and
// checks that the pass skips the backup and reports it still waiting.
func TestBackupLockedElsewhereWaitsForNextPass(t *testing.T) {
	f := newFakeServer(t)
	const email = "keys-locked@example.com"
	a, _ := newTestDevice(t, f)
	signUpAndSetup(t, f, a, email)
	a.SetBackupStorage(ownDiskStorage)
	dir := makeRepo(t, "old-key")
	setBackup(t, a, "backup-1", dir, a.keyDeviceID(), "old-key", 1_000)
	signOutAt(t, a, time.Now().UnixMilli())

	holder := openRepo(t, dir, "old-key")
	unlock, _, err := resticops.LockForDelete(context.Background(), holder)
	mustOK(t, err)
	mustOK(t, a.rotateAccessKeys())
	if pw := freshKey(t, a, "backup-1"); pw != "old-key" {
		t.Fatal("a locked backup's key changed")
	}
	if st, _ := a.Status(); st.AccessKeysPending != 1 {
		t.Fatalf("pending = %d, want 1 while the backup is locked", st.AccessKeysPending)
	}
	unlock()

	mustOK(t, a.rotateAccessKeys())
	if pw := freshKey(t, a, "backup-1"); pw == "old-key" || !canOpen(t, dir, pw) {
		t.Fatal("the next pass did not replace the key")
	}
}

// TestOfflineStopsBeforeAnyKeyChanges checks that a pass without the server
// leaves the repository and the old key as they were.
func TestOfflineStopsBeforeAnyKeyChanges(t *testing.T) {
	f := newFakeServer(t)
	const email = "keys-offline@example.com"
	a, _ := newTestDevice(t, f)
	signUpAndSetup(t, f, a, email)
	a.SetBackupStorage(ownDiskStorage)
	dir := makeRepo(t, "old-key")
	setBackup(t, a, "backup-1", dir, a.keyDeviceID(), "old-key", 1_000)
	signOutAt(t, a, time.Now().UnixMilli())

	goOffline(a)
	if err := a.rotateAccessKeys(); err == nil {
		t.Fatal("offline pass reported no error")
	}
	if n := keyCount(t, dir, "old-key"); n != 1 {
		t.Fatalf("offline pass left %d password keys, want 1", n)
	}
	if !canOpen(t, dir, "old-key") {
		t.Fatal("the old key stopped working")
	}
}

// TestFailedWriteUndoesTheNewKey refuses the account write after the new key
// is added to the repository. The new key is removed, and the old key keeps working.
func TestFailedWriteUndoesTheNewKey(t *testing.T) {
	f := newFakeServer(t)
	const email = "keys-undo@example.com"
	a, _ := newTestDevice(t, f)
	signUpAndSetup(t, f, a, email)
	a.SetBackupStorage(ownDiskStorage)
	dir := makeRepo(t, "old-key")
	setBackup(t, a, "backup-1", dir, a.keyDeviceID(), "old-key", 1_000)
	signOutAt(t, a, time.Now().UnixMilli())

	refuseWritesOn(a)
	if err := a.rotateAccessKeys(); err == nil {
		t.Fatal("a refused account write reported no error")
	}
	if n := keyCount(t, dir, "old-key"); n != 1 {
		t.Fatalf("repository holds %d password keys after the undo, want 1", n)
	}
	if pw := freshKey(t, a, "backup-1"); pw != "old-key" {
		t.Fatal("the account key changed")
	}
	if !canOpen(t, dir, "old-key") {
		t.Fatal("the old key stopped working")
	}
}

// TestDeviceReplacedKeyFirstIsLeftAlone checks that a key another device replaced
// is kept, and that the new key this pass added is removed again.
func TestDeviceReplacedKeyFirstIsLeftAlone(t *testing.T) {
	f := newFakeServer(t)
	const email = "keys-replaced@example.com"
	a, _ := newTestDevice(t, f)
	signUpAndSetup(t, f, a, email)
	dir := makeRepo(t, "old-key")
	setBackup(t, a, "backup-1", dir, a.keyDeviceID(), "old-key", 1_000)
	signOutAt(t, a, time.Now().UnixMilli())
	addRepoKey(t, dir, "old-key", "other-new")
	setBackup(t, a, "backup-1", dir, a.keyDeviceID(), "other-new", time.Now().UnixMilli())

	mustOK(t, a.rotateAccessKeys())
	if pw := freshKey(t, a, "backup-1"); pw != "other-new" {
		t.Fatal("the account key changed; another device's key must stay")
	}
	if !canOpen(t, dir, "other-new") {
		t.Fatal("the key another device set no longer opens the repository")
	}
}

// TestStoreAccessKeyRefusesChangedKey checks the compare step: the key is
// stored only while the account still holds the key the pass started with.
func TestStoreAccessKeyRefusesChangedKey(t *testing.T) {
	f := newFakeServer(t)
	const email = "keys-compare@example.com"
	a, _ := newTestDevice(t, f)
	signUpAndSetup(t, f, a, email)
	setBackup(t, a, "backup-1", t.TempDir(), a.keyDeviceID(), "other", time.Now().UnixMilli())

	err := a.storeAccessKey("backup-1", "old-key", "new-key")
	if !errors.Is(err, errAccessKeyChanged) {
		t.Fatalf("storeAccessKey error = %v, want errAccessKeyChanged", err)
	}
	if pw := freshKey(t, a, "backup-1"); pw != "other" {
		t.Fatal("the account key changed")
	}
}

// TestStoredKeyIsNewerThanSignOutOnSlowClock: a device whose clock runs behind
// the one that signed a device out still stores a key that is no longer stale.
func TestStoredKeyIsNewerThanSignOutOnSlowClock(t *testing.T) {
	f := newFakeServer(t)
	const email = "keys-slow-clock@example.com"
	a, _ := newTestDevice(t, f)
	signUpAndSetup(t, f, a, email)
	setBackup(t, a, "backup-1", t.TempDir(), a.keyDeviceID(), "old-key", time.Now().UnixMilli())
	signOutAt(t, a, time.Now().Add(time.Hour).UnixMilli())

	mustOK(t, a.storeAccessKey("backup-1", "old-key", "new-key"))
	b, err := a.freshBundle()
	mustOK(t, err)
	if got := staleAccessKeyIDs(b); len(got) != 0 {
		t.Fatalf("stale keys after the store = %v, want none", got)
	}
}

// TestTwoDevicesReplaceAtOnceEndWithOneKey runs two devices' passes at the same
// time on one backup. The repository lock lets one of them finish; the other
// finds the key replaced, or skips the backup.
func TestTwoDevicesReplaceAtOnceEndWithOneKey(t *testing.T) {
	f := newFakeServer(t)
	const email = "keys-two@example.com"
	a, _ := newTestDevice(t, f)
	signUpAndSetup(t, f, a, email)
	b, _ := newTestDevice(t, f)
	signInPassword(t, f, b, email)
	a.SetBackupStorage(ownDiskStorage)
	b.SetBackupStorage(ownDiskStorage)
	dir := makeRepo(t, "old-key")
	setBackup(t, a, "backup-1", dir, "", "old-key", 1_000)
	signOutAt(t, a, time.Now().UnixMilli())

	// Both passes run at once. Two exclusive locks can meet and both back off; the
	// backup then waits for the next pass, as it would for any busy repository.
	round := func() {
		var wg sync.WaitGroup
		errs := make([]error, 2)
		for i, s := range []*Service{a, b} {
			wg.Add(1)
			go func() {
				defer wg.Done()
				errs[i] = s.rotateAccessKeys()
			}()
		}
		wg.Wait()
		for _, err := range errs {
			if err != nil {
				t.Fatalf("a device's pass failed: %v", err)
			}
		}
	}
	round()
	if freshKey(t, a, "backup-1") == "old-key" {
		round()
	}
	// Whatever the racing rounds left, the old key still opens the backup alone.
	// The next pass of each device finishes the job, one after the other.
	if freshKey(t, a, "backup-1") == "old-key" {
		mustOK(t, a.rotateAccessKeys())
		mustOK(t, b.rotateAccessKeys())
	}
	pw := freshKey(t, a, "backup-1")
	if pw == "old-key" || !canOpen(t, dir, pw) {
		t.Fatal("the account's key does not open the repository")
	}
	if n := keyCount(t, dir, pw); n != 1 {
		t.Fatalf("repository holds %d password keys, want 1", n)
	}
}

// TestUnreachableBackupIsSkippedQuietly checks that a backup at a storage this
// device has no login for waits, without an error.
func TestUnreachableBackupIsSkippedQuietly(t *testing.T) {
	f := newFakeServer(t)
	const email = "keys-unreachable@example.com"
	a, _ := newTestDevice(t, f)
	signUpAndSetup(t, f, a, email)
	a.SetBackupStorage(ownDiskStorage)
	owner := a.keyDeviceID()
	mustOK(t, a.UpdateBundle(func(b *Bundle) error {
		raw, _ := json.Marshal(keystore.BackupSettings{Name: "cloud", OwnerDeviceID: owner, Connection: "tok-1", Path: "/x"})
		b.BackupSettings.Put("cloud-1", raw, 1)
		putBackupKeyAt(b, "cloud-1", "old-key", 1)
		return nil
	}))
	signOutAt(t, a, time.Now().UnixMilli())

	mustOK(t, a.rotateAccessKeys())
	if pw := freshKey(t, a, "cloud-1"); pw != "old-key" {
		t.Fatal("an unreachable backup's key changed")
	}
	if st, _ := a.Status(); st.AccessKeysPending != 1 {
		t.Fatalf("pending = %d, want 1", st.AccessKeysPending)
	}
}

// writeFirst runs another device's bundle write once, just before this device's first bundle write.
type writeFirst struct {
	once sync.Once
	hook func()
}

func (w *writeFirst) RoundTrip(req *http.Request) (*http.Response, error) {
	if req.Method == http.MethodPut && strings.HasSuffix(req.URL.Path, "/accounts/keys") {
		w.once.Do(w.hook)
	}
	return http.DefaultTransport.RoundTrip(req)
}

// TestAnotherDeviceFirstWriteWinsAndOurNewKeyIsUndone lets another device replace
// the backup's key between this pass's check and its write. The write conflicts,
// the pass sees the other key, removes the key it added and leaves the other key.
func TestAnotherDeviceFirstWriteWinsAndOurNewKeyIsUndone(t *testing.T) {
	f := newFakeServer(t)
	const email = "keys-first-write@example.com"
	a, _ := newTestDevice(t, f)
	signUpAndSetup(t, f, a, email)
	other, _ := newTestDevice(t, f)
	signInPassword(t, f, other, email)
	a.SetBackupStorage(ownDiskStorage)
	dir := makeRepo(t, "old-key")
	setBackup(t, a, "backup-1", dir, a.keyDeviceID(), "old-key", 1_000)
	signOutAt(t, a, time.Now().UnixMilli())
	addRepoKey(t, dir, "old-key", "other-key")

	a.http = &http.Client{Transport: &writeFirst{hook: func() {
		setBackup(t, other, "backup-1", dir, other.keyDeviceID(), "other-key", time.Now().UnixMilli())
	}}, Timeout: clientTimeout}
	mustOK(t, a.rotateAccessKeys())

	if pw := freshKey(t, a, "backup-1"); pw != "other-key" {
		t.Fatal("the account key is not the other device's key")
	}
	if !canOpen(t, dir, "other-key") {
		t.Fatal("the other device's key does not open the repository")
	}
	if n := keyCount(t, dir, "other-key"); n != 2 {
		t.Fatalf("repository holds %d password keys, want 2 (old and other); our new key must be removed", n)
	}
}

// TestDevicesRacingEndWithOneKey runs the pass of two devices at the
// same time against the account server and checks the repository ends with one
// key, the one the account holds.
func TestDevicesRacingEndWithOneKey(t *testing.T) {
	f := newFakeServer(t)
	const email = "keys-race@example.com"
	a, _ := newTestDevice(t, f)
	signUpAndSetup(t, f, a, email)
	b, _ := newTestDevice(t, f)
	signInPassword(t, f, b, email)
	a.SetBackupStorage(ownDiskStorage)
	b.SetBackupStorage(ownDiskStorage)
	dir := makeRepo(t, "old-key")
	setBackup(t, a, "backup-1", dir, "", "old-key", 1_000)
	signOutAt(t, a, time.Now().UnixMilli())

	for round := 0; round < 2; round++ {
		var wg sync.WaitGroup
		for _, s := range []*Service{a, b} {
			wg.Add(1)
			go func() {
				defer wg.Done()
				_ = s.rotateAccessKeys()
			}()
		}
		wg.Wait()
	}
	if freshKey(t, a, "backup-1") == "old-key" {
		// Both devices may back off each other's lock; the next pass finishes.
		mustOK(t, a.rotateAccessKeys())
	}
	pw := freshKey(t, a, "backup-1")
	if pw == "old-key" || !canOpen(t, dir, pw) || canOpen(t, dir, "old-key") {
		t.Fatal("the account's key does not open the repository alone")
	}
	if n := keyCount(t, dir, pw); n != 1 {
		t.Fatalf("repository holds %d password keys, want 1", n)
	}
}

// TestLostReplyStillEndsWithOneKey stores the new key while its reply and the
// check after it are lost. A later pass must still remove the old key.
func TestLostReplyStillEndsWithOneKey(t *testing.T) {
	a, teams := inTeams(t, "keys-lost-reply@example.com", "team")
	a.SetBackupStorage(ownDiskStorage)
	dir := makeRepo(t, "old-key")
	_, err := a.SyncWorkspaces()
	mustOK(t, err)
	st, err := a.loadState()
	mustOK(t, err)
	device := a.keyDeviceID()
	mustOK(t, a.changeWorkspaceForTest(st, "team", func(b *Bundle) error {
		raw, err := json.Marshal(keystore.BackupSettings{Name: "team", OwnerDeviceID: device, Path: dir, StorageType: "local", SourceFolders: []string{}})
		b.BackupSettings.Put("team-backup", raw, 2000)
		putBackupKeyAt(b, "team-backup", "old-key", 1_000)
		b.SignedOutAt = time.Now().UnixMilli()
		return err
	}))
	b, err := a.freshScope("team")
	mustOK(t, err)
	jobs := dueScopedAccessKeys(b, device, "team")
	if len(jobs) != 1 {
		t.Fatalf("%d keys to replace, want 1", len(jobs))
	}
	teams.lose = func(method, rest string) bool { return method == http.MethodPut && rest == "keys" }
	teams.loseThenDown = true
	if err := a.replaceAccessKey(jobs[0]); err == nil {
		t.Fatal("a lost reply reported no error")
	}

	teams.lose, teams.loseThenDown, teams.down, a.lastFailedContact = nil, false, false, time.Time{}
	mustOK(t, a.rotateAccessKeys())
	b, err = a.freshScope("team")
	mustOK(t, err)
	pw := accessKeyOf(b, "team-backup")
	if pw == "old-key" || !canOpen(t, dir, pw) {
		t.Fatal("the account's key does not open the repository")
	}
	if canOpen(t, dir, "old-key") {
		t.Fatal("the old key still opens the repository")
	}
	if st, err = a.loadState(); err != nil || len(st.AccessKeyCleanup) != 0 {
		t.Fatalf("cleanups left: %v, %v", st.AccessKeyCleanup, err)
	}
}

// TestRemovalIsRememberedBeforeTheAccountHasTheNewKey stands for a process that
// ends right after the account took the new key.
func TestRemovalIsRememberedBeforeTheAccountHasTheNewKey(t *testing.T) {
	f := newFakeServer(t)
	const email = "keys-ended@example.com"
	a, _ := newTestDevice(t, f)
	signUpAndSetup(t, f, a, email)
	a.SetBackupStorage(ownDiskStorage)
	dir := makeRepo(t, "old-key")
	setBackup(t, a, "backup-1", dir, a.keyDeviceID(), "old-key", 1_000)
	signOutAt(t, a, time.Now().UnixMilli())

	var remembered []string
	a.http = &http.Client{Transport: &writeFirst{hook: func() {
		// The state as another process reads it from the disk.
		st, err := NewService(a.vaultOrNil()).loadState()
		if err != nil {
			t.Error(err)
			return
		}
		remembered = st.AccessKeyCleanup
	}}, Timeout: clientTimeout}
	mustOK(t, a.rotateAccessKeys())
	if !slices.Contains(remembered, "backup-1") {
		t.Fatalf("remembered at the write: %v", remembered)
	}
	if n := keyCount(t, dir, freshKey(t, a, "backup-1")); n != 1 {
		t.Fatalf("repository holds %d password keys, want 1", n)
	}
}

// TestCleanupBesideAReplacementKeepsTheAccountsKey lets another device replace
// the key after the cleanup read the account and before it has the lock.
func TestCleanupBesideAReplacementKeepsTheAccountsKey(t *testing.T) {
	f := newFakeServer(t)
	const email = "keys-beside@example.com"
	a, _ := newTestDevice(t, f)
	signUpAndSetup(t, f, a, email)
	other, _ := newTestDevice(t, f)
	signInPassword(t, f, other, email)
	dir := makeRepo(t, "first")
	setBackup(t, a, "backup-1", dir, "", "first", 1_000)
	mustOK(t, a.markAccessKeyCleanup("backup-1"))
	var once sync.Once
	a.SetBackupStorage(func(ctx context.Context, set keystore.BackupSettings) (*backend.RcloneBackend, error) {
		once.Do(func() {
			addRepoKey(t, dir, "first", "second")
			mustOK(t, other.storeAccessKey("backup-1", "first", "second"))
		})
		return ownDiskStorage(ctx, set)
	})
	mustOK(t, a.cleanupAccessKey("backup-1"))
	if pw := freshKey(t, a, "backup-1"); pw != "second" || !canOpen(t, dir, pw) {
		t.Fatalf("the account's key %q does not open the repository", pw)
	}
	// The cleanup waits; the next one ends with the account's key alone.
	mustOK(t, a.cleanupAccessKey("backup-1"))
	if canOpen(t, dir, "first") || !canOpen(t, dir, "second") {
		t.Fatal("the next cleanup did not leave the account's key alone")
	}
}
