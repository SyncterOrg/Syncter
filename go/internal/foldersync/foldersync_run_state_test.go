package foldersync

// Tests for the state a run leaves behind: on its row, on its pair, and for the
// next run of the same pair.

import (
	"context"
	"database/sql"
	"slices"
	"sync/atomic"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/store"
)

func insertLocalPair(t *testing.T, raw *sql.DB, id string, cols map[string]any) {
	t.Helper()
	sources, destinations := localEndpoints()
	all := map[string]any{"sources_json": sources, "destinations_json": destinations}
	for key, value := range cols {
		all[key] = value
	}
	insertPair(t, raw, id, all)
}

// A dry run copies nothing: a two-way pair still has to ask which side wins,
// and a pair with a problem still shows it.
func TestDryRunChangesNothingOnThePair(t *testing.T) {
	st, raw := newTestStore(t)
	insertLocalPair(t, raw, "p", map[string]any{"mode": "twoWay", "status": "needsResync", "needs_resync": 1})
	run, err := newRunner(t, st, &fakeEngine{}, &remoteRecorder{}).
		Run(context.Background(), "p", Options{DryRun: true})
	if err != nil || run.Status != "success" {
		t.Fatalf("dry run = %q, %v", run.Status, err)
	}
	if status, lastRun, needsResync := pairState(t, raw, "p"); status != "needsResync" || lastRun != "" || needsResync != 1 {
		t.Errorf("pair = %q/%q/%d, want needsResync, no last run and the flag", status, lastRun, needsResync)
	}
	if _, ok, err := st.LatestSyncRun("p"); err != nil || ok {
		t.Errorf("the dry run counts as the pair's latest run (ok %v, err %v)", ok, err)
	}
}

// A cancelled run ends when the engine has ended it, so a new run of the pair
// cannot start beside the last copies of the old one.
func TestCancelledRunKeepsThePairUntilTheEngineStops(t *testing.T) {
	st, raw := newTestStore(t)
	insertLocalPair(t, raw, "p", nil)
	var ended atomic.Bool
	eng := &fakeEngine{ignoresCancel: true, pollFn: func(string) (map[string]any, error) {
		if ended.Load() {
			return map[string]any{"status": "cancelled"}, nil
		}
		return map[string]any{"status": "running", "phase": "cancelling"}, nil
	}}
	r := newRunner(t, st, eng, &remoteRecorder{})
	ctx, cancel := context.WithCancel(context.Background())
	done := make(chan store.SyncRun, 1)
	go func() {
		run, err := r.Run(ctx, "p", Options{})
		if err != nil {
			t.Errorf("Run: %v", err)
		}
		done <- run
	}()
	cancel()
	waitFor(t, 5*time.Second, "the cancel to reach the engine", func() bool {
		eng.mu.Lock()
		defer eng.mu.Unlock()
		return len(eng.cancelled) == 1
	})
	_, err := r.Run(context.Background(), "p", Options{})
	wantCode(t, err, "ALREADY_RUNNING")
	select {
	case run := <-done:
		t.Fatalf("the run ended as %q while the engine still copies", run.Status)
	default:
	}
	ended.Store(true)
	if run := <-done; run.Status != "cancelled" {
		t.Errorf("run = %q, want cancelled", run.Status)
	}
	if status, _, _ := pairState(t, raw, "p"); status != "paused" {
		t.Errorf("pair = %q, want paused", status)
	}
}

func TestCancelledRunGivesUpOnAStuckEngine(t *testing.T) {
	old := stopWait
	stopWait = 20 * time.Millisecond
	t.Cleanup(func() { stopWait = old })
	st, raw := newTestStore(t)
	insertLocalPair(t, raw, "p", nil)
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	eng := &fakeEngine{ignoresCancel: true, pollFn: func(string) (map[string]any, error) {
		return map[string]any{"status": "running"}, nil
	}}
	run, err := newRunner(t, st, eng, &remoteRecorder{}).Run(ctx, "p", Options{})
	if err != nil || run.Status != "cancelled" {
		t.Fatalf("run = %q, %v, want cancelled", run.Status, err)
	}
	if status, _, _, _ := runState(t, raw, run.ID); status != "cancelled" {
		t.Errorf("stored run = %q, want cancelled", status)
	}
}

func TestPairLeavesSyncingWhenConflictsCannotBeSaved(t *testing.T) {
	st, raw := newTestStore(t)
	insertLocalPair(t, raw, "p", map[string]any{"mode": "twoWay"})
	if _, err := raw.Exec(`ALTER TABLE sync_conflicts RENAME TO elsewhere`); err != nil {
		t.Fatal(err)
	}
	run, err := newRunner(t, st, &fakeEngine{}, &remoteRecorder{}).Run(context.Background(), "p", Options{})
	if err != nil || run.Status != "success" {
		t.Fatalf("run = %q, %v", run.Status, err)
	}
	if status, lastRun, _ := pairState(t, raw, "p"); status != "idle" || lastRun != run.ID {
		t.Errorf("pair = %q/%q, want idle/%s", status, lastRun, run.ID)
	}
}

func TestRunOfADeletedPairLeavesNothingBehind(t *testing.T) {
	st, raw := newTestStore(t)
	insertLocalPair(t, raw, "p", nil)
	polls := 0
	eng := &fakeEngine{pollFn: func(string) (map[string]any, error) {
		polls++
		if polls == 1 {
			if err := st.DeleteSyncPair("p", time.Now()); err != nil {
				t.Error(err)
			}
			return map[string]any{"status": "running"}, nil
		}
		return map[string]any{"status": "success"}, nil
	}}
	if _, err := newRunner(t, st, eng, &remoteRecorder{}).Run(context.Background(), "p", Options{}); err != nil {
		t.Fatalf("Run: %v", err)
	}
	if n := countRuns(t, raw, "p"); n != 0 {
		t.Errorf("%d runs of the deleted pair are left", n)
	}
}

// The app was killed during a run and the pair was switched off since: it must
// not show "Syncing" for ever.
func TestRunDueEndsTheRunOfADeadProcess(t *testing.T) {
	st, raw := newTestStore(t)
	insertLocalPair(t, raw, "off", map[string]any{"enabled": 0, "status": "syncing"})
	insertRun(t, raw, "dead", "off", "running", time.Now().Add(-time.Hour).UnixMilli())
	if _, errs := newRunner(t, st, &fakeEngine{}, &remoteRecorder{}).RunDue(context.Background(), time.Now()); len(errs) != 0 {
		t.Fatalf("errs = %v", errs)
	}
	if status, _, _ := pairState(t, raw, "off"); status != "idle" {
		t.Errorf("pair = %q, want idle", status)
	}
	if status, finished, _, _ := runState(t, raw, "dead"); status != "interrupted" || finished == 0 {
		t.Errorf("run = %q/%d, want interrupted with an end", status, finished)
	}
}

// After the clock was turned back, the last run lies in the future. The pair
// must not wait until the clock has caught up.
func TestRunDueAfterTheClockWasTurnedBack(t *testing.T) {
	st, raw := newTestStore(t)
	future := time.Now().Add(100 * 24 * time.Hour).UnixMilli()
	interval := map[string]any{"schedule_type": "interval", "interval_minutes": 60}
	insertLocalPair(t, raw, "done", interval)
	insertRun(t, raw, "run-done", "done", "success", future)
	insertLocalPair(t, raw, "dead", interval)
	insertRun(t, raw, "run-dead", "dead", "running", future)
	r := newRunner(t, st, &fakeEngine{}, &remoteRecorder{})
	if ran, errs := r.RunDue(context.Background(), time.Now()); ran != 2 || len(errs) != 0 {
		t.Fatalf("ran = %d, errs = %v, want both pairs", ran, errs)
	}
	// The new runs count as the latest, though the old ones start later.
	if ran, _ := r.RunDue(context.Background(), time.Now()); ran != 0 {
		t.Errorf("ran = %d again inside the interval", ran)
	}
}

func TestFolderNamesKeepTheirSpaces(t *testing.T) {
	st, raw := newTestStore(t)
	insertConnection(t, raw, "conn-1", `{"type":"s3"}`)
	insertPair(t, raw, "p", map[string]any{
		"sources_json":      `[{"kind":"local","localPath":"/data/ src "}]`,
		"destinations_json": `[{"kind":"remote","remoteName":"conn-1","path":"backups "}]`,
	})
	eng := &fakeEngine{}
	if _, err := newRunner(t, st, eng, &remoteRecorder{}).Run(context.Background(), "p", Options{}); err != nil {
		t.Fatal(err)
	}
	source := eng.requests[0]["sources"].([]map[string]any)[0]["path"]
	destination := eng.requests[0]["destinations"].([]map[string]any)[0]["path"]
	if source != "/data/ src " || destination != "backups " {
		t.Errorf("paths = %q and %q, want them unchanged", source, destination)
	}
}

// runPaths lists the source path of every run the engine got.
func runPaths(eng *fakeEngine) []string {
	var out []string
	for _, request := range eng.requests {
		out = append(out, request["sources"].([]map[string]any)[0]["path"].(string))
	}
	slices.Sort(out)
	return out
}

func TestRunDueIntervalsLeavesOutChangePairs(t *testing.T) {
	st, raw := newTestStore(t)
	for id, cols := range map[string]map[string]any{
		"five":   {"schedule_type": "interval", "interval_minutes": 5},
		"change": {"schedule_type": "onChange"},
	} {
		cols["sources_json"] = `[{"kind":"local","localPath":"/data/` + id + `"}]`
		insertLocalPair(t, raw, id, cols)
	}
	eng := &fakeEngine{}
	r := newRunner(t, st, eng, &remoteRecorder{})
	if _, errs := r.RunDueIntervals(context.Background(), time.Now()); len(errs) != 0 {
		t.Fatal(errs)
	}
	if got := runPaths(eng); !slices.Equal(got, []string{"/data/five"}) {
		t.Errorf("quick round ran %v, want only the interval pair", got)
	}
	if _, errs := r.RunDue(context.Background(), time.Now()); len(errs) != 0 {
		t.Fatal(errs)
	}
	if got := runPaths(eng); !slices.Equal(got, []string{"/data/change", "/data/five"}) {
		t.Errorf("after the full round %v ran, want each pair once", got)
	}
}

// A pair whose storage is gone leaves no run, so only the runner knows that it
// was tried.
func TestRunDueWaitsBeforeItTriesABrokenPairAgain(t *testing.T) {
	st, raw := newTestStore(t)
	insertPair(t, raw, "p", map[string]any{
		"schedule_type":     "interval",
		"interval_minutes":  60,
		"sources_json":      `[{"kind":"local","localPath":"/data/src"}]`,
		"destinations_json": `[{"kind":"remote","remoteName":"gone","path":"backups"}]`,
	})
	sandboxDirs(t)
	r := newRunner(t, st, &fakeEngine{}, &remoteRecorder{})
	now := time.Now()
	for _, step := range []struct {
		after time.Duration
		tried bool
	}{{0, true}, {time.Minute, false}, {15 * time.Minute, true}} {
		_, errs := r.RunDueIntervals(context.Background(), now.Add(step.after))
		if tried := len(errs) != 0; tried != step.tried {
			t.Errorf("after %v: tried = %v (%v), want %v", step.after, tried, errs, step.tried)
		}
	}
}

// A folder that is kept on this device is brought up to date on its interval.
// Its first copy belongs to the job that made it.
func TestRunDueRunsKeptFolders(t *testing.T) {
	st, raw := newTestStore(t)
	_, _ = st.PinByID("") // makes the Files tables
	for _, id := range []string{"filled", "waiting"} {
		pairID := store.HiddenPairPrefix + id
		insertLocalPair(t, raw, pairID, map[string]any{
			"schedule_type": "interval", "interval_minutes": 60,
			"sources_json": `[{"kind":"local","localPath":"/data/` + id + `"}]`,
		})
		pin := store.Pin{ID: id, Location: "loc:" + id, Kind: "folder", CachePath: "/cache/" + id, PairID: pairID, State: "pinned"}
		if id == "filled" {
			pin.PinnedAt = "2026-01-01T00:00:00Z"
		}
		if err := st.SavePin(pin); err != nil {
			t.Fatal(err)
		}
	}
	eng := &fakeEngine{}
	r := newRunner(t, st, eng, &remoteRecorder{})
	for range 2 { // the second round is inside the interval
		if _, errs := r.RunDue(context.Background(), time.Now()); len(errs) != 0 {
			t.Fatal(errs)
		}
	}
	if got := runPaths(eng); !slices.Equal(got, []string{"/data/filled"}) {
		t.Errorf("ran %v, want the filled folder once", got)
	}
}

// A transfer job or a kept folder must not count as done when its sync was
// stopped half way.
func TestStoppedSyncIsAnErrorForTheJobThatAsked(t *testing.T) {
	st, raw := newTestStore(t)
	sandboxDirs(t)
	from, to := t.TempDir(), t.TempDir()
	insertPair(t, raw, "p", map[string]any{
		"sources_json":      `[{"kind":"local","localPath":"` + from + `"}]`,
		"destinations_json": `[{"kind":"local","localPath":"` + to + `"}]`,
	})
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	if _, err := runForJob(ctx, st, "p", false); err == nil {
		t.Error("a cancelled sync returned no error")
	}
}
