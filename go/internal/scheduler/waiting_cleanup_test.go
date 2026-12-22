package scheduler

import (
	"context"
	"path/filepath"
	"slices"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/maintenance"
	"github.com/SyncterOrg/Syncter/go/internal/store"
)

// noopMaintOps performs no maintenance: the waiting list is the subject here.
type noopMaintOps struct{}

func (noopMaintOps) Check(context.Context, store.Repository) (bool, string, error) {
	return true, "", nil
}

func (noopMaintOps) Forget(context.Context, store.Repository, maintenance.Retention) (int, error) {
	return 0, nil
}

func (noopMaintOps) Prune(context.Context, store.Repository) error { return nil }

// While a manual backup owns the shared slot, a due cleanup shows in State as
// waiting. Its × (CancelWaitingCleanup) removes the row and it stays away.
func TestWaitingCleanupShowsDuringSlotAndCancelRemovesRow(t *testing.T) {
	st, dbPath := newQueueStore(t)
	vaultPath, key := makeTestVault(t)
	svc := NewService(Options{
		DataDir: filepath.Dir(dbPath), DatabasePath: dbPath, Store: st,
		VaultPath: vaultPath, MaintenanceOps: noopMaintOps{},
		DisableFolderSync: true, EvalInterval: time.Hour, LeaseRetry: time.Hour,
		ProgressInterval: time.Hour,
	})
	t.Cleanup(func() { _ = svc.Close() })
	if err := svc.SetVault(vaultPath, key); err != nil {
		t.Fatal(err)
	}
	addRepository(t, st, "repo-1")
	setPolicy(t, st, "repo-1", `{"mode":"backup","trigger":"scheduled","retention":{"autoCheck":true,"autoCleanup":true}}`)

	if _, err := svc.AcquireBackupSlot("manual-1", 0); err != nil {
		t.Fatalf("AcquireBackupSlot: %v", err)
	}
	if _, err := svc.Start(StartRequest{}); err != nil {
		t.Fatal(err)
	}
	waitFor(t, 2*time.Second, "cleanup listed as waiting", func() bool {
		waiting := svc.State().WaitingCleanups
		return len(waiting) == 1 && waiting[0].RepositoryID == "repo-1" && waiting[0].Name == "repo-1"
	})

	if err := svc.CancelWaitingCleanup(""); err == nil {
		t.Error("CancelWaitingCleanup(\"\") = nil, want INVALID_INPUT")
	}
	if err := svc.CancelWaitingCleanup("repo-1"); err != nil {
		t.Fatalf("CancelWaitingCleanup: %v", err)
	}
	if got := svc.State().WaitingCleanups; len(got) != 0 {
		t.Fatalf("WaitingCleanups = %v right after Cancel, want empty", got)
	}
	// The wake re-evaluates at once; the row must not come back.
	time.Sleep(100 * time.Millisecond)
	if got := svc.State().WaitingCleanups; len(got) != 0 {
		t.Errorf("WaitingCleanups = %v after Cancel, want the row gone", got)
	}

	if err := svc.ReleaseBackupSlot("manual-1"); err != nil {
		t.Fatal(err)
	}
	_, _ = svc.Stop("shutdown")
	if got := svc.State().WaitingCleanups; got == nil || len(got) != 0 {
		t.Errorf("WaitingCleanups after Stop = %v, want an empty list", got)
	}
}

// forgetBlockingMaintOps passes the health check and holds the cleanup step
// until its context ends. Prune counts what runs after a stopped forget.
type forgetBlockingMaintOps struct {
	started chan struct{}
	forgets atomic.Int32
	prunes  atomic.Int32
}

func (o *forgetBlockingMaintOps) Check(context.Context, store.Repository) (bool, string, error) {
	return true, "", nil
}

func (o *forgetBlockingMaintOps) Forget(ctx context.Context, _ store.Repository, _ maintenance.Retention) (int, error) {
	o.forgets.Add(1)
	select {
	case o.started <- struct{}{}:
	default:
	}
	<-ctx.Done()
	return 0, ctx.Err()
}

func (o *forgetBlockingMaintOps) Prune(context.Context, store.Repository) error {
	o.prunes.Add(1)
	return nil
}

// checkBlockingMaintOps holds the health check until release is closed.
type checkBlockingMaintOps struct {
	started chan struct{}
	release chan struct{}
	forgets atomic.Int32
}

func (o *checkBlockingMaintOps) Check(context.Context, store.Repository) (bool, string, error) {
	select {
	case o.started <- struct{}{}:
	default:
	}
	<-o.release
	return true, "", nil
}

func (o *checkBlockingMaintOps) Forget(context.Context, store.Repository, maintenance.Retention) (int, error) {
	o.forgets.Add(1)
	return 0, nil
}

func (o *checkBlockingMaintOps) Prune(context.Context, store.Repository) error { return nil }

func newMaintenanceService(t *testing.T, ops maintenance.Ops, backup BackupJobFunc) (*Service, *store.Store) {
	t.Helper()
	st, dbPath := newQueueStore(t)
	vaultPath, key := makeTestVault(t)
	svc := NewService(Options{
		DataDir: filepath.Dir(dbPath), DatabasePath: dbPath, Store: st,
		VaultPath: vaultPath, MaintenanceOps: ops, Backup: backup,
		DisableFolderSync: true, EvalInterval: time.Hour, LeaseRetry: time.Hour,
		ProgressInterval: time.Hour,
	})
	t.Cleanup(func() { _ = svc.Close() })
	if err := svc.SetVault(vaultPath, key); err != nil {
		t.Fatal(err)
	}
	addRepository(t, st, "repo-1")
	return svc, st
}

const cleanupOnlyPolicy = `{"mode":"backup","trigger":"scheduled","retention":{"autoCheck":false,"autoCleanup":true}}`

// × on a cleanup that has just started stops it. Only the
// cleanup's skip is written, no prune runs, and the run does not start again.
func TestCancelWaitingCleanupStopsRunningCleanup(t *testing.T) {
	ops := &forgetBlockingMaintOps{started: make(chan struct{}, 1)}
	svc, st := newMaintenanceService(t, ops, nil)
	setPolicy(t, st, "repo-1", cleanupOnlyPolicy)
	if _, err := svc.Start(StartRequest{}); err != nil {
		t.Fatal(err)
	}
	select {
	case <-ops.started:
	case <-time.After(2 * time.Second):
		t.Fatal("cleanup never started")
	}

	if err := svc.CancelWaitingCleanup("repo-1"); err != nil {
		t.Fatalf("CancelWaitingCleanup: %v", err)
	}
	waitFor(t, 2*time.Second, "running cleanup stopped", func() bool {
		return svc.State().Active == nil
	})
	time.Sleep(100 * time.Millisecond)
	if a := svc.State().Active; a != nil {
		t.Errorf("Active = %+v after Cancel, want the run not to start again", a)
	}
	if n := ops.forgets.Load(); n != 1 {
		t.Errorf("forget runs = %d, want 1", n)
	}
	if n := ops.prunes.Load(); n != 0 {
		t.Errorf("prune runs = %d, want 0 after a stopped cleanup", n)
	}
	if raw, err := st.Preference("maintenance_last_cleanup::repo-1"); err != nil || raw == "" {
		t.Errorf("cleanup skip = %q, %v, want it written", raw, err)
	}
	_, _ = svc.Stop("shutdown")
}

// × while the health check runs lets it finish; the cleanup step
// is skipped and the check keeps its time.
func TestCancelWaitingCleanupDuringHealthCheckLetsCheckFinish(t *testing.T) {
	ops := &checkBlockingMaintOps{started: make(chan struct{}, 1), release: make(chan struct{})}
	svc, st := newMaintenanceService(t, ops, nil)
	setPolicy(t, st, "repo-1", `{"mode":"backup","trigger":"scheduled","retention":{"autoCheck":true,"autoCleanup":true}}`)
	if _, err := svc.Start(StartRequest{}); err != nil {
		t.Fatal(err)
	}
	select {
	case <-ops.started:
	case <-time.After(2 * time.Second):
		t.Fatal("health check never started")
	}

	if err := svc.CancelWaitingCleanup("repo-1"); err != nil {
		t.Fatalf("CancelWaitingCleanup: %v", err)
	}
	close(ops.release)
	waitFor(t, 2*time.Second, "health check finished", func() bool {
		_, err := st.Preference("maintenance_last_check::repo-1")
		return err == nil && svc.State().Active == nil
	})
	if n := ops.forgets.Load(); n != 0 {
		t.Errorf("forget runs = %d, want 0: the cleanup must be skipped", n)
	}
	if raw, err := st.Preference("maintenance_last_cleanup::repo-1"); err != nil || raw == "" {
		t.Errorf("cleanup skip = %q, %v, want it written", raw, err)
	}
	_, _ = svc.Stop("shutdown")
}

// A resumed backup waits for a cleanup that holds the shared slot. Stopping
// the cleanup frees the slot for it.
func TestResumedBackupWaitsForRunningCleanup(t *testing.T) {
	ops := &forgetBlockingMaintOps{started: make(chan struct{}, 1)}
	svc, st := newMaintenanceService(t, ops, nil)
	setPolicy(t, st, "repo-1", cleanupOnlyPolicy)
	if _, err := svc.Start(StartRequest{}); err != nil {
		t.Fatal(err)
	}
	select {
	case <-ops.started:
	case <-time.After(2 * time.Second):
		t.Fatal("cleanup never started")
	}

	if _, err := svc.AcquireBackupSlot("resumed-1", 0); err == nil {
		t.Fatal("AcquireBackupSlot succeeded while the cleanup runs, want it to wait")
	}
	if err := svc.CancelWaitingCleanup("repo-1"); err != nil {
		t.Fatalf("CancelWaitingCleanup: %v", err)
	}
	waitFor(t, 2*time.Second, "slot freed by the stopped cleanup", func() bool {
		owner, err := svc.AcquireBackupSlot("resumed-1", 0)
		return err == nil && owner != nil
	})
	if err := svc.ReleaseBackupSlot("resumed-1"); err != nil {
		t.Fatal(err)
	}
	_, _ = svc.Stop("shutdown")
}

// A due cleanup runs before a queued backup of its storage that
// has not started; the backup then runs after it.
func TestDueCleanupRunsBeforeQueuedBackup(t *testing.T) {
	var mu sync.Mutex
	var events []string
	record := func(event string) {
		mu.Lock()
		defer mu.Unlock()
		events = append(events, event)
	}
	ops := &recordingMaintOps{record: record}
	backup := func(context.Context, store.SyncJob, store.Repository, []string) (BackupResult, error) {
		record("backup")
		return BackupResult{}, nil
	}
	svc, st := newMaintenanceService(t, ops, backup)
	setPolicy(t, st, "repo-1", `{"mode":"backup","trigger":"scheduled","cronExpression":"@hourly","syncSources":["/data"],"retention":{"autoCheck":false,"autoCleanup":true}}`)
	if _, err := st.InsertSyncJob("repo-1", "backup", "scheduled"); err != nil {
		t.Fatalf("InsertSyncJob: %v", err)
	}
	if _, err := svc.Start(StartRequest{}); err != nil {
		t.Fatal(err)
	}
	waitFor(t, 2*time.Second, "queued backup ran", func() bool {
		mu.Lock()
		defer mu.Unlock()
		return slices.Contains(events, "backup")
	})
	_, _ = svc.Stop("shutdown")

	mu.Lock()
	defer mu.Unlock()
	if !slices.Equal(events, []string{"forget", "prune", "backup"}) {
		t.Errorf("events = %v, want the cleanup before the queued backup", events)
	}
}

// recordingMaintOps reports each maintenance step to record.
type recordingMaintOps struct {
	record func(string)
}

func (o *recordingMaintOps) Check(context.Context, store.Repository) (bool, string, error) {
	o.record("check")
	return true, "", nil
}

func (o *recordingMaintOps) Forget(context.Context, store.Repository, maintenance.Retention) (int, error) {
	o.record("forget")
	return 0, nil
}

func (o *recordingMaintOps) Prune(context.Context, store.Repository) error {
	o.record("prune")
	return nil
}
