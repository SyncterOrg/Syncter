package vault

import (
	"bytes"
	"path/filepath"
	"testing"
)

func TestRoundTripAndReopenWithTheRecoveryKey(t *testing.T) {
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
	moved, err := ReopenWithRecovery(path, kek, newKey)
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
	if _, err := ReopenWithRecovery(path, bytes.Repeat([]byte{9}, 32), newKey); err == nil {
		t.Fatal("wrong recovery KEK opened the vault")
	}
}
