package keystore

import (
	"encoding/json"
	"path/filepath"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/vault"
)

// TestNoAccountKeysAndDropMoved: the no-account entries are read from the vault
// at time 0, and dropping them after a move leaves the vault with none of them,
// while the recovery state stays.
func TestNoAccountKeysAndDropMoved(t *testing.T) {
	path := filepath.Join(t.TempDir(), "vault.json")
	v, err := vault.CreateWithKey(path, make([]byte, 32), make([]byte, 32), nil)
	if err != nil {
		t.Fatal(err)
	}
	s := New(func() *vault.Vault { return v })
	if err := s.PutPassword("backup-1", "pw-1"); err != nil {
		t.Fatal(err)
	}
	if err := s.PutLogin("token-1", map[string]string{"access_key": "AK"}); err != nil {
		t.Fatal(err)
	}
	if err := s.PutSettings("backup-1", BackupSettings{Name: "Docs", SourceFolders: []string{"/a"}}); err != nil {
		t.Fatal(err)
	}
	if err := s.SetRecoveryPassword("recovery-pw"); err != nil {
		t.Fatal(err)
	}

	moved := NoAccountKeys(v)
	if Count(moved) != 3 {
		t.Fatalf("Count = %d, want 3 (one key, one login, one setting)", Count(moved))
	}
	if moved.BackupKeys["backup-1"].At != 0 || moved.StorageLogins["token-1"].At != 0 {
		t.Fatal("vault entries must carry time 0")
	}
	var pw string
	if err := json.Unmarshal(moved.BackupKeys["backup-1"].Value, &pw); err != nil || pw != "pw-1" {
		t.Fatalf("moved key = %q (%v)", pw, err)
	}

	if err := DropMoved(v, moved); err != nil {
		t.Fatal(err)
	}
	if Count(NoAccountKeys(v)) != 0 {
		t.Fatal("vault still holds entries after DropMoved")
	}
	if _, ok := v.BackupKey("backup-1"); ok {
		t.Fatal("backup key still in vault")
	}
	if pw, ok := s.RecoveryPassword(); !ok || pw != "recovery-pw" {
		t.Fatal("recovery password must stay in the vault after a move")
	}
}
