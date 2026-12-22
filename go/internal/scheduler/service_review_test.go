package scheduler

import (
	"context"
	"errors"
	"path/filepath"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/crash"
	"github.com/SyncterOrg/Syncter/go/internal/engine"
	"github.com/SyncterOrg/Syncter/go/internal/instance"
	"github.com/SyncterOrg/Syncter/go/internal/maintenance"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	"github.com/SyncterOrg/Syncter/go/internal/vault"
)

func TestConcurrentRunOnceRunsOneEvaluation(t *testing.T) {
	oldHook := runOnceSetupHook
	runOnceSetupHook = func() { time.Sleep(30 * time.Millisecond) }
	t.Cleanup(func() { runOnceSetupHook = oldHook })
	st, dbPath := newQueueStore(t)
	vaultPath, key := makeTestVault(t)
	var runs atomic.Int32
	entered := make(chan struct{}, 1)
	svc := NewService(Options{
		DataDir:            filepath.Dir(dbPath),
		DatabasePath:       dbPath,
		VaultPath:          vaultPath,
		Store:              st,
		DisableMaintenance: true,
		DisableFolderSync:  true,
		EvalInterval:       time.Hour,
		LeaseRetry:         time.Hour,
		ProgressInterval:   time.Hour,
		Backup: func(ctx context.Context, _ store.SyncJob, _ store.Repository, _ []string) (BackupResult, error) {
			runs.Add(1)
			select {
			case entered <- struct{}{}:
			default:
			}
			time.Sleep(150 * time.Millisecond)
			return BackupResult{SnapshotID: "snap"}, nil
		},
	})
	t.Cleanup(func() { _ = svc.Close() })
	if err := svc.SetVault(vaultPath, key); err != nil {
		t.Fatal(err)
	}
	addRepository(t, st, "repo-1")
	setPolicy(t, st, "repo-1", duePolicy)

	start := make(chan struct{})
	results := make(chan RunOnceResult, 4)
	errs := make(chan error, 4)
	var wg sync.WaitGroup
	for i := 0; i < 4; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			<-start
			res, err := svc.RunOnce(RunOnceRequest{Trigger: "scheduled", DeadlineMs: 5000})
			results <- res
			errs <- err
		}()
	}
	close(start)
	wg.Wait()
	close(results)
	close(errs)
	for err := range errs {
		if err != nil {
			t.Fatalf("RunOnce: %v", err)
		}
	}
	completed := 0
	already := 0
	for res := range results {
		switch res.Status {
		case "completed":
			completed++
			if res.Ran != 1 {
				t.Fatalf("completed RunOnce = %+v, want ran 1", res)
			}
		case "already_running":
			already++
		default:
			t.Fatalf("unexpected RunOnce result %+v", res)
		}
	}
	if completed != 1 || already != 3 || runs.Load() != 1 {
		t.Fatalf("completed=%d already=%d runs=%d, want 1/3/1", completed, already, runs.Load())
	}
	select {
	case <-entered:
	default:
		t.Fatal("backup never started")
	}
}

func TestLeaseRetryDoesNotEvaluateWhileHeld(t *testing.T) {
	st, dbPath := newQueueStore(t)
	vaultPath, key := makeTestVault(t)
	var runs atomic.Int32
	svc := NewService(Options{
		DataDir:            filepath.Dir(dbPath),
		DatabasePath:       dbPath,
		VaultPath:          vaultPath,
		Store:              st,
		DisableMaintenance: true,
		DisableFolderSync:  true,
		EvalInterval:       time.Hour,
		LeaseRetry:         30 * time.Millisecond,
		ProgressInterval:   time.Hour,
		Backup: func(context.Context, store.SyncJob, store.Repository, []string) (BackupResult, error) {
			runs.Add(1)
			return BackupResult{SnapshotID: "snap"}, nil
		},
	})
	t.Cleanup(func() { _ = svc.Close() })
	if err := svc.SetVault(vaultPath, key); err != nil {
		t.Fatal(err)
	}
	addRepository(t, st, "repo-1")
	setPolicy(t, st, "repo-1", `{"mode":"backup","trigger":"manual","syncSources":["/data"]}`)
	if _, err := svc.Start(StartRequest{}); err != nil {
		t.Fatal(err)
	}
	waitFor(t, 2*time.Second, "initial evaluation", func() bool {
		s := svc.State()
		return s.Lease == "held" && !svc.isEvaluating()
	})
	// The loop's first round starts asynchronously, and the wait above can
	// observe the service before it runs. A job inserted into that window is
	// picked up by the first round, which has nothing to do with the lease
	// retry below. pausedResumePending is cleared inside the first round, so
	// waiting for it to be clear and for no round to be running closes the
	// window.
	waitFor(t, 2*time.Second, "first evaluation round", func() bool {
		svc.mu.Lock()
		pending := svc.pausedResumePending
		svc.mu.Unlock()
		return !pending && !svc.isEvaluating()
	})
	if _, err := st.InsertSyncJob("repo-1", "backup", "manual"); err != nil {
		t.Fatal(err)
	}
	time.Sleep(200 * time.Millisecond)
	if runs.Load() != 0 || jobStatus(t, st) != "queued" {
		t.Fatalf("lease retry evaluated while lease held: runs=%d status=%q", runs.Load(), jobStatus(t, st))
	}
	svc.wake()
	waitFor(t, 2*time.Second, "job after wake", func() bool {
		return runs.Load() == 1 && jobStatus(t, st) == "done"
	})
	_, _ = svc.Stop("shutdown")
}

func (s *Service) isEvaluating() bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.evaluating
}

type gateMaintOps struct {
	started chan struct{}
	release chan struct{}
}

func (o *gateMaintOps) Check(ctx context.Context, repo store.Repository) (bool, string, error) {
	select {
	case o.started <- struct{}{}:
	default:
	}
	select {
	case <-o.release:
		return true, "", nil
	case <-ctx.Done():
		return false, "", ctx.Err()
	}
}

func (o *gateMaintOps) Forget(context.Context, store.Repository, maintenance.Retention) (int, error) {
	return 0, nil
}

func (o *gateMaintOps) Prune(context.Context, store.Repository) error { return nil }

// Scheduled maintenance holds the shared backup slot, so a manual backup cannot
// start while check/forget/prune runs in the app process.
func TestMaintenanceHoldsBackupSlotAgainstManualBackup(t *testing.T) {
	st, dbPath := newQueueStore(t)
	vaultPath, key := makeTestVault(t)
	ops := &gateMaintOps{started: make(chan struct{}, 1), release: make(chan struct{})}
	svc := NewService(Options{
		DataDir: filepath.Dir(dbPath), DatabasePath: dbPath, Store: st,
		VaultPath: vaultPath, MaintenanceOps: ops,
		DisableFolderSync: true, EvalInterval: time.Hour, LeaseRetry: time.Hour,
		ProgressInterval: time.Hour,
	})
	t.Cleanup(func() { _ = svc.Close() })
	if err := svc.SetVault(vaultPath, key); err != nil {
		t.Fatal(err)
	}
	addRepository(t, st, "repo-1")
	setPolicy(t, st, "repo-1", `{"mode":"backup","trigger":"onFileChange","syncSources":["/data"],"retention":{"autoCheck":true,"autoCleanup":false}}`)
	if _, err := svc.Start(StartRequest{}); err != nil {
		t.Fatal(err)
	}
	select {
	case <-ops.started:
	case <-time.After(2 * time.Second):
		t.Fatal("maintenance never started")
	}
	if owner := svc.slot.Owner(); owner == nil || owner.Kind != "maintenance" {
		t.Fatalf("slot owner during maintenance = %+v, want maintenance", owner)
	}
	_, err := svc.AcquireBackupSlot("manual-1", 0)
	var se *Error
	if !errors.As(err, &se) || se.Code != "BACKUP_BUSY" || se.Owner == nil || se.Owner.Kind != "maintenance" {
		t.Fatalf("AcquireBackupSlot during maintenance = %#v, want BACKUP_BUSY with maintenance owner", err)
	}
	close(ops.release)
	waitFor(t, 2*time.Second, "maintenance releases slot", func() bool {
		return svc.slot.Owner() == nil
	})
	_, err = svc.AcquireBackupSlot("manual-1", 0)
	if err != nil {
		t.Fatalf("AcquireBackupSlot after maintenance: %v", err)
	}
	if err := svc.ReleaseBackupSlot("manual-1"); err != nil {
		t.Fatal(err)
	}
	_, _ = svc.Stop("shutdown")
}

// A panic in one backup is a failed try of that job: it does not stay active,
// the slot is free and the next backup runs. Nothing shows the panic's value.
func TestPanicInABackupFailsThatJobOnly(t *testing.T) {
	st, _ := newQueueStore(t)
	slot := &Slot{}
	ran := map[string]int{}
	for _, id := range []string{"repo-1", "repo-2"} {
		addRepository(t, st, id)
		setPolicy(t, st, id, duePolicy)
	}
	q := &Queue{
		Store: st,
		AcquireSlot: func(ctx context.Context, job store.SyncJob) (func(), error) {
			_, release, err := slot.Acquire(ctx, "scheduled", job.ID, 0, false)
			return release, err
		},
		Backup: func(_ context.Context, repo store.Repository, _ []string) (BackupResult, error) {
			ran[repo.ID]++
			if repo.ID == "repo-1" {
				panic("cannot read top-secret-value")
			}
			return BackupResult{SnapshotID: "abc"}, nil
		},
	}
	if err := q.Evaluate(context.Background()); err != nil {
		t.Fatal(err)
	}
	if ran["repo-1"] != 1 || ran["repo-2"] != 1 {
		t.Fatalf("backups run = %v, want one each", ran)
	}
	for id, want := range map[string]string{"repo-1": "queued", "repo-2": "done"} {
		job, _, err := st.LastSyncJob(id)
		if err != nil || job.Status != want {
			t.Fatalf("job of %s = %q (%v), want %q", id, job.Status, err, want)
		}
		if id == "repo-1" && (job.RetryCount != 1 || !strings.Contains(job.ErrorMessage, crash.Code) || strings.Contains(job.ErrorMessage, "top-secret-value")) {
			t.Fatalf("job = %+v", job)
		}
	}
	if owner := slot.Owner(); owner != nil {
		t.Fatalf("slot still owned: %+v", owner)
	}
}

// The scheduler goes on after a round that ended in a panic.
func TestPanicInARoundDoesNotStopTheScheduler(t *testing.T) {
	svc, _, _, _ := newServiceForTest(t, nil, true)
	var rounds atomic.Int32
	svc.opts.Now = func() time.Time {
		if rounds.Add(1) == 1 {
			panic("first round")
		}
		return time.Now()
	}
	if _, err := svc.Start(StartRequest{}); err != nil {
		t.Fatal(err)
	}
	waitFor(t, 2*time.Second, "the first round", func() bool { return rounds.Load() >= 1 })
	svc.Wake()
	waitFor(t, 2*time.Second, "a second round", func() bool { return rounds.Load() >= 2 })

	RunFolderRound(func() { panic("folder syncs") }, make(chan struct{}, 1), time.Hour, func() {})
}

func TestPauseAllMarksActiveBackupPaused(t *testing.T) {
	var blocks atomic.Int32
	entered := make(chan struct{}, 1)
	stopping := make(chan struct{}, 1)
	release := make(chan struct{})
	svc, st, _, _ := newServiceForTest(t, func(ctx context.Context, job store.SyncJob, _ store.Repository, _ []string) (BackupResult, error) {
		blocks.Add(1)
		select {
		case entered <- struct{}{}:
		default:
		}
		<-ctx.Done()
		select {
		case stopping <- struct{}{}:
		default:
		}
		<-release
		return BackupResult{}, ctx.Err()
	}, true)
	addRepository(t, st, "repo-1")
	setPolicy(t, st, "repo-1", `{"mode":"backup","trigger":"manual","syncSources":["/data"]}`)
	id, err := st.InsertSyncJob("repo-1", "backup", "manual")
	if err != nil {
		t.Fatal(err)
	}
	if _, err := svc.Start(StartRequest{}); err != nil {
		t.Fatal(err)
	}
	select {
	case <-entered:
	case <-time.After(2 * time.Second):
		t.Fatal("backup never started")
	}
	res, err := svc.Pause("", true)
	if err != nil {
		t.Fatalf("Pause all: %v", err)
	}
	if res["paused"] != int64(1) {
		t.Fatalf("Pause all result = %v, want paused 1", res)
	}
	select {
	case <-stopping:
	case <-time.After(2 * time.Second):
		t.Fatal("active backup was not cancelled")
	}
	state := svc.State()
	if state.Active == nil || state.Active.JobID != id || !state.Active.Paused || state.Active.Status != "paused" {
		t.Fatalf("state active = %+v, want paused backup", state.Active)
	}
	close(release)
	waitFor(t, 2*time.Second, "paused job settled", func() bool {
		return jobStatus(t, st) == "paused" && svc.State().Active == nil
	})
	_, _ = svc.Stop("shutdown")
}

func TestPauseFolderSyncReturnsNotPausable(t *testing.T) {
	svc, _, _, _ := newServiceForTest(t, nil, true)
	pair := store.SyncPair{ID: "pair-1", Name: "pair-1"}
	cancelCalled := atomic.Bool{}
	svc.onFolderPairStart(pair, func(error) { cancelCalled.Store(true) })
	svc.onFolderRunStart(pair, store.SyncRun{ID: "run-1", PairID: "pair-1"})
	_, err := svc.Pause("pair-1", false)
	var se *Error
	if !errors.As(err, &se) || se.Code != "NOT_PAUSABLE" {
		t.Fatalf("Pause folder sync err = %v, want NOT_PAUSABLE", err)
	}
	if cancelCalled.Load() {
		t.Fatal("pausing a folder sync cancelled it")
	}
	_, err = svc.Pause("missing", false)
	if !errors.As(err, &se) || se.Code != "NOT_FOUND" {
		t.Fatalf("Pause missing err = %v, want NOT_FOUND", err)
	}
	svc.onFolderPairEnd(pair)
}

func TestPermissionBlockedStopsScheduledWork(t *testing.T) {
	var runs atomic.Int32
	svc, st, _, _ := newServiceForTest(t, func(context.Context, store.SyncJob, store.Repository, []string) (BackupResult, error) {
		runs.Add(1)
		return BackupResult{SnapshotID: "snap"}, nil
	}, true)
	addRepository(t, st, "repo-1")
	setPolicy(t, st, "repo-1", duePolicy)
	battery, charging, blocked := 90, false, true
	res, err := svc.RunOnce(RunOnceRequest{
		Trigger: "scheduled", DeadlineMs: 2000,
		Conditions: &RunOnceConditions{
			BatteryPercent: &battery, Charging: &charging, Network: "wifi", PermissionBlocked: &blocked,
		},
	})
	if err != nil {
		t.Fatal(err)
	}
	if res.Ran != 0 || runs.Load() != 0 {
		t.Fatalf("RunOnce with permission_blocked = %+v, runs=%d, want no work", res, runs.Load())
	}
	if jobs, _ := st.SyncJobs(10); len(jobs) != 0 {
		t.Fatalf("permission_blocked queued jobs: %+v", jobs)
	}
	if state := svc.State(); !state.PermissionBlocked {
		t.Fatal("State.permissionBlocked = false, want true")
	}
	blocked = false
	res, err = svc.RunOnce(RunOnceRequest{
		Trigger: "scheduled", DeadlineMs: 2000,
		Conditions: &RunOnceConditions{
			BatteryPercent: &battery, Charging: &charging, Network: "wifi", PermissionBlocked: &blocked,
		},
	})
	if err != nil {
		t.Fatal(err)
	}
	if res.Ran != 1 || runs.Load() != 1 {
		t.Fatalf("RunOnce after unblocking = %+v, runs=%d, want one run", res, runs.Load())
	}
	_, _ = svc.Stop("shutdown")
	if svc.State().PermissionBlocked {
		t.Fatal("Stop did not clear permissionBlocked")
	}
}

func TestRunOnceChecksLeaseBeforeVaultLocked(t *testing.T) {
	svc, _, _, _ := newServiceForTest(t, nil, false)
	release, err := instance.AcquireFile(filepath.Dir(svc.opts.DatabasePath), instance.SchedulerLockFile)
	if err != nil {
		t.Fatal(err)
	}
	res, err := svc.RunOnce(RunOnceRequest{Trigger: "scheduled"})
	release()
	if err != nil {
		t.Fatal(err)
	}
	if res.Status != "waiting_for_lease" {
		t.Fatalf("RunOnce with external lease and no vault = %+v, want waiting_for_lease", res)
	}
	res, err = svc.RunOnce(RunOnceRequest{Trigger: "scheduled"})
	if err != nil {
		t.Fatal(err)
	}
	if res.Status != "vault_locked" {
		t.Fatalf("RunOnce after lease free with no vault = %+v, want vault_locked", res)
	}
}

func TestClearVaultPendingManualProgressClearsWhenStopped(t *testing.T) {
	st, dbPath := newQueueStore(t)
	vaultPath, key := makeTestVault(t)
	var running atomic.Bool
	running.Store(true)
	svc := NewService(Options{
		DataDir:            filepath.Dir(dbPath),
		DatabasePath:       dbPath,
		VaultPath:          vaultPath,
		Store:              st,
		DisableMaintenance: true,
		DisableFolderSync:  true,
		Progress: func() engine.BackupProgress {
			return engine.BackupProgress{Running: running.Load(), JobID: "manual-1"}
		},
	})
	t.Cleanup(func() { _ = svc.Close() })
	if err := svc.SetVault(vaultPath, key); err != nil {
		t.Fatal(err)
	}
	cleared, pending := svc.ClearVault()
	if cleared || !pending {
		t.Fatalf("ClearVault with manual progress = %v/%v, want false/true", cleared, pending)
	}
	if state := svc.State(); !state.Vault.Unlocked || state.Vault.Reason != "key_off_pending" {
		t.Fatalf("vault state = %+v, want key_off_pending", state.Vault)
	}
	running.Store(false)
	waitFor(t, 2*time.Second, "vault cleared after manual backup", func() bool {
		s := svc.State()
		return !s.Vault.Unlocked && s.Vault.Reason == "vault_locked"
	})
}

func TestSetVaultReplacesAndZeroesPreviousHandle(t *testing.T) {
	v1Path, key1 := makeTestVault(t)
	v1, err := vault.UnlockWithKey(v1Path, key1)
	if err != nil {
		t.Fatal(err)
	}
	v2Path, key2 := makeTestVault(t)
	svc := NewService(Options{Vault: v1})
	t.Cleanup(func() { _ = svc.Close() })
	if err := svc.SetVault(v2Path, key2); err != nil {
		t.Fatal(err)
	}
	if v1.Unlocked() || v1.KeyCopy() != nil {
		t.Fatal("SetVault kept the replaced vault's key in memory")
	}
	state := svc.State()
	if !state.Vault.Unlocked || state.Vault.Reason != "" {
		t.Fatalf("vault state = %+v, want unlocked", state.Vault)
	}
}

func TestStopCancelsRunningRunOnce(t *testing.T) {
	entered := make(chan struct{}, 1)
	svc, st, _, _ := newServiceForTest(t, func(ctx context.Context, _ store.SyncJob, _ store.Repository, _ []string) (BackupResult, error) {
		select {
		case entered <- struct{}{}:
		default:
		}
		<-ctx.Done()
		return BackupResult{}, ctx.Err()
	}, true)
	addRepository(t, st, "repo-1")
	setPolicy(t, st, "repo-1", `{"mode":"backup","trigger":"manual","syncSources":["/data"]}`)
	if _, err := st.InsertSyncJob("repo-1", "backup", "manual"); err != nil {
		t.Fatal(err)
	}
	done := make(chan RunOnceResult, 1)
	errs := make(chan error, 1)
	go func() {
		res, err := svc.RunOnce(RunOnceRequest{Trigger: "worker", DeadlineMs: 5000})
		done <- res
		errs <- err
	}()
	select {
	case <-entered:
	case <-time.After(2 * time.Second):
		t.Fatal("backup never started")
	}
	if _, err := svc.Stop("quit"); err != nil {
		t.Fatalf("Stop: %v", err)
	}
	res := <-done
	if err := <-errs; err != nil {
		t.Fatalf("RunOnce: %v", err)
	}
	if res.Status != "interrupted" || res.Reason != "stop" {
		t.Fatalf("RunOnce after Stop = %+v, want interrupted/stop", res)
	}
	if job := onlyJob(t, st); job.Status != "queued" || job.RetryCount != 0 {
		t.Fatalf("job after RunOnce Stop = %+v, want queued without retry", job)
	}
	if state := svc.State(); state.Running || state.Lease != "waiting" || state.Vault.Unlocked {
		t.Fatalf("state after RunOnce Stop = %+v", state)
	}
}
