package vault

import (
	"encoding/json"
	"errors"
	"os"
	"testing"
)

func wantVaultCode(t *testing.T, err error, code string) {
	t.Helper()
	var ve *Error
	if !errors.As(err, &ve) || ve.Code != code {
		t.Fatalf("error = %v, want %s", err, code)
	}
}

func TestRoundTrip(t *testing.T) {
	v, path := newTestVault(t)
	if !v.Unlocked() {
		t.Fatal("vault should be unlocked after create")
	}
	if v.record.Generation != 1 {
		t.Fatalf("generation after create = %d; want 1", v.record.Generation)
	}
	if err := v.SetBackupKey("repo-1", "secret-1"); err != nil {
		t.Fatalf("SetBackupKey: %v", err)
	}
	if err := v.SetSetting("theme", "dark"); err != nil {
		t.Fatalf("SetSetting: %v", err)
	}

	v2 := reopen(t, path)
	if v2.record.Generation != 3 {
		t.Fatalf("generation on disk = %d; want 3", v2.record.Generation)
	}
	if got, ok := v2.BackupKey("repo-1"); !ok || got != "secret-1" {
		t.Fatalf("BackupKey(repo-1) = %q, %v; want secret-1", got, ok)
	}
	if got, ok := v2.Setting("theme"); !ok || got != "dark" {
		t.Fatalf("Setting(theme) = %v, %v; want dark", got, ok)
	}
	if _, err := os.Stat(path + ".lock"); err != nil {
		t.Fatalf("lock file after write: %v", err)
	}
}

func TestRebaseAcrossHandles(t *testing.T) {
	_, path := newTestVault(t)
	a, b := reopen(t, path), reopen(t, path)
	if err := a.SetBackupKey("r1", "k1"); err != nil {
		t.Fatalf("A.SetBackupKey: %v", err)
	}
	if err := b.SetBackupKey("r2", "k2"); err != nil {
		t.Fatalf("B.SetBackupKey: %v", err)
	}
	c := reopen(t, path)
	if c.record.Generation != 3 {
		t.Fatalf("generation on disk = %d; want 3", c.record.Generation)
	}
	if got, ok := c.BackupKey("r1"); !ok || got != "k1" {
		t.Fatalf("BackupKey(r1) = %q, %v; want k1", got, ok)
	}
	if got, ok := c.BackupKey("r2"); !ok || got != "k2" {
		t.Fatalf("BackupKey(r2) = %q, %v; want k2", got, ok)
	}
}

func TestReplacedVaultConflict(t *testing.T) {
	_, path := newTestVault(t)
	b := reopen(t, path)

	// The replacement starts at generation 1 like the original: the data
	// envelope nonce, not the generation, tells them apart.
	if err := os.Remove(path); err != nil {
		t.Fatalf("remove vault: %v", err)
	}
	_ = os.Remove(path + ".bak")
	if _, err := CreateWithKey(path, testRecovery, testKey, nil); err != nil {
		t.Fatalf("create replacement: %v", err)
	}

	wantVaultCode(t, b.SetBackupKey("repo-2", "secret-2"), "vault_conflict")
}

func TestRefreshSeesOtherHandlesWrites(t *testing.T) {
	a, path := newTestVault(t)
	b := reopen(t, path)
	if err := a.SetBackupKey("repo-1", "secret-1"); err != nil {
		t.Fatalf("SetBackupKey: %v", err)
	}
	if _, ok := b.BackupKey("repo-1"); ok {
		t.Fatal("B sees the key before Refresh")
	}
	if err := b.Refresh(); err != nil {
		t.Fatalf("Refresh: %v", err)
	}
	if got, ok := b.BackupKey("repo-1"); !ok || got != "secret-1" {
		t.Fatalf("after Refresh BackupKey = %q, %v", got, ok)
	}
}

func TestUnlockWithKeyRefusesOtherKeys(t *testing.T) {
	v, path := newTestVault(t)
	wrong := v.KeyCopy()
	wrong[0] ^= 0xff
	_, err := UnlockWithKey(path, wrong)
	wantVaultCode(t, err, "vault_bad_credentials")
	if _, err := UnlockWithKey(path, testKey[:16]); err == nil {
		t.Fatal("short key unlocked the vault")
	}
	v.Lock()
	if v.Unlocked() || v.KeyCopy() != nil {
		t.Fatal("Lock kept the key in memory")
	}
}

// A vault file of a newer version is a good vault: this build neither opens it, nor
// answers with the older backup copy beside it, nor writes over it.
func TestNewerVaultIsRefusedAndLeftAlone(t *testing.T) {
	v, path := newTestVault(t)
	if err := v.SetBackupKey("repo-1", "secret-1"); err != nil {
		t.Fatal(err)
	}
	newer, err := json.Marshal(map[string]any{"version": recordVersion + 1, "generation": "a new type"})
	if err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, newer, 0600); err != nil {
		t.Fatal(err)
	}

	_, err = UnlockWithKey(path, testKey)
	wantVaultCode(t, err, "vault_newer_version")
	_, err = ReopenWithRecovery(path, testRecovery, testKey)
	wantVaultCode(t, err, "vault_newer_version")
	wantVaultCode(t, v.SetBackupKey("repo-2", "secret-2"), "vault_newer_version")
	wantVaultCode(t, v.RekeyEdit(testKey, testRecovery, nil), "vault_newer_version")
	if got, err := os.ReadFile(path); err != nil || string(got) != string(newer) {
		t.Fatalf("the newer vault file changed: %v", err)
	}
}

func TestRecordWithoutAVersionIsDamaged(t *testing.T) {
	_, err := DecodeRecord([]byte(`{"generation":1}`))
	wantVaultCode(t, err, "vault_corrupt")
}
