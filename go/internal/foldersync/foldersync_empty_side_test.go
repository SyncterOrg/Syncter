package foldersync

// Tests for the empty-side guard's engine surface in the daemon/CLI runner:
// the allowEmptySide request field, the review of a stop in
// the stored run, and cancelling a scheduled run while it waits before a
// re-check.

import (
	"context"
	"encoding/json"
	"strings"
	"sync"
	"testing"
	"time"
)

// TestRunCarriesAllowEmptySide: the CLI's --allow-empty-side reaches the
// engine as allowEmptySide, and a run without it sends false.
func TestRunCarriesAllowEmptySide(t *testing.T) {
	st, raw := newTestStore(t)
	sources, destinations := localEndpoints()
	insertPair(t, raw, "pair-allow", map[string]any{
		"sources_json":      sources,
		"destinations_json": destinations,
	})
	eng := &fakeEngine{}
	r := newRunner(t, st, eng, &remoteRecorder{})
	if _, err := r.Run(context.Background(), "pair-allow", Options{
		DryRun: true, AllowEmptySide: true,
	}); err != nil {
		t.Fatalf("Run: %v", err)
	}
	if got, ok := eng.requests[0]["allowEmptySide"].(bool); !ok || !got {
		t.Fatalf("allowEmptySide = %#v, want true", eng.requests[0]["allowEmptySide"])
	}

	insertPair(t, raw, "pair-plain", map[string]any{
		"sources_json":      sources,
		"destinations_json": destinations,
	})
	if _, err := r.Run(context.Background(), "pair-plain", Options{DryRun: true}); err != nil {
		t.Fatalf("Run: %v", err)
	}
	if got, ok := eng.requests[1]["allowEmptySide"].(bool); !ok || got {
		t.Fatalf("allowEmptySide = %#v, want false", eng.requests[1]["allowEmptySide"])
	}
}

// TestRunStoresEmptySideReview: a SOURCE_EMPTY stop keeps its review in
// sync_runs.stats_json, so the app can show REVIEW for a stop the daemon
// recorded.
func TestRunStoresEmptySideReview(t *testing.T) {
	st, raw := newTestStore(t)
	sources, destinations := localEndpoints()
	insertPair(t, raw, "pair-review", map[string]any{
		"sources_json":      sources,
		"destinations_json": destinations,
	})
	eng := &fakeEngine{pollFn: func(string) (map[string]any, error) {
		return map[string]any{
			"status": "failed",
			"error":  "SOURCE_EMPTY: source folder is empty; nothing was changed",
			"review": map[string]any{
				"id":    "abc123",
				"kind":  "delete",
				"side":  "source",
				"path":  "/data/src",
				"name":  "src",
				"files": []map[string]any{{"path": "a.txt", "size": 3}},
				"count": 1,
				"bytes": 3,
			},
		}, nil
	}}
	r := newRunner(t, st, eng, &remoteRecorder{})
	run, err := r.Run(context.Background(), "pair-review", Options{DryRun: true})
	if err != nil {
		t.Fatalf("Run: %v", err)
	}
	if run.Status != "failed" {
		t.Fatalf("run status = %q, want failed", run.Status)
	}
	if !strings.HasPrefix(run.ErrorMessage, "SOURCE_EMPTY") {
		t.Fatalf("error message = %q, want SOURCE_EMPTY prefix", run.ErrorMessage)
	}
	stored, ok, err := st.LatestSyncRun("pair-review")
	if err != nil || !ok {
		t.Fatalf("LatestSyncRun: %v ok=%v", err, ok)
	}
	var stats struct {
		Review *struct {
			ID    string `json:"id"`
			Kind  string `json:"kind"`
			Side  string `json:"side"`
			Name  string `json:"name"`
			Count int    `json:"count"`
			Bytes int64  `json:"bytes"`
		} `json:"review"`
	}
	if err := json.Unmarshal(stored.Stats, &stats); err != nil {
		t.Fatalf("stats %s: %v", stored.Stats, err)
	}
	if stats.Review == nil || stats.Review.ID != "abc123" || stats.Review.Kind != "delete" ||
		stats.Review.Side != "source" || stats.Review.Name != "src" ||
		stats.Review.Count != 1 || stats.Review.Bytes != 3 {
		t.Fatalf("stored review = %+v", stats.Review)
	}
	if status, _, _ := pairState(t, raw, "pair-review"); status != "error" {
		t.Fatalf("pair status = %q, want error", status)
	}
}

// TestRunDueCancelDuringEmptySideWait: a scheduled run that waits before an
// empty-side re-check keeps its heartbeat in the stored stats. RunDue steps
// aside for it, and the background poller that took the run
// over cancels it through the engine as soon as RunDue's context goes away.
func TestRunDueCancelDuringEmptySideWait(t *testing.T) {
	st, raw := newTestStore(t)
	sources, destinations := localEndpoints()
	insertPair(t, raw, "w-due", map[string]any{
		"schedule_type":     "interval",
		"interval_minutes":  30,
		"sources_json":      sources,
		"destinations_json": destinations,
	})
	insertRun(t, raw, "run-w", "w-due", "success", time.Now().Add(-2*time.Hour).UnixMilli())

	waiting := make(chan struct{})
	var once sync.Once
	eng := &fakeEngine{pollFn: func(string) (map[string]any, error) {
		once.Do(func() { close(waiting) })
		return map[string]any{
			"status": "running",
			"phase":  "waiting_empty_side",
			"waiting": map[string]any{
				"side":          "source",
				"path":          "/data/src",
				"name":          "src",
				"try":           2,
				"tries":         3,
				"next_check_at": time.Now().Add(time.Minute).UTC().Format(time.RFC3339),
			},
		}, nil
	}}
	r := newRunner(t, st, eng, &remoteRecorder{})
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	done := make(chan struct{})
	go func() {
		defer close(done)
		_, _ = r.RunDue(ctx, time.Now())
	}()
	select {
	case <-waiting:
	case <-time.After(3 * time.Second):
		t.Fatal("scheduled run never reached the empty-side wait")
	}
	cancel()
	select {
	case <-done:
	case <-time.After(3 * time.Second):
		t.Fatal("RunDue did not return after cancel")
	}
	// The background poller cancels the engine run and stores the cancelled
	// row; both happen after RunDue has already returned.
	waitFor(t, 5*time.Second, "the waiting run to be cancelled", func() bool {
		eng.mu.Lock()
		cancelled := len(eng.cancelled) == 1
		eng.mu.Unlock()
		if !cancelled {
			return false
		}
		latest, ok, err := st.LatestSyncRun("w-due")
		return err == nil && ok && latest.Status == "cancelled"
	})
	latest, ok, err := st.LatestSyncRun("w-due")
	if err != nil || !ok {
		t.Fatalf("LatestSyncRun: %v ok=%v", err, ok)
	}
	if latest.Status != "cancelled" {
		t.Fatalf("run status = %q, want cancelled", latest.Status)
	}
	// The waiting poll was persisted: the row kept its heartbeat while the
	// run waited, so other pairs never see it as a crashed run.
	var stats struct {
		Phase   string `json:"phase"`
		Waiting *struct {
			Side string `json:"side"`
			Try  int    `json:"try"`
		} `json:"waiting"`
	}
	if err := json.Unmarshal(latest.Stats, &stats); err != nil {
		t.Fatalf("stats %s: %v", latest.Stats, err)
	}
	if stats.Phase != "waiting_empty_side" || stats.Waiting == nil ||
		stats.Waiting.Side != "source" || stats.Waiting.Try != 2 {
		t.Fatalf("stored waiting = phase %q waiting %+v", stats.Phase, stats.Waiting)
	}
	if latest.HeartbeatAt == 0 {
		t.Fatal("waiting run stored no heartbeat")
	}
}
