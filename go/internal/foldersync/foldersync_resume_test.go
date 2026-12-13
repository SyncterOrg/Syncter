package foldersync

import (
	"context"
	"testing"
	"time"
)

func TestShutdownInterruptsRunInsteadOfCancelling(t *testing.T) {
	st, raw := newTestStore(t)
	sources, destinations := localEndpoints()
	insertPair(t, raw, "pair-stop", map[string]any{
		"sources_json":      sources,
		"destinations_json": destinations,
	})
	ctx, stop := context.WithCancelCause(context.Background())
	defer stop(nil)
	eng := &fakeEngine{pollFn: func(string) (map[string]any, error) {
		stop(ErrShutdown)
		return map[string]any{"status": "running"}, nil
	}}
	run, err := newRunner(t, st, eng, &remoteRecorder{}).Run(ctx, "pair-stop", Options{})
	if err != nil {
		t.Fatalf("Run: %v", err)
	}
	if status, _, _, _ := runState(t, raw, run.ID); status != "interrupted" {
		t.Errorf("run status = %q, want interrupted", status)
	}
	if pairStatus, _, _ := pairState(t, raw, "pair-stop"); pairStatus != "idle" {
		t.Errorf("pair status = %q, want idle", pairStatus)
	}
}

// TestRunDueResumesInterruptedRuns: a run cut short by a shutdown, or left
// "running" by a crash, runs again now instead of after the full interval.
func TestRunDueResumesInterruptedRuns(t *testing.T) {
	st, raw := newTestStore(t)
	sources, destinations := localEndpoints()
	now := time.Now()
	for _, id := range []string{"a-interrupted", "b-crashed", "c-cancelled"} {
		insertPair(t, raw, id, map[string]any{
			"schedule_type":     "interval",
			"interval_minutes":  1440,
			"sources_json":      sources,
			"destinations_json": destinations,
		})
	}
	started := now.Add(-time.Hour).UnixMilli() // well inside the daily interval
	insertRun(t, raw, "run-a", "a-interrupted", "interrupted", started)
	insertRun(t, raw, "run-b", "b-crashed", "running", started) // heartbeat an hour old
	insertRun(t, raw, "run-c", "c-cancelled", "cancelled", started)

	ran, errs := newRunner(t, st, &fakeEngine{}, &remoteRecorder{}).RunDue(context.Background(), now)
	if len(errs) != 0 {
		t.Fatalf("errs = %v", errs)
	}
	if ran != 2 {
		t.Errorf("ran = %d, want 2 (the interrupted and the crashed run)", ran)
	}
	if status, finishedAt, _, _ := runState(t, raw, "run-b"); status != "interrupted" || finishedAt == 0 {
		t.Errorf("crashed run = %q/%d, want interrupted/finished", status, finishedAt)
	}
	// A cancel is the user's choice: it waits for the next interval.
	if got := countRuns(t, raw, "c-cancelled"); got != 1 {
		t.Errorf("runs for c-cancelled = %d, want 1", got)
	}
}
