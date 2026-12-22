package account

import (
	"encoding/json"
	"errors"
	"net/http"
	"strings"
	"sync/atomic"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/keystore"
	"github.com/SyncterOrg/Syncter/go/internal/vault"
)

// refuseKeysWrite fails the bundle write (PUT /accounts/keys) while on is set.
// Reads still reach the server, so the move gets as far as the write.
type refuseKeysWrite struct {
	on atomic.Bool
}

func (r *refuseKeysWrite) RoundTrip(req *http.Request) (*http.Response, error) {
	if r.on.Load() && req.Method == http.MethodPut && strings.HasSuffix(req.URL.Path, "/accounts/keys") {
		return nil, errors.New("bundle write refused by test")
	}
	return http.DefaultTransport.RoundTrip(req)
}

// refuseWritesOn makes s's bundle writes fail until the switch is turned off.
func refuseWritesOn(s *Service) *refuseKeysWrite {
	r := &refuseKeysWrite{}
	s.http = &http.Client{Transport: r, Timeout: clientTimeout}
	r.on.Store(true)
	return r
}

// seedNoAccountKeys stores a backup key, a storage login and backup settings in
// the vault the way a device without an account does.
func seedNoAccountKeys(t *testing.T, v *vault.Vault) {
	t.Helper()
	s := keystore.New(func() *vault.Vault { return v })
	mustOK(t, s.PutPassword("backup-1", "pw-1"))
	mustOK(t, s.PutLogin("token-1", map[string]string{"access_key": "AK-1"}))
	mustOK(t, s.PutSettings("backup-1", keystore.BackupSettings{Name: "Docs", SourceFolders: []string{"/docs"}}))
}

// moveNow runs the move on s as a pass would.
func moveNow(t *testing.T, s *Service) (int, error) {
	t.Helper()
	s.mu.Lock()
	defer s.mu.Unlock()
	st, err := s.requireSession()
	mustOK(t, err)
	return s.moveVaultKeysLocked(st)
}

// vaultOnly is a key store over v alone, as a device without an account uses.
func vaultOnly(v *vault.Vault) *keystore.Store {
	return keystore.New(func() *vault.Vault { return v })
}

func TestSignUpMovesVaultKeysIntoNewBundle(t *testing.T) {
	f := newFakeServer(t)
	const email = "move-new@example.com"
	a, v := newTestDevice(t, f)
	seedNoAccountKeys(t, v)

	signUpAndSetup(t, f, a, email)

	got, err := KeySource(a).Read("", true)
	mustOK(t, err)
	if backupKeyOf(Bundle{BackupKeys: got.BackupKeys}, "backup-1") != "pw-1" {
		t.Fatal("the backup key did not reach the new bundle")
	}
	if _, ok := keystore.Live(got.StorageLogins)["token-1"]; !ok {
		t.Fatal("the storage login did not reach the new bundle")
	}
	var bs keystore.BackupSettings
	raw, ok := keystore.Live(got.BackupSettings)["backup-1"]
	if !ok || json.Unmarshal(raw, &bs) != nil || bs.Name != "Docs" {
		t.Fatalf("the backup settings did not reach the new bundle: %s", raw)
	}
	if bs.OwnerDeviceID != a.keyDeviceID() {
		t.Fatalf("owner = %q, want this device %q", bs.OwnerDeviceID, a.keyDeviceID())
	}
	if n := keystore.Count(keystore.NoAccountKeys(v)); n != 0 {
		t.Fatalf("the vault still holds %d no-account entries after the move", n)
	}
}

func TestSignInMergesVaultKeysIntoExistingBundle(t *testing.T) {
	f := newFakeServer(t)
	const email = "move-merge@example.com"
	a, _ := newTestDevice(t, f)
	signUpAndSetup(t, f, a, email)
	mustOK(t, KeySource(a).Change("", func(k *keystore.Keys) error {
		setKey(k.BackupKeys, "backup-1", "bundle-pw")
		return nil
	}))

	b, bv := newTestDevice(t, f)
	seedNoAccountKeys(t, bv)
	mustOK(t, vaultOnly(bv).PutPassword("backup-2", "pw-2"))

	res := signInPassword(t, f, b, email)
	if res.BackupsMoved != 2 {
		t.Fatalf("BackupsMoved = %d, want 2 (backup-1 and backup-2)", res.BackupsMoved)
	}
	got, err := KeySource(b).Read("", true)
	mustOK(t, err)
	if pw := backupKeyOf(Bundle{BackupKeys: got.BackupKeys}, "backup-1"); pw != "bundle-pw" {
		t.Fatalf("backup-1 = %q, want the bundle's newer entry", pw)
	}
	if pw := backupKeyOf(Bundle{BackupKeys: got.BackupKeys}, "backup-2"); pw != "pw-2" {
		t.Fatalf("backup-2 = %q, want the moved key", pw)
	}
	if n := keystore.Count(keystore.NoAccountKeys(bv)); n != 0 {
		t.Fatalf("the vault still holds %d no-account entries after the move", n)
	}
}

func TestFailedMoveKeepsVaultAndRetryCompletes(t *testing.T) {
	f := newFakeServer(t)
	const email = "move-retry@example.com"
	a, _ := newTestDevice(t, f)
	signUpAndSetup(t, f, a, email)
	b, bv := newTestDevice(t, f)
	signInPassword(t, f, b, email)

	refuse := refuseWritesOn(b)
	mustOK(t, vaultOnly(bv).PutPassword("backup-3", "pw-3"))
	if _, err := moveNow(t, b); err == nil {
		t.Fatal("a move whose bundle write fails must return an error")
	}
	if _, ok := bv.BackupKey("backup-3"); !ok {
		t.Fatal("the vault lost the key after a failed move")
	}

	refuse.on.Store(false)
	if n, err := moveNow(t, b); err != nil || n != 1 {
		t.Fatalf("retry moved %d (err %v), want 1", n, err)
	}
	if _, ok := bv.BackupKey("backup-3"); ok {
		t.Fatal("the vault still holds the key after the retry")
	}
	got, err := KeySource(b).Read("", true)
	mustOK(t, err)
	if pw := backupKeyOf(Bundle{BackupKeys: got.BackupKeys}, "backup-3"); pw != "pw-3" {
		t.Fatalf("backup-3 in the bundle = %q, want pw-3", pw)
	}
}

func TestSignOutRefusedUntilKeysMoveThenLeavesNothingOnDevice(t *testing.T) {
	f := newFakeServer(t)
	const email = "move-out@example.com"
	a, _ := newTestDevice(t, f)
	signUpAndSetup(t, f, a, email)
	b, bv := newTestDevice(t, f)
	signInPassword(t, f, b, email)

	refuse := refuseWritesOn(b)
	mustOK(t, vaultOnly(bv).PutPassword("backup-4", "pw-4"))
	_, err := b.SignOutThisDevice()
	mustErr(t, err, "keys_not_moved")
	if err != nil && strings.Contains(err.Error(), "pw-4") {
		t.Fatal("the refusal names a key")
	}
	if st, _ := b.loadState(); st == nil || st.RefreshToken == "" {
		t.Fatal("a refused sign-out must leave the session in place")
	}

	refuse.on.Store(false)
	serverOut, err := b.SignOutThisDevice()
	mustOK(t, err)
	if !serverOut {
		t.Fatal("the server did not confirm the sign-out")
	}
	for _, key := range []string{settingKey, settingBundleCopy} {
		if _, ok := bv.Setting(key); ok {
			t.Fatalf("setting %q is still on the device after sign-out", key)
		}
	}
	if n := len(bv.BackupKeys()); n != 0 {
		t.Fatalf("%d backup keys left on the device after sign-out", n)
	}
	if n := keystore.Count(keystore.NoAccountKeys(bv)); n != 0 {
		t.Fatalf("%d logins or settings left on the device after sign-out", n)
	}
	if b.bundle != nil {
		t.Fatal("the open bundle is still in memory after sign-out")
	}

	// The keys are still in the account: signing in again brings them back.
	signInPassword(t, f, b, email)
	got, err := KeySource(b).Read("", true)
	mustOK(t, err)
	if pw := backupKeyOf(Bundle{BackupKeys: got.BackupKeys}, "backup-4"); pw != "pw-4" {
		t.Fatalf("backup-4 after sign-in again = %q, want pw-4", pw)
	}
}
