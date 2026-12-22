//go:build !js

package engine

import (
	"context"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/backend"
	"github.com/SyncterOrg/Syncter/go/internal/crash"
	"github.com/SyncterOrg/Syncter/go/internal/resticops"
	"github.com/restic/restic/pkg/client_adapter"
)

var safetySourceRoot string

func sourceDir(t *testing.T) string {
	t.Helper()
	dir, err := os.MkdirTemp(safetySourceRoot, "src-")
	if err != nil {
		t.Fatal(err)
	}
	return dir
}

type backupTestResult struct {
	Success  bool
	ExitCode int
	Code     string
	Error    string
	Data     map[string]interface{}
}

func setupSafetyRepo(t *testing.T) (string, func() *client_adapter.Repository) {
	t.Helper()
	ctx := context.Background()
	ambient := t.TempDir()
	tmpRoot := filepath.Join(ambient, "tmp")
	srcRoot := filepath.Join(ambient, "src")
	repoRoot := filepath.Join(ambient, "repo")
	for _, dir := range []string{tmpRoot, srcRoot, repoRoot} {
		if err := os.MkdirAll(dir, 0o755); err != nil {
			t.Fatal(err)
		}
	}
	t.Setenv("TMPDIR", tmpRoot)
	safetySourceRoot = srcRoot
	t.Cleanup(func() { safetySourceRoot = "" })
	root := repoRoot
	be, err := backend.NewRcloneBackend(ctx, "", root)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := resticops.InitRepository(ctx, be, "pw"); err != nil {
		t.Fatal(err)
	}
	repoStateMu.Lock()
	previousBackend := currentRcloneBackend
	currentRcloneBackend = be
	repoGeneration++
	cachedRepo, cachedRepoPwd, cachedRepoCompression, cachedKeyHint = nil, "", "", ""
	repoStateMu.Unlock()
	t.Cleanup(func() {
		repoStateMu.Lock()
		defer repoStateMu.Unlock()
		currentRcloneBackend = previousBackend
		repoGeneration++
		cachedRepo, cachedRepoPwd, cachedRepoCompression, cachedKeyHint = nil, "", "", ""
	})
	open := func() *client_adapter.Repository {
		externalBackend, err := backend.NewRcloneBackend(ctx, "", root)
		if err != nil {
			t.Fatal(err)
		}
		repo, err := resticops.OpenRepository(ctx, externalBackend, "pw", resticops.OpenOptions{})
		if err != nil {
			t.Fatal(err)
		}
		return repo
	}
	return root, open
}

func snapshotIDs(t *testing.T, repo *client_adapter.Repository) []string {
	t.Helper()
	var ids []string
	err := client_adapter.ForAllSnapshots(context.Background(), repo, nil, func(id client_adapter.ID, _ *client_adapter.Snapshot, err error) error {
		if err != nil {
			return err
		}
		ids = append(ids, id.String())
		return nil
	})
	if err != nil {
		t.Fatal(err)
	}
	return ids
}

func runSafetyBackup(t *testing.T, req backupRequest) backupTestResult {
	t.Helper()
	var env struct {
		Success  bool                   `json:"success"`
		ExitCode int                    `json:"exit_code"`
		Code     string                 `json:"code"`
		Error    string                 `json:"error"`
		Data     map[string]interface{} `json:"data"`
	}
	raw := runBackup(context.Background(), req)
	if err := json.Unmarshal([]byte(raw), &env); err != nil {
		t.Fatalf("decode response %s: %v", raw, err)
	}
	return backupTestResult{env.Success, env.ExitCode, env.Code, env.Error, env.Data}
}

func skipPermissionTest(t *testing.T) {
	t.Helper()
	if runtime.GOOS == "windows" {
		t.Skip("POSIX permissions are not available on Windows")
	}
	if os.Geteuid() == 0 {
		t.Skip("root bypasses file permissions")
	}
}

func chmodCleanup(t *testing.T, path string, mode os.FileMode) {
	t.Helper()
	if err := os.Chmod(path, mode); err != nil {
		t.Fatalf("chmod %s: %v", path, err)
	}
	t.Cleanup(func() { _ = os.Chmod(path, 0o755) })
}

func hasReason(entries []interface{}, reason string) bool {
	for _, raw := range entries {
		m, _ := raw.(map[string]interface{})
		if got, _ := m["reason"].(string); got == reason {
			return true
		}
	}
	return false
}

func TestBackupEmptyFolderStopsWithoutVersion(t *testing.T) {
	_, open := setupSafetyRepo(t)
	empty := sourceDir(t)
	nested := filepath.Join(empty, "a", "b")
	if err := os.MkdirAll(nested, 0o755); err != nil {
		t.Fatal(err)
	}
	res := runSafetyBackup(t, backupRequest{Sources: []string{empty}, Password: "pw"})
	if res.Success || res.Code != "SOURCE_EMPTY" {
		t.Fatalf("result = %+v, want SOURCE_EMPTY failure", res)
	}
	if n := len(snapshotIDs(t, open())); n != 0 {
		t.Fatalf("snapshots saved = %d, want 0", n)
	}
}

func TestBackupNestedEmptyFolderStops(t *testing.T) {
	_, open := setupSafetyRepo(t)
	empty := sourceDir(t)
	for _, dir := range []string{"a/b/c", "empty-sub"} {
		if err := os.MkdirAll(filepath.Join(empty, dir), 0o755); err != nil {
			t.Fatal(err)
		}
	}
	res := runSafetyBackup(t, backupRequest{Sources: []string{empty}, Password: "pw"})
	if res.Success || res.Code != "SOURCE_EMPTY" {
		t.Fatalf("result = %+v, want SOURCE_EMPTY failure", res)
	}
	if n := len(snapshotIDs(t, open())); n != 0 {
		t.Fatalf("snapshots saved = %d, want 0", n)
	}
}

func TestBackupOneEmptyFolderAmongSources(t *testing.T) {
	_, open := setupSafetyRepo(t)
	full := sourceDir(t)
	if err := os.WriteFile(filepath.Join(full, "keep.txt"), []byte("data"), 0o600); err != nil {
		t.Fatal(err)
	}
	empty := sourceDir(t)
	if err := os.MkdirAll(filepath.Join(empty, "empty-sub"), 0o755); err != nil {
		t.Fatal(err)
	}
	res := runSafetyBackup(t, backupRequest{Sources: []string{full, empty}, Password: "pw"})
	if !res.Success || res.Code != "" {
		t.Fatalf("result = %+v, want success", res)
	}
	empties, _ := res.Data["empty_sources"].([]interface{})
	if len(empties) != 1 || empties[0] != empty {
		t.Fatalf("empty_sources = %#v, want [%s]", res.Data["empty_sources"], empty)
	}
	if n := len(snapshotIDs(t, open())); n != 1 {
		t.Fatalf("snapshots saved = %d, want 1", n)
	}
	tree, ok := res.Data["tree_by_path"].(map[string]interface{})
	if !ok {
		t.Fatalf("tree_by_path missing: %#v", res.Data)
	}
	// The empty folder and its empty subfolder are kept in the version.
	foundDir := false
	for path := range tree {
		if strings.HasSuffix(filepath.ToSlash(path), "/empty-sub") || strings.HasSuffix(path, "empty-sub") {
			foundDir = true
			break
		}
	}
	if !foundDir {
		t.Fatalf("tree_by_path keys = %v, want the kept empty subfolder", keysOf(tree))
	}
}

func keysOf(m map[string]interface{}) []string {
	out := make([]string, 0, len(m))
	for k := range m {
		out = append(out, k)
	}
	return out
}

func TestBackupAllFilesExcluded(t *testing.T) {
	_, open := setupSafetyRepo(t)
	src := sourceDir(t)
	if err := os.WriteFile(filepath.Join(src, "only.tmp"), []byte("x"), 0o600); err != nil {
		t.Fatal(err)
	}
	res := runSafetyBackup(t, backupRequest{
		Sources:         []string{src},
		Password:        "pw",
		ExcludePatterns: []string{"*.tmp"},
	})
	if res.Success || res.Code != "SOURCE_EMPTY" {
		t.Fatalf("result = %+v, want SOURCE_EMPTY", res)
	}
	if res.Data["all_excluded"] != true {
		t.Fatalf("all_excluded = %#v, want true", res.Data["all_excluded"])
	}
	if n := len(snapshotIDs(t, open())); n != 0 {
		t.Fatalf("snapshots saved = %d, want 0: nothing is saved when filters exclude every file", n)
	}
}

func TestBackupUnreadableRootStopsAllRootsReported(t *testing.T) {
	skipPermissionTest(t)
	_, open := setupSafetyRepo(t)
	denied := sourceDir(t)
	missing := filepath.Join(t.TempDir(), "not-there")
	if err := os.WriteFile(filepath.Join(denied, "secret.txt"), []byte("x"), 0o600); err != nil {
		t.Fatal(err)
	}
	chmodCleanup(t, denied, 0)
	res := runSafetyBackup(t, backupRequest{Sources: []string{denied, missing}, Password: "pw"})
	if res.Success || res.Code != "SOURCE_UNREADABLE" {
		t.Fatalf("result = %+v, want SOURCE_UNREADABLE", res)
	}
	entries, _ := res.Data["unreadable"].([]interface{})
	if len(entries) != 2 {
		t.Fatalf("unreadable = %#v, want both roots", res.Data["unreadable"])
	}
	if !hasReason(entries, "permission") || !hasReason(entries, "missing") {
		t.Fatalf("unreadable reasons = %#v", entries)
	}
	if n := len(snapshotIDs(t, open())); n != 0 {
		t.Fatalf("snapshots saved = %d, want 0", n)
	}
}

func TestBackupMissingRootStops(t *testing.T) {
	_, open := setupSafetyRepo(t)
	res := runSafetyBackup(t, backupRequest{Sources: []string{filepath.Join(t.TempDir(), "gone")}, Password: "pw"})
	if res.Success || res.Code != "SOURCE_UNREADABLE" {
		t.Fatalf("result = %+v, want SOURCE_UNREADABLE", res)
	}
	if n := len(snapshotIDs(t, open())); n != 0 {
		t.Fatalf("snapshots saved = %d, want 0", n)
	}
}

func TestBackupUnreadableSubfolderSkippedWithVersion(t *testing.T) {
	skipPermissionTest(t)
	_, open := setupSafetyRepo(t)
	src := sourceDir(t)
	if err := os.WriteFile(filepath.Join(src, "ok.txt"), []byte("ok"), 0o600); err != nil {
		t.Fatal(err)
	}
	sub := filepath.Join(src, "private")
	if err := os.MkdirAll(sub, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(sub, "secret.txt"), []byte("x"), 0o600); err != nil {
		t.Fatal(err)
	}
	chmodCleanup(t, sub, 0)
	res := runSafetyBackup(t, backupRequest{Sources: []string{src}, Password: "pw"})
	if !res.Success || res.ExitCode != 3 || res.Code != "INCOMPLETE_SOURCE_DATA" {
		t.Fatalf("result = %+v, want success exit 3 with skips", res)
	}
	if got := res.Data["skipped_count"]; got != float64(1) {
		t.Fatalf("skipped_count = %#v, want 1", got)
	}
	entries, _ := res.Data["skipped"].([]interface{})
	if len(entries) != 1 || !hasReason(entries, "permission") {
		t.Fatalf("skipped = %#v", res.Data["skipped"])
	}
	if n := len(snapshotIDs(t, open())); n != 1 {
		t.Fatalf("snapshots saved = %d, want 1", n)
	}
}

func TestBackupUnreadableFileSkippedWithVersion(t *testing.T) {
	skipPermissionTest(t)
	_, open := setupSafetyRepo(t)
	src := sourceDir(t)
	if err := os.WriteFile(filepath.Join(src, "ok.txt"), []byte("ok"), 0o600); err != nil {
		t.Fatal(err)
	}
	denied := filepath.Join(src, "denied.txt")
	if err := os.WriteFile(denied, []byte("x"), 0o600); err != nil {
		t.Fatal(err)
	}
	chmodCleanup(t, denied, 0)
	res := runSafetyBackup(t, backupRequest{Sources: []string{src}, Password: "pw"})
	if !res.Success || res.ExitCode != 3 {
		t.Fatalf("result = %+v, want success with skipped file", res)
	}
	if res.Data["skipped_count"] != float64(1) {
		t.Fatalf("skipped_count = %#v", res.Data["skipped_count"])
	}
	entries, _ := res.Data["skipped"].([]interface{})
	if len(entries) != 1 {
		t.Fatalf("skipped = %#v", res.Data["skipped"])
	}
	m, _ := entries[0].(map[string]interface{})
	if !strings.HasSuffix(filepath.ToSlash(m["path"].(string)), "denied.txt") || m["reason"] != "permission" {
		t.Fatalf("skipped entry = %#v", m)
	}
	if n := len(snapshotIDs(t, open())); n != 1 {
		t.Fatalf("snapshots saved = %d, want 1", n)
	}
}

func TestBackupRootBecomesUnreadableMidRunStops(t *testing.T) {
	skipPermissionTest(t)
	_, open := setupSafetyRepo(t)
	src := sourceDir(t)
	for _, name := range []string{"one.txt", "two.txt"} {
		if err := os.WriteFile(filepath.Join(src, name), []byte("data-"+name), 0o600); err != nil {
			t.Fatal(err)
		}
	}
	var once sync.Once
	testBackupFileDone = func() {
		once.Do(func() { _ = os.Chmod(src, 0) })
	}
	t.Cleanup(func() {
		testBackupFileDone = nil
		_ = os.Chmod(src, 0o755)
	})
	res := runSafetyBackup(t, backupRequest{Sources: []string{src}, Password: "pw"})
	if res.Success || res.Code != "SOURCE_UNREADABLE" {
		t.Fatalf("result = %+v, want SOURCE_UNREADABLE", res)
	}
	entries, _ := res.Data["unreadable"].([]interface{})
	if len(entries) == 0 || !hasReason(entries, "permission") {
		t.Fatalf("unreadable = %#v, want permission", res.Data["unreadable"])
	}
	if n := len(snapshotIDs(t, open())); n != 0 {
		t.Fatalf("snapshots saved = %d, want 0", n)
	}
}

func TestBackupLateRootCheckAfterSnapshotKeepsSavedVersion(t *testing.T) {
	skipPermissionTest(t)
	_, open := setupSafetyRepo(t)
	src := sourceDir(t)
	if err := os.WriteFile(filepath.Join(src, "keep.txt"), []byte("data"), 0o600); err != nil {
		t.Fatal(err)
	}
	var once sync.Once
	testBackupAfterSnapshot = func() {
		once.Do(func() {
			_ = os.Chmod(src, 0)
			// Let the 500 ms root check notice the change after the save.
			time.Sleep(700 * time.Millisecond)
		})
	}
	t.Cleanup(func() {
		testBackupAfterSnapshot = nil
		_ = os.Chmod(src, 0o755)
	})
	res := runSafetyBackup(t, backupRequest{Sources: []string{src}, Password: "pw"})
	if !res.Success || res.ExitCode != 0 {
		t.Fatalf("result = %+v, want success with the saved version", res)
	}
	if _, ok := res.Data["unreadable"]; ok {
		t.Fatalf("unreadable = %#v, want absent", res.Data["unreadable"])
	}
	if n := len(snapshotIDs(t, open())); n != 1 {
		t.Fatalf("snapshots saved = %d, want 1", n)
	}
}

func TestBackupSkipIfUnchangedStillReportsSkippedFiles(t *testing.T) {
	skipPermissionTest(t)
	_, open := setupSafetyRepo(t)
	src := sourceDir(t)
	if err := os.WriteFile(filepath.Join(src, "ok.txt"), []byte("ok"), 0o600); err != nil {
		t.Fatal(err)
	}
	denied := filepath.Join(src, "denied.txt")
	if err := os.WriteFile(denied, []byte("x"), 0o600); err != nil {
		t.Fatal(err)
	}
	chmodCleanup(t, denied, 0)
	first := runSafetyBackup(t, backupRequest{Sources: []string{src}, Password: "pw"})
	if !first.Success {
		t.Fatalf("first backup = %+v", first)
	}
	second := runSafetyBackup(t, backupRequest{Sources: []string{src}, Password: "pw", SkipIfUnchanged: true})
	if !second.Success || second.ExitCode != 3 {
		t.Fatalf("second backup = %+v, want success with skipped files", second)
	}
	if second.Data["snapshot_skipped"] != true {
		t.Fatalf("snapshot_skipped = %#v, want true", second.Data["snapshot_skipped"])
	}
	if second.Data["skipped_count"] != float64(1) {
		t.Fatalf("skipped_count = %#v, want 1", second.Data["skipped_count"])
	}
	if n := len(snapshotIDs(t, open())); n != 1 {
		t.Fatalf("snapshots saved = %d, want 1", n)
	}
}

func TestBackupDryRunEmptyFolderStops(t *testing.T) {
	_, open := setupSafetyRepo(t)
	res := runSafetyBackup(t, backupRequest{Sources: []string{sourceDir(t)}, Password: "pw", DryRun: true})
	if res.Success || res.Code != "SOURCE_EMPTY" {
		t.Fatalf("result = %+v, want SOURCE_EMPTY", res)
	}
	if n := len(snapshotIDs(t, open())); n != 0 {
		t.Fatalf("snapshots saved = %d, want 0", n)
	}
}

func TestBackupPreSkippedMergedIntoSkippedReport(t *testing.T) {
	_, open := setupSafetyRepo(t)
	src := sourceDir(t)
	skippedPath := filepath.Join(src, "icloud-only.txt")
	if err := os.WriteFile(skippedPath, []byte("placeholder"), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(src, "keep.txt"), []byte("data"), 0o600); err != nil {
		t.Fatal(err)
	}
	res := runSafetyBackup(t, backupRequest{
		Sources: []string{src}, Password: "pw",
		SkipIfUnchanged: true,
		PreSkipped: []resticops.SourceIssue{
			{Path: skippedPath, Reason: "other"},
		},
	})
	if !res.Success || res.ExitCode != 3 || res.Code != "INCOMPLETE_SOURCE_DATA" {
		t.Fatalf("result = %+v, want success exit 3 INCOMPLETE_SOURCE_DATA", res)
	}
	if got := res.Data["skipped_count"]; got != float64(1) {
		t.Fatalf("skipped_count = %#v, want 1", got)
	}
	list, _ := res.Data["skipped"].([]interface{})
	if len(list) != 1 || !hasReason(list, "other") {
		t.Fatalf("skipped = %#v, want one other entry", res.Data["skipped"])
	}
	if n := len(snapshotIDs(t, open())); n != 1 {
		t.Fatalf("snapshots saved = %d, want 1", n)
	}
}

// Pre-skipped entries inside a source do not hide the fact
// that no real file remains. Every real file skipped stops with SOURCE_EMPTY
// and saves no version, rather than saving an empty version.
func TestBackupAllFilesPreSkippedStopsSourceEmpty(t *testing.T) {
	_, open := setupSafetyRepo(t)
	src := sourceDir(t)
	only := filepath.Join(src, "icloud-only.txt")
	if err := os.WriteFile(only, []byte("placeholder"), 0o600); err != nil {
		t.Fatal(err)
	}
	res := runSafetyBackup(t, backupRequest{
		Sources: []string{src}, Password: "pw",
		PreSkipped: []resticops.SourceIssue{
			{Path: only, Reason: "missing"},
		},
	})
	if res.Success || res.Code != "SOURCE_EMPTY" || res.Data["all_excluded"] != true {
		t.Fatalf("result = %+v, want SOURCE_EMPTY with all_excluded", res)
	}
	if got := res.Data["skipped_count"]; got != float64(0) {
		t.Fatalf("skipped_count = %#v, want 0", got)
	}
	if n := len(snapshotIDs(t, open())); n != 0 {
		t.Fatalf("snapshots saved = %d, want none", n)
	}
}

func TestBackupPreSkippedValidatesReasonsAndPaths(t *testing.T) {
	_, open := setupSafetyRepo(t)
	src := sourceDir(t)
	keep := filepath.Join(src, "keep.txt")
	if err := os.WriteFile(keep, []byte("data"), 0o600); err != nil {
		t.Fatal(err)
	}
	a := filepath.Join(src, "a.txt")
	b := filepath.Join(src, "b.txt")
	c := filepath.Join(src, "c.txt")
	for _, p := range []string{a, b, c} {
		if err := os.WriteFile(p, []byte(p), 0o600); err != nil {
			t.Fatal(err)
		}
	}
	res := runSafetyBackup(t, backupRequest{
		Sources: []string{src}, Password: "pw",
		PreSkipped: []resticops.SourceIssue{
			{Path: "", Reason: "permission"},
			{Path: "  ", Reason: "missing"},
			{Path: a, Reason: "bogus"},
			{Path: b, Reason: "  "},
			{Path: c, Reason: " permission "},
		},
	})
	if !res.Success || res.ExitCode != 3 || res.Code != "INCOMPLETE_SOURCE_DATA" {
		t.Fatalf("result = %+v, want success exit 3", res)
	}
	if got := res.Data["skipped_count"]; got != float64(3) {
		t.Fatalf("skipped_count = %#v, want 3", got)
	}
	list, _ := res.Data["skipped"].([]interface{})
	if len(list) != 3 {
		t.Fatalf("skipped = %#v, want 3 entries", list)
	}
	reasons := map[string]string{}
	for _, raw := range list {
		entry, _ := raw.(map[string]interface{})
		path, _ := entry["path"].(string)
		reason, _ := entry["reason"].(string)
		if path == "" {
			t.Fatalf("blank path leaked into skipped: %#v", entry)
		}
		reasons[filepath.Base(path)] = reason
	}
	want := map[string]string{"a.txt": "other", "b.txt": "other", "c.txt": "permission"}
	for name, reason := range want {
		if reasons[name] != reason {
			t.Fatalf("reason for %s = %q, want %q (all=%v)", name, reasons[name], reason, reasons)
		}
	}
	if n := len(snapshotIDs(t, open())); n != 1 {
		t.Fatalf("snapshots saved = %d, want 1", n)
	}
}

func TestBackupPreSkippedOutsideSourcesIsDropped(t *testing.T) {
	_, open := setupSafetyRepo(t)
	src := sourceDir(t)
	writeBackupTestFile(t, filepath.Join(src, "keep.txt"), "keep")
	outsideDir := t.TempDir()
	outside := filepath.Join(outsideDir, "not-in-source.txt")
	if err := os.WriteFile(outside, []byte("x"), 0o600); err != nil {
		t.Fatal(err)
	}
	res := runSafetyBackup(t, backupRequest{
		Sources: []string{src}, Password: "pw",
		PreSkipped: []resticops.SourceIssue{
			{Path: outside, Reason: "missing"},
			// A sibling with a shared name prefix is not inside the source.
			{Path: src + "-sibling", Reason: "missing"},
		},
	})
	if !res.Success || res.ExitCode != 0 || res.Code != "" {
		t.Fatalf("result = %+v, want clean success", res)
	}
	if got := res.Data["skipped_count"]; got != float64(0) {
		t.Fatalf("skipped_count = %#v, want 0 (outside entries dropped)", got)
	}
	list, _ := res.Data["skipped"].([]interface{})
	if len(list) != 0 {
		t.Fatalf("skipped = %#v, want empty", list)
	}
	if n := len(snapshotIDs(t, open())); n != 1 {
		t.Fatalf("snapshots saved = %d, want 1", n)
	}
}

func TestBackupPreSkippedSourceRootStopsUnreadable(t *testing.T) {
	_, open := setupSafetyRepo(t)
	src := sourceDir(t)
	writeBackupTestFile(t, filepath.Join(src, "keep.txt"), "keep")
	res := runSafetyBackup(t, backupRequest{
		Sources: []string{src}, Password: "pw",
		PreSkipped: []resticops.SourceIssue{
			{Path: src, Reason: "permission"},
		},
	})
	if res.Success || res.Code != "SOURCE_UNREADABLE" {
		t.Fatalf("result = %+v, want SOURCE_UNREADABLE", res)
	}
	issues, _ := res.Data["unreadable"].([]interface{})
	if len(issues) != 1 {
		t.Fatalf("unreadable = %#v, want the chosen folder", res.Data["unreadable"])
	}
	issue, _ := issues[0].(map[string]interface{})
	if issue["path"] != src || issue["reason"] != "permission" {
		t.Fatalf("issue = %#v, want src permission", issue)
	}
	if n := len(snapshotIDs(t, open())); n != 0 {
		t.Fatalf("snapshots saved = %d, want none", n)
	}
}

func TestBackupPreSkippedListCappedAt500WithExactCount(t *testing.T) {
	_, open := setupSafetyRepo(t)
	src := sourceDir(t)
	if err := os.WriteFile(filepath.Join(src, "keep.txt"), []byte("data"), 0o600); err != nil {
		t.Fatal(err)
	}
	issues := make([]resticops.SourceIssue, 0, 520)
	for i := 0; i < 520; i++ {
		issues = append(issues, resticops.SourceIssue{
			Path:   filepath.Join(src, fmt.Sprintf("pre-%03d", i)),
			Reason: "missing",
		})
	}
	res := runSafetyBackup(t, backupRequest{
		Sources: []string{src}, Password: "pw", PreSkipped: issues,
	})
	if !res.Success || res.ExitCode != 3 || res.Code != "INCOMPLETE_SOURCE_DATA" {
		t.Fatalf("result = %+v, want success exit 3", res)
	}
	if got := res.Data["skipped_count"]; got != float64(520) {
		t.Fatalf("skipped_count = %#v, want 520", got)
	}
	list, _ := res.Data["skipped"].([]interface{})
	if len(list) != 500 {
		t.Fatalf("skipped list length = %d, want 500", len(list))
	}
	if n := len(snapshotIDs(t, open())); n != 1 {
		t.Fatalf("snapshots saved = %d, want 1", n)
	}
}

// A panic in a backup is its failure. The progress ends, and the next backup
// finds neither the engine nor the backup taken.
func TestPanicInABackupIsItsFailure(t *testing.T) {
	setupSafetyRepo(t)
	src := sourceDir(t)
	if err := os.WriteFile(filepath.Join(src, "a.txt"), []byte("data"), 0o600); err != nil {
		t.Fatal(err)
	}
	testBackupAfterSnapshot = func() { panic("cannot read top-secret-value") }
	t.Cleanup(func() { testBackupAfterSnapshot = nil })
	res := runSafetyBackup(t, backupRequest{Sources: []string{src}, Password: "pw"})
	if res.Success || res.Code != crash.Code || res.Error != crash.Message {
		t.Fatalf("result = %+v", res)
	}
	if p := CurrentBackupProgress(); p.Running || p.Phase != "failed" {
		t.Fatalf("progress = %+v", p)
	}
	testBackupAfterSnapshot = nil
	if res := runSafetyBackup(t, backupRequest{Sources: []string{src}, Password: "pw"}); !res.Success {
		t.Fatalf("the next backup = %+v", res)
	}
}
