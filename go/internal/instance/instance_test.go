package instance

import (
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

// TestHelperProcess is not a real test: the main test re-runs this binary
// with SYNCTER_LOCK_HELPER_DIR set so a separate process reports whether the
// lock is held (flock locks are per open file, so an in-process check would
// not prove anything).
func TestHelperProcess(t *testing.T) {
	dir := os.Getenv("SYNCTER_LOCK_HELPER_DIR")
	if dir == "" {
		t.Skip("helper process mode")
	}
	fmt.Println(Held(dir))
	os.Exit(0)
}

func runHelper(t *testing.T, dir string) string {
	t.Helper()
	cmd := exec.Command(os.Args[0], "-test.run=^TestHelperProcess$")
	cmd.Env = append(os.Environ(), "SYNCTER_LOCK_HELPER_DIR="+dir)
	out, err := cmd.CombinedOutput()
	if err != nil {
		t.Fatalf("helper process failed: %v\n%s", err, out)
	}
	return string(out)
}

func TestHeldMissingLockFile(t *testing.T) {
	dir := t.TempDir()
	if Held(dir) {
		t.Fatal("Held() = true on an empty directory")
	}
	if _, err := os.Stat(filepath.Join(dir, LockFile)); err == nil {
		t.Fatal("Held() created app.lock")
	}
}

func TestHeldAcrossProcesses(t *testing.T) {
	dir := t.TempDir()
	if got := runHelper(t, dir); !strings.Contains(got, "false") {
		t.Fatalf("unlocked helper output = %q, want false", got)
	}

	release, err := Acquire(dir)
	if err != nil {
		t.Fatalf("Acquire: %v", err)
	}
	if got := runHelper(t, dir); !strings.Contains(got, "true") {
		t.Fatalf("locked helper output = %q, want true", got)
	}

	release()
	if got := runHelper(t, dir); !strings.Contains(got, "false") {
		t.Fatalf("released helper output = %q, want false", got)
	}
}

func TestReleaseIdempotent(t *testing.T) {
	dir := t.TempDir()
	release, err := Acquire(dir)
	if err != nil {
		t.Fatalf("Acquire: %v", err)
	}
	release()
	release()
}

// A question whether the lock is held takes it for a moment. A process that
// starts in that moment must not take it for another running process.
func TestAcquireWaitsOutAProbe(t *testing.T) {
	dir := t.TempDir()
	probe, err := TryAcquireFile(dir, LockFile)
	if err != nil {
		t.Fatal(err)
	}
	time.AfterFunc(30*time.Millisecond, probe)
	release, err := Acquire(dir)
	if err != nil {
		t.Fatalf("Acquire beside a probe: %v", err)
	}
	defer release()
	if _, err := TryAcquireFile(dir, LockFile); !errors.Is(err, ErrHeld) {
		t.Errorf("a held lock = %v, want ErrHeld", err)
	}
}
