//go:build !js

package engine

import (
	"encoding/json"
	"maps"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/resticops"
)

type restoreTestResult struct {
	Success  bool                   `json:"success"`
	ExitCode int                    `json:"exit_code"`
	Code     string                 `json:"code"`
	Error    string                 `json:"error"`
	Data     map[string]interface{} `json:"data"`
}

func decodeRestoreResult(t *testing.T, raw string) restoreTestResult {
	t.Helper()
	var env restoreTestResult
	if err := json.Unmarshal([]byte(raw), &env); err != nil {
		t.Fatalf("decode %s: %v", raw, err)
	}
	return env
}

func makeSnapshotForRestore(t *testing.T) string {
	t.Helper()
	src := sourceDir(t)
	if err := os.WriteFile(filepath.Join(src, "a.txt"), []byte("hello"), 0o600); err != nil {
		t.Fatal(err)
	}
	res := runSafetyBackup(t, backupRequest{Sources: []string{src}, Password: "pw"})
	if !res.Success {
		t.Fatalf("backup failed: %+v", res)
	}
	id, _ := res.Data["snapshot_id"].(string)
	if id == "" {
		t.Fatal("backup returned no snapshot id")
	}
	return id
}

func TestRestoreToReadOnlyFolderIsRefused(t *testing.T) {
	skipPermissionTest(t)
	setupSafetyRepo(t)
	snapshotID := makeSnapshotForRestore(t)
	dst := t.TempDir()
	chmodCleanup(t, dst, 0o555)
	raw := RcloneRestoreAdvanced(mustJSON(map[string]interface{}{
		"snapshot_id": snapshotID,
		"destination": dst,
		"password":    "pw",
		"overwrite":   "always",
	}))
	res := decodeRestoreResult(t, raw)
	if res.Success || res.Code != "RESTORE_PERMISSION_DENIED" {
		t.Fatalf("restore = %+v, want RESTORE_PERMISSION_DENIED", res)
	}
	if got, ok := res.Data["files_written"]; !ok || got != float64(0) {
		t.Fatalf("files_written = %#v, want 0", res.Data["files_written"])
	}
}

func TestRestoreReportsWhatItCouldNotDo(t *testing.T) {
	skipPermissionTest(t)
	setupSafetyRepo(t)
	snapshotID := makeSnapshotForRestore(t)
	dst := t.TempDir()
	locked := filepath.Join(dst, "locked")
	if err := os.MkdirAll(locked, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(locked, "extra.txt"), []byte("extra"), 0o600); err != nil {
		t.Fatal(err)
	}
	chmodCleanup(t, locked, 0o555)
	raw := RcloneRestoreAdvanced(mustJSON(map[string]interface{}{
		"snapshot_id":    snapshotID,
		"destination":    dst,
		"password":       "pw",
		"overwrite":      "always",
		"delete":         true,
		"confirm_delete": true,
	}))
	res := decodeRestoreResult(t, raw)
	if !res.Success || res.ExitCode != 3 || res.Code != "INCOMPLETE_RESTORE" {
		t.Fatalf("restore = %+v, want INCOMPLETE_RESTORE for the file it could not remove", res)
	}
	if res.Data["status"] != "incomplete" || res.Data["failed_count"] != float64(1) || res.Data["files_written"] != float64(1) {
		t.Fatalf("data = %+v, want one failed item and one file written", res.Data)
	}
	failed, _ := json.Marshal(res.Data["failed_files"])
	if !strings.Contains(string(failed), "extra.txt") || !strings.Contains(string(failed), "permission denied") {
		t.Fatalf("failed_files = %s, want the file and the cause", failed)
	}
	if len(dirEntriesNamed(t, dst, "a.txt")) != 1 {
		t.Fatalf("a.txt was not restored")
	}
}

func TestExportArchiveToReadOnlyFolderIsRefused(t *testing.T) {
	skipPermissionTest(t)
	setupSafetyRepo(t)
	snapshotID := makeSnapshotForRestore(t)
	dir := t.TempDir()
	chmodCleanup(t, dir, 0o555)
	raw := RcloneExportSnapshotArchive(mustJSON(map[string]interface{}{
		"snapshot_id": snapshotID,
		"password":    "pw",
		"output_path": filepath.Join(dir, "backup.zip"),
	}))
	res := decodeRestoreResult(t, raw)
	if res.Success || res.Code != "EXPORT_PERMISSION_DENIED" {
		t.Fatalf("export = %+v, want EXPORT_PERMISSION_DENIED", res)
	}
	if got := res.Data["files_written"]; got != float64(0) {
		t.Fatalf("files_written = %#v, want 0", res.Data["files_written"])
	}
}

func TestExtractSelectionToReadOnlyFolderIsRefused(t *testing.T) {
	skipPermissionTest(t)
	setupSafetyRepo(t)
	snapshotID := makeSnapshotForRestore(t)
	dir := t.TempDir()
	chmodCleanup(t, dir, 0o555)
	raw := RcloneExtractSelection(mustJSON(map[string]interface{}{
		"snapshot_id": snapshotID,
		"paths":       []string{"/"},
		"dest_path":   dir,
		"password":    "pw",
	}))
	res := decodeRestoreResult(t, raw)
	if res.Success || res.Code != "RESTORE_PERMISSION_DENIED" {
		t.Fatalf("extract = %+v, want RESTORE_PERMISSION_DENIED", res)
	}
	if got := res.Data["files_written"]; got != float64(0) {
		t.Fatalf("files_written = %#v, want 0", res.Data["files_written"])
	}
}

func mustJSON(v interface{}) string {
	raw, err := json.Marshal(v)
	if err != nil {
		panic(err)
	}
	return string(raw)
}

func dirEntriesNamed(t *testing.T, root, name string) []string {
	t.Helper()
	var out []string
	err := filepath.WalkDir(root, func(path string, d os.DirEntry, err error) error {
		if err != nil {
			return err
		}
		if !d.IsDir() && d.Name() == name {
			out = append(out, path)
		}
		return nil
	})
	if err != nil {
		t.Fatal(err)
	}
	return out
}

// Outside Windows a name may end in a space, and "Report " is another file than "Report".
func TestNamesEndingInASpace(t *testing.T) {
	if runtime.GOOS == "windows" {
		t.Skip("Windows has no names that end in a space")
	}
	setupSafetyRepo(t)
	src := sourceDir(t)
	for _, name := range []string{"Report ", "Work /w.txt", "Work/other.txt"} {
		writeSyncFiles(t, src, name)
	}
	backUp := func(source string) string {
		t.Helper()
		res := runSafetyBackup(t, backupRequest{Sources: []string{source}, Password: "pw"})
		id, _ := res.Data["snapshot_id"].(string)
		if !res.Success || id == "" {
			t.Fatalf("backup failed: %+v", res)
		}
		return id
	}
	restore := func(id, dst string, more map[string]any) {
		t.Helper()
		req := map[string]any{"snapshot_id": id, "password": "pw", "destination": dst}
		maps.Copy(req, more)
		if res := decodeRestoreResult(t, RcloneRestoreAdvanced(mustJSON(req))); !res.Success {
			t.Fatalf("restore failed: %+v", res)
		}
	}
	names := func(root string) string {
		var out []string
		for _, file := range dirEntries(t, root) {
			out = append(out, strings.TrimPrefix("/"+file, filepath.ToSlash(src)+"/"))
		}
		return strings.Join(out, "|")
	}

	id := backUp(filepath.Join(src, "Work "))
	dst := t.TempDir()
	restore(id, dst, nil)
	if got := dirEntriesNamed(t, dst, "w.txt"); len(got) != 1 || len(dirEntriesNamed(t, dst, "other.txt")) != 0 {
		t.Errorf("the backup of %q holds %v", "Work ", dirEntries(t, dst))
	}

	// An excluded folder and one that the app could not read stay out, and only they.
	private := sourceDir(t)
	for _, name := range []string{"Private /secret.txt", "Private/a.txt", "Locked /b.txt", "Locked/c.txt"} {
		writeSyncFiles(t, private, name)
	}
	res := runSafetyBackup(t, backupRequest{
		Sources: []string{private}, Password: "pw",
		ExcludePaths: []string{filepath.Join(private, "Private ")},
		PreSkipped:   []resticops.SourceIssue{{Path: filepath.Join(private, "Locked "), Reason: "permission_denied"}},
	})
	id, _ = res.Data["snapshot_id"].(string)
	dst = t.TempDir()
	restore(id, dst, nil)
	for name, want := range map[string]int{"secret.txt": 0, "a.txt": 1, "b.txt": 0, "c.txt": 1} {
		if got := dirEntriesNamed(t, dst, name); len(got) != want {
			t.Errorf("%s is %d times in the backup, want %d", name, len(got), want)
		}
	}

	id = backUp(src)
	for path, want := range map[string]string{"Report ": "Report ", "Work ": "w.txt", "Work": "other.txt"} {
		dst := t.TempDir()
		restore(id, dst, map[string]any{"include_paths": []string{filepath.Join(src, path)}})
		if got := names(dst); !strings.HasSuffix(got, want) || strings.Contains(got, "|") {
			t.Errorf("restore of %q wrote %q", path, got)
		}
	}

	// A restore that deletes extra files must delete them in the folder that was named.
	parent := t.TempDir()
	writeSyncFiles(t, parent, "Target/mine.txt", "Target /extra.txt")
	restore(id, filepath.Join(parent, "Target "), map[string]any{"delete": true, "confirm_delete": true})
	if _, err := os.Stat(filepath.Join(parent, "Target", "mine.txt")); err != nil {
		t.Errorf("a file of the other folder is gone: %v", err)
	}
	if _, err := os.Stat(filepath.Join(parent, "Target ", "extra.txt")); !os.IsNotExist(err) {
		t.Errorf("the extra file is still there: %v", err)
	}
}
