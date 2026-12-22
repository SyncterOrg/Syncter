package account

import (
	"errors"
	"os"
	"reflect"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/keystore"
	"github.com/SyncterOrg/Syncter/go/internal/vault"
)

// keyReadCount returns how many bundle reads the fake server has answered.
func keyReadCount(f *fakeServer) int {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.keyReads
}

// setCopyAge sets when the device's bundle copy was last confirmed.
func setCopyAge(t *testing.T, s *Service, at time.Time) {
	t.Helper()
	cp, err := s.copyLoad()
	mustOK(t, err)
	if cp == nil {
		t.Fatal("no bundle copy to age")
	}
	cp.FetchedAt = at.UnixMilli()
	setCopy(t, s, cp)
}

// setCopy replaces the device's bundle copy. nil removes it.
func setCopy(t *testing.T, s *Service, cp *bundleCopy) {
	t.Helper()
	v, err := s.openedVault()
	mustOK(t, err)
	mustOK(t, v.EditData(func(d *vault.Data) error {
		if cp == nil {
			delete(d.Settings, settingBundleCopy)
			return nil
		}
		return putCopy(d, *cp)
	}))
}

func TestFreshCopyAnswersKeyReadsWithoutServer(t *testing.T) {
	f := newFakeServer(t)
	a, _ := newTestDevice(t, f)
	signUpAndSetup(t, f, a, "fresh-copy@example.com")
	ka := KeySource(a)
	mustOK(t, ka.Change("", func(k *keystore.Keys) error {
		setKey(k.BackupKeys, "backup-1", "k1")
		return nil
	}))

	before := keyReadCount(f)
	for i := 0; i < 5; i++ {
		got, err := ka.Read("", false)
		mustOK(t, err)
		if !got.Cached || len(liveIDs(got)) != 1 {
			t.Fatalf("read %d = cached %v ids %v, want the copy with backup-1", i, got.Cached, liveIDs(got))
		}
	}
	if n := keyReadCount(f) - before; n != 0 {
		t.Fatalf("five reads from a fresh copy made %d server reads, want 0", n)
	}
}

func TestStaleCopyReadsServerOnce(t *testing.T) {
	f := newFakeServer(t)
	a, _ := newTestDevice(t, f)
	signUpAndSetup(t, f, a, "stale-copy@example.com")
	ka := KeySource(a)
	mustOK(t, ka.Change("", func(k *keystore.Keys) error {
		setKey(k.BackupKeys, "backup-1", "k1")
		return nil
	}))
	setCopyAge(t, a, time.Now().Add(-bundleCopyMaxAge-time.Minute))

	before := keyReadCount(f)
	got, err := ka.Read("", false)
	mustOK(t, err)
	if got.Cached {
		t.Fatal("a stale copy answered the read")
	}
	if n := keyReadCount(f) - before; n != 1 {
		t.Fatalf("stale copy read made %d server reads, want 1", n)
	}
	// The server answer refreshed the copy, so the next read is local again.
	again, err := ka.Read("", false)
	mustOK(t, err)
	if !again.Cached {
		t.Fatal("the copy was not refreshed by the server read")
	}
}

func TestMissingKeyInFreshCopyReadsServerOnce(t *testing.T) {
	f := newFakeServer(t)
	const email = "miss@example.com"
	a, va := newTestDevice(t, f)
	signUpAndSetup(t, f, a, email)
	b, _ := newTestDevice(t, f)
	signInPassword(t, f, b, email)
	mustOK(t, KeySource(b).Change("", func(k *keystore.Keys) error {
		setKey(k.BackupKeys, "backup-2", "k2")
		return nil
	}))
	store := keystore.NewWithSource(func() *vault.Vault { return va }, KeySource(a))

	// A's copy is fresh and does not have backup-2 yet: one server read finds it.
	before := keyReadCount(f)
	pw, err := store.Password("backup-2")
	mustOK(t, err)
	if pw != "k2" {
		t.Fatalf("password for backup-2 = %q, want k2", pw)
	}
	if n := keyReadCount(f) - before; n != 1 {
		t.Fatalf("lookup of a key added elsewhere made %d server reads, want 1", n)
	}

	// A key nobody has: the lookup reads the server once, then reports not found.
	before = keyReadCount(f)
	_, err = store.Password("backup-missing")
	if !errors.Is(err, keystore.ErrNoKey) {
		t.Fatalf("missing key error = %v, want ErrNoKey", err)
	}
	if n := keyReadCount(f) - before; n != 1 {
		t.Fatalf("lookup of a missing key made %d server reads, want 1", n)
	}
}

// A vault file that cannot be read for a moment does not make this a device without
// an account: a key asked for then is an error, never "there is none", and no new key
// lands in the vault beside the account's keys.
func TestUnreadableVaultIsNotADeviceWithoutAccount(t *testing.T) {
	f := newFakeServer(t)
	a, va := newTestDevice(t, f)
	signUpAndSetup(t, f, a, "unreadable@example.com")
	store := keystore.NewWithSource(func() *vault.Vault { return va }, KeySource(a))
	mustOK(t, store.PutLogin("pair", map[string]string{"password": "first"}))

	// A folder at the path stands for a file that another program holds.
	held := va.Path + ".held"
	mustOK(t, os.Rename(va.Path, held))
	mustOK(t, os.Mkdir(va.Path, 0o700))
	if _, err := store.Login("pair"); err == nil || errors.Is(err, keystore.ErrNoLogin) {
		t.Fatalf("login error = %v, want the vault's read error", err)
	}
	mustOK(t, os.Remove(va.Path))
	mustOK(t, os.Rename(held, va.Path))

	cfg, err := store.Login("pair")
	mustOK(t, err)
	if cfg["password"] != "first" {
		t.Fatalf("password = %q, want first", cfg["password"])
	}
}

func TestDeviceNamesComeFromServerThenFromCopyOffline(t *testing.T) {
	f := newFakeServer(t)
	const email = "device-names@example.com"
	a, _ := newTestDevice(t, f)
	signUpAndSetup(t, f, a, email)
	b, _ := newTestDevice(t, f)
	signInPassword(t, f, b, email)

	online := b.DeviceNames()
	if len(online) != 2 {
		t.Fatalf("device names online = %v, want the two devices", online)
	}
	goOffline(b)
	offline := b.DeviceNames()
	if !reflect.DeepEqual(online, offline) {
		t.Fatalf("device names offline = %v, want the last names %v", offline, online)
	}
}
