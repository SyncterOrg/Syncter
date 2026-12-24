//go:build !js

package engine

import (
	"bytes"
	"context"
	"fmt"
	"math/rand"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func randomBytes(seed int64, size int) []byte {
	out := make([]byte, size)
	rand.New(rand.NewSource(seed)).Read(out)
	return out
}

func removeFile(t *testing.T, path string) {
	t.Helper()
	if err := os.Remove(path); err != nil {
		t.Fatal(err)
	}
}

func flipByte(t *testing.T, path string, fromEnd int) {
	t.Helper()
	data, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	data[len(data)-fromEnd] ^= 0xff
	if err := os.Chmod(path, 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, data, 0o600); err != nil {
		t.Fatal(err)
	}
}

func wantIncomplete(t *testing.T, res restoreTestResult, failed int, name string) {
	t.Helper()
	if !res.Success || res.ExitCode != 3 || res.Code != "INCOMPLETE_RESTORE" || res.Data["status"] != "incomplete" {
		t.Fatalf("restore = %+v, want INCOMPLETE_RESTORE", res)
	}
	if res.Data["failed_count"] != float64(failed) {
		t.Fatalf("failed_count = %v, want %d", res.Data["failed_count"], failed)
	}
	files := res.list("failed_files")
	if len(files) != failed || !strings.HasSuffix(fmt.Sprint(files[0]["path"]), name) || files[0]["reason"] == "" {
		t.Fatalf("failed_files = %v, want %s with a reason", files, name)
	}
}

func TestRestoreNamesAFileItCouldNotRead(t *testing.T) {
	for name, damage := range map[string]func(*testing.T, string){
		"data file missing": removeFile,
		"data file damaged": func(t *testing.T, path string) { flipByte(t, path, 100000) },
	} {
		for _, overwrite := range []string{"always", "if-changed"} {
			t.Run(name+"/"+overwrite, func(t *testing.T) {
				b := newSharedBackup(t, "local")
				source := filepath.Join(b.src, "ledger.db")
				if err := os.WriteFile(source, randomBytes(2, 300000), 0o644); err != nil {
					t.Fatal(err)
				}
				id := b.backup()
				damage(t, b.bigPacks(200000)[0])

				dst := t.TempDir()
				target := filepath.Join(dst, inSnapshot(source))
				writeTestFile(t, target, "the content before")
				old := time.Now().Add(-time.Hour)
				if err := os.Chtimes(target, old, old); err != nil {
					t.Fatal(err)
				}
				wantIncomplete(t, b.restore(id, dst, overwrite), 1, "ledger.db")

				// With the date of the backup, the next restore would skip it.
				saved, _ := os.Stat(source)
				if now, err := os.Stat(target); err == nil && now.ModTime().Equal(saved.ModTime()) && now.Size() == saved.Size() {
					t.Fatal("the bad file looks like the good one: same size and date")
				}
			})
		}
	}
}

func TestRestoreOfALargeFileWithABadPart(t *testing.T) {
	b := newSharedBackup(t, "local")
	want := randomBytes(3, 60<<20)
	source := filepath.Join(b.src, "video.mov")
	if err := os.WriteFile(source, want, 0o644); err != nil {
		t.Fatal(err)
	}
	id := b.backup()
	pack := b.bigPacks(4 << 20)[0]
	good, err := os.ReadFile(pack)
	if err != nil {
		t.Fatal(err)
	}
	flipByte(t, pack, 4000) // in the last part, after which nothing is left to do

	dst := t.TempDir()
	wantIncomplete(t, b.restore(id, dst, "if-changed"), 1, "video.mov")
	wantIncomplete(t, b.restore(id, dst, "if-changed"), 1, "video.mov")

	if err := os.WriteFile(pack, good, 0o600); err != nil {
		t.Fatal(err)
	}
	if res := b.restore(id, dst, "if-changed"); !res.Success || res.Code != "" {
		t.Fatalf("restore after the storage was repaired = %+v", res)
	}
	if got, _ := os.ReadFile(filepath.Join(dst, inSnapshot(source))); !bytes.Equal(got, want) {
		t.Fatal("the file is not complete after the last restore")
	}
}

func TestRestoreGoesOnAfterABadFile(t *testing.T) {
	b := newSharedBackup(t, "local")
	device := b.otherDevice()
	id := ""
	for i := range 20 {
		b.write(fmt.Sprintf("f%02d.bin", i), string(randomBytes(int64(i), 60000)))
		id = b.saveFrom(device) // one data file for each
	}
	removeFile(t, b.bigPacks(50000)[0])

	dst := t.TempDir()
	res := b.restore(id, dst, "always")
	wantIncomplete(t, res, 1, ".bin")
	intact := 0
	for i := range 20 {
		path := filepath.Join(b.src, fmt.Sprintf("f%02d.bin", i))
		want, _ := os.ReadFile(path)
		if got, err := os.ReadFile(filepath.Join(dst, inSnapshot(path))); err == nil && bytes.Equal(got, want) {
			intact++
		}
	}
	if intact != 19 {
		t.Fatalf("%d of 19 good files were restored", intact)
	}
}

func TestRestoreFromAnUnpluggedDriveIsOneError(t *testing.T) {
	b := newSharedBackup(t, "local")
	for i := range 5 {
		b.write(fmt.Sprintf("f%d.txt", i), strings.Repeat("x", 1000+i))
	}
	id := b.backup()
	b.restore(id, t.TempDir(), "always") // the version is known from now on
	if err := os.Rename(b.dir, b.dir+"-away"); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = os.RemoveAll(b.dir + "-away") })
	res := b.restore(id, t.TempDir(), "always")
	if res.Success || res.Code != "REPOSITORY_DOES_NOT_EXIST" {
		t.Fatalf("restore = %+v, want REPOSITORY_DOES_NOT_EXIST", res)
	}
}

// While something reads a backup, no device may clean it up, and this device
// may not throw away its lock.
func TestReadingKeepsCleanUpsAway(t *testing.T) {
	b := newSharedBackup(t, "local")
	b.write("a.txt", "a")
	b.backup()
	err := readLocked(context.Background(), b.otherDevice(), func(context.Context) error {
		if n := len(b.files("locks")); n != 1 {
			t.Errorf("%d locks while reading, want 1", n)
		}
		if res := b.prune(); res.Success || res.Code != "REPO_LOCK_ERROR" {
			t.Errorf("clean-up = %+v, want REPO_LOCK_ERROR", res)
		}
		if res := b.call(ResticUnlock, map[string]any{"remove_all": true, "confirm": true}); res.Code != "BUSY" {
			t.Errorf("unlock = %+v, want BUSY", res)
		}
		return nil
	})
	if err != nil {
		t.Fatal(err)
	}
	if res := b.prune(); !res.Success {
		t.Fatalf("clean-up afterwards = %+v", res)
	}
}

func TestRemoveAllLocksIsRefusedDuringABackup(t *testing.T) {
	b := newSharedBackup(t, "local")
	b.write("a.txt", "a")
	var during restoreTestResult
	testBackupAfterSnapshot = func() {
		during = b.call(ResticUnlock, map[string]any{"remove_all": true, "confirm": true})
		if n := len(b.files("locks")); n != 1 {
			t.Errorf("%d locks during the backup, want 1", n)
		}
	}
	defer func() { testBackupAfterSnapshot = nil }()
	b.backup()
	if during.Success || during.Code != "BUSY" {
		t.Fatalf("unlock during a backup = %+v, want BUSY", during)
	}
}

func TestSelectionWithoutADestination(t *testing.T) {
	b := newSharedBackup(t, "local")
	b.write("a.txt", "alpha")
	b.write("big.bin", string(randomBytes(4, 300000)))
	id := b.backup()

	res := b.mustCall(RcloneExtractSelection, map[string]any{"snapshot_id": id, "paths": []string{filepath.Join(b.src, "a.txt")}})
	folder, _ := res.Data["local_path"].(string)
	if folder == "" || folder != res.Data["dest_path"] || filepath.Dir(folder) != decryptedRoot() {
		t.Fatalf("data = %v, want one folder below the decrypted folder", res.Data)
	}
	if got, _ := os.ReadFile(filepath.Join(folder, inSnapshot(b.src), "a.txt")); string(got) != "alpha" {
		t.Fatalf("content = %q", got)
	}
	_ = os.RemoveAll(folder)

	if err := os.RemoveAll(b.dir); err != nil {
		t.Fatal(err)
	}
	before, _ := os.ReadDir(decryptedRoot())
	res = b.call(RcloneExtractSelection, map[string]any{"snapshot_id": id, "paths": []string{filepath.Join(b.src, "big.bin")}})
	after, _ := os.ReadDir(decryptedRoot())
	if res.Success || len(after) != len(before) {
		t.Fatalf("failed selection = %+v; it left %d folders", res, len(after)-len(before))
	}
}

// A download into the same folder goes on where the last one stopped.
func TestSelectionResumesInItsFolder(t *testing.T) {
	b := newSharedBackup(t, "local")
	b.write("done.txt", "done")
	b.write("rest.txt", "rest")
	id := b.backup()
	dst := t.TempDir()
	call := func(names ...string) {
		t.Helper()
		paths := make([]string, len(names))
		for i, name := range names {
			paths[i] = filepath.Join(b.src, name)
		}
		b.mustCall(RcloneExtractSelection, map[string]any{"snapshot_id": id, "paths": paths, "dest_path": dst})
	}
	call("done.txt")
	done := filepath.Join(dst, inSnapshot(b.src), "done.txt")
	before, err := os.Stat(done)
	if err != nil {
		t.Fatal(err)
	}
	call("done.txt", "rest.txt")
	after, err := os.Stat(done)
	if err != nil || !os.SameFile(before, after) || !after.ModTime().Equal(before.ModTime()) {
		t.Fatalf("the finished file was written again: %v", err)
	}
	if got, _ := os.ReadFile(filepath.Join(dst, inSnapshot(b.src), "rest.txt")); string(got) != "rest" {
		t.Fatalf("rest.txt = %q", got)
	}
}

// "never" leaves files alone that are there. A file this restore began and
// could not finish is not one of them: running it again completes it.
func TestRestoreAgainCompletesTheFailedFiles(t *testing.T) {
	b := newSharedBackup(t, "local")
	b.write("good.txt", "good")
	want := randomBytes(6, 60<<20)
	source := filepath.Join(b.src, "video.mov")
	if err := os.WriteFile(source, want, 0o644); err != nil {
		t.Fatal(err)
	}
	id := b.backup()
	pack := b.bigPacks(4 << 20)[0]
	good, err := os.ReadFile(pack)
	if err != nil {
		t.Fatal(err)
	}
	flipByte(t, pack, 4000)

	dst, plan := t.TempDir(), filepath.Join(t.TempDir(), "plan.json")
	restore := func() restoreTestResult {
		return b.call(RcloneRestoreAdvanced, map[string]any{"snapshot_id": id, "destination": dst, "overwrite": "never", "resume_file": plan})
	}
	wantIncomplete(t, restore(), 1, "video.mov")
	if err := os.WriteFile(pack, good, 0o600); err != nil {
		t.Fatal(err)
	}
	mine := filepath.Join(dst, inSnapshot(b.src), "good.txt")
	if err := os.WriteFile(mine, []byte("changed since"), 0o644); err != nil {
		t.Fatal(err)
	}
	if res := restore(); !res.Success || res.Code != "" {
		t.Fatalf("second restore = %+v", res)
	}
	if got, _ := os.ReadFile(filepath.Join(dst, inSnapshot(source))); !bytes.Equal(got, want) {
		t.Fatal("the failed file was not completed")
	}
	if got, _ := os.ReadFile(mine); string(got) != "changed since" {
		t.Fatalf("a finished file was replaced: %q", got)
	}
	if _, err := os.Stat(plan); !os.IsNotExist(err) {
		t.Fatalf("plan file: %v, want it removed", err)
	}
}

// Chosen items that the version does not hold are named; the rest is restored.
func TestRestoreNamesChosenPathsThatAreNotInTheVersion(t *testing.T) {
	b := newSharedBackup(t, "local")
	b.write("a.txt", "alpha")
	b.write("docs/b.txt", "beta")
	id := b.backup()
	in := func(name string) string { return filepath.Join(b.src, filepath.FromSlash(name)) }

	dst, plan := t.TempDir(), filepath.Join(t.TempDir(), "plan.json")
	res := b.call(RcloneRestoreAdvanced, map[string]any{
		"snapshot_id": id, "destination": dst, "overwrite": "never", "resume_file": plan,
		"include_paths": []string{in("a.txt"), in("docs"), in("gone.txt")},
	})
	wantIncomplete(t, res, 1, "/gone.txt")
	if reason := res.list("failed_files")[0]["reason"]; reason != "not in this version" {
		t.Fatalf("reason = %v", reason)
	}
	for name, want := range map[string]string{"a.txt": "alpha", "docs/b.txt": "beta"} {
		if got, _ := os.ReadFile(filepath.Join(dst, inSnapshot(b.src), filepath.FromSlash(name))); string(got) != want {
			t.Fatalf("%s = %q, want %q", name, got, want)
		}
	}
	if _, err := os.Stat(plan); !os.IsNotExist(err) {
		t.Fatalf("plan file: %v, want it removed: nothing is left to continue", err)
	}

	// A folder above it is missing too, and nothing else was chosen.
	res = b.call(RcloneRestoreAdvanced, map[string]any{
		"snapshot_id": id, "destination": t.TempDir(), "include_paths": []string{in("no/such/file.txt")},
	})
	wantIncomplete(t, res, 1, "/no/such/file.txt")

	// The same for the items chosen in Files.
	res = b.call(RcloneExtractSelection, map[string]any{
		"snapshot_id": id, "paths": []string{in("a.txt"), in("gone.txt")}, "dest_path": t.TempDir(),
	})
	wantIncomplete(t, res, 1, "/gone.txt")
}
