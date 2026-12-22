//go:build !js

package engine

import (
	"context"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/backend"
	"github.com/SyncterOrg/Syncter/go/internal/resticops"
)

func TestTargetedRequestUsesItsOwnRepository(t *testing.T) {
	ctx := context.Background()
	newRepo := func(pwd string) (string, *backend.RcloneBackend) {
		dir := t.TempDir()
		be, err := backend.NewRcloneBackend(ctx, "local", dir)
		if err != nil {
			t.Fatal(err)
		}
		if _, err := resticops.InitRepository(ctx, be, pwd); err != nil {
			t.Fatal(err)
		}
		return dir, be
	}
	dirA, _ := newRepo("password-a")
	dirB, beB := newRepo("password-b")

	repoStateMu.Lock()
	parkedRepos, parkedOrder = map[string]parkedRepo{}, nil
	setCurrentLocked("local", dirB, parkedRepo{backend: beB})
	repoStateMu.Unlock()
	t.Cleanup(func() {
		repoStateMu.Lock()
		parkedRepos, parkedOrder = map[string]parkedRepo{}, nil
		setCurrentLocked("", "", parkedRepo{})
		repoStateMu.Unlock()
	})

	// B is connected; a request naming A opens A with A's password.
	targeted := repoTarget{Path: dirA}.context(ctx)
	repoA, err := initRepo(targeted, "password-a")
	if err != nil {
		t.Fatalf("targeted open: %v", err)
	}
	again, err := initRepo(targeted, "password-a")
	if err != nil || again != repoA {
		t.Fatalf("second targeted open did not reuse the parked repository: %v", err)
	}
	repoStateMu.RLock()
	stillB := currentBackendPath == dirB
	parkedA := parkedRepos[repoKey("local", dirA)].repo == repoA
	repoStateMu.RUnlock()
	if !stillB || !parkedA {
		t.Fatalf("current changed (%v) or A not parked (%v)", !stillB, !parkedA)
	}

	// Untargeted calls still use the current connection (B).
	if _, err := initRepo(ctx, "password-a"); err == nil {
		t.Fatal("untargeted open with A's password succeeded on B")
	}
	if _, err := initRepo(ctx, "password-b"); err != nil {
		t.Fatalf("untargeted open of B: %v", err)
	}
}

func TestTargetedBackupDoesNotClobberCurrentConnection(t *testing.T) {
	ctx := context.Background()
	initRepo := func(pwd string) (string, *backend.RcloneBackend) {
		dir := t.TempDir()
		be, err := backend.NewRcloneBackend(ctx, "local", dir)
		if err != nil {
			t.Fatal(err)
		}
		if _, err := resticops.InitRepository(ctx, be, pwd); err != nil {
			t.Fatal(err)
		}
		return dir, be
	}
	dirA, _ := initRepo("password-a")
	dirB, beB := initRepo("password-b")
	source := t.TempDir()
	if err := os.WriteFile(filepath.Join(source, "file.txt"), []byte("content"), 0o600); err != nil {
		t.Fatal(err)
	}

	repoStateMu.Lock()
	parkedRepos, parkedOrder = map[string]parkedRepo{}, nil
	setCurrentLocked("local", dirB, parkedRepo{backend: beB})
	repoStateMu.Unlock()
	t.Cleanup(func() {
		repoStateMu.Lock()
		parkedRepos, parkedOrder = map[string]parkedRepo{}, nil
		setCurrentLocked("", "", parkedRepo{})
		repoStateMu.Unlock()
	})

	req, _ := json.Marshal(backupRequest{
		Sources:  []string{source},
		Password: "password-a",
		Remote:   "local",
		Path:     dirA,
		JobID:    "job-target-a",
	})
	raw := RcloneBackupAdvancedContext(ctx, string(req))
	var env struct {
		Success bool   `json:"success"`
		Error   string `json:"error"`
		Code    string `json:"code"`
	}
	if err := json.Unmarshal([]byte(raw), &env); err != nil || !env.Success {
		t.Fatalf("targeted backup = %s (%v), want success", raw, err)
	}
	repoStateMu.RLock()
	currentPath := currentBackendPath
	currentBackend := currentRcloneBackend
	repoStateMu.RUnlock()
	if currentPath != dirB || currentBackend != beB {
		t.Fatalf("UI connection changed during targeted backup: path=%q", currentPath)
	}
	if prog := snapshotBackupProgress(); prog.JobID != "job-target-a" {
		t.Fatalf("progress job_id = %q, want job-target-a", prog.JobID)
	}

	// The targeted repository has the snapshot; the UI repository does not.
	beA, err := backend.NewRcloneBackend(ctx, "local", dirA)
	if err != nil {
		t.Fatal(err)
	}
	repoA, err := resticops.OpenRepository(ctx, beA, "password-a", resticops.OpenOptions{})
	if err != nil {
		t.Fatal(err)
	}
	if ids := snapshotIDs(t, repoA); len(ids) != 1 {
		t.Fatalf("target snapshots = %v, want 1", ids)
	}
	beB2, err := backend.NewRcloneBackend(ctx, "local", dirB)
	if err != nil {
		t.Fatal(err)
	}
	repoB, err := resticops.OpenRepository(ctx, beB2, "password-b", resticops.OpenOptions{})
	if err != nil {
		t.Fatal(err)
	}
	if ids := snapshotIDs(t, repoB); len(ids) != 0 {
		t.Fatalf("UI repo snapshots = %v, want 0", ids)
	}
}

func TestTargetedDryRunUsesPrivateConnectionAndDoesNotClobberUI(t *testing.T) {
	ctx := context.Background()
	initRepo := func(pwd string) (string, *backend.RcloneBackend) {
		dir := t.TempDir()
		be, err := backend.NewRcloneBackend(ctx, "local", dir)
		if err != nil {
			t.Fatal(err)
		}
		if _, err := resticops.InitRepository(ctx, be, pwd); err != nil {
			t.Fatal(err)
		}
		return dir, be
	}
	dirA, _ := initRepo("password-a")
	dirB, beB := initRepo("password-b")
	source := t.TempDir()
	if err := os.WriteFile(filepath.Join(source, "file.txt"), []byte("content"), 0o600); err != nil {
		t.Fatal(err)
	}
	repoStateMu.Lock()
	parkedRepos, parkedOrder = map[string]parkedRepo{}, nil
	setCurrentLocked("local", dirB, parkedRepo{backend: beB})
	repoStateMu.Unlock()
	t.Cleanup(func() {
		repoStateMu.Lock()
		parkedRepos, parkedOrder = map[string]parkedRepo{}, nil
		setCurrentLocked("", "", parkedRepo{})
		repoStateMu.Unlock()
	})

	req, _ := json.Marshal(backupRequest{
		Sources:  []string{source},
		Password: "password-a",
		Remote:   "local",
		Path:     dirA,
		DryRun:   true,
		JobID:    "job-dry-a",
	})
	raw := RcloneBackupAdvancedContext(ctx, string(req))
	var env struct {
		Success bool   `json:"success"`
		Error   string `json:"error"`
		Code    string `json:"code"`
	}
	if err := json.Unmarshal([]byte(raw), &env); err != nil || !env.Success {
		t.Fatalf("targeted dry run = %s (%v), want success", raw, err)
	}
	repoStateMu.RLock()
	currentPath := currentBackendPath
	currentBackend := currentRcloneBackend
	parkedA := len(parkedRepos)
	repoStateMu.RUnlock()
	if currentPath != dirB || currentBackend != beB {
		t.Fatalf("UI connection changed during targeted dry run: path=%q", currentPath)
	}
	if parkedA != 0 {
		t.Fatalf("targeted dry run parked %d repositories, want 0", parkedA)
	}

	beA, err := backend.NewRcloneBackend(ctx, "local", dirA)
	if err != nil {
		t.Fatal(err)
	}
	repoA, err := resticops.OpenRepository(ctx, beA, "password-a", resticops.OpenOptions{})
	if err != nil {
		t.Fatal(err)
	}
	if ids := snapshotIDs(t, repoA); len(ids) != 0 {
		t.Fatalf("dry run saved snapshots: %v", ids)
	}

	// A later real targeted backup on the same repository is not poisoned.
	realReq := backupRequest{
		Sources: []string{source}, Password: "password-a",
		Remote: "local", Path: dirA, JobID: "job-real-a",
	}
	rawReal, _ := json.Marshal(realReq)
	outReal := RcloneBackupAdvancedContext(ctx, string(rawReal))
	var realEnv struct {
		Success bool   `json:"success"`
		Error   string `json:"error"`
	}
	if err := json.Unmarshal([]byte(outReal), &realEnv); err != nil || !realEnv.Success {
		t.Fatalf("real targeted backup after dry run = %s, want success", outReal)
	}
	beA2, err := backend.NewRcloneBackend(ctx, "local", dirA)
	if err != nil {
		t.Fatal(err)
	}
	repoA2, err := resticops.OpenRepository(ctx, beA2, "password-a", resticops.OpenOptions{})
	if err != nil {
		t.Fatal(err)
	}
	if ids := snapshotIDs(t, repoA2); len(ids) != 1 {
		t.Fatalf("target snapshots after real backup = %v, want 1", ids)
	}
}

func TestTargetedBackupSurvivesUISwitchDuringBackup(t *testing.T) {
	ctx := context.Background()
	initRepo := func(pwd string) (string, *backend.RcloneBackend) {
		dir := t.TempDir()
		be, err := backend.NewRcloneBackend(ctx, "local", dir)
		if err != nil {
			t.Fatal(err)
		}
		if _, err := resticops.InitRepository(ctx, be, pwd); err != nil {
			t.Fatal(err)
		}
		return dir, be
	}
	dirA, _ := initRepo("password-a")
	dirB, beB := initRepo("password-b")
	dirC, _ := initRepo("password-c")
	source := t.TempDir()
	for _, name := range []string{"one.txt", "two.txt"} {
		if err := os.WriteFile(filepath.Join(source, name), []byte("data-"+name), 0o600); err != nil {
			t.Fatal(err)
		}
	}
	repoStateMu.Lock()
	parkedRepos, parkedOrder = map[string]parkedRepo{}, nil
	setCurrentLocked("local", dirB, parkedRepo{backend: beB})
	repoStateMu.Unlock()
	t.Cleanup(func() {
		backupProgressMu.Lock()
		backupProgress = newIdleBackupProgress()
		backupProgressMu.Unlock()
		repoStateMu.Lock()
		parkedRepos, parkedOrder = map[string]parkedRepo{}, nil
		setCurrentLocked("", "", parkedRepo{})
		repoStateMu.Unlock()
	})

	var once sync.Once
	testBackupFileDone = func() {
		once.Do(func() {
			// The UI switches to another repository while this backup runs.
			if out := RcloneConnect("local", dirC); !strings.Contains(out, `"success":true`) {
				t.Errorf("UI connect switch failed: %s", out)
			}
		})
	}
	t.Cleanup(func() { testBackupFileDone = nil })

	req, _ := json.Marshal(backupRequest{
		Sources:  []string{source},
		Password: "password-a",
		Remote:   "local",
		Path:     dirA,
		JobID:    "job-switch-a",
	})
	raw := RcloneBackupAdvancedContext(ctx, string(req))
	var env struct {
		Success bool   `json:"success"`
		Error   string `json:"error"`
		Code    string `json:"code"`
	}
	if err := json.Unmarshal([]byte(raw), &env); err != nil || !env.Success {
		t.Fatalf("targeted backup with UI switch = %s (%v), want success", raw, err)
	}
	if env.Code == "CONNECTION_CHANGED" {
		t.Fatalf("targeted backup failed with CONNECTION_CHANGED: %s", raw)
	}
	repoStateMu.RLock()
	currentPath := currentBackendPath
	repoStateMu.RUnlock()
	if currentPath != dirC {
		t.Fatalf("UI connection = %q, want UI switch to %s preserved", currentPath, dirC)
	}
	beA, err := backend.NewRcloneBackend(ctx, "local", dirA)
	if err != nil {
		t.Fatal(err)
	}
	repoA, err := resticops.OpenRepository(ctx, beA, "password-a", resticops.OpenOptions{})
	if err != nil {
		t.Fatal(err)
	}
	if ids := snapshotIDs(t, repoA); len(ids) != 1 {
		t.Fatalf("target snapshots = %v, want 1", ids)
	}
}
