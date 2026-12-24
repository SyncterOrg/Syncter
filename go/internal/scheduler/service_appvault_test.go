package scheduler

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"path/filepath"
	"sync/atomic"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/engine"
	"github.com/SyncterOrg/Syncter/go/internal/store"
)

// openAppVault makes a vault through the export the app calls. It passes the
// key as phones do, so no test touches this computer's key store.
func openAppVault(t *testing.T, path string) {
	t.Helper()
	in, _ := json.Marshal(map[string]string{
		"vaultPath": path, "vaultKeyB64": base64.StdEncoding.EncodeToString(make([]byte, 32)),
	})
	var out struct {
		Success bool   `json:"success"`
		Error   string `json:"error"`
	}
	if err := json.Unmarshal([]byte(engine.VaultCreateLocal(string(in))), &out); err != nil || !out.Success {
		t.Fatalf("VaultCreateLocal: %v %s", err, out.Error)
	}
}

func newAppService(t *testing.T, runs *atomic.Int32) (*Service, *store.Store, StartRequest) {
	t.Helper()
	st, dbPath := newQueueStore(t)
	svc := NewService(Options{
		Backup: func(context.Context, store.SyncJob, store.Repository, []string) (BackupResult, error) {
			runs.Add(1)
			return BackupResult{SnapshotID: "s1"}, nil
		},
		DisableMaintenance: true,
		DisableFolderSync:  true,
		EvalInterval:       time.Hour,
		LeaseRetry:         time.Hour,
	})
	t.Cleanup(func() { _ = svc.Close() })
	return svc, st, StartRequest{DataDir: filepath.Dir(dbPath), DatabasePath: dbPath}
}

// The app starts the service first and opens its vault after that, and never
// hands the vault to the service itself.
func TestAppVaultReachesRunningService(t *testing.T) {
	var runs atomic.Int32
	svc, st, start := newAppService(t, &runs)
	addRepository(t, st, "r1")
	setPolicy(t, st, "r1", duePolicy)
	svc.FollowEngineVault()
	if _, err := svc.Start(start); err != nil {
		t.Fatal(err)
	}
	openAppVault(t, filepath.Join(t.TempDir(), "vault.json"))
	waitFor(t, 5*time.Second, "the due backup", func() bool { return runs.Load() == 1 })

	// Locking the service's vault at the end leaves the app's vault open.
	if _, err := svc.Stop("quit"); err != nil {
		t.Fatal(err)
	}
	if svc.State().Vault.Unlocked {
		t.Error("the stopped service still holds the vault key")
	}
	// This export writes to the open vault, so it fails once that one is locked.
	var out struct {
		Success bool `json:"success"`
	}
	if err := json.Unmarshal([]byte(engine.VaultConfirmRecoveryKeySaved("")), &out); err != nil {
		t.Fatal(err)
	}
	if !out.Success {
		t.Error("stopping the service locked the app's vault")
	}
}

// A worker that starts after the app opened the vault gets it as well.
func TestAppVaultReachesLateService(t *testing.T) {
	var runs atomic.Int32
	svc, st, start := newAppService(t, &runs)
	addRepository(t, st, "r1")
	setPolicy(t, st, "r1", duePolicy)
	openAppVault(t, filepath.Join(t.TempDir(), "vault.json"))
	svc.FollowEngineVault()
	res, err := svc.RunOnce(RunOnceRequest{Trigger: "worker", DataDir: start.DataDir, DatabasePath: start.DatabasePath})
	if err != nil || res.Status != "completed" || runs.Load() != 1 {
		t.Fatalf("RunOnce = %+v %v, runs %d; want one backup", res, err, runs.Load())
	}
}

// A phone wakes a worker many times a day. A backup the person paused must stay
// paused until they open the app.
func TestWorkerLeavesPausedJobsPaused(t *testing.T) {
	var runs atomic.Int32
	svc, st, vaultPath, key := newServiceForTest(t, func(context.Context, store.SyncJob, store.Repository, []string) (BackupResult, error) {
		runs.Add(1)
		return BackupResult{SnapshotID: "s1"}, nil
	}, true)
	addRepository(t, st, "r1")
	setPolicy(t, st, "r1", duePolicy)
	id, err := st.InsertSyncJob("r1", "backup", "scheduled")
	if err != nil {
		t.Fatal(err)
	}
	if _, err := st.PauseSyncJob(id); err != nil {
		t.Fatal(err)
	}
	if _, err := svc.RunOnce(RunOnceRequest{Trigger: "worker"}); err != nil {
		t.Fatal(err)
	}
	if status, _ := st.SyncJobStatus(id); status != "paused" || runs.Load() != 0 {
		t.Fatalf("after a worker: status %q, runs %d; want paused and no run", status, runs.Load())
	}
	// Opening the app carries it on.
	if err := svc.SetVault(vaultPath, key); err != nil {
		t.Fatal(err)
	}
	if _, err := svc.Start(StartRequest{}); err != nil {
		t.Fatal(err)
	}
	waitFor(t, 5*time.Second, "the resumed backup", func() bool { return runs.Load() == 1 })
}

// The person opens the app while a phone's worker runs a backup. The schedule must
// go on when the worker is done, not at the next launch.
func TestStartDuringASingleRunFollowsIt(t *testing.T) {
	running, release := make(chan struct{}), make(chan struct{})
	svc, st, _, _ := newServiceForTest(t, func(context.Context, store.SyncJob, store.Repository, []string) (BackupResult, error) {
		close(running)
		<-release
		return BackupResult{SnapshotID: "s1"}, nil
	}, true)
	addRepository(t, st, "r1")
	setPolicy(t, st, "r1", duePolicy)
	done := make(chan struct{})
	go func() {
		defer close(done)
		if _, err := svc.RunOnce(RunOnceRequest{Trigger: "worker"}); err != nil {
			t.Error(err)
		}
	}()
	<-running
	res, err := svc.Start(StartRequest{})
	if err != nil || res.Status != "already_running" {
		t.Errorf("Start = %+v %v", res, err)
	}
	close(release)
	<-done
	if !svc.State().Running {
		t.Error("the schedule did not start after the worker")
	}
}
