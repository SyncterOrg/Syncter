//go:build unix

package engine

import (
	"os"
	"os/exec"
	"os/signal"
	"path/filepath"
	"syscall"
	"testing"
)

// A file size limit stands in for a destination that stops taking data. It
// holds for the whole process, so the test runs in one of its own.
func TestRestoreNamesAFileItCouldNotWrite(t *testing.T) {
	const child = "SYNCTER_TEST_FILE_SIZE_LIMIT"
	if os.Getenv(child) == "" {
		cmd := exec.Command(os.Args[0], "-test.run=^"+t.Name()+"$")
		cmd.Env = append(os.Environ(), child+"=1")
		if out, err := cmd.CombinedOutput(); err != nil {
			t.Fatalf("%v\n%s", err, out)
		}
		return
	}
	b := newSharedBackup(t, "local")
	source := filepath.Join(b.src, "ledger.db")
	if err := os.WriteFile(source, randomBytes(2, 300000), 0o644); err != nil {
		t.Fatal(err)
	}
	id := b.backup()
	dst := t.TempDir()

	signal.Ignore(syscall.SIGXFSZ)
	var limit syscall.Rlimit
	if err := syscall.Getrlimit(syscall.RLIMIT_FSIZE, &limit); err != nil {
		t.Skip(err)
	}
	low := limit
	low.Cur = 100000
	if err := syscall.Setrlimit(syscall.RLIMIT_FSIZE, &low); err != nil {
		t.Skip(err)
	}
	res := b.restore(id, dst, "if-changed")
	if err := syscall.Setrlimit(syscall.RLIMIT_FSIZE, &limit); err != nil {
		t.Fatal(err)
	}
	wantIncomplete(t, res, 1, "ledger.db")
}

func TestZipCountsWhatItCannotHold(t *testing.T) {
	b := newSharedBackup(t, "local")
	b.write("a.txt", "a")
	if err := syscall.Mkfifo(filepath.Join(b.src, "pipe"), 0o600); err != nil {
		t.Skip(err)
	}
	id := b.backup()
	res := b.mustCall(RcloneExportSnapshotArchive, map[string]any{"snapshot_id": id, "output_path": filepath.Join(t.TempDir(), "all.zip")})
	skipped := res.list("skipped")
	if res.Data["skipped_count"] != float64(1) || len(skipped) != 1 || skipped[0]["path"] != filepath.Join(b.src, "pipe") {
		t.Fatalf("data = %v, want the pipe named", res.Data)
	}
}
