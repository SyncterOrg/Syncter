//go:build !js

package engine

import (
	"context"
	"encoding/json"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/crash"
	"github.com/rclone/rclone/cmd/bisync"
)

func validSyncRequestJSON(t *testing.T, mutate func(map[string]interface{})) string {
	t.Helper()
	request := map[string]interface{}{
		"runId":               "run-1",
		"mode":                "copy",
		"sources":             []map[string]string{{"remote": "", "path": syncFixturePath("syncter-source")}},
		"destinations":        []map[string]string{{"remote": "syncter_conn_1", "path": "bucket/prefix"}},
		"dryRun":              false,
		"filters":             []string{"- .git/**"},
		"includeSourceFolder": true,
		"maxDelete":           100,
		"conflictSuffix":      ".syncter-conflict",
	}
	if mutate != nil {
		mutate(request)
	}
	encoded, err := json.Marshal(request)
	if err != nil {
		t.Fatalf("marshal request: %v", err)
	}
	return string(encoded)
}

func mustParseSyncRequest(t *testing.T, raw string) *syncStartRequest {
	t.Helper()
	request, err := parseSyncStartRequest(raw)
	if err != nil {
		t.Fatalf("parseSyncStartRequest() error = %v", err)
	}
	return request
}

// syncFixturePath builds an absolute local path for request fixtures on every
// platform: POSIX paths start with "/", while Windows rejects a leading slash
// as not absolute.
func syncFixturePath(parts ...string) string {
	root := "/"
	if runtime.GOOS == "windows" {
		root = `C:\`
	}
	return filepath.Join(append([]string{root}, parts...)...)
}

func TestValidateSyncRequest(t *testing.T) {
	request := mustParseSyncRequest(t, validSyncRequestJSON(t, nil))

	if request.RunID != "run-1" {
		t.Fatalf("RunID = %q, want run-1", request.RunID)
	}
	if request.Mode != syncModeCopy {
		t.Fatalf("Mode = %q, want copy", request.Mode)
	}
	if len(request.Sources) != 1 || len(request.Destinations) != 1 {
		t.Fatalf("unexpected endpoints: %#v", request)
	}
	if request.DryRun {
		t.Fatal("DryRun should default false in this fixture")
	}
	if request.MaxDelete != 100 {
		t.Fatalf("MaxDelete = %d, want 100", request.MaxDelete)
	}
	if len(request.Filters) != 1 || request.Filters[0] != "- .git/**" {
		t.Fatalf("Filters = %#v", request.Filters)
	}
	if !request.IncludeSourceFolder {
		t.Fatal("IncludeSourceFolder should be true in this fixture")
	}
	if request.ConflictSuffix != ".syncter-conflict" {
		t.Fatalf("ConflictSuffix = %q", request.ConflictSuffix)
	}
	if got := combineSyncDestinationPath("bucket/prefix", "/tmp/syncter-source", true); got != "bucket/prefix/syncter-source" {
		t.Fatalf("combined path = %q", got)
	}
}

func TestValidateSyncRequestNormalizesMode(t *testing.T) {
	request := mustParseSyncRequest(t, validSyncRequestJSON(t, func(request map[string]interface{}) {
		request["mode"] = "  MIRROR "
		request["runId"] = "  run-mirror "
	}))
	if request.Mode != syncModeMirror {
		t.Fatalf("Mode = %q, want mirror", request.Mode)
	}
	if request.RunID != "run-mirror" {
		t.Fatalf("RunID = %q, want run-mirror", request.RunID)
	}
}

func TestValidateSyncRequestErrors(t *testing.T) {
	tests := []struct {
		name   string
		raw    string
		mutate func(map[string]interface{})
		code   string
	}{
		{
			name: "invalid json",
			raw:  "{not-json",
			code: syncCodeInvalidInput,
		},
		{
			name: "missing run id",
			mutate: func(request map[string]interface{}) {
				request["runId"] = "  "
			},
			code: syncCodeInvalidRunID,
		},
		{
			name: "invalid mode",
			mutate: func(request map[string]interface{}) {
				request["mode"] = "bogus"
			},
			code: syncCodeInvalidMode,
		},
		{
			name: "missing sources",
			mutate: func(request map[string]interface{}) {
				request["sources"] = []map[string]string{}
			},
			code: syncCodeMissingSources,
		},
		{
			name: "missing destinations",
			mutate: func(request map[string]interface{}) {
				request["destinations"] = []map[string]string{}
			},
			code: syncCodeMissingDestinations,
		},
		{
			name: "empty source path",
			mutate: func(request map[string]interface{}) {
				request["sources"] = []map[string]string{{"remote": "", "path": " "}}
			},
			code: syncCodeEmptySourcePath,
		},
		{
			name: "relative source path",
			mutate: func(request map[string]interface{}) {
				request["sources"] = []map[string]string{{"remote": "", "path": "relative/source"}}
			},
			code: syncCodeSourceNotAbsolute,
		},
		{
			name: "empty destination path",
			mutate: func(request map[string]interface{}) {
				request["destinations"] = []map[string]string{{"remote": "remote", "path": ""}}
			},
			code: syncCodeEmptyDestinationPath,
		},
		{
			name: "negative max delete",
			mutate: func(request map[string]interface{}) {
				request["maxDelete"] = -1
			},
			code: syncCodeInvalidMaxDelete,
		},
		{
			name: "malformed filter",
			mutate: func(request map[string]interface{}) {
				request["filters"] = []string{"not-a-rule"}
			},
			code: syncCodeInvalidFilter,
		},
		{
			name: "same local root",
			mutate: func(request map[string]interface{}) {
				request["includeSourceFolder"] = false
				request["destinations"] = []map[string]string{{"remote": "local", "path": syncFixturePath("syncter-source")}}
			},
			code: syncCodeSourceDestSame,
		},
		{
			name: "same root via include source folder",
			mutate: func(request map[string]interface{}) {
				request["includeSourceFolder"] = true
				request["destinations"] = []map[string]string{{"remote": "local", "path": syncFixturePath()}}
			},
			code: syncCodeSourceDestSame,
		},
		{
			name: "nested local root",
			mutate: func(request map[string]interface{}) {
				request["includeSourceFolder"] = false
				request["destinations"] = []map[string]string{{"remote": "local", "path": syncFixturePath("syncter-source", "child")}}
			},
			code: syncCodeSourceDestNested,
		},
	}

	for _, test := range tests {
		t.Run(test.name, func(t *testing.T) {
			raw := test.raw
			if raw == "" {
				raw = validSyncRequestJSON(t, test.mutate)
			}
			_, err := parseSyncStartRequest(raw)
			if err == nil {
				t.Fatal("parseSyncStartRequest() error = nil, want validation error")
			}
			if got := syncErrorCode(err); got != test.code {
				t.Fatalf("error code = %q, want %q (error: %v)", got, test.code, err)
			}
		})
	}
}

func TestValidateSyncPaths(t *testing.T) {
	tests := []struct {
		name     string
		dest     string
		source   string
		include  bool
		expected string
	}{
		{"include folder", "bucket/prefix", "/tmp/source", true, "bucket/prefix/source"},
		{"include folder trailing slash", "bucket/prefix/", "/tmp/source", true, "bucket/prefix/source"},
		{"exclude folder", "bucket/prefix", "/tmp/source", false, "bucket/prefix"},
		{"root source has no basename", "bucket/prefix", "/", true, "bucket/prefix"},
		{"empty destination", "", "/tmp/source", true, "source"},
		{"local absolute destination", "/backup", "/tmp/source", true, "/backup/source"},
	}
	for _, test := range tests {
		t.Run(test.name, func(t *testing.T) {
			if got := combineSyncDestinationPath(test.dest, test.source, test.include); got != test.expected {
				t.Fatalf("combineSyncDestinationPath() = %q, want %q", got, test.expected)
			}
		})
	}

	if !syncPathNested("/a", "/a/b") {
		t.Fatal("expected /a/b to be nested under /a")
	}
	if !syncPathNested("/a", "/a/b") {
		t.Fatal("expected /a/b to be nested under /a")
	}
	if syncPathNested("/a", "/ab") {
		t.Fatal("/ab must not be treated as nested under /a")
	}
	if !syncEndpointsNested(
		syncEndpoint{Remote: "local", Path: "/a"},
		syncEndpoint{Remote: "", Path: "/a/b"},
	) {
		t.Fatal("expected local and empty remotes to share a namespace")
	}
	if syncEndpointsNested(
		syncEndpoint{Remote: "remote-a", Path: "/a"},
		syncEndpoint{Remote: "remote-b", Path: "/a/b"},
	) {
		t.Fatal("different rclone remotes must not be treated as nested")
	}
	if !syncEndpointsSame(
		syncEndpoint{Remote: "LOCAL", Path: "/a/"},
		syncEndpoint{Remote: "", Path: "/a"},
	) {
		t.Fatal("expected normalized local endpoints to be equal")
	}
}

func TestSyncManagerMaxDeleteGuard(t *testing.T) {
	source := map[string]int64{"a.txt": 1, "b.txt": 2}
	destination := map[string]int64{"a.txt": 1, "b.txt": 2, "old.txt": 3, "older.txt": 4}
	if got := countDestinationOnly(source, destination); got != 2 {
		t.Fatalf("countDestinationOnly() = %d, want 2", got)
	}
	if got := countDestinationOnly(source, source); got != 0 {
		t.Fatalf("countDestinationOnly(equal) = %d, want 0", got)
	}

	if err := checkMaxDeleteGuard(100, 100); err != nil {
		t.Fatalf("guard at exact limit returned %v", err)
	}
	if err := checkMaxDeleteGuard(101, 100); err == nil {
		t.Fatal("guard above limit returned nil")
	} else if code := syncErrorCode(err); code != syncCodeMaxDeleteExceeded {
		t.Fatalf("guard error code = %q, want %q", code, syncCodeMaxDeleteExceeded)
	}
	if err := checkMaxDeleteGuard(101, 0); err != nil {
		t.Fatalf("guard with zero maxDelete (unlimited) returned %v", err)
	}
}

func TestSyncManagerRunStateTransitions(t *testing.T) {
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	run := newSyncRun(&syncStartRequest{RunID: "state", Mode: syncModeCopy}, ctx, cancel)

	snapshot := run.snapshot()
	if snapshot.Status != syncStatusRunning || snapshot.Phase != "queued" {
		t.Fatalf("initial snapshot = %#v", snapshot)
	}
	if snapshot.StartedAt == "" || snapshot.FinishedAt != "" {
		t.Fatalf("initial timestamps = %#v", snapshot)
	}

	run.reportPhase("copying")
	run.reportTotals(10, 1000)
	run.reportProgress(5, 500)
	run.reportCurrentPath("dir/file.txt")
	snapshot = run.snapshot()
	if snapshot.Phase != "copying" || snapshot.TotalFiles != 10 || snapshot.TotalBytes != 1000 ||
		snapshot.FilesDone != 5 || snapshot.BytesDone != 500 || snapshot.CurrentPath != "dir/file.txt" {
		t.Fatalf("running snapshot = %#v", snapshot)
	}

	run.finish(nil, false)
	snapshot = run.snapshot()
	if snapshot.Status != syncStatusSuccess || snapshot.Phase != "done" {
		t.Fatalf("success snapshot = %#v", snapshot)
	}
	if snapshot.FilesDone != 10 || snapshot.BytesDone != 1000 {
		t.Fatalf("success counters = %#v", snapshot)
	}
	if snapshot.FinishedAt == "" || snapshot.CurrentPath != "" {
		t.Fatalf("success timestamps = %#v", snapshot)
	}

	run.reportPhase("failed")
	run.reportProgress(1, 1)
	if snapshot = run.snapshot(); snapshot.Status != syncStatusSuccess || snapshot.Phase != "done" {
		t.Fatalf("finished run accepted progress = %#v", snapshot)
	}
}

func TestSyncManagerFailureAndCancellation(t *testing.T) {
	t.Run("failure", func(t *testing.T) {
		ctx, cancel := context.WithCancel(context.Background())
		defer cancel()
		run := newSyncRun(&syncStartRequest{RunID: "failed", Mode: syncModeMirror}, ctx, cancel)
		run.reportTotals(1, 1)
		run.finish(newSyncError(syncCodeSyncError, "boom"), false)

		snapshot := run.snapshot()
		if snapshot.Status != syncStatusFailed || snapshot.Phase != "failed" {
			t.Fatalf("failure snapshot = %#v", snapshot)
		}
		if !strings.Contains(snapshot.Error, syncCodeSyncError) || !strings.Contains(snapshot.Error, "boom") {
			t.Fatalf("failure error = %q", snapshot.Error)
		}
	})

	t.Run("cancel and double cancel", func(t *testing.T) {
		ctx, cancel := context.WithCancel(context.Background())
		run := newSyncRun(&syncStartRequest{RunID: "cancelled", Mode: syncModeCopy}, ctx, cancel)
		run.reportTotals(10, 10)

		run.cancelRun()
		if ctx.Err() != context.Canceled {
			t.Fatalf("run context error = %v, want context.Canceled", ctx.Err())
		}
		run.cancelRun()
		run.reportPhase("copying")
		snapshot := run.snapshot()
		if snapshot.Status != syncStatusRunning || snapshot.Phase != "cancelling" {
			t.Fatalf("cancel snapshot = %#v, want a run that is stopping", snapshot)
		}
		run.finish(nil, false)
		if snapshot = run.snapshot(); snapshot.Status != syncStatusCancelled || snapshot.Phase != "cancelled" {
			t.Fatalf("finish after cancel = %#v", snapshot)
		}
	})

	t.Run("cancel after success", func(t *testing.T) {
		ctx, cancel := context.WithCancel(context.Background())
		run := newSyncRun(&syncStartRequest{RunID: "done", Mode: syncModeCopy}, ctx, cancel)
		run.finish(nil, false)
		run.cancelRun()
		if snapshot := run.snapshot(); snapshot.Status != syncStatusSuccess {
			t.Fatalf("cancel after success changed state = %#v", snapshot)
		}
		if ctx.Err() != nil {
			t.Fatalf("cancel after success cancelled context: %v", ctx.Err())
		}
	})
}

type fakeSyncRunner struct {
	run func(context.Context, *syncStartRequest, syncReporter) error
}

func (f *fakeSyncRunner) Run(ctx context.Context, req *syncStartRequest, reporter syncReporter) error {
	if f.run == nil {
		return nil
	}
	return f.run(ctx, req, reporter)
}

func waitForSyncStatus(t *testing.T, manager *syncRunManager, runID, status string) *syncPollData {
	t.Helper()
	deadline := time.Now().Add(3 * time.Second)
	for time.Now().Before(deadline) {
		snapshot, err := manager.Poll(runID)
		if err != nil {
			t.Fatalf("Poll(%q) error = %v", runID, err)
		}
		if snapshot.Status == status {
			return snapshot
		}
		time.Sleep(5 * time.Millisecond)
	}
	t.Fatalf("timed out waiting for run %q status %q", runID, status)
	return nil
}

func TestSyncManagerStartPollCancel(t *testing.T) {
	started := make(chan struct{})
	release := make(chan struct{})
	stateDir := t.TempDir()
	manager := newSyncRunManager(&fakeSyncRunner{run: func(ctx context.Context, req *syncStartRequest, reporter syncReporter) error {
		if req.RunID == "again" {
			return nil
		}
		close(started)
		reporter.reportPhase("copying")
		reporter.reportTotals(2, 100)
		reporter.reportProgress(1, 50)
		reporter.reportCurrentPath("file-one.txt")
		<-ctx.Done()
		<-release
		return ctx.Err()
	}})

	runID, err := manager.Start(validSyncRequestJSON(t, func(request map[string]interface{}) {
		request["stateDir"] = stateDir
	}))
	if err != nil {
		t.Fatalf("Start() error = %v", err)
	}
	select {
	case <-started:
	case <-time.After(2 * time.Second):
		t.Fatal("runner did not start")
	}

	snapshot, err := manager.Poll(runID)
	if err != nil {
		t.Fatalf("Poll() error = %v", err)
	}
	if snapshot.Status != syncStatusRunning || snapshot.Phase != "copying" ||
		snapshot.FilesDone != 1 || snapshot.TotalFiles != 2 ||
		snapshot.BytesDone != 50 || snapshot.TotalBytes != 100 ||
		snapshot.CurrentPath != "file-one.txt" {
		t.Fatalf("poll snapshot = %#v", snapshot)
	}

	// Until its runner has returned the run still counts as running, and the
	// pair cannot start again beside it.
	cancelled, err := manager.Cancel(runID)
	if err != nil {
		t.Fatalf("Cancel() error = %v", err)
	}
	if cancelled.Status != syncStatusRunning || cancelled.Phase != "cancelling" {
		t.Fatalf("cancel status = %q phase %q", cancelled.Status, cancelled.Phase)
	}
	again := validSyncRequestJSON(t, func(request map[string]interface{}) {
		request["runId"], request["stateDir"] = "again", stateDir
	})
	if _, err := manager.Start(again); syncErrorCode(err) != syncCodeRunExists {
		t.Fatalf("second start beside a stopping run = %v, want RUN_EXISTS", err)
	}
	close(release)
	waitForSyncStatus(t, manager, runID, syncStatusCancelled)
	if again, err := manager.Cancel(runID); err != nil || again.Status != syncStatusCancelled {
		t.Fatalf("second Cancel() = %#v, %v", again, err)
	}
	if _, err := manager.Start(again); err != nil {
		t.Fatalf("start after the run ended: %v", err)
	}
}

func TestSyncManagerFailureAndPanic(t *testing.T) {
	t.Run("runner error", func(t *testing.T) {
		manager := newSyncRunManager(&fakeSyncRunner{run: func(ctx context.Context, req *syncStartRequest, reporter syncReporter) error {
			reporter.reportPhase("mirroring")
			return newSyncError(syncCodeSyncError, "disk on fire")
		}})
		runID, err := manager.Start(validSyncRequestJSON(t, nil))
		if err != nil {
			t.Fatalf("Start() error = %v", err)
		}
		snapshot := waitForSyncStatus(t, manager, runID, syncStatusFailed)
		if !strings.Contains(snapshot.Error, "disk on fire") {
			t.Fatalf("failure error = %q", snapshot.Error)
		}
	})

	t.Run("runner panic", func(t *testing.T) {
		manager := newSyncRunManager(&fakeSyncRunner{run: func(ctx context.Context, req *syncStartRequest, reporter syncReporter) error {
			panic("cannot read top-secret-value")
		}})
		runID, err := manager.Start(validSyncRequestJSON(t, nil))
		if err != nil {
			t.Fatalf("Start() error = %v", err)
		}
		snapshot := waitForSyncStatus(t, manager, runID, syncStatusFailed)
		if snapshot.Error != crash.Code+": "+crash.Message {
			t.Fatalf("panic error = %q", snapshot.Error)
		}
	})
}

func TestSyncManagerDuplicateAndUnknownRuns(t *testing.T) {
	manager := newSyncRunManager(&fakeSyncRunner{})
	raw := validSyncRequestJSON(t, nil)
	runID, err := manager.Start(raw)
	if err != nil {
		t.Fatalf("Start() error = %v", err)
	}
	waitForSyncStatus(t, manager, runID, syncStatusSuccess)

	if _, err := manager.Start(raw); err == nil {
		t.Fatal("duplicate Start() returned nil error")
	} else if code := syncErrorCode(err); code != syncCodeRunExists {
		t.Fatalf("duplicate error code = %q, want %q", code, syncCodeRunExists)
	}

	if _, err := manager.Poll("missing"); err == nil {
		t.Fatal("Poll(missing) returned nil error")
	} else if code := syncErrorCode(err); code != syncCodeRunNotFound {
		t.Fatalf("poll missing code = %q, want %q", code, syncCodeRunNotFound)
	}
	if _, err := manager.Cancel("missing"); err == nil {
		t.Fatal("Cancel(missing) returned nil error")
	} else if code := syncErrorCode(err); code != syncCodeRunNotFound {
		t.Fatalf("cancel missing code = %q, want %q", code, syncCodeRunNotFound)
	}
	if _, err := manager.Poll(" "); err == nil {
		t.Fatal("Poll(empty) returned nil error")
	} else if code := syncErrorCode(err); code != syncCodeInvalidRunID {
		t.Fatalf("poll empty code = %q, want %q", code, syncCodeInvalidRunID)
	}
}

func TestSyncManagerRetention(t *testing.T) {
	manager := newSyncRunManager(&fakeSyncRunner{})
	runID, err := manager.Start(validSyncRequestJSON(t, nil))
	if err != nil {
		t.Fatalf("Start() error = %v", err)
	}
	waitForSyncStatus(t, manager, runID, syncStatusSuccess)

	manager.mu.Lock()
	if _, exists := manager.runs[runID]; !exists {
		manager.mu.Unlock()
		t.Fatal("finished run was removed before retention")
	}
	manager.pruneLocked(time.Now().Add(2 * defaultSyncRetention))
	_, exists := manager.runs[runID]
	manager.mu.Unlock()
	if exists {
		t.Fatal("finished run was not pruned after retention")
	}
	if _, err := manager.Poll(runID); err == nil {
		t.Fatal("Poll() after retention returned nil error")
	} else if code := syncErrorCode(err); code != syncCodeRunNotFound {
		t.Fatalf("poll after retention code = %q", code)
	}
}

func TestSyncManagerStartValidatesBeforeRunning(t *testing.T) {
	called := false
	manager := newSyncRunManager(&fakeSyncRunner{run: func(ctx context.Context, req *syncStartRequest, reporter syncReporter) error {
		called = true
		return nil
	}})
	if _, err := manager.Start("{}"); err == nil {
		t.Fatal("Start({}) returned nil error")
	}
	if called {
		t.Fatal("runner was called for an invalid request")
	}
}

func TestSyncTrashDir(t *testing.T) {
	tests := []struct {
		name       string
		destPath   string
		trashPath  string
		destRemote string
		want       string
	}{
		{
			name:       "remote sibling",
			destPath:   "bucket/prefix",
			trashPath:  "_syncter-trash",
			destRemote: "syncter_conn_1",
			want:       "syncter_conn_1:bucket/_syncter-trash/prefix",
		},
		{
			name:      "local sibling",
			destPath:  "/tmp/docs",
			trashPath: "_syncter-trash",
			want:      ":local:" + filepath.Join("/tmp", "_syncter-trash", "docs"),
		},
		{
			name:      "local root",
			destPath:  "/tmp",
			trashPath: "_syncter-trash",
			want:      ":local:" + filepath.Join("/", "_syncter-trash", "tmp"),
		},
	}
	for _, test := range tests {
		t.Run(test.name, func(t *testing.T) {
			got, err := syncTrashDir(test.destPath, test.trashPath, test.destRemote)
			if err != nil {
				t.Fatalf("syncTrashDir() error = %v", err)
			}
			if got != test.want {
				t.Fatalf("syncTrashDir() = %q, want %q", got, test.want)
			}
		})
	}

	if _, err := syncTrashDir("/tmp/docs", "../escape", ""); err == nil {
		t.Fatal("syncTrashDir() accepted parent traversal")
	}
}

type syncTestReporter struct{}

func (syncTestReporter) reportPhase(string)            {}
func (syncTestReporter) reportTotals(uint64, uint64)   {}
func (syncTestReporter) reportProgress(uint64, uint64) {}
func (syncTestReporter) reportCurrentPath(string)      {}

func TestRcloneSyncRunnerMirrorWritesTrash(t *testing.T) {
	root := t.TempDir()
	src := filepath.Join(root, "src")
	dst := filepath.Join(root, "dst")
	for _, dir := range []string{src, dst} {
		if err := os.MkdirAll(dir, 0o755); err != nil {
			t.Fatalf("mkdir %s: %v", dir, err)
		}
	}
	if err := os.WriteFile(filepath.Join(src, "changed.txt"), []byte("new"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dst, "changed.txt"), []byte("old"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dst, "extra.txt"), []byte("extra"), 0o644); err != nil {
		t.Fatal(err)
	}
	// Linux stamps two quick writes with identical mtimes (coarse inode
	// timestamps), and rclone treats same-size files with equal mtimes as
	// unchanged. Age the destination copy so the source is unambiguously
	// newer on every platform.
	past := time.Now().Add(-2 * time.Second)
	if err := os.Chtimes(filepath.Join(dst, "changed.txt"), past, past); err != nil {
		t.Fatal(err)
	}

	req := &syncStartRequest{
		RunID:        "mirror-trash",
		Mode:         syncModeMirror,
		Sources:      []syncEndpoint{{Path: src}},
		Destinations: []syncEndpoint{{Path: dst}},
		TrashPath:    "_syncter-trash",
	}
	runner := &rcloneSyncRunner{}
	if err := runner.Run(context.Background(), req, syncTestReporter{}); err != nil {
		t.Fatalf("run mirror: %v", err)
	}

	got, err := os.ReadFile(filepath.Join(dst, "changed.txt"))
	if err != nil || string(got) != "new" {
		t.Fatalf("changed.txt = %q, %v; want new", got, err)
	}
	if _, err := os.Stat(filepath.Join(dst, "extra.txt")); !os.IsNotExist(err) {
		t.Fatalf("extra.txt still exists or stat error: %v", err)
	}

	var trashFiles []string
	_ = filepath.WalkDir(filepath.Join(root, "_syncter-trash"), func(path string, d os.DirEntry, err error) error {
		if err == nil && !d.IsDir() {
			trashFiles = append(trashFiles, path)
		}
		return nil
	})
	if len(trashFiles) < 2 {
		t.Fatalf("trash files = %v; want at least changed.txt and extra.txt", trashFiles)
	}
}

func TestRcloneSyncRunnerCopyNeverOverwrites(t *testing.T) {
	root := t.TempDir()
	src := filepath.Join(root, "src")
	dst := filepath.Join(root, "dst")
	for _, dir := range []string{src, dst} {
		if err := os.MkdirAll(dir, 0o755); err != nil {
			t.Fatalf("mkdir %s: %v", dir, err)
		}
	}
	if err := os.WriteFile(filepath.Join(src, "changed.txt"), []byte("new"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(src, "new.txt"), []byte("new file"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dst, "changed.txt"), []byte("old"), 0o644); err != nil {
		t.Fatal(err)
	}

	req := &syncStartRequest{
		RunID:        "copy-no-overwrite",
		Mode:         syncModeCopy,
		Sources:      []syncEndpoint{{Path: src}},
		Destinations: []syncEndpoint{{Path: dst}},
	}
	if err := (&rcloneSyncRunner{}).Run(context.Background(), req, syncTestReporter{}); err != nil {
		t.Fatalf("run copy: %v", err)
	}

	got, err := os.ReadFile(filepath.Join(dst, "changed.txt"))
	if err != nil || string(got) != "old" {
		t.Fatalf("changed.txt = %q, %v; want old (never overwrite)", got, err)
	}
	if got, err := os.ReadFile(filepath.Join(dst, "new.txt")); err != nil || string(got) != "new file" {
		t.Fatalf("new.txt = %q, %v; want new file", got, err)
	}
}

func TestRcloneSyncRunnerMoveDeletesSourceAfterCopy(t *testing.T) {
	root := t.TempDir()
	src := filepath.Join(root, "src")
	dst := filepath.Join(root, "dst")
	for _, dir := range []string{src, dst} {
		if err := os.MkdirAll(dir, 0o755); err != nil {
			t.Fatalf("mkdir %s: %v", dir, err)
		}
	}
	if err := os.WriteFile(filepath.Join(src, "move.txt"), []byte("payload"), 0o644); err != nil {
		t.Fatal(err)
	}

	req := &syncStartRequest{
		RunID:        "move-1",
		Mode:         syncModeMove,
		Sources:      []syncEndpoint{{Path: src}},
		Destinations: []syncEndpoint{{Path: dst}},
	}
	if err := (&rcloneSyncRunner{}).Run(context.Background(), req, syncTestReporter{}); err != nil {
		t.Fatalf("run move: %v", err)
	}
	if _, err := os.Stat(filepath.Join(src, "move.txt")); !os.IsNotExist(err) {
		t.Fatalf("source file still exists or stat error: %v", err)
	}
	if got, err := os.ReadFile(filepath.Join(dst, "move.txt")); err != nil || string(got) != "payload" {
		t.Fatalf("dest move.txt = %q, %v; want payload", got, err)
	}
}

func TestRcloneSyncRunnerTwoWayResyncAndPropagate(t *testing.T) {
	root := t.TempDir()
	left := filepath.Join(root, "left")
	right := filepath.Join(root, "right")
	workdir := filepath.Join(root, "bisync-work")
	for _, dir := range []string{left, right, workdir} {
		if err := os.MkdirAll(dir, 0o755); err != nil {
			t.Fatalf("mkdir %s: %v", dir, err)
		}
	}
	if err := os.WriteFile(filepath.Join(left, "left.txt"), []byte("left"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(right, "right.txt"), []byte("right"), 0o644); err != nil {
		t.Fatal(err)
	}

	req := &syncStartRequest{
		RunID:        "two-way-1",
		Mode:         syncModeTwoWay,
		Sources:      []syncEndpoint{{Path: left}},
		Destinations: []syncEndpoint{{Path: right}},
		Workdir:      workdir,
		Resync:       true,
		ResyncMode:   "newer",
		MaxDelete:    10,
	}
	if err := (&rcloneSyncRunner{}).Run(context.Background(), req, syncTestReporter{}); err != nil {
		t.Fatalf("resync: %v", err)
	}
	for _, file := range []string{
		filepath.Join(left, "right.txt"),
		filepath.Join(right, "left.txt"),
	} {
		if _, err := os.Stat(file); err != nil {
			t.Fatalf("resync missing %s: %v", file, err)
		}
	}

	if err := os.WriteFile(filepath.Join(left, "second.txt"), []byte("second"), 0o644); err != nil {
		t.Fatal(err)
	}
	req.RunID = "two-way-2"
	req.Resync = false
	if err := (&rcloneSyncRunner{}).Run(context.Background(), req, syncTestReporter{}); err != nil {
		t.Fatalf("incremental: %v", err)
	}
	if got, err := os.ReadFile(filepath.Join(right, "second.txt")); err != nil || string(got) != "second" {
		t.Fatalf("right/second.txt = %q, %v; want second", got, err)
	}
}

func TestValidateTwoWayRequest(t *testing.T) {
	t.Run("requires one endpoint", func(t *testing.T) {
		raw := validSyncRequestJSON(t, func(request map[string]interface{}) {
			request["mode"] = "twoWay"
			request["workdir"] = t.TempDir()
			request["sources"] = []map[string]string{
				{"remote": "", "path": syncFixturePath("a")},
				{"remote": "", "path": syncFixturePath("b")},
			}
		})
		_, err := parseSyncStartRequest(raw)
		if err == nil || syncErrorCode(err) != syncCodeInvalidInput {
			t.Fatalf("parse error = %v, want %s", err, syncCodeInvalidInput)
		}
	})

	t.Run("requires workdir", func(t *testing.T) {
		raw := validSyncRequestJSON(t, func(request map[string]interface{}) {
			request["mode"] = "twoWay"
			request["workdir"] = ""
		})
		_, err := parseSyncStartRequest(raw)
		if err == nil || syncErrorCode(err) != syncCodeInvalidInput {
			t.Fatalf("parse error = %v, want %s", err, syncCodeInvalidInput)
		}
	})

	t.Run("max delete is a percent", func(t *testing.T) {
		raw := validSyncRequestJSON(t, func(request map[string]interface{}) {
			request["mode"] = "twoWay"
			request["workdir"] = t.TempDir()
			request["maxDelete"] = 101
		})
		_, err := parseSyncStartRequest(raw)
		if err == nil || syncErrorCode(err) != syncCodeInvalidMaxDelete {
			t.Fatalf("parse error = %v, want %s", err, syncCodeInvalidMaxDelete)
		}
	})
}

func TestParseBisyncOptions(t *testing.T) {
	if got := parseBisyncPrefer("newer", bisync.PreferNone); got != bisync.PreferNewer {
		t.Fatalf("prefer newer = %v", got)
	}
	if got := parseBisyncPrefer("path2", bisync.PreferNone); got != bisync.PreferPath2 {
		t.Fatalf("prefer path2 = %v", got)
	}
	if got := parseBisyncPrefer("bogus", bisync.PreferNone); got != bisync.PreferNone {
		t.Fatalf("prefer fallback = %v", got)
	}
	if got := parseBisyncConflictLoser("delete"); got != bisync.ConflictLoserDelete {
		t.Fatalf("conflict loser delete = %v", got)
	}
	if got := parseBisyncConflictLoser("bogus"); got != bisync.ConflictLoserNumber {
		t.Fatalf("conflict loser default = %v", got)
	}
}

func TestRcloneSyncRunnerTwoWayDeletionGoesToTrash(t *testing.T) {
	root := syncTempDir(t, "syncter-bisync-")
	left := filepath.Join(root, "left")
	right := filepath.Join(root, "right")
	workdir := filepath.Join(root, "bisync-work")
	for _, dir := range []string{left, right, workdir} {
		if err := os.MkdirAll(dir, 0o755); err != nil {
			t.Fatalf("mkdir %s: %v", dir, err)
		}
	}
	if err := os.WriteFile(filepath.Join(left, "gone.txt"), []byte("gone"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(left, "keep.txt"), []byte("keep"), 0o644); err != nil {
		t.Fatal(err)
	}

	req := &syncStartRequest{
		RunID:        "two-way-trash-1",
		Mode:         syncModeTwoWay,
		Sources:      []syncEndpoint{{Path: left}},
		Destinations: []syncEndpoint{{Path: right}},
		Workdir:      workdir,
		Resync:       true,
		ResyncMode:   "newer",
		MaxDelete:    100,
		TrashPath:    "_syncter-trash",
	}
	if err := (&rcloneSyncRunner{}).Run(context.Background(), req, syncTestReporter{}); err != nil {
		t.Fatalf("resync: %v", err)
	}
	if err := os.Remove(filepath.Join(left, "gone.txt")); err != nil {
		t.Fatal(err)
	}
	req.RunID = "two-way-trash-2"
	req.Resync = false
	if err := (&rcloneSyncRunner{}).Run(context.Background(), req, syncTestReporter{}); err != nil {
		t.Fatalf("delete propagation: %v", err)
	}
	if _, err := os.Stat(filepath.Join(right, "gone.txt")); !os.IsNotExist(err) {
		t.Fatalf("right/gone.txt still exists or stat error: %v", err)
	}
	var found bool
	_ = filepath.WalkDir(filepath.Join(root, "_syncter-trash"), func(path string, d os.DirEntry, err error) error {
		if err == nil && !d.IsDir() && strings.Contains(filepath.Base(path), "gone.txt") {
			found = true
		}
		return nil
	})
	if !found {
		t.Fatal("deleted two-way file was not found in trash")
	}
}

type syncConflictTestReporter struct {
	conflicts []syncConflictInfo
}

func (r *syncConflictTestReporter) reportPhase(string)            {}
func (r *syncConflictTestReporter) reportTotals(uint64, uint64)   {}
func (r *syncConflictTestReporter) reportProgress(uint64, uint64) {}
func (r *syncConflictTestReporter) reportCurrentPath(string)      {}
func (r *syncConflictTestReporter) reportConflicts(conflicts []syncConflictInfo) {
	r.conflicts = append([]syncConflictInfo(nil), conflicts...)
}

func TestRcloneSyncRunnerTwoWayReportsConflicts(t *testing.T) {
	root := syncTempDir(t, "syncter-conflict-")
	left := filepath.Join(root, "left")
	right := filepath.Join(root, "right")
	workdir := filepath.Join(root, "work")
	for _, dir := range []string{left, right, workdir} {
		if err := os.MkdirAll(dir, 0o755); err != nil {
			t.Fatalf("mkdir %s: %v", dir, err)
		}
	}
	if err := os.WriteFile(filepath.Join(left, "file.txt"), []byte("base"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(left, "stable.txt"), []byte("stable"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(right, "stable.txt"), []byte("stable"), 0o644); err != nil {
		t.Fatal(err)
	}
	req := &syncStartRequest{
		RunID:           "conflict-1",
		Mode:            syncModeTwoWay,
		Sources:         []syncEndpoint{{Path: left}},
		Destinations:    []syncEndpoint{{Path: right}},
		Workdir:         workdir,
		Resync:          true,
		ResyncMode:      "newer",
		MaxDelete:       100,
		ConflictResolve: "none",
		ConflictLoser:   "num",
	}
	if err := (&rcloneSyncRunner{}).Run(context.Background(), req, &syncConflictTestReporter{}); err != nil {
		t.Fatalf("resync: %v", err)
	}
	if err := os.WriteFile(filepath.Join(left, "file.txt"), []byte("left edit"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(right, "file.txt"), []byte("right edit"), 0o644); err != nil {
		t.Fatal(err)
	}
	req.RunID = "conflict-2"
	req.Resync = false
	req.ResyncMode = "none"
	reporter := &syncConflictTestReporter{}
	if err := (&rcloneSyncRunner{}).Run(context.Background(), req, reporter); err != nil {
		t.Fatalf("conflict run: %v", err)
	}
	if len(reporter.conflicts) != 1 {
		t.Fatalf("conflicts = %v; want one for the file", reporter.conflicts)
	}

	resolveReq := &syncConflictResolveRequest{
		Source:         syncEndpoint{Path: left},
		Destination:    syncEndpoint{Path: right},
		Path:           reporter.conflicts[0].Path,
		Choice:         "local",
		ConflictSuffix: ".syncter-conflict",
	}
	if _, err := resolveConflict(context.Background(), resolveReq); err != nil {
		t.Fatalf("resolve local conflict: %v", err)
	}
	for _, file := range []string{filepath.Join(left, "file.txt"), filepath.Join(right, "file.txt")} {
		got, err := os.ReadFile(file)
		if err != nil || string(got) != "left edit" {
			t.Fatalf("%s = %q, %v; want left edit", file, got, err)
		}
	}
	matches, _ := filepath.Glob(filepath.Join(left, "file.txt..syncter-conflict*"))
	rightMatches, _ := filepath.Glob(filepath.Join(right, "file.txt..syncter-conflict*"))
	if len(matches) != 0 || len(rightMatches) != 0 {
		t.Fatalf("conflict files remain: %v %v", matches, rightMatches)
	}

}

func TestResolveConflictKeepBoth(t *testing.T) {
	root := syncTempDir(t, "syncter-keepboth-")
	left := filepath.Join(root, "left")
	right := filepath.Join(root, "right")
	workdir := filepath.Join(root, "work")
	for _, dir := range []string{left, right, workdir} {
		if err := os.MkdirAll(dir, 0o755); err != nil {
			t.Fatalf("mkdir %s: %v", dir, err)
		}
	}
	if err := os.WriteFile(filepath.Join(left, "file.txt"), []byte("base"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(left, "stable.txt"), []byte("stable"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(right, "stable.txt"), []byte("stable"), 0o644); err != nil {
		t.Fatal(err)
	}
	req := &syncStartRequest{
		RunID:           "keepboth-1",
		Mode:            syncModeTwoWay,
		Sources:         []syncEndpoint{{Path: left}},
		Destinations:    []syncEndpoint{{Path: right}},
		Workdir:         workdir,
		Resync:          true,
		ResyncMode:      "newer",
		MaxDelete:       100,
		ConflictResolve: "none",
		ConflictLoser:   "num",
	}
	if err := (&rcloneSyncRunner{}).Run(context.Background(), req, &syncConflictTestReporter{}); err != nil {
		t.Fatalf("resync: %v", err)
	}
	if err := os.WriteFile(filepath.Join(left, "file.txt"), []byte("left edit"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(right, "file.txt"), []byte("right edit"), 0o644); err != nil {
		t.Fatal(err)
	}
	req.RunID = "keepboth-2"
	req.Resync = false
	req.ResyncMode = "none"
	reporter := &syncConflictTestReporter{}
	if err := (&rcloneSyncRunner{}).Run(context.Background(), req, reporter); err != nil {
		t.Fatalf("conflict run: %v", err)
	}
	if len(reporter.conflicts) == 0 {
		t.Fatal("no conflicts reported")
	}
	response, err := resolveConflict(context.Background(), &syncConflictResolveRequest{
		Source:         syncEndpoint{Path: left},
		Destination:    syncEndpoint{Path: right},
		Path:           reporter.conflicts[0].Path,
		Choice:         "both",
		ConflictSuffix: ".syncter-conflict",
	})
	if err != nil {
		t.Fatalf("resolve both: %v", err)
	}
	if response.Kept != "both" || len(response.Renamed) == 0 {
		t.Fatalf("keep-both response = %+v", response)
	}
	kept, _ := filepath.Glob(filepath.Join(left, "file.txt.syncter-kept-*"))
	if len(kept) == 0 {
		t.Fatal("keep-both did not create a kept copy")
	}
}

func TestValidateRemoteSourcePath(t *testing.T) {
	raw := validSyncRequestJSON(t, func(request map[string]interface{}) {
		request["sources"] = []map[string]string{{"remote": "syncter_conn_1", "path": "bucket/source"}}
		request["destinations"] = []map[string]string{{"remote": "syncter_conn_2", "path": "bucket/dest"}}
	})
	if _, err := parseSyncStartRequest(raw); err != nil {
		t.Fatalf("remote source rejected: %v", err)
	}

	raw = validSyncRequestJSON(t, func(request map[string]interface{}) {
		request["sources"] = []map[string]string{{"remote": "", "path": "relative/source"}}
	})
	if _, err := parseSyncStartRequest(raw); err == nil ||
		syncErrorCode(err) != syncCodeSourceNotAbsolute {
		t.Fatalf("local relative source error = %v", err)
	}
}
