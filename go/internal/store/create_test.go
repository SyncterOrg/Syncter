package store

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// newCreatedDB builds a fresh database via Create and opens it.
func newCreatedDB(t *testing.T, serverURL string) (string, *Store) {
	t.Helper()
	path := filepath.Join(t.TempDir(), "syncter.sqlite")
	if err := Create(path, serverURL); err != nil {
		t.Fatalf("Create(%q): %v", path, err)
	}
	s, err := Open(path)
	if err != nil {
		t.Fatalf("Open(%q): %v", path, err)
	}
	t.Cleanup(func() { s.Close() })
	return path, s
}

func TestCreateFresh(t *testing.T) {
	_, s := newCreatedDB(t, "")

	if s.ReadOnly {
		t.Error("ReadOnly = true, want false")
	}
	var version int
	if err := s.db.QueryRow(`PRAGMA user_version`).Scan(&version); err != nil {
		t.Fatalf("read user_version: %v", err)
	}
	if version != SupportedSchemaVersion {
		t.Errorf("user_version = %d, want %d", version, SupportedSchemaVersion)
	}
	url, err := s.ServerURL()
	if err != nil {
		t.Fatalf("ServerURL: %v", err)
	}
	if url != DefaultServerURL {
		t.Errorf("ServerURL = %q, want %q", url, DefaultServerURL)
	}
	// The full schema exists: preferences read must succeed.
	if _, err := s.Preferences(); err != nil {
		t.Errorf("Preferences on fresh DB: %v", err)
	}
}

// The app and the engine must agree on the server of a device that names none.
func TestDefaultServerIsTheOneOfTheApp(t *testing.T) {
	app, err := os.ReadFile("../../../frontend/lib/src/core/config/runtime_config.dart")
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(string(app), "defaultValue: '"+DefaultServerURL+"'") {
		t.Errorf("runtime_config.dart does not name %s", DefaultServerURL)
	}
	if !strings.HasPrefix(DefaultServerURL, "https://") {
		t.Errorf("cloud sign-ins would go to %s without encryption", DefaultServerURL)
	}
}

func TestCreateExistingFile(t *testing.T) {
	path := filepath.Join(t.TempDir(), "syncter.sqlite")
	if err := Create(path, ""); err != nil {
		t.Fatalf("first Create: %v", err)
	}
	err := Create(path, "")
	if err == nil {
		t.Fatal("second Create succeeded, want error")
	}
	want := "Syncter database already exists at " + path
	if !strings.Contains(err.Error(), want) {
		t.Errorf("err = %q, want it to contain %q", err, want)
	}
}

func TestCreateCustomServerURL(t *testing.T) {
	_, s := newCreatedDB(t, "https://sync.example.com")
	url, err := s.ServerURL()
	if err != nil {
		t.Fatalf("ServerURL: %v", err)
	}
	if url != "https://sync.example.com" {
		t.Errorf("ServerURL = %q, want %q", url, "https://sync.example.com")
	}
}

func TestOpenOrCreate(t *testing.T) {
	path := filepath.Join(t.TempDir(), "nested", "syncter.sqlite")

	s, err := OpenOrCreate(path, "https://sync.example.com")
	if err != nil {
		t.Fatalf("OpenOrCreate (create): %v", err)
	}
	if s.ReadOnly {
		t.Error("ReadOnly = true, want false")
	}
	url, err := s.ServerURL()
	if err != nil {
		t.Fatalf("ServerURL: %v", err)
	}
	if url != "https://sync.example.com" {
		t.Errorf("ServerURL = %q, want %q", url, "https://sync.example.com")
	}
	if err := s.Close(); err != nil {
		t.Fatalf("Close: %v", err)
	}

	// Second call must reopen, not recreate: the server URL survives.
	s2, err := OpenOrCreate(path, "")
	if err != nil {
		t.Fatalf("OpenOrCreate (reopen): %v", err)
	}
	defer s2.Close()
	url, err = s2.ServerURL()
	if err != nil {
		t.Fatalf("ServerURL after reopen: %v", err)
	}
	if url != "https://sync.example.com" {
		t.Errorf("ServerURL after reopen = %q, want %q", url, "https://sync.example.com")
	}
}
