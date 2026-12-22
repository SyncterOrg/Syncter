package maintenance

import (
	"context"
	"encoding/json"
	"errors"
	"path/filepath"
	"slices"
	"strconv"
	"strings"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/crash"
	"github.com/SyncterOrg/Syncter/go/internal/session"
	"github.com/SyncterOrg/Syncter/go/internal/store"
)

const duePolicy = `{"mode":"backup","trigger":"scheduled","retention":{"autoCheck":true,"autoCleanup":true}}`

type fakeOps struct {
	calls    []string
	checkFn  func(context.Context, store.Repository) (bool, string, error)
	forgetFn func(context.Context, store.Repository, Retention) (int, error)
	pruneFn  func(context.Context, store.Repository) error
}

func (f *fakeOps) Check(ctx context.Context, repo store.Repository) (bool, string, error) {
	f.calls = append(f.calls, "check")
	if f.checkFn != nil {
		return f.checkFn(ctx, repo)
	}
	return true, "", nil
}

func (f *fakeOps) Forget(ctx context.Context, repo store.Repository, ret Retention) (int, error) {
	f.calls = append(f.calls, "forget")
	if f.forgetFn != nil {
		return f.forgetFn(ctx, repo, ret)
	}
	return 2, nil
}

func (f *fakeOps) Prune(ctx context.Context, repo store.Repository) error {
	f.calls = append(f.calls, "prune")
	if f.pruneFn != nil {
		return f.pruneFn(ctx, repo)
	}
	return nil
}

func newStore(t *testing.T) *store.Store {
	t.Helper()
	path := filepath.Join(t.TempDir(), "syncter.sqlite")
	if err := store.Create(path, store.DefaultServerURL); err != nil {
		t.Fatalf("store.Create: %v", err)
	}
	st, err := store.Open(path)
	if err != nil {
		t.Fatalf("store.Open: %v", err)
	}
	t.Cleanup(func() { st.Close() })
	return st
}

func addRepository(t *testing.T, st *store.Store, id string) {
	t.Helper()
	if err := st.UpsertRepository(store.Repository{
		ID: id, Name: id, Path: "/tmp/" + id, Type: "local",
	}); err != nil {
		t.Fatalf("UpsertRepository(%s): %v", id, err)
	}
}

func setPolicy(t *testing.T, st *store.Store, id, raw string) {
	t.Helper()
	if err := st.SetPreference("sync_policy::"+id, raw); err != nil {
		t.Fatalf("SetPreference(sync_policy::%s): %v", id, err)
	}
}

// ledgerEntries returns the activity ledger, nil when nothing was recorded.
func ledgerEntries(t *testing.T, st *store.Store) []map[string]any {
	t.Helper()
	raw, err := st.Preference("activity_ledger_v1")
	if errors.Is(err, store.ErrNotFound) {
		return nil
	}
	if err != nil {
		t.Fatalf("Preference(activity_ledger_v1): %v", err)
	}
	var entries []map[string]any
	if err := json.Unmarshal([]byte(raw), &entries); err != nil {
		t.Fatalf("parse activity ledger: %v", err)
	}
	return entries
}

func TestParseRetention(t *testing.T) {
	def := ParseRetention(nil)
	if def.Hourly != 24 || def.Daily != 7 || def.Weekly != 4 ||
		def.Monthly != 6 || def.Yearly != 2 || !def.AutoCheck ||
		def.AutoCleanup || def.CheckIntervalHours != 168 {
		t.Errorf("defaults = %+v, want hourly 24 daily 7 weekly 4 monthly 6 yearly 2 autoCheck autoCleanup-off 168", def)
	}

	got := ParseRetention(json.RawMessage(
		`{"hourly":3,"daily":5,"autoCheck":false,` +
			`"autoCleanup":true,"checkIntervalHours":24}`))
	if got.Hourly != 3 || got.Daily != 5 || got.Yearly != 2 {
		t.Errorf("keep counts = %+v, want hourly 3, daily 5, yearly default 2", got)
	}
	if got.AutoCheck || !got.AutoCleanup || got.CheckIntervalHours != 24 {
		t.Errorf("switches = %+v, want autoCheck off, autoCleanup on, interval 24", got)
	}
}

func TestEvaluateSkipsWhenNotDue(t *testing.T) {
	st := newStore(t)
	addRepository(t, st, "repo-1")
	setPolicy(t, st, "repo-1", duePolicy)

	last := strconv.FormatInt(time.Now().Add(-time.Hour).UnixMilli(), 10)
	for _, key := range []string{lastCheckKey("repo-1"), lastCleanupKey("repo-1")} {
		if err := st.SetPreference(key, last); err != nil {
			t.Fatalf("SetPreference(%s): %v", key, err)
		}
	}

	ops := &fakeOps{}
	runner := &Runner{Store: st, Ops: ops}
	if err := runner.Evaluate(context.Background()); err != nil {
		t.Fatalf("Evaluate: %v", err)
	}
	if len(ops.calls) != 0 {
		t.Errorf("calls = %v, want none", ops.calls)
	}
}

// A last run far in the future was before the clock was turned back. Waiting for
// the clock to catch up would stop every check and clean-up until then.
func TestEvaluateRunsAfterTheClockWasTurnedBack(t *testing.T) {
	st := newStore(t)
	addRepository(t, st, "repo-1")
	setPolicy(t, st, "repo-1", duePolicy)
	future := strconv.FormatInt(time.Now().AddDate(1, 0, 0).UnixMilli(), 10)
	for _, key := range []string{lastCheckKey("repo-1"), lastCleanupKey("repo-1")} {
		if err := st.SetPreference(key, future); err != nil {
			t.Fatal(err)
		}
	}
	ops := &fakeOps{}
	if err := (&Runner{Store: st, Ops: ops}).Evaluate(context.Background()); err != nil {
		t.Fatal(err)
	}
	if !slices.Equal(ops.calls, []string{"check", "forget", "prune"}) {
		t.Errorf("calls = %v, want [check forget prune]", ops.calls)
	}
}

func TestEvaluateRunsDueMaintenance(t *testing.T) {
	st := newStore(t)
	addRepository(t, st, "repo-1")
	setPolicy(t, st, "repo-1", duePolicy)

	now := time.Date(2026, 12, 14, 12, 0, 0, 0, time.UTC)
	ops := &fakeOps{}
	runner := &Runner{Store: st, Ops: ops, Now: func() time.Time { return now }}
	if err := runner.Evaluate(context.Background()); err != nil {
		t.Fatalf("Evaluate: %v", err)
	}

	if !slices.Equal(ops.calls, []string{"check", "forget", "prune"}) {
		t.Fatalf("calls = %v, want [check forget prune]", ops.calls)
	}
	for _, key := range []string{"maintenance_last_check::repo-1", "maintenance_last_cleanup::repo-1"} {
		raw, err := st.Preference(key)
		if err != nil {
			t.Fatalf("Preference(%s): %v", key, err)
		}
		if want := strconv.FormatInt(now.UnixMilli(), 10); raw != want {
			t.Errorf("%s = %q, want %q", key, raw, want)
		}
	}
	entries := ledgerEntries(t, st)
	if len(entries) != 1 {
		t.Fatalf("activity entries = %d, want 1", len(entries))
	}
	e := entries[0]
	if e["title"] != "Maintenance completed" || e["status"] != "success" ||
		e["kind"] != "maintenance" || e["repositoryId"] != "repo-1" ||
		e["detail"] != "Health check passed. Removed 2 old versions." {
		t.Errorf("activity = %v, want Maintenance completed success", e)
	}
}

func TestEvaluateSkipsManualMissingAndBusyRepositories(t *testing.T) {
	st := newStore(t)
	addRepository(t, st, "repo-manual")
	addRepository(t, st, "repo-active")
	setPolicy(t, st, "repo-manual",
		`{"mode":"backup","trigger":"manual","retention":{"autoCheck":true,"autoCleanup":true}}`)
	// A schedule for a location that no longer exists.
	setPolicy(t, st, "ghost", duePolicy)
	setPolicy(t, st, "repo-active", duePolicy)

	jobID, err := st.InsertSyncJob("repo-active", "backup", "scheduled")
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
		t.Errorf("calls = %v, want none", ops.calls)
	}
}

func TestEvaluateStopsOnCancellation(t *testing.T) {
	st := newStore(t)
	addRepository(t, st, "repo-1")
	setPolicy(t, st, "repo-1", duePolicy)

	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	ops := &fakeOps{
		checkFn: func(context.Context, store.Repository) (bool, string, error) {
			cancel()
			return true, "", nil
		},
	}
	runner := &Runner{Store: st, Ops: ops}
	if err := runner.Evaluate(ctx); !errors.Is(err, context.Canceled) {
		t.Fatalf("Evaluate error = %v, want context.Canceled", err)
	}
	if !slices.Equal(ops.calls, []string{"check"}) {
		t.Errorf("calls = %v, want only check: Forget must not run", ops.calls)
	}
	if _, err := st.Preference("maintenance_last_check::repo-1"); !errors.Is(err, store.ErrNotFound) {
		t.Errorf("preference written after cancel: %v", err)
	}
	if entries := ledgerEntries(t, st); len(entries) != 0 {
		t.Errorf("activity = %v, want none after cancel", entries)
	}
}

func TestEvaluateRecordsFailureAndCleansUpAfterFailedCheck(t *testing.T) {
	st := newStore(t)
	addRepository(t, st, "repo-1")
	setPolicy(t, st, "repo-1", duePolicy)

	now := time.Date(2026, 12, 14, 12, 0, 0, 0, time.UTC)
	ops := &fakeOps{
		checkFn: func(context.Context, store.Repository) (bool, string, error) {
			return false, "", errors.New("repo is damaged")
		},
	}
	runner := &Runner{Store: st, Ops: ops, Now: func() time.Time { return now }}
	if err := runner.Evaluate(context.Background()); err != nil {
		t.Fatalf("Evaluate: %v", err)
	}

	if !slices.Equal(ops.calls, []string{"check", "forget", "prune"}) {
		t.Errorf("calls = %v, want [check forget prune]: a failed Check must not stop cleanup", ops.calls)
	}
	if raw, err := st.Preference("maintenance_last_check::repo-1"); err != nil || raw == "" {
		t.Errorf("preference = %q, %v, want written despite the failure", raw, err)
	}
	entries := ledgerEntries(t, st)
	if len(entries) != 1 {
		t.Fatalf("activity entries = %d, want 1", len(entries))
	}
	e := entries[0]
	if e["title"] != "Maintenance failed" || e["status"] != "error" ||
		e["detail"] != "repo is damaged" {
		t.Errorf("activity = %v, want Maintenance failed with the error", e)
	}
}

func TestEvaluateSkipsWhenNotAllowed(t *testing.T) {
	st := newStore(t)
	addRepository(t, st, "repo-1")
	setPolicy(t, st, "repo-1", duePolicy)

	ops := &fakeOps{}
	runner := &Runner{
		Store:   st,
		Ops:     ops,
		Allowed: func(json.RawMessage) bool { return false },
	}
	if err := runner.Evaluate(context.Background()); err != nil {
		t.Fatalf("Evaluate: %v", err)
	}
	if len(ops.calls) != 0 {
		t.Errorf("calls = %v, want none", ops.calls)
	}
}

// A queued backup holds nothing. The cleanup runs now and shows
// no row; the backup starts after it.
func TestEvaluateQueuedBackupDoesNotHoldCleanup(t *testing.T) {
	st := newStore(t)
	addRepository(t, st, "repo-1")
	setPolicy(t, st, "repo-1", duePolicy)
	jobID, err := st.InsertSyncJob("repo-1", "backup", "scheduled")
	if err != nil {
		t.Fatalf("InsertSyncJob: %v", err)
	}

	ops := &fakeOps{}
	runner := &Runner{Store: st, Ops: ops}
	if err := runner.Evaluate(context.Background()); err != nil {
		t.Fatalf("Evaluate: %v", err)
	}
	if !slices.Equal(ops.calls, []string{"check", "forget", "prune"}) {
		t.Fatalf("calls = %v, want the cleanup to run before the queued backup", ops.calls)
	}
	if got := waitingIDs(runner); len(got) != 0 {
		t.Errorf("Waiting = %v for a queued backup, want none", got)
	}
	if status, err := st.SyncJobStatus(jobID); err != nil || status != "queued" {
		t.Errorf("job status = %q, %v, want queued", status, err)
	}
}

// A paused backup holds nothing, so its cleanup runs while the
// backup is paused.
func TestEvaluatePausedBackupDoesNotHoldCleanup(t *testing.T) {
	st := newStore(t)
	addRepository(t, st, "repo-1")
	setPolicy(t, st, "repo-1", duePolicy)
	jobID, err := st.InsertSyncJob("repo-1", "backup", "scheduled")
	if err != nil {
		t.Fatalf("InsertSyncJob: %v", err)
	}
	if _, err := st.PauseSyncJob(jobID); err != nil {
		t.Fatalf("PauseSyncJob: %v", err)
	}

	ops := &fakeOps{}
	runner := &Runner{Store: st, Ops: ops}
	if err := runner.Evaluate(context.Background()); err != nil {
		t.Fatalf("Evaluate: %v", err)
	}
	if !slices.Equal(ops.calls, []string{"check", "forget", "prune"}) {
		t.Fatalf("calls = %v while the backup is paused, want the cleanup to run", ops.calls)
	}
	if got := waitingIDs(runner); len(got) != 0 {
		t.Errorf("Waiting = %v while the backup is paused, want none", got)
	}
}

// A Cancel in the app writes only the cleanup's last run: the daemon then
// skips the cleanup for one interval and still runs the health check.
func TestCancelledCleanupSkipLeavesHealthCheckDue(t *testing.T) {
	st := newStore(t)
	addRepository(t, st, "repo-1")
	setPolicy(t, st, "repo-1", duePolicy)

	now := time.Date(2026, 12, 18, 9, 0, 0, 0, time.UTC)
	stamp := strconv.FormatInt(now.UnixMilli(), 10)
	if err := st.SetPreference(lastCleanupKey("repo-1"), stamp); err != nil {
		t.Fatalf("SetPreference: %v", err)
	}

	ops := &fakeOps{}
	runner := &Runner{Store: st, Ops: ops, Now: func() time.Time { return now }}
	if err := runner.Evaluate(context.Background()); err != nil {
		t.Fatalf("Evaluate: %v", err)
	}
	if !slices.Equal(ops.calls, []string{"check"}) {
		t.Fatalf("calls = %v, want only check: the skipped cleanup must not run", ops.calls)
	}
	if raw, err := st.Preference(lastCheckKey("repo-1")); err != nil || raw != stamp {
		t.Errorf("check last run = %q, %v, want %q", raw, err, stamp)
	}
	if raw, err := st.Preference(lastCleanupKey("repo-1")); err != nil || raw != stamp {
		t.Errorf("cleanup last run = %q, %v, want the Cancel's %q kept", raw, err, stamp)
	}

	// One cleanup interval later (168 h by default) the cleanup runs again.
	ops.calls = nil
	runner.Now = func() time.Time { return now.Add(168 * time.Hour) }
	if err := runner.Evaluate(context.Background()); err != nil {
		t.Fatalf("Evaluate: %v", err)
	}
	if !slices.Equal(ops.calls, []string{"check", "forget", "prune"}) {
		t.Errorf("calls = %v after one interval, want check, forget, prune", ops.calls)
	}
}

// A backup that is being restored or used by another device is not a failed
// clean-up: the step waits a little and tries again.
func TestEvaluateTriesALockedBackupAgainSoon(t *testing.T) {
	locked := &session.EngineError{Code: "REPO_LOCK_ERROR", Message: "repository is already locked"}
	for name, ops := range map[string]*fakeOps{
		"check":  {checkFn: func(context.Context, store.Repository) (bool, string, error) { return false, "", locked }},
		"forget": {forgetFn: func(context.Context, store.Repository, Retention) (int, error) { return 0, locked }},
		"prune":  {pruneFn: func(context.Context, store.Repository) error { return locked }},
	} {
		t.Run(name, func(t *testing.T) {
			st := newStore(t)
			addRepository(t, st, "repo-1")
			setPolicy(t, st, "repo-1", duePolicy)
			now := time.Now()
			runner := &Runner{Store: st, Ops: ops, Now: func() time.Time { return now }}
			evaluate := func() []string {
				t.Helper()
				ops.calls = nil
				if err := runner.Evaluate(context.Background()); err != nil {
					t.Fatalf("Evaluate: %v", err)
				}
				return ops.calls
			}
			step := map[string]string{"check": "check", "forget": "forget", "prune": "forget"}[name]
			if calls := evaluate(); !slices.Contains(calls, step) {
				t.Fatalf("calls = %v", calls)
			}
			for _, entry := range ledgerEntries(t, st) {
				if entry["status"] == "error" {
					t.Errorf("ledger entry = %v, want no failure", entry)
				}
			}
			now = now.Add(lockedRetry - time.Minute)
			if calls := evaluate(); len(calls) != 0 {
				t.Fatalf("calls before the retry = %v, want none", calls)
			}
			now = now.Add(2 * time.Minute)
			if calls := evaluate(); !slices.Contains(calls, step) {
				t.Fatalf("calls at the retry = %v, want %s", calls, step)
			}
		})
	}
}

// A panic in one step is that step's failure: it is recorded, it waits for its
// next time, and the next backup gets its turn.
func TestPanicInAStepIsItsFailure(t *testing.T) {
	for _, step := range []string{"check", "forget", "prune"} {
		t.Run(step, func(t *testing.T) {
			st := newStore(t)
			for _, id := range []string{"repo-1", "repo-2"} {
				addRepository(t, st, id)
				setPolicy(t, st, id, duePolicy)
			}
			explode := func(name string, repo store.Repository) {
				if name == step && repo.ID == "repo-1" {
					panic("cannot read top-secret-value")
				}
			}
			ops := &fakeOps{
				checkFn: func(_ context.Context, repo store.Repository) (bool, string, error) {
					explode("check", repo)
					return true, "", nil
				},
				forgetFn: func(_ context.Context, repo store.Repository, _ Retention) (int, error) {
					explode("forget", repo)
					return 0, nil
				},
				pruneFn: func(_ context.Context, repo store.Repository) error {
					explode("prune", repo)
					return nil
				},
			}
			runner := &Runner{Store: st, Ops: ops}
			if err := runner.Evaluate(context.Background()); err != nil {
				t.Fatal(err)
			}
			status := map[string]string{}
			for _, e := range ledgerEntries(t, st) {
				id, _ := e["repositoryId"].(string)
				status[id], _ = e["status"].(string)
				detail, _ := e["detail"].(string)
				if id == "repo-1" && (!strings.Contains(detail, crash.Code) || strings.Contains(detail, "top-secret-value")) {
					t.Fatalf("detail = %q", detail)
				}
			}
			if status["repo-1"] != "error" || status["repo-2"] != "success" {
				t.Fatalf("status = %v", status)
			}
			ops.calls = nil
			if err := runner.Evaluate(context.Background()); err != nil || len(ops.calls) != 0 {
				t.Fatalf("a second round ran %v (%v)", ops.calls, err)
			}
		})
	}
}
