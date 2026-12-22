package vault

import (
	"bytes"
	"path/filepath"
	"testing"
)

func TestPasswordlessRoundTripAndReopen(t *testing.T) {
	path := filepath.Join(t.TempDir(), "vault.json")
	key := bytes.Repeat([]byte{1}, 32)
	kek := bytes.Repeat([]byte{2}, 32)
	v, err := CreateWithKey(path, key, kek, nil)
	if err != nil {
		t.Fatal(err)
	}
	if err := v.SetBackupKey("repo-a", "secret-a"); err != nil {
		t.Fatal(err)
	}

	reopened, err := UnlockWithKey(path, key)
	if err != nil {
		t.Fatalf("unlock with device key: %v", err)
	}
	if got, _ := reopened.BackupKey("repo-a"); got != "secret-a" {
		t.Fatalf("backup key = %q", got)
	}

	newKey := bytes.Repeat([]byte{3}, 32)
	moved, err := ReopenWithDeviceRecovery(path, kek, newKey)
	if err != nil {
		t.Fatalf("reopen with recovery: %v", err)
	}
	if got, _ := moved.BackupKey("repo-a"); got != "secret-a" {
		t.Fatalf("after reopen backup key = %q", got)
	}
	if _, err := UnlockWithKey(path, key); err == nil {
		t.Fatal("old device key still opens the vault after reopen")
	}
	if _, err := UnlockWithKey(path, newKey); err != nil {
		t.Fatalf("new device key: %v", err)
	}
	if _, err := ReopenWithDeviceRecovery(path, bytes.Repeat([]byte{9}, 32), newKey); err == nil {
		t.Fatal("wrong recovery KEK opened the vault")
	}
}

func TestPasswordVaultConvertsToPasswordless(t *testing.T) {
	path := filepath.Join(t.TempDir(), "vault.json")
	v, _, err := Create(path, "a very long password", false, TestKDF)
	if err != nil {
		t.Fatal(err)
	}
	if err := v.SetBackupKey("repo-a", "secret-a"); err != nil {
		t.Fatal(err)
	}
	v.Lock()
	opened, err := Open(path)
	if err != nil {
		t.Fatal(err)
	}
	if err := opened.Unlock("a very long password"); err != nil {
		t.Fatal(err)
	}
	key := bytes.Repeat([]byte{4}, 32)
	kek := bytes.Repeat([]byte{5}, 32)
	if err := opened.Rekey(key, kek); err != nil {
		t.Fatal(err)
	}
	rec, err := Load(path)
	if err != nil {
		t.Fatal(err)
	}
	if !rec.Passwordless || rec.PasswordEnvelope.CipherText != "" || rec.DeviceRecovery == nil {
		t.Fatalf("conversion left a password slot or no recovery slot: %+v", rec.Passwordless)
	}
	again, err := UnlockWithKey(path, key)
	if err != nil {
		t.Fatal(err)
	}
	if got, _ := again.BackupKey("repo-a"); got != "secret-a" {
		t.Fatalf("backup key after conversion = %q", got)
	}
}
