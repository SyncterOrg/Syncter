package main

import (
	"context"
	"os"
	"path/filepath"
	"runtime"
	"sync"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/resticops"
)

func skipEmbeddedPermissionTest(t *testing.T) {
	t.Helper()
	if runtime.GOOS == "windows" {
		t.Skip("POSIX permissions are not available on Windows")
	}
	if os.Geteuid() == 0 {
		t.Skip("root bypasses file permissions")
	}
}

func newEmbeddedTestRepo(t *testing.T) string {
	t.Helper()
	repoPath := filepath.Join(t.TempDir(), "repo")
	s := &SyncServer{}
	result, _ := s.executeEmbeddedLocalRepositoryOperation(context.Background(), "initRepository", map[string]interface{}{
		"remote":   "",
		"path":     repoPath,
		"password": "pw",
	})
	if result["success"] != true {
		t.Fatalf("initRepository = %#v", result)
	}
	return repoPath
}

func embeddedSnapshotCount(t *testing.T, s *SyncServer, repoPath string) int {
	t.Helper()
	result, _ := s.executeEmbeddedLocalRepositoryOperation(context.Background(), "listSnapshots", map[string]interface{}{
		"path": repoPath,
	})
	if result["success"] != true {
		t.Fatalf("listSnapshots = %#v", result)
	}
	switch data := result["data"].(type) {
	case []interface{}:
		return len(data)
	case []string:
		return len(data)
	case []map[string]interface{}:
		return len(data)
	default:
		t.Fatalf("unexpected listSnapshots data %T %#v", result["data"], result["data"])
		return 0
	}
}

func sourceModeOnPath(t *testing.T, path string, mode os.FileMode) {
	t.Helper()
	old, err := os.Stat(path)
	if err != nil {
		t.Fatal(err)
	}
	if err := os.Chmod(path, mode); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = os.Chmod(path, old.Mode().Perm()) })
}

func TestEmbeddedLocalBackupEmptyFolderStops(t *testing.T) {
	repoPath := newEmbeddedTestRepo(t)
	s := &SyncServer{}
	empty := t.TempDir()
	if err := os.MkdirAll(filepath.Join(empty, "nested"), 0o755); err != nil {
		t.Fatal(err)
	}
	result := runEmbeddedLocalBackup(context.Background(), repoPath, embeddedLocalBackupRequest{
		Sources:  []string{empty},
		Password: "pw",
	})
	if result["success"] == true || result["code"] != "SOURCE_EMPTY" {
		t.Fatalf("backup = %#v, want SOURCE_EMPTY", result)
	}
	if n := embeddedSnapshotCount(t, s, repoPath); n != 0 {
		t.Fatalf("snapshots = %d, want 0", n)
	}
}

func TestEmbeddedLocalBackupSkippedFileAndUnreadableRoot(t *testing.T) {
	skipEmbeddedPermissionTest(t)
	repoPath := newEmbeddedTestRepo(t)
	s := &SyncServer{}
	src := t.TempDir()
	if err := os.WriteFile(filepath.Join(src, "ok.txt"), []byte("ok"), 0o600); err != nil {
		t.Fatal(err)
	}
	denied := filepath.Join(src, "denied.txt")
	if err := os.WriteFile(denied, []byte("no"), 0o600); err != nil {
		t.Fatal(err)
	}
	sourceModeOnPath(t, denied, 0)
	result := runEmbeddedLocalBackup(context.Background(), repoPath, embeddedLocalBackupRequest{
		Sources:  []string{src},
		Password: "pw",
	})
	if result["success"] != true || result["code"] != "INCOMPLETE_SOURCE_DATA" || result["exit_code"] != 3 {
		t.Fatalf("backup = %#v, want saved with skipped file", result)
	}
	data, _ := result["data"].(map[string]interface{})
	if data["skipped_count"] != 1 {
		t.Fatalf("data = %#v, want skipped_count 1", data)
	}
	if n := embeddedSnapshotCount(t, s, repoPath); n != 1 {
		t.Fatalf("snapshots = %d, want 1", n)
	}

	root := t.TempDir()
	if err := os.WriteFile(filepath.Join(root, "secret.txt"), []byte("x"), 0o600); err != nil {
		t.Fatal(err)
	}
	sourceModeOnPath(t, root, 0)
	res := runEmbeddedLocalBackup(context.Background(), repoPath, embeddedLocalBackupRequest{
		Sources:  []string{root},
		Password: "pw",
	})
	if res["success"] == true || res["code"] != "SOURCE_UNREADABLE" {
		t.Fatalf("backup = %#v, want SOURCE_UNREADABLE", res)
	}
	if n := embeddedSnapshotCount(t, s, repoPath); n != 1 {
		t.Fatalf("snapshots = %d, want still 1", n)
	}
}

func TestEmbeddedLocalBackupRootBecomesUnreadableMidRunStops(t *testing.T) {
	skipEmbeddedPermissionTest(t)
	repoPath := newEmbeddedTestRepo(t)
	s := &SyncServer{}
	src := t.TempDir()
	for _, name := range []string{"one.txt", "two.txt"} {
		if err := os.WriteFile(filepath.Join(src, name), []byte("data-"+name), 0o600); err != nil {
			t.Fatal(err)
		}
	}
	var once sync.Once
	testEmbeddedLocalBackupFileDone = func() {
		once.Do(func() { _ = os.Chmod(src, 0) })
	}
	t.Cleanup(func() {
		testEmbeddedLocalBackupFileDone = nil
		_ = os.Chmod(src, 0o755)
	})
	result := runEmbeddedLocalBackup(context.Background(), repoPath, embeddedLocalBackupRequest{
		Sources:  []string{src},
		Password: "pw",
	})
	if result["success"] == true || result["code"] != "SOURCE_UNREADABLE" {
		t.Fatalf("backup = %#v, want SOURCE_UNREADABLE", result)
	}
	data, _ := result["data"].(map[string]interface{})
	issues, _ := data["unreadable"].([]resticops.SourceIssue)
	if len(issues) == 0 {
		t.Fatalf("data = %#v, want unreadable root", data)
	}
	if n := embeddedSnapshotCount(t, s, repoPath); n != 0 {
		t.Fatalf("snapshots = %d, want 0", n)
	}
}

func TestEmbeddedLocalRestoreToReadOnlyFolderIsRefused(t *testing.T) {
	skipEmbeddedPermissionTest(t)
	repoPath := newEmbeddedTestRepo(t)
	src := t.TempDir()
	if err := os.WriteFile(filepath.Join(src, "a.txt"), []byte("hello"), 0o600); err != nil {
		t.Fatal(err)
	}
	backup := runEmbeddedLocalBackup(context.Background(), repoPath, embeddedLocalBackupRequest{
		Sources:  []string{src},
		Password: "pw",
	})
	if backup["success"] != true {
		t.Fatalf("backup = %#v", backup)
	}
	data, _ := backup["data"].(map[string]interface{})
	snapshotID, _ := data["snapshot_id"].(string)
	dst := t.TempDir()
	sourceModeOnPath(t, dst, 0o555)
	result := restoreEmbeddedLocalSnapshot(context.Background(), repoPath, snapshotID, dst, "pw")
	if result["success"] == true || result["code"] != "RESTORE_PERMISSION_DENIED" {
		t.Fatalf("restore = %#v, want RESTORE_PERMISSION_DENIED", result)
	}
	restoreData, _ := result["data"].(map[string]interface{})
	if restoreData["files_written"] != uint64(0) && restoreData["files_written"] != float64(0) && restoreData["files_written"] != 0 {
		t.Fatalf("data = %#v, want files_written 0", restoreData)
	}
}
