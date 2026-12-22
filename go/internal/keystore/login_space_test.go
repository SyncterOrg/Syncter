package keystore

import (
	"errors"
	"testing"
)

// TestWorkspaceLoginStoredInWorkspaceBundle: a login stored for a workspace sits
// in that workspace's bundle, not the personal one, and reads back from it.
func TestWorkspaceLoginStoredInWorkspaceBundle(t *testing.T) {
	src := newFakeSource("device-a", "ws-1")
	s := newSourceStore(src)
	if err := s.PutLoginIn("tok-team", map[string]string{"type": "s3", "secret_access_key": "k"}, "ws-1"); err != nil {
		t.Fatal(err)
	}
	if _, ok := src.scopes["ws-1"].StorageLogins["tok-team"]; !ok {
		t.Fatal("workspace login not stored in the workspace bundle")
	}
	if _, ok := src.scopes[""].StorageLogins["tok-team"]; ok {
		t.Fatal("workspace login leaked into the personal bundle")
	}
	if space, err := s.LoginSpace("tok-team"); err != nil || space != "ws-1" {
		t.Fatalf("LoginSpace = %q, %v; want ws-1", space, err)
	}
	cfg, err := s.Login("tok-team")
	if err != nil || cfg["type"] != "s3" {
		t.Fatalf("Login = %v, %v", cfg, err)
	}
}

// TestLoginKeepsItsSpace: a login stored in one space cannot be registered again
// in another; a workspace backup cannot use a personal login.
func TestLoginKeepsItsSpace(t *testing.T) {
	src := newFakeSource("device-a", "ws-1")
	s := newSourceStore(src)
	cfg := map[string]string{"type": "local"}
	if err := s.PutLoginIn("tok", cfg, ""); err != nil {
		t.Fatal(err)
	}
	if err := s.PutLoginIn("tok", cfg, "ws-1"); !errors.Is(err, ErrLoginOtherSpace) {
		t.Fatalf("re-register in workspace = %v, want ErrLoginOtherSpace", err)
	}
	err := s.PutSettings("backup", BackupSettings{Name: "b", WorkspaceID: "ws-1", Connection: "tok", Path: "/x"})
	if !errors.Is(err, ErrLoginOtherSpace) {
		t.Fatalf("workspace backup with personal login = %v, want ErrLoginOtherSpace", err)
	}
	if _, ok := src.scopes["ws-1"].BackupSettings["backup"]; ok {
		t.Fatal("refused backup settings were stored")
	}
}

// TestWorkspaceLoginWithoutAccountIsRefused: only the account bundle holds a
// workspace's login, so a vault-only store refuses it.
func TestWorkspaceLoginWithoutAccountIsRefused(t *testing.T) {
	s := NewMemory()
	if err := s.PutLoginIn("tok", map[string]string{"type": "local"}, "ws-1"); !errors.Is(err, ErrNeedsAccount) {
		t.Fatalf("PutLoginIn with a workspace and no account = %v, want ErrNeedsAccount", err)
	}
}

// TestWorkspaceLoginTokenRefreshWritesBack: a refreshed token of a workspace
// login is written to the workspace bundle, and the later expiry is kept.
func TestWorkspaceLoginTokenRefreshWritesBack(t *testing.T) {
	src := newFakeSource("device-a", "ws-1")
	s := newSourceStore(src)
	stored := `{"access_token":"old","expiry":"2030-01-01T00:00:00Z"}`
	if err := s.PutLoginIn("tok", map[string]string{"type": "drive", "token": stored}, "ws-1"); err != nil {
		t.Fatal(err)
	}
	fresh := `{"access_token":"new","expiry":"2031-01-01T00:00:00Z"}`
	got, err := s.RefreshLoginToken("tok", fresh)
	if err != nil || got != fresh {
		t.Fatalf("RefreshLoginToken = %q, %v; want the fresh token", got, err)
	}
	cfg, err := s.Login("tok")
	if err != nil || cfg["token"] != fresh {
		t.Fatalf("login token after refresh = %q, %v", cfg["token"], err)
	}
	if _, ok := src.scopes[""].StorageLogins["tok"]; ok {
		t.Fatal("refreshed workspace login was written to the personal bundle")
	}
}
