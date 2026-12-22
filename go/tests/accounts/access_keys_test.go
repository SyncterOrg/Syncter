package accounts

import (
	"context"
	"encoding/json"
	"errors"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/account"
	"github.com/SyncterOrg/Syncter/go/internal/backend"
	"github.com/SyncterOrg/Syncter/go/internal/keystore"
	"github.com/SyncterOrg/Syncter/go/internal/resticops"
	"github.com/SyncterOrg/Syncter/go/internal/vault"
	"github.com/restic/restic/pkg/client_adapter"
)

// akRepo makes a restic repository in a new folder, opened with pw, and returns the folder.
func akRepo(t *testing.T, pw string) string {
	t.Helper()
	dir := t.TempDir()
	be, err := backend.NewRcloneBackend(context.Background(), "local", dir)
	must(t, err)
	_, err = resticops.InitRepository(context.Background(), be, pw)
	must(t, err)
	return dir
}

// akOpens reports whether pw opens the repository in dir.
func akOpens(t *testing.T, dir, pw string) bool {
	t.Helper()
	be, err := backend.NewRcloneBackend(context.Background(), "local", dir)
	must(t, err)
	_, err = resticops.OpenRepository(context.Background(), be, pw, resticops.OpenOptions{})
	return err == nil
}

// akKeyCount is how many password keys the repository in dir holds, read with pw.
func akKeyCount(t *testing.T, dir, pw string) int {
	t.Helper()
	be, err := backend.NewRcloneBackend(context.Background(), "local", dir)
	must(t, err)
	repo, err := resticops.OpenRepository(context.Background(), be, pw, resticops.OpenOptions{})
	must(t, err)
	keys, err := client_adapter.ListRepositoryKeys(context.Background(), repo)
	must(t, err)
	return len(keys)
}

// akStorage opens a repository from the folder in the settings. A backup at a
// storage opens only on a device that holds the login for its connection.
func akStorage(logins map[string]bool) account.BackupStorage {
	return func(ctx context.Context, set keystore.BackupSettings) (*backend.RcloneBackend, error) {
		if set.Connection != "" && !logins[set.Connection] {
			return nil, errors.New("no login for this storage")
		}
		return backend.NewRcloneBackend(ctx, "local", set.Path)
	}
}

// akPutBackup writes a personal backup into d's bundle: its settings and its
// access key, both changed at at (Unix ms).
func akPutBackup(t *testing.T, d device, id string, set keystore.BackupSettings, pw string, at int64) {
	t.Helper()
	must(t, d.svc.UpdateBundle(func(b *account.Bundle) error {
		raw, err := json.Marshal(set)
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

// akWaitPending waits until d's status counts want backups waiting for new keys.
func akWaitPending(t *testing.T, d device, want int) {
	t.Helper()
	deadline := time.Now().Add(2 * time.Minute)
	for {
		if st := status(t, d); st.AccessKeysPending == want {
			return
		}
		if time.Now().After(deadline) {
			t.Fatalf("pending = %d, want %d", status(t, d).AccessKeysPending, want)
		}
		time.Sleep(100 * time.Millisecond)
	}
}

// TestSignOutReplacesKeysAcrossDevicesAgainstRealServer: device A signs out B.
// A replaces the key of a backup at storage, which it holds the login for. The
// backup on C's own disk waits for C. C's pass replaces that key. B's old keys
// open neither repository.
func TestSignOutReplacesKeysAcrossDevicesAgainstRealServer(t *testing.T) {
	root, logs := startServer(t, buildServer(t))
	const email = "access-keys@example.com"

	a := signedUp(t, root, logs, email)
	b := newDevice(t)
	must(t, signInOnErr(t, b, root, email))
	c := newDevice(t)
	must(t, signInOnErr(t, c, root, email))
	aID, bID, cID := status(t, a).DeviceID, status(t, b).DeviceID, status(t, c).DeviceID

	a.svc.SetBackupStorage(akStorage(map[string]bool{"tok-store": true}))
	c.svc.SetBackupStorage(akStorage(nil))

	storeDir := akRepo(t, "old-store")
	diskDir := akRepo(t, "old-disk")
	const old = int64(1_000)
	akPutBackup(t, a, "backup-store", keystore.BackupSettings{
		Name: "Store", OwnerDeviceID: aID, Connection: "tok-store", StorageType: "webdav", Path: storeDir,
		SourceFolders: []string{}, ExcludeRules: []string{},
	}, "old-store", old)
	akPutBackup(t, a, "backup-disk", keystore.BackupSettings{
		Name: "Disk", OwnerDeviceID: cID, StorageType: "local", Path: diskDir,
		SourceFolders: []string{}, ExcludeRules: []string{},
	}, "old-disk", old)

	_, err := a.svc.SignOutDevice(bID)
	must(t, err)
	akWaitPending(t, a, 1)

	storeKey := freshAccessKey(t, a, "backup-store")
	if storeKey == "old-store" || !akOpens(t, storeDir, storeKey) || akOpens(t, storeDir, "old-store") {
		t.Fatal("A did not replace the key of the backup at storage")
	}
	if akKeyCount(t, storeDir, storeKey) != 1 {
		t.Fatal("the backup at storage keeps more than one password key")
	}
	if !akOpens(t, diskDir, "old-disk") || akKeyCount(t, diskDir, "old-disk") != 1 {
		t.Fatal("A touched the backup on C's own disk")
	}

	// C is still signed in and reaches its own disk, so its pass replaces that key.
	_, err = c.svc.Pass()
	must(t, err)
	akWaitPending(t, c, 0)
	diskKey := freshAccessKey(t, c, "backup-disk")
	if diskKey == "old-disk" || !akOpens(t, diskDir, diskKey) || akOpens(t, diskDir, "old-disk") {
		t.Fatal("C did not replace the key of its own-disk backup")
	}
	if akKeyCount(t, diskDir, diskKey) != 1 {
		t.Fatal("the own-disk backup keeps more than one password key")
	}
	if akOpens(t, storeDir, "old-store") || akOpens(t, diskDir, "old-disk") {
		t.Fatal("the signed-out device's old keys still open a backup")
	}
}

// TestCachedKeyFailsThenFreshKeyWorksAgainstRealServer: device B keeps a copy of
// the bundle, as a device does between reads. A signs out C, and A replaces the
// backup's key. B's copy still answers with the old key; a fresh read returns the
// new key, which opens the repository. This is the step a run takes after a wrong key.
func TestCachedKeyFailsThenFreshKeyWorksAgainstRealServer(t *testing.T) {
	root, logs := startServer(t, buildServer(t))
	const email = "access-keys-cache@example.com"

	a := signedUp(t, root, logs, email)
	b := newDevice(t)
	must(t, signInOnErr(t, b, root, email))
	c := newDevice(t)
	must(t, signInOnErr(t, c, root, email))
	aID := status(t, a).DeviceID
	cID := status(t, c).DeviceID

	a.svc.SetBackupStorage(akStorage(map[string]bool{}))
	dir := akRepo(t, "old-key")
	akPutBackup(t, a, "backup-1", keystore.BackupSettings{
		Name: "Docs", OwnerDeviceID: aID, StorageType: "local", Path: dir,
		SourceFolders: []string{}, ExcludeRules: []string{},
	}, "old-key", 1_000)

	// B reads the bundle now, which keeps a copy on B.
	bKeys := keystore.NewWithSource(func() *vault.Vault { return b.v }, account.KeySource(b.svc))
	if pw, err := bKeys.Password("backup-1"); err != nil || pw != "old-key" {
		t.Fatalf("B's first read = %v", err)
	}

	_, err := a.svc.SignOutDevice(cID)
	must(t, err)
	akWaitPending(t, a, 0)

	cached, err := bKeys.Password("backup-1")
	if err != nil || cached != "old-key" {
		t.Fatalf("B's cached read failed or changed: %v", err)
	}
	fresh, err := bKeys.PasswordFresh("backup-1")
	if err != nil || fresh == "old-key" || !akOpens(t, dir, fresh) {
		t.Fatalf("B's fresh read failed or no key opens the repository: %v", err)
	}
}

// TestBackupRunningDuringChangeWaitsForNextPassAgainstRealServer: a backup holds
// the repository while the pass runs. The pass skips it, and the next pass,
// after the backup finished, replaces its key. The backup then opens with the new key.
func TestBackupRunningDuringChangeWaitsForNextPassAgainstRealServer(t *testing.T) {
	root, logs := startServer(t, buildServer(t))
	const email = "access-keys-run@example.com"

	a := signedUp(t, root, logs, email)
	c := newDevice(t)
	must(t, signInOnErr(t, c, root, email))
	aID := status(t, a).DeviceID
	cID := status(t, c).DeviceID
	a.svc.SetBackupStorage(akStorage(map[string]bool{}))

	dir := akRepo(t, "old-key")
	akPutBackup(t, a, "backup-1", keystore.BackupSettings{
		Name: "Docs", OwnerDeviceID: aID, StorageType: "local", Path: dir,
		SourceFolders: []string{}, ExcludeRules: []string{},
	}, "old-key", 1_000)

	be, err := backend.NewRcloneBackend(context.Background(), "local", dir)
	must(t, err)
	running, err := resticops.OpenRepository(context.Background(), be, "old-key", resticops.OpenOptions{})
	must(t, err)
	unlock, _, err := resticops.LockForBackup(context.Background(), running)
	must(t, err)

	_, err = a.svc.SignOutDevice(cID)
	must(t, err)
	akWaitPass(t, a)
	if pw := freshAccessKey(t, a, "backup-1"); pw != "old-key" {
		t.Fatal("the key changed while a backup held the repository")
	}
	if st := status(t, a); st.AccessKeysPending != 1 {
		t.Fatalf("pending = %d while the backup runs, want 1", st.AccessKeysPending)
	}
	unlock()

	akWaitPass(t, a)
	pw := freshAccessKey(t, a, "backup-1")
	if pw == "old-key" || !akOpens(t, dir, pw) || akOpens(t, dir, "old-key") {
		t.Fatal("the backup's key was not replaced after the backup finished")
	}
}

// akWaitPass runs passes until one is not skipped, so a pass that is already
// running has finished first.
func akWaitPass(t *testing.T, d device) {
	t.Helper()
	deadline := time.Now().Add(2 * time.Minute)
	for {
		res, err := d.svc.Pass()
		must(t, err)
		if !res.Skipped {
			return
		}
		if time.Now().After(deadline) {
			t.Fatal("a pass stayed busy")
		}
		time.Sleep(100 * time.Millisecond)
	}
}

// signInOnErr signs d in to the account with the account password.
func signInOnErr(t *testing.T, d device, root, email string) error {
	t.Helper()
	_, err := d.svc.SignIn(account.SignInInput{
		Email: email, Password: accountPassword, DeviceName: "Access keys test", Platform: "linux", ServerURL: root,
	})
	return err
}

// freshAccessKey reads backup id's access key from d's bundle on the server.
func freshAccessKey(t *testing.T, d device, id string) string {
	t.Helper()
	b, err := d.svc.Bundle()
	must(t, err)
	raw, ok := keystore.Live(b.BackupKeys)[id]
	if !ok {
		return ""
	}
	var pw string
	must(t, json.Unmarshal(raw, &pw))
	return pw
}

// TestDevicesRacingAgainstRealServerEndWithOneKey: two devices run their passes at
// the same time on one backup. Whichever gets the repository lock replaces the key;
// the other finds it replaced or skips the backup. The repository ends with one key,
// the one the account holds.
func TestDevicesRacingAgainstRealServerEndWithOneKey(t *testing.T) {
	root, logs := startServer(t, buildServer(t))
	const email = "access-keys-race@example.com"

	a := signedUp(t, root, logs, email)
	b := newDevice(t)
	must(t, signInOnErr(t, b, root, email))
	aID := status(t, a).DeviceID
	a.svc.SetBackupStorage(akStorage(map[string]bool{}))
	b.svc.SetBackupStorage(akStorage(map[string]bool{}))

	dir := akRepo(t, "old-key")
	akPutBackup(t, a, "backup-1", keystore.BackupSettings{
		Name: "Docs", OwnerDeviceID: aID, StorageType: "local", Path: dir,
		SourceFolders: []string{}, ExcludeRules: []string{},
	}, "old-key", 1_000)
	c := newDevice(t)
	must(t, signInOnErr(t, c, root, email))
	_, err := a.svc.SignOutDevice(status(t, c).DeviceID)
	must(t, err)

	for round := 0; round < 2; round++ {
		errs := make(chan error, 2)
		for _, d := range []device{a, b} {
			go func() {
				_, err := d.svc.Pass()
				errs <- err
			}()
		}
		for i := 0; i < 2; i++ {
			must(t, <-errs)
		}
	}
	akWaitPass(t, a)
	pw := freshAccessKey(t, a, "backup-1")
	if pw == "old-key" || !akOpens(t, dir, pw) || akOpens(t, dir, "old-key") {
		t.Fatal("the account's key does not open the repository alone")
	}
	if n := akKeyCount(t, dir, pw); n != 1 {
		t.Fatalf("repository holds %d password keys, want 1", n)
	}
}
