package keystore

import (
	"errors"
	"fmt"
	"path/filepath"
	"sync"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/vault"
)

const concurrentPassword = "vault password for tests"

// vaultOnDisk makes a vault and a second handle on it, as the CLI or the
// scheduler has while the app runs.
func vaultOnDisk(t *testing.T) (app, other *Store, reopen func() *Store) {
	t.Helper()
	path := filepath.Join(t.TempDir(), "vault.json")
	v, _, err := vault.Create(path, concurrentPassword, false, vault.TestKDF)
	if err != nil {
		t.Fatal(err)
	}
	open := func() *vault.Vault {
		t.Helper()
		w, err := vault.Open(path)
		if err == nil {
			err = w.Unlock(concurrentPassword)
		}
		if err != nil {
			t.Fatal(err)
		}
		return w
	}
	w := open()
	return New(func() *vault.Vault { return v }), New(func() *vault.Vault { return w }), func() *Store {
		fresh := open()
		return New(func() *vault.Vault { return fresh })
	}
}

// The first write of a handle opened earlier keeps what another one saved.
func TestOlderHandleKeepsWhatAnotherSaved(t *testing.T) {
	app, cli, reopen := vaultOnDisk(t)
	must := func(err error) {
		t.Helper()
		if err != nil {
			t.Fatal(err)
		}
	}
	must(app.PutLogin("from-app", map[string]string{"type": "sftp", "pass": "secret-a"}))
	must(cli.PutLogin("from-cli", map[string]string{"type": "sftp", "pass": "secret-b"}))
	must(app.PutSettings("backup-app", BackupSettings{Name: "App", Path: "/a"}))
	must(cli.PutSettings("backup-cli", BackupSettings{Name: "Cli", Path: "/b"}))
	must(app.SetRecoverySlot("backup-app", "key-a"))
	must(cli.SetRecoverySlot("backup-cli", "key-b"))
	must(app.AddPendingRemovals(PendingRemoval{BackupID: "backup-app", KeyID: "old-a"}))
	must(cli.AddPendingRemovals(PendingRemoval{BackupID: "backup-cli", KeyID: "old-b"}))

	after := reopen()
	for token, pass := range map[string]string{"from-app": "secret-a", "from-cli": "secret-b"} {
		if cfg, err := after.Login(token); err != nil || cfg["pass"] != pass {
			t.Errorf("login %s is gone or changed (%v)", token, err)
		}
	}
	for _, id := range []string{"backup-app", "backup-cli"} {
		if _, ok, err := after.Settings(id); !ok || err != nil {
			t.Errorf("settings of %s are gone (%v)", id, err)
		}
		if _, ok := after.RecoverySlot(id); !ok {
			t.Errorf("recovery key ID of %s is gone", id)
		}
	}
	if n := len(after.PendingRemovals()); n != 2 {
		t.Errorf("%d keys to remove later, want 2", n)
	}
}

// Many calls at once, each on its own store as the engine makes them.
func TestConcurrentLoginsAndSettingsAllLand(t *testing.T) {
	app, cli, reopen := vaultOnDisk(t)
	const n = 24
	var wg sync.WaitGroup
	for i := range n {
		wg.Add(1)
		go func() {
			defer wg.Done()
			s := []*Store{app, cli}[i%2]
			if err := s.PutLogin(fmt.Sprintf("login-%d", i), map[string]string{"type": "sftp"}); err != nil {
				t.Error(err)
			}
			if err := s.PutSettings(fmt.Sprintf("backup-%d", i), BackupSettings{Name: "B"}); err != nil {
				t.Error(err)
			}
		}()
	}
	wg.Wait()
	after := reopen()
	for i := range n {
		if _, err := after.Login(fmt.Sprintf("login-%d", i)); err != nil {
			t.Errorf("login %d: %v", i, err)
		}
		if _, ok, _ := after.Settings(fmt.Sprintf("backup-%d", i)); !ok {
			t.Errorf("settings %d are gone", i)
		}
	}
}

// Removing one storage login keeps the others whole, now and after the next save.
func TestForgetLoginKeepsTheOthersWhole(t *testing.T) {
	s, _, reopen := vaultOnDisk(t)
	for _, id := range []string{"one", "two"} {
		if err := s.PutLogin(id, map[string]string{"type": "sftp", "pass": "secret-" + id}); err != nil {
			t.Fatal(err)
		}
	}
	if err := s.ForgetLogin("one"); err != nil {
		t.Fatal(err)
	}
	if cfg, err := s.Login("two"); err != nil || cfg["pass"] != "secret-two" {
		t.Errorf("login two has %d fields after login one was removed (%v)", len(cfg), err)
	}
	if err := s.PutLogin("three", map[string]string{"type": "sftp", "pass": "secret-three"}); err != nil {
		t.Fatal(err)
	}
	after := reopen()
	if cfg, err := after.Login("two"); err != nil || cfg["pass"] != "secret-two" {
		t.Errorf("login two has %d fields on disk (%v)", len(cfg), err)
	}
	if _, err := after.Login("one"); !errors.Is(err, ErrNoLogin) {
		t.Errorf("the removed login is still there (%v)", err)
	}
}

// between is a source on which another writer changes the bundle after this
// device read it and before it writes.
type between struct {
	*fakeSource
	then func(*fakeSource)
}

func (b *between) Change(scope string, mutate func(*Keys) error) error {
	if then := b.then; then != nil {
		b.then = nil
		then(b.fakeSource)
	}
	return b.fakeSource.Change(scope, mutate)
}

// An edit of a login keeps the sign-in token another device refreshed meanwhile.
func TestUpdateLoginKeepsTokenRefreshedMeanwhile(t *testing.T) {
	src := &between{fakeSource: newFakeSource("device-a")}
	s := newSourceStore(src)
	if err := s.PutLogin("conn", map[string]string{"type": "drive", "token": "old", "path": "/a"}); err != nil {
		t.Fatal(err)
	}
	src.then = func(f *fakeSource) {
		if err := newSourceStore(f).PutLogin("conn", map[string]string{"type": "drive", "token": "new", "path": "/a"}); err != nil {
			t.Fatal(err)
		}
	}
	if err := s.UpdateLogin("conn", map[string]string{"path": "/b"}); err != nil {
		t.Fatal(err)
	}
	cfg, err := s.Login("conn")
	if err != nil || cfg["token"] != "new" || cfg["path"] != "/b" {
		t.Fatalf("token %q path %q (%v), want the refreshed token and the new path", cfg["token"], cfg["path"], err)
	}
}

// The status of a finished run keeps the settings the person saved meanwhile.
func TestRunStatusKeepsSettingsSavedMeanwhile(t *testing.T) {
	src := &between{fakeSource: newFakeSource("device-a")}
	s := newSourceStore(src)
	if err := s.PutSettings("backup", BackupSettings{Name: "Old name"}); err != nil {
		t.Fatal(err)
	}
	src.then = func(f *fakeSource) {
		if err := newSourceStore(f).PutSettings("backup", BackupSettings{Name: "New name"}); err != nil {
			t.Fatal(err)
		}
	}
	if err := s.RecordLastStatus("backup", LastStatus{At: 1, Result: "success"}); err != nil {
		t.Fatal(err)
	}
	set, _, err := s.Settings("backup")
	if err != nil || set.Name != "New name" || set.LastStatus == nil {
		t.Fatalf("name %q, status %v (%v)", set.Name, set.LastStatus, err)
	}
}

// A new key is never made over a stored one, and never while a workspace that may
// hold the backup's key cannot be read.
func TestNewKeyNeverHidesAnExistingOne(t *testing.T) {
	for name, s := range map[string]*Store{"vault": NewMemory(), "account": newSourceStore(newFakeSource("device-a"))} {
		if err := s.PutPassword("backup", "stored"); err != nil {
			t.Fatal(err)
		}
		if err := s.CreatePassword("backup"); !errors.Is(err, ErrKeyExists) {
			t.Errorf("%s: a new key over a stored one gave %v", name, err)
		}
		if pw, err := s.Password("backup"); err != nil || pw != "stored" {
			t.Errorf("%s: the stored key changed (%v)", name, err)
		}
	}

	src := newFakeSource("device-a", "team")
	team := src.scopes["team"]
	delete(src.scopes, "team")
	s := newSourceStore(src)
	if _, err := s.FillBackupPassword(`{"backupId":"backup"}`, true); err == nil || errors.Is(err, ErrNoKey) {
		t.Fatalf("a key was made while the workspace could not be read (%v)", err)
	}
	if s.Has("backup") {
		t.Fatal("a second key was stored")
	}
	src.scopes["team"] = team
	if _, err := s.FillBackupPassword(`{"backupId":"backup"}`, true); err != nil {
		t.Fatal(err)
	}
}
