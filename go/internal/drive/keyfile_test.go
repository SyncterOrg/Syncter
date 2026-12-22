package drive

import (
	"encoding/json"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
)

// noLock stands in for the record lock in tests; the lock itself is exercised
// on Linux only.
func noLock(*os.File) (func(), error) { return func() {}, nil }

func TestKeyFileSecretRoundTripKeepsOtherValues(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, keyFileName)
	if err := os.WriteFile(path, []byte(`{"syncter.background":"bg-value"}`), 0o600); err != nil {
		t.Fatal(err)
	}
	s := keyFileSecrets{dir: dir, lock: noLock}

	if _, ok, err := s.Load(); err != nil || ok {
		t.Fatalf("empty secret: ok=%v err=%v", ok, err)
	}
	if err := s.Save("abc123"); err != nil {
		t.Fatal(err)
	}
	got, ok, err := s.Load()
	if err != nil || !ok || got != "abc123" {
		t.Fatalf("load = %q %v %v", got, ok, err)
	}

	values := map[string]json.RawMessage{}
	raw, _ := os.ReadFile(path)
	if err := json.Unmarshal(raw, &values); err != nil {
		t.Fatal(err)
	}
	if string(values["syncter.background"]) != `"bg-value"` {
		t.Fatalf("app value lost: %s", raw)
	}

	if err := s.Delete(); err != nil {
		t.Fatal(err)
	}
	if _, ok, _ := s.Load(); ok {
		t.Fatal("secret still stored after delete")
	}
	if _, err := os.Stat(path); err != nil {
		t.Fatalf("file with the app value was removed: %v", err)
	}
}

func TestKeyFileDeleteRemovesFileWhenEmpty(t *testing.T) {
	dir := t.TempDir()
	s := keyFileSecrets{dir: dir, lock: noLock}
	if err := s.Save("x"); err != nil {
		t.Fatal(err)
	}
	if err := s.Delete(); err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(filepath.Join(dir, keyFileName)); !os.IsNotExist(err) {
		t.Fatalf("empty key file kept: %v", err)
	}
}

func TestKeyFileIsOwnerOnly(t *testing.T) {
	if runtime.GOOS == "windows" {
		t.Skip("file modes differ on Windows")
	}
	dir := t.TempDir()
	s := keyFileSecrets{dir: dir, lock: noLock}
	if err := s.Save("x"); err != nil {
		t.Fatal(err)
	}
	fi, err := os.Stat(filepath.Join(dir, keyFileName))
	if err != nil {
		t.Fatal(err)
	}
	if fi.Mode().Perm() != 0o600 {
		t.Fatalf("mode %v, want 0600", fi.Mode().Perm())
	}
}

func TestKeyFileDamagedIsNeverOverwritten(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, keyFileName)
	if err := os.WriteFile(path, []byte("not json {"), 0o600); err != nil {
		t.Fatal(err)
	}
	s := keyFileSecrets{dir: dir, lock: noLock}
	if err := s.Save("x"); err == nil {
		t.Fatal("save replaced a damaged file")
	}
	if _, _, err := s.Load(); err == nil {
		t.Fatal("damaged file read as empty")
	}
	raw, _ := os.ReadFile(path)
	if string(raw) != "not json {" {
		t.Fatalf("damaged file changed: %q", raw)
	}
}

func TestKeyFileLockIsTakenBeforeWrite(t *testing.T) {
	dir := t.TempDir()
	locked := false
	s := keyFileSecrets{dir: dir, lock: func(f *os.File) (func(), error) {
		locked = strings.HasSuffix(f.Name(), ".lock")
		return func() {}, nil
	}}
	if err := s.Save("x"); err != nil {
		t.Fatal(err)
	}
	if !locked {
		t.Fatal("write did not take the lock file")
	}
}
