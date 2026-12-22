//go:build !js

package engine

import (
	"context"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/backend"
	"github.com/SyncterOrg/Syncter/go/internal/opcancel"
	"github.com/SyncterOrg/Syncter/go/internal/resticops"
)

// useTestRepository connects the engine to a new local repository (password
// "pw") for the test and returns it, its directory and an empty source dir.
func useTestRepository(t *testing.T) (*backend.RcloneBackend, string, string) {
	t.Helper()
	ctx := context.Background()
	root := t.TempDir()
	source := t.TempDir()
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
	return be, root, source
}

func TestBackupCancelThenResume(t *testing.T) {
	ctx := context.Background()
	be, root, source := useTestRepository(t)
	if err := os.WriteFile(filepath.Join(source, "file"), []byte("backup content"), 0600); err != nil {
		t.Fatal(err)
	}

	var idle struct{ Code string }
	_ = json.Unmarshal([]byte(RcloneCancelBackup()), &idle)
	if idle.Code != "NOT_RUNNING" {
		t.Errorf("cancel while idle code = %q, want NOT_RUNNING", idle.Code)
	}

	cancelled, cancel := context.WithCancel(ctx)
	cancel()
	req := backupRequest{Sources: []string{source}, Password: "pw"}
	var out struct {
		Success   bool
		Code      string
		ExitCode  int `json:"exit_code"`
		Retryable bool
	}
	if err := json.Unmarshal([]byte(runBackup(cancelled, req)), &out); err != nil {
		t.Fatal(err)
	}
	if out.Success || out.Code != "CANCELLED" || out.Retryable {
		t.Fatalf("cancelled backup = %+v, want CANCELLED, not retryable", out)
	}
	if p := snapshotBackupProgress(); p.Running || p.Phase != "cancelled" {
		t.Errorf("progress after cancel = %+v, want stopped, phase cancelled", p)
	}
	locks, _ := os.ReadDir(filepath.Join(root, "locks"))
	if len(locks) != 0 {
		t.Errorf("cancelled backup left %d repository locks", len(locks))
	}

	// Running the same backup again is the resume.
	out = struct {
		Success   bool
		Code      string
		ExitCode  int `json:"exit_code"`
		Retryable bool
	}{}
	if err := json.Unmarshal([]byte(runBackup(ctx, req)), &out); err != nil || !out.Success {
		t.Fatalf("backup after cancel = %+v, %v, want success", out, err)
	}

	// A cancel mid-upload leaves packs no index references. Check must call
	// the repository healthy and hint at prune, like `restic check`.
	orphan := strings.Repeat("ab", 32)
	if err := os.MkdirAll(filepath.Join(root, "data", "ab"), 0700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(root, "data", "ab", orphan), []byte("partial pack"), 0600); err != nil {
		t.Fatal(err)
	}
	repo, err := resticops.OpenRepository(ctx, be, "pw", resticops.OpenOptions{})
	if err != nil {
		t.Fatal(err)
	}
	result, err := resticops.Check(ctx, repo, false)
	if err != nil {
		t.Fatal(err)
	}
	if !result.Healthy || len(result.Hints) != 1 || !strings.Contains(result.Hints[0], "prune") {
		t.Fatalf("check with an orphan pack = %+v, want healthy with a prune hint", result)
	}
}

func TestCancelBackupJobStopsOnlyMatchingOwner(t *testing.T) {
	ctxA, releaseA := opcancel.StartOwned(context.Background(), opcancel.Backup, "job-a")
	ctxB, releaseB := opcancel.StartOwned(context.Background(), opcancel.Backup, "job-b")
	defer releaseA()
	defer releaseB()
	if raw := CancelBackupJob("job-a"); !strings.Contains(raw, `"success":true`) {
		t.Fatalf("CancelBackupJob(job-a) = %s, want success", raw)
	}
	if ctxA.Err() == nil || ctxB.Err() != nil {
		t.Fatalf("job-a err=%v job-b err=%v, want only job-a cancelled", ctxA.Err(), ctxB.Err())
	}
	if raw := CancelBackupJob("missing"); !strings.Contains(raw, `"NOT_RUNNING"`) {
		t.Fatalf("CancelBackupJob(missing) = %s, want NOT_RUNNING", raw)
	}
}

func TestBackupProgressAlwaysIncludesJobID(t *testing.T) {
	backupProgressMu.Lock()
	old := backupProgress
	backupProgress = newIdleBackupProgress()
	backupProgressMu.Unlock()
	t.Cleanup(func() {
		backupProgressMu.Lock()
		backupProgress = old
		backupProgressMu.Unlock()
	})
	raw := RcloneGetBackupProgress()
	if !strings.Contains(raw, `"job_id":""`) {
		t.Fatalf("idle progress = %s, want job_id empty string", raw)
	}
}
