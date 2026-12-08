package appdirs

import (
	"os"
	"path/filepath"
	"runtime"
	"testing"
)

func TestDataDirEnvOverride(t *testing.T) {
	dir := t.TempDir()
	t.Setenv("SYNCTER_DATA_DIR", dir)

	if got := DataDir(); got != dir {
		t.Fatalf("DataDir() = %q, want %q", got, dir)
	}
	if got, want := DatabasePath(), filepath.Join(dir, "syncter.sqlite"); got != want {
		t.Fatalf("DatabasePath() = %q, want %q", got, want)
	}
	if got, want := VaultPath(), filepath.Join(dir, "syncter-vault.json"); got != want {
		t.Fatalf("VaultPath() = %q, want %q", got, want)
	}
	if got, want := ControlPath(), filepath.Join(dir, "control.json"); got != want {
		t.Fatalf("ControlPath() = %q, want %q", got, want)
	}
}

func TestDataDirDarwinSecondCandidate(t *testing.T) {
	if runtime.GOOS != "darwin" {
		t.Skip("darwin-only path layout")
	}
	t.Setenv("SYNCTER_DATA_DIR", "")

	home := t.TempDir()
	t.Setenv("HOME", home)

	// Only the second candidate exists, so it must win.
	want := filepath.Join(home, "Library/Application Support", AppID)
	if err := os.MkdirAll(want, 0o755); err != nil {
		t.Fatalf("mkdir %q: %v", want, err)
	}

	if got := DataDir(); got != want {
		t.Fatalf("DataDir() = %q, want %q", got, want)
	}
}

func TestCacheDir(t *testing.T) {
	got := CacheDir()
	if got == "" {
		t.Fatal("CacheDir() is empty")
	}
}
