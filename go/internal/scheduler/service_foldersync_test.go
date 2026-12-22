package scheduler

// Tests for folder syncs beside the service's other work: backups, other pairs,
// Cancel and Stop.

import (
	"context"
	"encoding/json"
	"slices"
	"sync"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/instance"
	"github.com/SyncterOrg/Syncter/go/internal/store"
)

// heldSyncEngine keeps every run going until it is cancelled or let go. A run
// whose source is named in waits reports the wait for an empty folder.
type heldSyncEngine struct {
	mu        sync.Mutex
	source    map[string]string // run -> source folder
	waits     string
	cancelled []string // source folders, in the order of their cancel
	letGo     bool
}

func (e *heldSyncEngine) Start(request map[string]any) error {
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.source == nil {
		e.source = map[string]string{}
	}
	e.source[request["runId"].(string)] = request["sources"].([]map[string]any)[0]["path"].(string)
	return nil
}

func (e *heldSyncEngine) Poll(runID string) (map[string]any, error) {
	e.mu.Lock()
	defer e.mu.Unlock()
	source := e.source[runID]
	switch {
	case slices.Contains(e.cancelled, source):
		return map[string]any{"status": "cancelled"}, nil
	case e.letGo:
		return map[string]any{"status": "success"}, nil
	case source == e.waits:
		return map[string]any{"status": "running", "phase": "waiting_empty_side", "waiting": map[string]any{"try": 1}}, nil
	}
	return map[string]any{"status": "running"}, nil
}

func (e *heldSyncEngine) Cancel(runID string) error {
	e.mu.Lock()
	defer e.mu.Unlock()
	e.cancelled = append(e.cancelled, e.source[runID])
	return nil
}

func (e *heldSyncEngine) release() {
	e.mu.Lock()
	defer e.mu.Unlock()
	e.letGo = true
}

func (e *heldSyncEngine) stopped() []string {
	e.mu.Lock()
	defer e.mu.Unlock()
	return slices.Clone(e.cancelled)
}

// newFolderSyncService is a service whose folder syncs run on eng.
func newFolderSyncService(t *testing.T, eng *heldSyncEngine) (*Service, *store.Store) {
	t.Helper()
	svc, st, _, _ := newServiceForTest(t, func(context.Context, store.SyncJob, store.Repository, []string) (BackupResult, error) {
		return BackupResult{SnapshotID: "snap"}, nil
	}, true)
	svc.opts.DisableFolderSync = false
	svc.opts.EvalInterval = 10 * time.Millisecond
	_, _, runner := svc.workers()
	runner.Engine = eng
	runner.PollInterval = 5 * time.Millisecond
	return svc, st
}

func addDuePair(t *testing.T, st *store.Store, id string) {
	t.Helper()
	if err := st.SaveSyncPair(store.SyncPair{
		ID: id, Name: id, Mode: "copy", Enabled: true, Status: "idle", EncryptionMode: "none",
		ScheduleType: "interval", IntervalMinutes: 60, NetworkConstraint: "any",
		Sources:      json.RawMessage(`[{"kind":"local","localPath":"/data/` + id + `"}]`),
		Destinations: json.RawMessage(`[{"kind":"local","localPath":"/backup/` + id + `"}]`),
	}); err != nil {
		t.Fatal(err)
	}
}

// evaluateInBackground runs one round; the returned channel closes at its end.
func evaluateInBackground(ctx context.Context, svc *Service) chan struct{} {
	done := make(chan struct{})
	go func() {
		defer close(done)
		_, _ = svc.evaluate(ctx, false, true)
	}()
	return done
}

func activePair(svc *Service) string {
	if active := svc.State().Active; active != nil {
		return active.PairID
	}
	return ""
}

func TestDueBackupsRunDuringALongFolderSync(t *testing.T) {
	eng := &heldSyncEngine{}
	svc, st := newFolderSyncService(t, eng)
	addDuePair(t, st, "big")
	round := evaluateInBackground(context.Background(), svc)
	waitFor(t, 5*time.Second, "the folder sync to run", func() bool { return activePair(svc) == "big" })

	// The backup becomes due while the folder sync runs.
	addRepository(t, st, "repo-1")
	setPolicy(t, st, "repo-1", duePolicy)
	waitFor(t, 5*time.Second, "the backup beside the folder sync", func() bool { return jobStatus(t, st) == "done" })
	select {
	case <-round:
		t.Fatal("the folder sync ended before the backup ran")
	default:
	}
	waitFor(t, 5*time.Second, "the folder sync to show again", func() bool { return activePair(svc) == "big" })
	eng.release()
	<-round
	if active := svc.State().Active; active != nil {
		t.Errorf("active after the round = %+v", active)
	}
}

// A pair that waits for an empty folder to fill steps aside for the next pair.
// It must still be possible to stop it, and only it.
func TestCancelReachesAWaitingPair(t *testing.T) {
	eng := &heldSyncEngine{waits: "/data/a-waiting"}
	svc, st := newFolderSyncService(t, eng)
	addDuePair(t, st, "a-waiting")
	addDuePair(t, st, "b-running")
	round := evaluateInBackground(context.Background(), svc)
	waitFor(t, 5*time.Second, "the second pair to run", func() bool { return activePair(svc) == "b-running" })

	if kind, err := svc.Cancel("a-waiting"); err != nil || kind != "folderSync" {
		t.Fatalf("Cancel = %q, %v", kind, err)
	}
	waitFor(t, 5*time.Second, "the waiting pair to stop", func() bool {
		run, _, err := st.LatestSyncRun("a-waiting")
		return err == nil && run.Status == "cancelled"
	})
	if got := eng.stopped(); !slices.Equal(got, []string{"/data/a-waiting"}) {
		t.Errorf("stopped %v, want only the waiting pair", got)
	}
	eng.release()
	<-round
}

// Quitting the app is no cancel: the sync goes on at the next start instead of
// waiting for its next interval.
func TestStopInterruptsAFolderSync(t *testing.T) {
	svc, st := newFolderSyncService(t, &heldSyncEngine{})
	addDuePair(t, st, "big")
	result := make(chan RunOnceResult, 1)
	go func() {
		res, _ := svc.RunOnce(RunOnceRequest{Trigger: "worker"})
		result <- res
	}()
	waitFor(t, 5*time.Second, "the folder sync to run", func() bool { return activePair(svc) == "big" })
	if _, err := svc.Stop("quit"); err != nil {
		t.Fatal(err)
	}
	if res := <-result; res.Status != "interrupted" || res.Reason != "stop" {
		t.Errorf("RunOnce = %+v, want interrupted by the stop", res)
	}
	run, _, err := st.LatestSyncRun("big")
	if err != nil || run.Status != "interrupted" {
		t.Errorf("run = %q, %v, want interrupted", run.Status, err)
	}
	if pair, err := st.SyncPair("big"); err != nil || pair.Status != "idle" {
		t.Errorf("pair = %q, %v, want idle", pair.Status, err)
	}
}

// A folder that Syncter keeps on this device has a pair nobody made, so it
// shows nowhere.
func TestHiddenPairIsNoActiveOperation(t *testing.T) {
	eng := &heldSyncEngine{}
	svc, st := newFolderSyncService(t, eng)
	id := store.HiddenPairPrefix + "1"
	addDuePair(t, st, id)
	_, _ = st.PinByID("") // makes the Files tables
	if err := st.SavePin(store.Pin{ID: "1", Location: "x", Kind: "folder", PairID: id, State: "pinned", PinnedAt: "2026-01-01T00:00:00Z"}); err != nil {
		t.Fatal(err)
	}
	round := evaluateInBackground(context.Background(), svc)
	waitFor(t, 5*time.Second, "the kept folder to update", func() bool {
		_, active, err := st.ActiveSyncRun(id, time.Minute)
		return err == nil && active
	})
	if active := svc.State().Active; active != nil {
		t.Errorf("active = %+v, want nothing", active)
	}
	eng.release()
	<-round
}

func TestLastErrorEndsWithAGoodRound(t *testing.T) {
	svc, _, _, _ := newServiceForTest(t, nil, true)
	svc.setLastError(context.DeadlineExceeded)
	if _, err := svc.evaluate(context.Background(), false, false); err != nil {
		t.Fatal(err)
	}
	if got := svc.State().LastError; got != "" {
		t.Errorf("last error after a good round = %q", got)
	}
}

// Another process backs up right now: its job must not be queued a second time.
func TestRecoveryWaitsForARunningBackup(t *testing.T) {
	svc, st, _, _ := newServiceForTest(t, nil, true)
	addRepository(t, st, "repo-1")
	id, err := st.InsertSyncJob("repo-1", "backup", "manual")
	if err != nil {
		t.Fatal(err)
	}
	if ok, err := st.ClaimSyncJob(id); err != nil || !ok {
		t.Fatalf("ClaimSyncJob = %v, %v", ok, err)
	}
	release, err := instance.AcquireFile(svc.opts.DataDir, instance.BackupLockFile)
	if err != nil {
		t.Fatal(err)
	}
	round := func() string {
		t.Helper()
		if _, err := svc.evaluate(context.Background(), false, false); err != nil {
			t.Fatal(err)
		}
		return jobStatus(t, st)
	}
	if got := round(); got != "active" {
		t.Errorf("job = %q while the other process backs up, want active", got)
	}
	release()
	if got := round(); got == "active" {
		t.Error("the job of a dead process stays active")
	}
}

func TestOldHistoryGoesAtTheStart(t *testing.T) {
	svc, st, _, _ := newServiceForTest(t, nil, true)
	for i, age := range []time.Duration{HistoryKept + time.Hour, time.Hour, 0} {
		if err := st.SaveSyncRun(store.SyncRun{
			ID: string(rune('a' + i)), PairID: "p", Mode: "copy", Status: "success",
			StartedAt: time.Now().Add(-age).UnixMilli(),
		}); err != nil {
			t.Fatal(err)
		}
	}
	if _, err := svc.evaluate(context.Background(), false, false); err != nil {
		t.Fatal(err)
	}
	runs, err := st.SyncRuns("p", 10)
	if err != nil || len(runs) != 2 {
		t.Errorf("%d runs left, %v, want the two recent ones", len(runs), err)
	}
}
