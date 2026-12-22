package keystore

import (
	"bytes"
	"path/filepath"
	"strings"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/vault"
)

func openTestStore(t *testing.T) (*Store, *vault.Vault) {
	t.Helper()
	path := filepath.Join(t.TempDir(), "vault.json")
	v, err := vault.CreateWithKey(path, bytes.Repeat([]byte{7}, 32), bytes.Repeat([]byte{8}, 32), nil)
	if err != nil {
		t.Fatal(err)
	}
	return New(func() *vault.Vault { return v }), v
}

func TestStoreBackupKeyRoundTrip(t *testing.T) {
	s, _ := openTestStore(t)
	if s.Has("repo-1") {
		t.Fatal("key present before it was stored")
	}
	if err := s.CreatePassword("repo-1"); err != nil {
		t.Fatal(err)
	}
	created, err := s.Password("repo-1")
	if err != nil || len(created) < 32 {
		t.Fatalf("created key = %q, %v", created, err)
	}
	if err := s.PutPassword("repo-2", "typed-password"); err != nil {
		t.Fatal(err)
	}
	if got, _ := s.Password("repo-2"); got != "typed-password" {
		t.Fatalf("connected key = %q", got)
	}
	if err := s.Remove("repo-2"); err != nil || s.Has("repo-2") {
		t.Fatalf("remove failed: %v", err)
	}
	if err := s.PutPassword("repo-3", "  "); err == nil {
		t.Fatal("blank password accepted")
	}
}

func TestStoreLoginRoundTrip(t *testing.T) {
	s, _ := openTestStore(t)
	cfg := map[string]string{"type": "s3", "secret_access_key": "hidden"}
	if err := s.PutLogin("conn-1", cfg); err != nil {
		t.Fatal(err)
	}
	got, err := s.Login("conn-1")
	if err != nil || got["secret_access_key"] != "hidden" || got["type"] != "s3" {
		t.Fatalf("login = %v, %v", got, err)
	}
	if _, err := s.Login("missing"); err == nil {
		t.Fatal("missing login returned")
	}
}

func TestNoOpenVault(t *testing.T) {
	s := New(func() *vault.Vault { return nil })
	if _, err := s.Password("repo-1"); err != ErrNoVault {
		t.Fatalf("err = %v, want ErrNoVault", err)
	}
	if err := s.CreatePassword("repo-1"); err != ErrNoVault {
		t.Fatalf("create err = %v", err)
	}
}

func TestRecoveryKeyFormatAndParse(t *testing.T) {
	display, normalized, err := NewRecoveryKey()
	if err != nil {
		t.Fatal(err)
	}
	groups := strings.Split(display, "-")
	if len(groups) != 8 {
		t.Fatalf("groups = %d", len(groups))
	}
	for _, g := range groups {
		if len(g) != 4 {
			t.Fatalf("group %q", g)
		}
	}
	back, err := ParseRecoveryKey(strings.ToLower(display))
	if err != nil || !bytes.Equal(back, normalized) {
		t.Fatalf("parse of display form failed: %v", err)
	}
	if _, err := ParseRecoveryKey(strings.Repeat("0", 32)); err == nil {
		t.Fatal("look-alike 0 accepted")
	}
	if _, err := ParseRecoveryKey("ABCD"); err == nil {
		t.Fatal("short key accepted")
	}
	if !bytes.Equal(RecoveryKEK(normalized), RecoveryKEK(normalized)) {
		t.Fatal("KEK not deterministic")
	}
	if RecoveryBackupPassword(normalized) == string(RecoveryKEK(normalized)) {
		t.Fatal("labels must derive different values")
	}
}
