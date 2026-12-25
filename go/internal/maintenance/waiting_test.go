package maintenance

import (
	"context"
	"encoding/json"
	"errors"
	"slices"
	"strconv"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/store"
)

func waitingIDs(runner *Runner) []string {
	var ids []string
	for _, w := range runner.Waiting() {
		ids = append(ids, w.RepositoryID+"="+w.Name)
	}
	return ids
}

func TestWaitingListHoldsCleanupBehindRunningBackupUntilItDone(t *testing.T) {
	st := newStore(t)
	addRepository(t, st, "repo-1")
	setPolicy(t, st, "repo-1", duePolicy)
	jobID, err := st.InsertSyncJob("repo-1", "backup", "scheduled")
	if err != nil {
		t.Fatalf("InsertSyncJob: %v", err)
	}
	if claimed, err := st.ClaimSyncJob(jobID); err != nil || !claimed {
		t.Fatalf("ClaimSyncJob = %v, %v, want true", claimed, err)
	}

	ops := &fakeOps{}
	runner := &Runner{Store: st, Ops: ops}
	if err := runner.Evaluate(context.Background()); err != nil {
		t.Fatalf("Evaluate: %v", err)
	}
	if len(ops.calls) != 0 {
		t.Fatalf("calls = %v while backup runs, want none", ops.calls)
	}
	if got := waitingIDs(runner); !slices.Equal(got, []string{"repo-1=repo-1"}) {
		t.Fatalf("Waiting = %v, want repo-1 waiting", got)
	}

	if err := st.MarkSyncJobDone(jobID, 0, 0, ""); err != nil {
		t.Fatalf("MarkSyncJobDone: %v", err)
	}
	if err := runner.Evaluate(context.Background()); err != nil {
		t.Fatalf("Evaluate: %v", err)
	}
	if len(ops.calls) == 0 {
		t.Fatal("cleanup did not run after the backup finished")
	}
	if got := waitingIDs(runner); len(got) != 0 {
		t.Errorf("Waiting = %v after the cleanup started, want empty", got)
	}
}

func TestNoteSlotBusyListsDueCleanupsAndRunsNothing(t *testing.T) {
	st := newStore(t)
	addRepository(t, st, "repo-1")
	addRepository(t, st, "repo-manual")
	setPolicy(t, st, "repo-1", duePolicy)
	setPolicy(t, st, "repo-manual",
		`{"trigger":"manual","retention":{"autoCheck":true,"autoCleanup":true}}`)

	ops := &fakeOps{}
	runner := &Runner{Store: st, Ops: ops}
	if err := runner.NoteSlotBusy(); err != nil {
		t.Fatalf("NoteSlotBusy: %v", err)
	}
	if len(ops.calls) != 0 {
		t.Errorf("calls = %v, want none while the slot is busy", ops.calls)
	}
	if got := waitingIDs(runner); !slices.Equal(got, []string{"repo-1=repo-1"}) {
		t.Errorf("Waiting = %v, want repo-1 only (manual repositories keep no maintenance)", got)
	}
}

// The × on a row: only the cleanup moves, the row goes at once, and the
// health check stays due.
func TestSkipCleanupDropsRowAndLeavesHealthCheckDue(t *testing.T) {
	st := newStore(t)
	addRepository(t, st, "repo-1")
	setPolicy(t, st, "repo-1", duePolicy)
	jobID, err := st.InsertSyncJob("repo-1", "backup", "scheduled")
	if err != nil {
		t.Fatalf("InsertSyncJob: %v", err)
	}
	if claimed, err := st.ClaimSyncJob(jobID); err != nil || !claimed {
		t.Fatalf("ClaimSyncJob = %v, %v, want true", claimed, err)
	}

	now := time.Date(2026, 12, 19, 9, 0, 0, 0, time.UTC)
	ops := &fakeOps{}
	runner := &Runner{Store: st, Ops: ops, Now: func() time.Time { return now }}
	if err := runner.Evaluate(context.Background()); err != nil {
		t.Fatalf("Evaluate: %v", err)
	}
	if got := waitingIDs(runner); len(got) != 1 {
		t.Fatalf("Waiting = %v, want repo-1", got)
	}

	if _, err := runner.SkipCleanup("repo-1"); err != nil {
		t.Fatalf("SkipCleanup: %v", err)
	}
	if got := waitingIDs(runner); len(got) != 0 {
		t.Fatalf("Waiting = %v right after Cancel, want empty", got)
	}
	stamp := strconv.FormatInt(now.UnixMilli(), 10)
	if raw, err := st.Preference(lastCleanupKey("repo-1")); err != nil || raw != stamp {
		t.Errorf("cleanup last run = %q, %v, want the Cancel's %q", raw, err, stamp)
	}
	if _, err := st.Preference(lastCheckKey("repo-1")); !errors.Is(err, store.ErrNotFound) {
		t.Errorf("check last run written by Cancel: %v", err)
	}

	// The backup ends; the next pass runs the health check only and the row
	// does not come back.
	if err := st.MarkSyncJobDone(jobID, 0, 0, ""); err != nil {
		t.Fatalf("MarkSyncJobDone: %v", err)
	}
	if err := runner.Evaluate(context.Background()); err != nil {
		t.Fatalf("Evaluate: %v", err)
	}
	if !slices.Equal(ops.calls, []string{"check"}) {
		t.Errorf("calls = %v after Cancel, want only check", ops.calls)
	}
	if got := waitingIDs(runner); len(got) != 0 {
		t.Errorf("Waiting = %v after Cancel, want empty", got)
	}
}

func TestWaitingCleanupLeavesListWhenNoLongerDue(t *testing.T) {
	st := newStore(t)
	addRepository(t, st, "repo-1")
	setPolicy(t, st, "repo-1", duePolicy)

	now := time.Date(2026, 12, 19, 9, 0, 0, 0, time.UTC)
	runner := &Runner{Store: st, Ops: &fakeOps{}, Now: func() time.Time { return now }}
	if err := runner.NoteSlotBusy(); err != nil {
		t.Fatalf("NoteSlotBusy: %v", err)
	}
	if got := waitingIDs(runner); len(got) != 1 {
		t.Fatalf("Waiting = %v, want repo-1", got)
	}

	// Another scheduler or a Cancel in the app ran the cleanup meanwhile.
	stamp := strconv.FormatInt(now.UnixMilli(), 10)
	if err := st.SetPreference(lastCleanupKey("repo-1"), stamp); err != nil {
		t.Fatalf("SetPreference: %v", err)
	}
	if err := runner.NoteSlotBusy(); err != nil {
		t.Fatalf("NoteSlotBusy: %v", err)
	}
	if got := waitingIDs(runner); len(got) != 0 {
		t.Errorf("Waiting = %v once the cleanup is not due, want empty", got)
	}
}

func TestClearWaitingForgetsList(t *testing.T) {
	st := newStore(t)
	addRepository(t, st, "repo-1")
	setPolicy(t, st, "repo-1", duePolicy)

	runner := &Runner{Store: st, Ops: &fakeOps{}}
	if err := runner.NoteSlotBusy(); err != nil {
		t.Fatalf("NoteSlotBusy: %v", err)
	}
	runner.ClearWaiting()
	if got := waitingIDs(runner); len(got) != 0 {
		t.Errorf("Waiting = %v after ClearWaiting, want empty", got)
	}
}

// A cleanup the backup rules hold back shows no row, even while a
// backup of another storage holds the shared slot or a backup of its own is
// queued. It starts once the rules allow it.
func TestWaitingListShowsNothingWhileRulesHoldCleanup(t *testing.T) {
	st := newStore(t)
	addRepository(t, st, "repo-1")
	setPolicy(t, st, "repo-1", duePolicy)
	if _, err := st.InsertSyncJob("repo-1", "backup", "scheduled"); err != nil {
		t.Fatalf("InsertSyncJob: %v", err)
	}

	ops := &fakeOps{}
	runner := &Runner{
		Store:   st,
		Ops:     ops,
		Allowed: func(json.RawMessage) bool { return false },
	}
	if err := runner.NoteSlotBusy(); err != nil {
		t.Fatalf("NoteSlotBusy: %v", err)
	}
	if err := runner.Evaluate(context.Background()); err != nil {
		t.Fatalf("Evaluate: %v", err)
	}
	if got := waitingIDs(runner); len(got) != 0 {
		t.Fatalf("Waiting = %v while rules hold the cleanup, want none", got)
	}
	if len(ops.calls) != 0 {
		t.Fatalf("calls = %v while rules hold the cleanup, want none", ops.calls)
	}
}

// On macOS each question about the battery starts a process. A round in which nothing is
// due asks none.
func TestBatteryIsReadOnlyWhenAStepIsDue(t *testing.T) {
	st := newStore(t)
	for _, id := range []string{"repo-1", "repo-2"} {
		addRepository(t, st, id)
		setPolicy(t, st, id, duePolicy)
	}
	asked := 0
	runner := &Runner{Store: st, Ops: &fakeOps{}, Allowed: func(json.RawMessage) bool { asked++; return true }}
	round := func() int {
		t.Helper()
		asked = 0
		if err := runner.Evaluate(context.Background()); err != nil {
			t.Fatal(err)
		}
		return asked
	}
	if got := round(); got == 0 {
		t.Fatal("the rules of a due step were not asked")
	}
	for range 3 {
		if got := round(); got != 0 {
			t.Fatalf("a round with nothing due asked %d times", got)
		}
	}
}

// State reads the waiting list while a scan may be reading the store. The read
// must not wait for that scan.
func TestWaitingReadDoesNotWaitForScan(t *testing.T) {
	runner := &Runner{}
	runner.scanMu.Lock()
	defer runner.scanMu.Unlock()

	done := make(chan []WaitingCleanup, 1)
	go func() { done <- runner.Waiting() }()
	select {
	case <-done:
	case <-time.After(2 * time.Second):
		t.Fatal("Waiting blocked behind a scan that holds scanMu")
	}
}

// × while the cleanup step runs stops that step alone. The
// health check already ran in this pass, so its time is written; no prune
// runs, no activity is recorded, and the cleanup keeps only the Skip's time.
func TestSkipDuringCleanupStopsItWithoutPrune(t *testing.T) {
	st := newStore(t)
	addRepository(t, st, "repo-1")
	setPolicy(t, st, "repo-1", `{"trigger":"scheduled","retention":{"autoCheck":false,"autoCleanup":true}}`)

	now := time.Date(2026, 12, 19, 9, 0, 0, 0, time.UTC)
	started := make(chan struct{}, 1)
	ops := &fakeOps{forgetFn: func(ctx context.Context, _ store.Repository, _ Retention) (int, error) {
		started <- struct{}{}
		<-ctx.Done()
		return 0, ctx.Err()
	}}
	runner := &Runner{Store: st, Ops: ops, Now: func() time.Time { return now }}
	done := make(chan error, 1)
	go func() { done <- runner.Evaluate(context.Background()) }()
	<-started

	stopped, err := runner.SkipCleanup("repo-1")
	if err != nil || !stopped {
		t.Fatalf("SkipCleanup = %v, %v, want stopped true", stopped, err)
	}
	if err := <-done; err != nil {
		t.Fatalf("Evaluate: %v", err)
	}
	if !slices.Equal(ops.calls, []string{"forget"}) {
		t.Errorf("calls = %v, want forget only: a stopped cleanup runs no prune", ops.calls)
	}
	if entries := ledgerEntries(t, st); len(entries) != 0 {
		t.Errorf("activity = %v, want none for a stopped cleanup", entries)
	}
	if _, err := st.Preference(lastCheckKey("repo-1")); !errors.Is(err, store.ErrNotFound) {
		t.Errorf("check last run written: %v", err)
	}
}

// × while the health check runs lets the check finish and skips
// the cleanup step; the check keeps its own time.
func TestSkipDuringHealthCheckLetsItFinishAndSkipsCleanup(t *testing.T) {
	st := newStore(t)
	addRepository(t, st, "repo-1")
	setPolicy(t, st, "repo-1", duePolicy)

	now := time.Date(2026, 12, 19, 9, 0, 0, 0, time.UTC)
	started := make(chan struct{}, 1)
	release := make(chan struct{})
	ops := &fakeOps{checkFn: func(context.Context, store.Repository) (bool, string, error) {
		started <- struct{}{}
		<-release
		return true, "", nil
	}}
	runner := &Runner{Store: st, Ops: ops, Now: func() time.Time { return now }}
	done := make(chan error, 1)
	go func() { done <- runner.Evaluate(context.Background()) }()
	<-started

	stopped, err := runner.SkipCleanup("repo-1")
	if err != nil || stopped {
		t.Fatalf("SkipCleanup during check = %v, %v, want stopped false", stopped, err)
	}
	close(release)
	if err := <-done; err != nil {
		t.Fatalf("Evaluate: %v", err)
	}
	if !slices.Equal(ops.calls, []string{"check"}) {
		t.Errorf("calls = %v, want check only", ops.calls)
	}
	stamp := strconv.FormatInt(now.UnixMilli(), 10)
	if raw, err := st.Preference(lastCheckKey("repo-1")); err != nil || raw != stamp {
		t.Errorf("check last run = %q, %v, want the finished check's %q", raw, err, stamp)
	}
	if entries := ledgerEntries(t, st); len(entries) != 1 || entries[0]["detail"] != "Health check passed." {
		t.Errorf("activity = %v, want the health check only", entries)
	}
}

// A × that lands between the health check and the cleanup step, in the same
// pass, is seen before the step starts: the cleanup does not run.
func TestSkipBetweenStepsSkipsCleanup(t *testing.T) {
	st := newStore(t)
	addRepository(t, st, "repo-1")
	setPolicy(t, st, "repo-1", duePolicy)

	runner := &Runner{Store: st}
	ops := &fakeOps{checkFn: func(context.Context, store.Repository) (bool, string, error) {
		if _, err := runner.SkipCleanup("repo-1"); err != nil {
			t.Errorf("SkipCleanup: %v", err)
		}
		return true, "", nil
	}}
	runner.Ops = ops
	if err := runner.Evaluate(context.Background()); err != nil {
		t.Fatalf("Evaluate: %v", err)
	}
	if !slices.Equal(ops.calls, []string{"check"}) {
		t.Errorf("calls = %v, want check only", ops.calls)
	}
}

// A second × on the same row, once the cleanup has stopped, changes nothing.
func TestSkipTwiceIsHarmless(t *testing.T) {
	st := newStore(t)
	addRepository(t, st, "repo-1")
	setPolicy(t, st, "repo-1", duePolicy)

	runner := &Runner{Store: st, Ops: &fakeOps{}}
	for i := range 2 {
		stopped, err := runner.SkipCleanup("repo-1")
		if err != nil || stopped {
			t.Fatalf("SkipCleanup #%d = %v, %v, want stopped false and no error", i+1, stopped, err)
		}
	}
	if _, err := st.Preference(lastCleanupKey("repo-1")); err != nil {
		t.Fatalf("cleanup skip not written: %v", err)
	}
}
