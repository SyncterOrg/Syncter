package keystore

import (
	"encoding/json"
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

// A workspace's login reaches every member's device, and any member who may add storage
// writes it. It may not run a program there or use the device's own files and sign-ins.
func TestWorkspaceLoginRules(t *testing.T) {
	inline := `:webdav,url="http://127.0.0.1:1/",bearer_token_command="touch x"`
	refused := map[string]map[string]string{
		"program for SFTP":    {"type": "sftp", "host": "h", "ssh": "touch x"},
		"program for a token": {"type": "webdav", "url": "http://h", "bearer_token_command": "touch x"},
		"name with settings":  {"type": "webdav", "url": "http://h", LoginRemoteName: inline},
		"name of this disk":   {"type": "webdav", "url": "http://h", LoginRemoteName: "Local"},
		"wrapper":             {"type": "alias", "remote": inline + ":x"},
		"this disk":           {"type": "local"},
		"rclone setting":      {"type": "s3", "override.metadata_mapper": "touch x"},
		"sign-in of the disk": {"type": "s3", "env_auth": "true"},
		"file of the disk":    {"type": "s3", "shared_credentials_file": `\\host\share\x`},
		"sign-in of Windows":  {"type": "smb", "host": "h", "use_kerberos": "true"},
		"key on a server":     {"type": "sftp", "host": "h", "key_file": `\\host\share\x`},
		"mixed slashes":       {"type": "sftp", "host": "h", "pubkey_file": `/\host/share/x`},
		"device path":         {"type": "sftp", "host": "h", "known_hosts_file": `\??\UNC\host\share\x`},
		"variable in a path":  {"type": "sftp", "host": "h", "key_file": "/keys/${AWS_SECRET_ACCESS_KEY}"},
		"local socket":        {"type": "webdav", "url": "http://h", "unix_socket": "/var/run/x.sock"},
	}
	allowed := map[string]map[string]string{
		"S3":      {"type": "s3", "endpoint": "https://h", "secret_access_key": "k", LoginRemoteName: "s3_1a2b"},
		"SFTP":    {"type": "sftp", "host": "h", "key_file": "/keys/id", "server_command": "sudo sftp-server", LoginRemoteName: "Büro NAS-2"},
		"Windows": {"type": "sftp", "host": "h", "key_file": `C:\keys\id`, "known_hosts_file": "~/.ssh/known_hosts"},
		"own app": {"ownApp": "true", "client_id": "id", "client_secret": "s"},
	}
	src := newFakeSource("device-a", "ws-1")
	s := newSourceStore(src)
	var wrong *WorkspaceLoginError
	for name, cfg := range refused {
		if err := s.PutLoginIn(name, cfg, "ws-1"); !errors.As(err, &wrong) {
			t.Errorf("%s: saving = %v, want a refusal", name, err)
		}
		// Another member's client may have written it anyway.
		raw, err := json.Marshal(cfg)
		if err != nil {
			t.Fatal(err)
		}
		src.scopes["ws-1"].StorageLogins.Put(name, raw, 1)
		if got, err := s.Login(name); !errors.As(err, &wrong) {
			t.Errorf("%s: reading = %v, %v, want a refusal", name, got, err)
		}
		if err := s.ForgetLogin(name); err != nil {
			t.Errorf("%s: it cannot be removed: %v", name, err)
		}
		// A person's own login is their own choice.
		if err := s.PutLoginIn("own "+name, cfg, ""); err != nil {
			t.Errorf("%s: personal login refused: %v", name, err)
		} else if _, err := s.Login("own " + name); err != nil {
			t.Errorf("%s: personal login not read: %v", name, err)
		}
	}
	for name, cfg := range allowed {
		if err := s.PutLoginIn(name, cfg, "ws-1"); err != nil {
			t.Errorf("%s: saving = %v", name, err)
		}
		if _, err := s.Login(name); err != nil {
			t.Errorf("%s: reading = %v", name, err)
		}
	}
	if err := s.UpdateLogin("SFTP", map[string]string{"ssh": "touch x"}); !errors.As(err, &wrong) {
		t.Errorf("a change that adds a program = %v, want a refusal", err)
	}
}
