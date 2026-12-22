package keystore

import (
	"errors"
	"testing"
)

// TestForgetLoginRemovesUnusedLogin checks that a login no backup uses is removed.
func TestForgetLoginRemovesUnusedLogin(t *testing.T) {
	s := NewMemory()
	if err := s.PutLogin("conn-free", map[string]string{"type": "sftp", "host": "a.example.invalid"}); err != nil {
		t.Fatal(err)
	}
	if err := s.ForgetLogin("conn-free"); err != nil {
		t.Fatal(err)
	}
	if _, err := s.Login("conn-free"); !errors.Is(err, ErrNoLogin) {
		t.Fatalf("login after forget = %v, want ErrNoLogin", err)
	}
	if err := s.ForgetLogin("conn-free"); err != nil {
		t.Fatalf("forget of a gone login = %v, want nil", err)
	}
}

// TestForgetLoginKeepsLoginInUse checks that a login a backup uses is kept.
func TestForgetLoginKeepsLoginInUse(t *testing.T) {
	s := NewMemory()
	if err := s.PutLogin("conn-used", map[string]string{"type": "sftp", "host": "a.example.invalid"}); err != nil {
		t.Fatal(err)
	}
	if err := s.PutSettings("repo-used", BackupSettings{Name: "Docs", Connection: "conn-used"}); err != nil {
		t.Fatal(err)
	}
	if err := s.ForgetLogin("conn-used"); !errors.Is(err, ErrLoginInUse) {
		t.Fatalf("forget of a used login = %v, want ErrLoginInUse", err)
	}
	if _, err := s.Login("conn-used"); err != nil {
		t.Fatalf("used login was removed: %v", err)
	}
}
