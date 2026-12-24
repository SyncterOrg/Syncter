package scheduler

import (
	"context"
	"encoding/json"
	"errors"
	"path/filepath"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/constraints"
	"github.com/SyncterOrg/Syncter/go/internal/instance"
	"github.com/SyncterOrg/Syncter/go/internal/maintenance"
	"github.com/SyncterOrg/Syncter/go/internal/session"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	"github.com/SyncterOrg/Syncter/go/internal/vault"
)

const appOpenPolicy = `{"trigger":"onAppOpen","cronExpression":"@hourly","syncSources":["/data"]}`

func makeTestVault(t *testing.T) (string, []byte) {
	t.Helper()
	path := filepath.Join(t.TempDir(), "vault.json")
	v, err := vault.CreateWithKey(path, make([]byte, 32), make([]byte, 32), nil)
	if err != nil {
		t.Fatalf("vault.CreateWithKey: %v", err)
	}
	return path, v.KeyCopy()
}

func newServiceForTest(t *testing.T, backup BackupJobFunc, withVault bool) (*Service, *store.Store, string, []byte) {
	t.Helper()
	st, dbPath := newQueueStore(t)
	vaultPath, key := makeTestVault(t)
	opts := Options{
		DataDir:            filepath.Dir(dbPath),
		DatabasePath:       dbPath,
		VaultPath:          vaultPath,
		Store:              st,
		Backup:             backup,
		DisableMaintenance: true,
		DisableFolderSync:  true,
		EvalInterval:       time.Hour,
		LeaseRetry:         time.Hour,
		ProgressInterval:   5 * time.Millisecond,
	}
	svc := NewService(opts)
	t.Cleanup(func() {
		_ = svc.Close()
		svc.releaseLease() // a test that runs one round by itself still has it
		constraints.ClearConditions()
	})
	if withVault {
		if err := svc.SetVault(vaultPath, key); err != nil {
			t.Fatalf("SetVault: %v", err)
		}
	}
	return svc, st, vaultPath, key
}

func waitFor(t *testing.T, timeout time.Duration, what string, cond func() bool) {
	t.Helper()
	deadline := time.Now().Add(timeout)
	for time.Now().Before(deadline) {
		if cond() {
			return
		}
		time.Sleep(10 * time.Millisecond)
	}
	t.Fatalf("timed out waiting for %s", what)
}

func jobStatus(t *testing.T, st *store.Store) string {
	t.Helper()
	jobs, err := st.SyncJobs(10)
	if err != nil {
		t.Fatalf("SyncJobs: %v", err)
	}
	if len(jobs) == 0 {
		return ""
	}
	return jobs[0].Status
}

func TestServiceStartStopAndState(t *testing.T) {
	svc, st, _, _ := newServiceForTest(t, func(context.Context, store.SyncJob, store.Repository, []string) (BackupResult, error) {
		return BackupResult{SnapshotID: "snap"}, nil
	}, true)
	addRepository(t, st, "repo-1")
	setPolicy(t, st, "repo-1", duePolicy)

	res, err := svc.Start(StartRequest{})
	if err != nil {
		t.Fatalf("Start: %v", err)
	}
	if res.Status != "started" || res.Lease != "held" {
		t.Fatalf("Start = %+v, want started/held", res)
	}
	if again, err := svc.Start(StartRequest{}); err != nil || again.Status != "already_running" {
		t.Fatalf("second Start = %+v, %v, want already_running", again, err)
	}
	waitFor(t, 2*time.Second, "scheduled job done", func() bool {
		return jobStatus(t, st) == "done"
	})
	state := svc.State()
	if !state.Running || state.Lease != "held" ||
		!state.Vault.Unlocked || state.Vault.Reason != "" {
		t.Fatalf("state = %+v, want running/held/unlocked", state)
	}
	stop, err := svc.Stop("quit")
	if err != nil || !stop.Stopped || stop.Reason != "quit" {
		t.Fatalf("Stop = %+v, %v", stop, err)
	}
	state = svc.State()
	if state.Running || state.Lease != "waiting" || state.Vault.Unlocked || state.Vault.Reason != "vault_locked" {
		t.Fatalf("state after Stop = %+v, want stopped/locked", state)
	}
}

func TestRunOnceRunsDueWorkAndReleasesLease(t *testing.T) {
	svc, st, _, _ := newServiceForTest(t, func(context.Context, store.SyncJob, store.Repository, []string) (BackupResult, error) {
		return BackupResult{SnapshotID: "snap"}, nil
	}, true)
	addRepository(t, st, "repo-1")
	setPolicy(t, st, "repo-1", duePolicy)

	res, err := svc.RunOnce(RunOnceRequest{Trigger: "scheduled", DeadlineMs: 5000})
	if err != nil {
		t.Fatalf("RunOnce: %v", err)
	}
	if res.Status != "completed" || res.Ran != 1 {
		t.Fatalf("RunOnce = %+v, want completed ran 1", res)
	}
	if job := onlyJob(t, st); job.Status != "done" {
		t.Fatalf("job = %+v, want done", job)
	}
	state := svc.State()
	if state.Running || state.Lease != "waiting" {
		t.Fatalf("state after RunOnce = %+v, want stopped lease released", state)
	}
}

func TestRunOnceDeadlineInterruptsBackup(t *testing.T) {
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
	id, err := st.InsertSyncJob("repo-1", "backup", "scheduled")
	if err != nil {
		t.Fatal(err)
	}
	// The job needs a policy with sources.
	setPolicy(t, st, "repo-1", duePolicy)

	res, err := svc.RunOnce(RunOnceRequest{Trigger: "worker", DeadlineMs: 2000})
	if err != nil {
		t.Fatalf("RunOnce: %v", err)
	}
	if res.Status != "interrupted" || res.Reason != "deadline" {
		t.Fatalf("RunOnce = %+v, want interrupted/deadline", res)
	}
	select {
	case <-entered:
	default:
		t.Fatal("the backup never started")
	}
	job, _, err := st.LastSyncJob("repo-1")
	if err != nil {
		t.Fatal(err)
	}
	if job.ID != id || job.Status != "queued" || job.RetryCount != 0 || job.ErrorMessage != "" {
		t.Fatalf("job after deadline = %+v, want queued with no retry/error", job)
	}
}

func TestServiceOnAppOpenRunsOncePerSession(t *testing.T) {
	var runs atomic.Int32
	svc, st, _, _ := newServiceForTest(t, func(context.Context, store.SyncJob, store.Repository, []string) (BackupResult, error) {
		runs.Add(1)
		return BackupResult{SnapshotID: "snap"}, nil
	}, true)
	addRepository(t, st, "repo-1")
	setPolicy(t, st, "repo-1", appOpenPolicy)

	if _, err := svc.Start(StartRequest{}); err != nil {
		t.Fatal(err)
	}
	waitFor(t, 2*time.Second, "app-open job done", func() bool {
		return jobStatus(t, st) == "done"
	})
	svc.wake()
	time.Sleep(150 * time.Millisecond)
	if got := runs.Load(); got != 1 {
		t.Fatalf("app-open backup runs = %d, want 1", got)
	}
	job := onlyJob(t, st)
	if job.TriggerType != "onAppOpen" || job.Status != "done" {
		t.Fatalf("job = %+v, want done onAppOpen", job)
	}
	// A plain worker RunOnce while the loop exists is a no-op waiter.
	res, err := svc.RunOnce(RunOnceRequest{Trigger: "worker"})
	if err != nil || res.Status != "already_running" {
		t.Fatalf("RunOnce while loop running = %+v, %v", res, err)
	}
	_, _ = svc.Stop("shutdown")
}

func TestPausedJobResumesOnStartOnlyWhenVaultReady(t *testing.T) {
	var runs atomic.Int32
	svc, st, vaultPath, key := newServiceForTest(t, func(context.Context, store.SyncJob, store.Repository, []string) (BackupResult, error) {
		runs.Add(1)
		return BackupResult{SnapshotID: "snap"}, nil
	}, false)
	addRepository(t, st, "repo-1")
	setPolicy(t, st, "repo-1", duePolicy)
	id, err := st.InsertSyncJob("repo-1", "backup", "scheduled")
	if err != nil {
		t.Fatal(err)
	}
	if ok, err := st.PauseSyncJob(id); err != nil || !ok {
		t.Fatalf("PauseSyncJob = %v, %v", ok, err)
	}

	if _, err := svc.Start(StartRequest{}); err != nil {
		t.Fatal(err)
	}
	time.Sleep(150 * time.Millisecond)
	if runs.Load() != 0 || jobStatus(t, st) != "paused" {
		t.Fatalf("locked vault ran a paused job: runs=%d status=%s", runs.Load(), jobStatus(t, st))
	}
	if state := svc.State(); state.Vault.Unlocked || state.Vault.Reason != "not_set" {
		t.Fatalf("vault state = %+v, want locked not_set", state.Vault)
	}
	if err := svc.SetVault(vaultPath, key); err != nil {
		t.Fatal(err)
	}
	waitFor(t, 2*time.Second, "paused job resumed", func() bool {
		return runs.Load() == 1 && jobStatus(t, st) == "done"
	})
	_, _ = svc.Stop("shutdown")
}

func TestOrphanRecoveryRequeuesActiveJob(t *testing.T) {
	var runs atomic.Int32
	svc, st, _, _ := newServiceForTest(t, func(context.Context, store.SyncJob, store.Repository, []string) (BackupResult, error) {
		runs.Add(1)
		return BackupResult{SnapshotID: "snap"}, nil
	}, true)
	addRepository(t, st, "repo-1")
	setPolicy(t, st, "repo-1", duePolicy)
	id, err := st.InsertSyncJob("repo-1", "backup", "scheduled")
	if err != nil {
		t.Fatal(err)
	}
	if ok, err := st.ClaimSyncJob(id); err != nil || !ok {
		t.Fatalf("ClaimSyncJob = %v, %v", ok, err)
	}
	if jobStatus(t, st) != "active" {
		t.Fatal("seed job is not active")
	}

	if _, err := svc.Start(StartRequest{}); err != nil {
		t.Fatal(err)
	}
	waitFor(t, 2*time.Second, "orphaned job recovered and done", func() bool {
		return runs.Load() == 1 && jobStatus(t, st) == "done"
	})
	_, _ = svc.Stop("shutdown")
}

func TestServiceBackupSlotFIFOAndBackupBusy(t *testing.T) {
	slot := &Slot{}
	owner, release1, err := slot.Acquire(context.Background(), "manual", "manual-1", 0, false)
	if err != nil || owner.JobID != "manual-1" {
		t.Fatalf("Acquire(manual-1) = %+v, %v", owner, err)
	}
	if _, _, err := slot.Acquire(context.Background(), "manual", "manual-2", 0, false); !errors.Is(err, ErrSlotBusy) {
		t.Fatalf("no-wait Acquire err = %v, want ErrSlotBusy", err)
	}

	order := make(chan string, 2)
	var wg sync.WaitGroup
	startWaiter := func(id string, queued int) {
		wg.Add(1)
		go func() {
			defer wg.Done()
			_, release, err := slot.AcquireWait(context.Background(), "manual", id)
			if err != nil {
				t.Errorf("AcquireWait(%s): %v", id, err)
				return
			}
			order <- id
			release()
		}()
		waitFor(t, time.Second, "waiter queued", func() bool {
			slot.mu.Lock()
			defer slot.mu.Unlock()
			return len(slot.waiters) == queued
		})
	}
	startWaiter("manual-2", 1)
	startWaiter("manual-3", 2)
	release1()
	if got := <-order; got != "manual-2" {
		t.Fatalf("first granted = %s, want manual-2", got)
	}
	if got := <-order; got != "manual-3" {
		t.Fatalf("second granted = %s, want manual-3", got)
	}
	wg.Wait()
}

func TestServiceWaitsForManualSlotAndBackupBusyDeferred(t *testing.T) {
	var runs atomic.Int32
	svc, st, _, _ := newServiceForTest(t, func(context.Context, store.SyncJob, store.Repository, []string) (BackupResult, error) {
		runs.Add(1)
		return BackupResult{SnapshotID: "snap"}, nil
	}, true)
	addRepository(t, st, "repo-1")
	setPolicy(t, st, "repo-1", duePolicy)
	if _, err := svc.AcquireBackupSlot("manual-1", 0); err != nil {
		t.Fatalf("AcquireBackupSlot: %v", err)
	}
	if _, err := svc.AcquireBackupSlot("manual-2", 0); err == nil {
		t.Fatal("second manual acquire succeeded while first owned slot")
	} else {
		var se *Error
		if !errors.As(err, &se) || se.Code != "BACKUP_BUSY" || se.Owner == nil || se.Owner.JobID != "manual-1" {
			t.Fatalf("busy error = %#v, want BACKUP_BUSY owner manual-1", err)
		}
	}
	if err := svc.ReleaseBackupSlot("wrong-job"); err == nil {
		t.Fatal("release by non-owner succeeded")
	} else {
		var se *Error
		if !errors.As(err, &se) || se.Code != "NOT_OWNER" {
			t.Fatalf("release err = %#v, want NOT_OWNER", err)
		}
	}
	if _, err := svc.Start(StartRequest{}); err != nil {
		t.Fatal(err)
	}
	// The scheduled job is queued while the manual backup owns the slot, but
	// it has not been claimed as active.
	waitFor(t, time.Second, "scheduled job queued", func() bool {
		return jobStatus(t, st) == "queued"
	})
	time.Sleep(100 * time.Millisecond)
	if job := onlyJob(t, st); job.Status != "queued" {
		t.Fatalf("job while manual owns slot = %+v, want queued", job)
	}
	if runs.Load() != 0 {
		t.Fatalf("scheduled backup ran while manual owned slot")
	}
	state := svc.State()
	if state.Active == nil || state.Active.JobID != "manual-1" || state.Active.Kind != "backup" {
		t.Fatalf("state active = %+v, want manual backup", state.Active)
	}
	if err := svc.ReleaseBackupSlot("manual-1"); err != nil {
		t.Fatalf("release manual-1: %v", err)
	}
	waitFor(t, 2*time.Second, "scheduled backup after release", func() bool {
		return runs.Load() == 1 && jobStatus(t, st) == "done"
	})
	_, _ = svc.Stop("shutdown")
}

func TestBackupBusyFromEngineDefersWithoutRetry(t *testing.T) {
	st, _ := newQueueStore(t)
	addRepository(t, st, "repo-1")
	setPolicy(t, st, "repo-1", duePolicy)
	runs := 0
	q := &Queue{
		Store: st,
		Backup: func(context.Context, store.Repository, []string) (BackupResult, error) {
			runs++
			return BackupResult{}, &session.EngineError{Code: "BACKUP_BUSY", Message: "a backup is already running"}
		},
	}
	if err := q.Evaluate(context.Background()); err != nil {
		t.Fatalf("Evaluate: %v", err)
	}
	if runs != 1 {
		t.Fatalf("runs = %d, want 1 attempt", runs)
	}
	job := onlyJob(t, st)
	if job.Status != "queued" || job.RetryCount != 0 || job.ErrorMessage != "" {
		t.Fatalf("job = %+v, want queued with no retry/error", job)
	}
	raw, _ := st.Preference("activity_ledger_v1")
	if strings.Contains(raw, "Backup failed") {
		t.Fatalf("BACKUP_BUSY recorded a failure activity: %s", raw)
	}
}

func TestVaultLockKeyOffDuringBackupFinishesThenClears(t *testing.T) {
	var calls atomic.Int32
	firstStarted := make(chan struct{}, 1)
	releaseFirst := make(chan struct{})
	svc, st, vaultPath, key := newServiceForTest(t, func(ctx context.Context, job store.SyncJob, _ store.Repository, _ []string) (BackupResult, error) {
		n := calls.Add(1)
		if n == 1 {
			firstStarted <- struct{}{}
			select {
			case <-releaseFirst:
			case <-ctx.Done():
				return BackupResult{}, ctx.Err()
			}
		}
		return BackupResult{SnapshotID: "snap-" + job.ID}, nil
	}, true)
	addRepository(t, st, "repo-1")
	setPolicy(t, st, "repo-1", duePolicy)
	if _, err := st.InsertSyncJob("repo-1", "backup", "scheduled"); err != nil {
		t.Fatal(err)
	}
	// Keep the policy from queueing a second job while we test the queued one.
	setPolicy(t, st, "repo-1", `{"trigger":"manual","syncSources":["/data"]}`)
	if _, err := svc.Start(StartRequest{}); err != nil {
		t.Fatal(err)
	}
	select {
	case <-firstStarted:
	case <-time.After(2 * time.Second):
		t.Fatal("first backup never started")
	}
	cleared, pending := svc.ClearVault()
	if cleared || !pending {
		t.Fatalf("ClearVault during backup = cleared %v pending %v, want false/true", cleared, pending)
	}
	state := svc.State()
	if !state.Vault.Unlocked || state.Vault.Reason != "key_off_pending" {
		t.Fatalf("vault state during key-off pending = %+v", state.Vault)
	}
	// New work is blocked while pending.
	secondID, err := st.InsertSyncJob("repo-1", "backup", "manual")
	if err != nil {
		t.Fatal(err)
	}
	svc.wake()
	time.Sleep(100 * time.Millisecond)
	if calls.Load() != 1 {
		t.Fatalf("new backup started while key-off pending")
	}
	close(releaseFirst)
	waitFor(t, 2*time.Second, "first backup done", func() bool {
		jobs, _ := st.SyncJobs(10)
		for _, j := range jobs {
			if j.ID != secondID && j.Status == "done" {
				return true
			}
		}
		return false
	})
	waitFor(t, time.Second, "vault locked after backup", func() bool {
		s := svc.State()
		return !s.Vault.Unlocked && s.Vault.Reason == "vault_locked"
	})
	if job, _, _ := st.LastSyncJob("repo-1"); job.ID == secondID && job.Status != "queued" {
		t.Fatalf("second job status = %q, want queued while vault locked", job.Status)
	}

	// A new key unlocks and runs the queued job.
	if err := svc.SetVault(vaultPath, key); err != nil {
		t.Fatal(err)
	}
	waitFor(t, 2*time.Second, "second backup after unlock", func() bool {
		jobs, _ := st.SyncJobs(10)
		for _, j := range jobs {
			if j.ID == secondID && j.Status == "done" {
				return true
			}
		}
		return false
	})
	_, _ = svc.Stop("shutdown")
}

func TestClearVaultWhenIdleDropsKeyImmediately(t *testing.T) {
	svc, _, _, _ := newServiceForTest(t, nil, true)
	cleared, pending := svc.ClearVault()
	if !cleared || pending {
		t.Fatalf("ClearVault idle = cleared %v pending %v, want true/false", cleared, pending)
	}
	state := svc.State()
	if state.Vault.Unlocked || state.Vault.Reason != "vault_locked" {
		t.Fatalf("vault state = %+v, want locked", state.Vault)
	}
}

func TestServiceSetVaultNeverLogsKey(t *testing.T) {
	st, dbPath := newQueueStore(t)
	vaultPath, key := makeTestVault(t)
	var mu sync.Mutex
	var logs []string
	svc := NewService(Options{
		DataDir: filepath.Dir(dbPath), DatabasePath: dbPath, Store: st,
		DisableMaintenance: true, DisableFolderSync: true,
		Logf: func(format string, args ...any) {
			mu.Lock()
			logs = append(logs, format)
			mu.Unlock()
		},
	})
	t.Cleanup(func() { _ = svc.Close() })
	if err := svc.SetVault(vaultPath, key); err != nil {
		t.Fatal(err)
	}
	mu.Lock()
	joined := strings.Join(logs, "\n")
	mu.Unlock()
	if joined != "" {
		t.Fatalf("SetVault logged: %q", joined)
	}
}

func TestMobileConditionsGateScheduledBackups(t *testing.T) {
	var runs atomic.Int32
	svc, st, _, _ := newServiceForTest(t, func(context.Context, store.SyncJob, store.Repository, []string) (BackupResult, error) {
		runs.Add(1)
		return BackupResult{SnapshotID: "snap"}, nil
	}, true)
	addRepository(t, st, "repo-1")
	setPolicy(t, st, "repo-1",
		`{"trigger":"scheduled","cronExpression":"@hourly","syncSources":["/data"],"chargingOnly":true,"network":"wifiOnly"}`)

	run := func(battery int, charging bool, network string) RunOnceResult {
		t.Helper()
		res, err := svc.RunOnce(RunOnceRequest{
			Trigger: "scheduled", DeadlineMs: 3000,
			Conditions: &RunOnceConditions{
				BatteryPercent: &battery, Charging: &charging, Network: network,
			},
		})
		if err != nil {
			t.Fatalf("RunOnce: %v", err)
		}
		return res
	}
	// Low battery, unplugged, on Wi-Fi: battery blocks.
	if res := run(15, false, "wifi"); res.Ran != 0 {
		t.Fatalf("low battery run = %+v, want no work", res)
	}
	// Charging at 15% but on cellular: network blocks.
	if res := run(15, true, "cellular"); res.Ran != 0 {
		t.Fatalf("cellular run = %+v, want no work", res)
	}
	// 20% unplugged on Wi-Fi: allowed (charger rule only applies below 20%).
	if res := run(20, false, "wifi"); res.Ran != 1 {
		t.Fatalf("20%% run = %+v, want one job", res)
	}
	if job := onlyJob(t, st); job.Status != "done" {
		t.Fatalf("job = %+v, want done", job)
	}
}

func TestRunOnceConditionsValidation(t *testing.T) {
	svc := NewService(Options{})
	battery := 101
	charging := false
	_, err := svc.RunOnce(RunOnceRequest{
		Trigger:    "scheduled",
		Conditions: &RunOnceConditions{BatteryPercent: &battery, Charging: &charging, Network: "wifi"},
	})
	var se *Error
	if !errors.As(err, &se) || se.Code != "INVALID_INPUT" {
		t.Fatalf("invalid battery error = %v, want INVALID_INPUT", err)
	}
}

func TestPauseResumeCancelJobScoped(t *testing.T) {
	var calls atomic.Int32
	started := make(chan string, 2)
	release := make(chan struct{})
	svc, st, _, _ := newServiceForTest(t, func(ctx context.Context, job store.SyncJob, _ store.Repository, _ []string) (BackupResult, error) {
		calls.Add(1)
		started <- job.ID
		select {
		case <-release:
			return BackupResult{SnapshotID: "snap"}, nil
		case <-ctx.Done():
			return BackupResult{}, ctx.Err()
		}
	}, true)
	addRepository(t, st, "repo-1")
	setPolicy(t, st, "repo-1", `{"trigger":"manual","syncSources":["/data"]}`)
	id, err := st.InsertSyncJob("repo-1", "backup", "manual")
	if err != nil {
		t.Fatal(err)
	}
	if _, err := svc.Start(StartRequest{}); err != nil {
		t.Fatal(err)
	}
	select {
	case got := <-started:
		if got != id {
			t.Fatalf("started %s, want %s", got, id)
		}
	case <-time.After(2 * time.Second):
		t.Fatal("manual queued job never started")
	}
	if _, err := svc.Pause(id, false); err != nil {
		t.Fatalf("Pause: %v", err)
	}
	waitFor(t, 2*time.Second, "job paused", func() bool {
		return jobStatus(t, st) == "paused"
	})
	if err := svc.Resume(id); err != nil {
		t.Fatalf("Resume: %v", err)
	}
	select {
	case <-started:
	case <-time.After(2 * time.Second):
		t.Fatal("resumed job never started")
	}
	if _, err := svc.Cancel(id); err != nil {
		t.Fatalf("Cancel: %v", err)
	}
	waitFor(t, 2*time.Second, "job cancelled", func() bool {
		return jobStatus(t, st) == "cancelled"
	})
	if err := svc.Resume(id); err == nil {
		t.Fatal("Resume succeeded on cancelled job")
	}
	close(release)
	_, _ = svc.Stop("shutdown")
}

// A job resumed while its cancelled run is still unwinding must start again at
// once: the dying run records no failure, no retry and no error on the row the
// user just queued again.
func TestResumeDuringCancelledRunStartsWithoutBackoff(t *testing.T) {
	var calls atomic.Int32
	started := make(chan struct{}, 1)
	var svc *Service
	svc, st, _, _ := newServiceForTest(t, func(ctx context.Context, job store.SyncJob, _ store.Repository, _ []string) (BackupResult, error) {
		if calls.Add(1) == 1 {
			started <- struct{}{}
			<-ctx.Done()
			// The user resumes while this cancelled run is still unwinding.
			if err := svc.Resume(job.ID); err != nil {
				return BackupResult{}, err
			}
			return BackupResult{}, ctx.Err()
		}
		return BackupResult{SnapshotID: "snap"}, nil
	}, true)
	addRepository(t, st, "repo-1")
	setPolicy(t, st, "repo-1", `{"trigger":"manual","syncSources":["/data"]}`)
	id, err := st.InsertSyncJob("repo-1", "backup", "manual")
	if err != nil {
		t.Fatal(err)
	}
	if _, err := svc.Start(StartRequest{}); err != nil {
		t.Fatal(err)
	}
	select {
	case <-started:
	case <-time.After(2 * time.Second):
		t.Fatal("job never started")
	}
	if _, err := svc.Pause(id, false); err != nil {
		t.Fatalf("Pause: %v", err)
	}
	// The resume can be followed by the next run within one poll interval, so
	// accept any state past the pause instead of waiting for "queued".
	waitFor(t, 2*time.Second, "job queued again after resume", func() bool {
		return jobStatus(t, st) != "paused"
	})
	waitFor(t, 2*time.Second, "resumed job ran again", func() bool {
		return jobStatus(t, st) == "done"
	})
	job, ok, err := st.LastSyncJob("repo-1")
	if err != nil || !ok {
		t.Fatalf("LastSyncJob: ok %v err %v", ok, err)
	}
	if job.RetryCount != 0 || job.ErrorMessage != "" {
		t.Fatalf("resumed job carries a retry: %+v", job)
	}
	if _, ok, err := st.NextQueuedSyncJob(time.Now()); err != nil || ok {
		t.Fatalf("done job still queued: ok %v err %v", ok, err)
	}
	_, _ = svc.Stop("shutdown")
}

func TestSkippedJSONProgressHelperNoSchemaChange(t *testing.T) {
	// Sanity check that the jobs progress methods exist and keep active-only
	// updates from overwriting a paused/cancelled state.
	st, _ := newQueueStore(t)
	id, err := st.InsertSyncJob("repo-1", "backup", "manual")
	if err != nil {
		t.Fatal(err)
	}
	if ok, _ := st.ClaimSyncJob(id); !ok {
		t.Fatal("claim failed")
	}
	if err := st.UpdateSyncJobProgress(id, 0.5, 4, 0, 512); err != nil {
		t.Fatal(err)
	}
	job, _, _ := st.LastSyncJob("repo-1")
	if job.Progress != 0.5 || job.FilesChecked != 4 || job.BytesTransferred != 512 {
		t.Fatalf("job progress = %+v", job)
	}
	if _, err := st.PauseSyncJob(id); err != nil {
		t.Fatal(err)
	}
	if err := st.UpdateSyncJobProgress(id, 1, 99, 0, 999); err != nil {
		t.Fatal(err)
	}
	job, _, _ = st.LastSyncJob("repo-1")
	if job.Status != "paused" || job.Progress != 0.5 {
		t.Fatalf("paused job overwritten: %+v", job)
	}
}

var _ = json.Marshal

type blockingMaintOps struct {
	started chan struct{}
}

func (o *blockingMaintOps) Check(ctx context.Context, repo store.Repository) (bool, string, error) {
	select {
	case o.started <- struct{}{}:
	default:
	}
	<-ctx.Done()
	return false, "", ctx.Err()
}

func (o *blockingMaintOps) Forget(context.Context, store.Repository, maintenance.Retention) (int, error) {
	return 0, nil
}

func (o *blockingMaintOps) Prune(context.Context, store.Repository) error { return nil }

func TestMaintenanceActiveStateAndJobScopedCancel(t *testing.T) {
	st, dbPath := newQueueStore(t)
	vaultPath, key := makeTestVault(t)
	ops := &blockingMaintOps{started: make(chan struct{}, 1)}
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
	setPolicy(t, st, "repo-1", `{"trigger":"onFileChange","syncSources":["/data"],"retention":{"autoCheck":true,"autoCleanup":false}}`)
	if _, err := svc.Start(StartRequest{}); err != nil {
		t.Fatal(err)
	}
	select {
	case <-ops.started:
	case <-time.After(2 * time.Second):
		t.Fatal("maintenance never started")
	}
	waitFor(t, time.Second, "maintenance active", func() bool {
		a := svc.State().Active
		return a != nil && a.Kind == "maintenance" && a.JobID == "maintenance:repo-1" && a.Title == "Checking repo-1"
	})
	kind, err := svc.Cancel("maintenance:repo-1")
	if err != nil || kind != "maintenance" {
		t.Fatalf("Cancel maintenance = %q, %v", kind, err)
	}
	waitFor(t, 2*time.Second, "maintenance cancelled", func() bool {
		return svc.State().Active == nil
	})
	// Nothing was recorded as a completed or failed maintenance run.
	if raw, err := st.Preference("activity_ledger_v1"); err == nil && strings.Contains(raw, "Maintenance") {
		t.Fatalf("cancelled maintenance recorded activity: %s", raw)
	}
	_, _ = svc.Stop("shutdown")
}

var _ = json.Marshal

func TestServiceStopInterruptsAndRequeuesBackup(t *testing.T) {
	entered := make(chan struct{}, 1)
	svc, st, _, _ := newServiceForTest(t, func(ctx context.Context, _ store.SyncJob, _ store.Repository, _ []string) (BackupResult, error) {
		entered <- struct{}{}
		<-ctx.Done()
		return BackupResult{}, ctx.Err()
	}, true)
	addRepository(t, st, "repo-1")
	id, err := st.InsertSyncJob("repo-1", "backup", "scheduled")
	if err != nil {
		t.Fatal(err)
	}
	setPolicy(t, st, "repo-1", `{"trigger":"manual","syncSources":["/data"]}`)
	if _, err := svc.Start(StartRequest{}); err != nil {
		t.Fatal(err)
	}
	select {
	case <-entered:
	case <-time.After(2 * time.Second):
		t.Fatal("backup never started")
	}
	if _, err := svc.Stop("quit"); err != nil {
		t.Fatalf("Stop: %v", err)
	}
	job, _, err := st.LastSyncJob("repo-1")
	if err != nil {
		t.Fatal(err)
	}
	if job.ID != id || job.Status != "queued" || job.RetryCount != 0 {
		t.Fatalf("job after Stop = %+v, want queued without retry", job)
	}
	state := svc.State()
	if state.Active != nil || state.Vault.Unlocked {
		t.Fatalf("state after Stop = %+v", state)
	}
}

func TestServiceStartWaitsForOtherProcessLease(t *testing.T) {
	svc, st, _, _ := newServiceForTest(t, func(context.Context, store.SyncJob, store.Repository, []string) (BackupResult, error) {
		return BackupResult{SnapshotID: "snap"}, nil
	}, true)
	addRepository(t, st, "repo-1")
	setPolicy(t, st, "repo-1", duePolicy)
	release, err := instance.AcquireFile(filepath.Dir(svc.opts.DatabasePath), instance.SchedulerLockFile)
	if err != nil {
		t.Fatalf("hold scheduler.lock: %v", err)
	}
	var acquired atomic.Int32
	leaseAcquiredHook = func() { acquired.Add(1) }
	t.Cleanup(func() { leaseAcquiredHook = nil })
	res, err := svc.Start(StartRequest{})
	if err != nil {
		t.Fatalf("Start: %v", err)
	}
	if res.Status != "waiting_for_lease" || res.Lease != "waiting" {
		t.Fatalf("Start with external lease = %+v, want waiting_for_lease/waiting", res)
	}
	time.Sleep(100 * time.Millisecond)
	if jobStatus(t, st) != "" {
		t.Fatal("job ran while another process held scheduler.lock")
	}
	release()
	svc.wake()
	waitFor(t, 2*time.Second, "job after lease released", func() bool {
		return jobStatus(t, st) == "done"
	})
	// The drive and the transfers wait for the same lock.
	if n := acquired.Load(); n != 1 {
		t.Errorf("drive and transfers started %d times after the lock came free, want 1", n)
	}
	_, _ = svc.Stop("shutdown")
}
