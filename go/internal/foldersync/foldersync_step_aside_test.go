package foldersync

// Tests for a background pair stepping aside when it waits before an
// empty-side re-check: the scheduler goes on with its other
// due pairs, the waiting run keeps its heartbeat and its waiting shape, and
// manual runs keep waiting inline.

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/crash"
	"github.com/SyncterOrg/Syncter/go/internal/store"
)

// stepAsideEngine plays one pair that waits before an empty-side re-check -
// its source path contains "wait" - and any other pair that succeeds as soon
// as it is polled. Release lets the waiting run finish.
type stepAsideEngine struct {
	mu      sync.Mutex
	pairOf  map[string]string
	polls   map[string]int
	cancels []string
	release chan struct{}
}

func newStepAsideEngine() *stepAsideEngine {
	return &stepAsideEngine{
		pairOf:  map[string]string{},
		polls:   map[string]int{},
		release: make(chan struct{}),
	}
}

func (e *stepAsideEngine) Start(request map[string]any) error {
	e.mu.Lock()
	defer e.mu.Unlock()
	id, _ := request["runId"].(string)
	path := ""
	if sources, ok := request["sources"].([]map[string]any); ok && len(sources) > 0 {
		path, _ = sources[0]["path"].(string)
	}
	e.pairOf[id] = path
	return nil
}

func (e *stepAsideEngine) Poll(runID string) (map[string]any, error) {
	e.mu.Lock()
	e.polls[runID]++
	waits := strings.Contains(e.pairOf[runID], "wait")
	e.mu.Unlock()
	if waits {
		select {
		case <-e.release:
		default:
			return map[string]any{
				"status": "running",
				"phase":  "waiting_empty_side",
				"waiting": map[string]any{
					"side":          "source",
					"path":          "/data/wait",
					"name":          "wait",
					"try":           2,
					"tries":         3,
					"next_check_at": time.Now().Add(time.Minute).UTC().Format(time.RFC3339),
				},
			}, nil
		}
	}
	return map[string]any{"status": "success"}, nil
}

func (e *stepAsideEngine) Cancel(runID string) error {
	e.mu.Lock()
	defer e.mu.Unlock()
	e.cancels = append(e.cancels, runID)
	return nil
}

func (e *stepAsideEngine) startCount() int {
	e.mu.Lock()
	defer e.mu.Unlock()
	return len(e.pairOf)
}

// waitFor polls cond until it holds, or fails the test after limit.
func waitFor(t *testing.T, limit time.Duration, what string, cond func() bool) {
	t.Helper()
	deadline := time.Now().Add(limit)
	for time.Now().Before(deadline) {
		if cond() {
			return
		}
		time.Sleep(5 * time.Millisecond)
	}
	t.Fatalf("timed out waiting for %s", what)
}

// storedWaiting is the waiting shape a stored run carries (contract section
// 9): the app builds its "Waiting for “<name>” · try k of 3" line from it.
type storedWaiting struct {
	Phase   string `json:"phase"`
	Waiting *struct {
		Side  string `json:"side"`
		Name  string `json:"name"`
		Try   int    `json:"try"`
		Tries int    `json:"tries"`
	} `json:"waiting"`
}

func waitingStats(t *testing.T, run store.SyncRun) storedWaiting {
	t.Helper()
	var stats storedWaiting
	if err := json.Unmarshal(run.Stats, &stats); err != nil {
		t.Fatalf("stats %s: %v", run.Stats, err)
	}
	return stats
}

// insertDueMirrorPair adds an interval mirror pair that is due now, with an
// old successful run behind it.
func insertDueMirrorPair(t *testing.T, raw *sql.DB, id, sourcePath string) {
	t.Helper()
	insertPair(t, raw, id, map[string]any{
		"mode":              "mirror",
		"schedule_type":     "interval",
		"interval_minutes":  30,
		"sources_json":      `[{"kind":"local","localPath":"` + sourcePath + `"}]`,
		"destinations_json": `[{"kind":"local","localPath":"/data/dst-` + id + `"}]`,
	})
	insertRun(t, raw, "old-"+id, id, "success", time.Now().Add(-2*time.Hour).UnixMilli())
}

// TestRunDueStepsAsideForAnEmptySideWait: a scheduled pair that waits before
// a re-check must not hold up the other due pairs, its row must keep the
// waiting shape and a heartbeat, and its own run finishes in the background.
func TestRunDueStepsAsideForAnEmptySideWait(t *testing.T) {
	st, raw := newTestStore(t)
	insertDueMirrorPair(t, raw, "a-wait", "/data/wait")
	insertDueMirrorPair(t, raw, "b-now", "/data/now")

	eng := newStepAsideEngine()
	r := &Runner{
		Store:          st,
		Engine:         eng,
		RegisterRemote: (&remoteRecorder{}).add,
		PollInterval:   time.Millisecond,
		WorkDir:        t.TempDir(),
	}
	var mu sync.Mutex
	var ended []string
	r.OnPairEnd = func(pair store.SyncPair) {
		mu.Lock()
		defer mu.Unlock()
		ended = append(ended, pair.ID)
	}
	hasEnded := func(id string) bool {
		mu.Lock()
		defer mu.Unlock()
		for _, got := range ended {
			if got == id {
				return true
			}
		}
		return false
	}

	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	done := make(chan struct{})
	var ran int
	var errs []error
	go func() {
		defer close(done)
		ran, errs = r.RunDue(ctx, time.Now())
	}()

	// Both pairs ran: the waiting pair did not hold up the other one.
	waitFor(t, 5*time.Second, "both pairs to start", func() bool {
		return eng.startCount() == 2
	})
	select {
	case <-done:
	case <-time.After(5 * time.Second):
		t.Fatal("RunDue is still blocked on the waiting pair")
	}
	if ran != 2 || len(errs) != 0 {
		t.Fatalf("ran = %d, errs = %v, want 2 runs and no errors", ran, errs)
	}

	// The waiting run is still running, carries the waiting shape and keeps
	// its heartbeat, so stale-run recovery never marks it as dead.
	waitingRun, ok, err := st.LatestSyncRun("a-wait")
	if err != nil || !ok {
		t.Fatalf("LatestSyncRun(a-wait): %v ok=%v", err, ok)
	}
	if waitingRun.Status != "running" {
		t.Fatalf("waiting run status = %q, want running", waitingRun.Status)
	}
	stats := waitingStats(t, waitingRun)
	if stats.Phase != "waiting_empty_side" || stats.Waiting == nil ||
		stats.Waiting.Name != "wait" || stats.Waiting.Try != 2 || stats.Waiting.Tries != 3 {
		t.Fatalf("stored waiting = %+v, want try 2 of 3 for “wait”", stats)
	}
	if waitingRun.HeartbeatAt == 0 {
		t.Fatal("waiting run stored no heartbeat")
	}
	if hasEnded("a-wait") {
		t.Fatal("the pair-end hook ran while the pair still waits")
	}
	if status, _, _ := pairState(t, raw, "a-wait"); status != "syncing" {
		t.Errorf("waiting pair state = %q, want syncing", status)
	}
	if status, _, _ := pairState(t, raw, "b-now"); status != "idle" {
		t.Errorf("finished pair state = %q, want idle", status)
	}

	// A second round must not treat the waiting run as a crashed one and
	// must not start the pair again.
	ranSecond, errsSecond := r.RunDue(ctx, time.Now())
	if ranSecond != 0 || len(errsSecond) != 0 {
		t.Fatalf("second round ran = %d, errs = %v, want 0 and none", ranSecond, errsSecond)
	}
	if eng.startCount() != 2 {
		t.Fatalf("engine starts = %d, want 2 (the waiting pair was started again)", eng.startCount())
	}
	again, _, err := st.LatestSyncRun("a-wait")
	if err != nil || again.Status != "running" {
		t.Fatalf("waiting run after the second round = %q (%v), want running", again.Status, err)
	}

	// The engine finishes the wait: the background poller ends the run.
	close(eng.release)
	waitFor(t, 5*time.Second, "the stepped-aside run to finish", func() bool {
		return hasEnded("a-wait")
	})
	r.WaitBackground()
	final, _, err := st.LatestSyncRun("a-wait")
	if err != nil {
		t.Fatalf("LatestSyncRun(a-wait): %v", err)
	}
	if final.Status != "success" {
		t.Fatalf("finished run status = %q, want success", final.Status)
	}
	if status, _, _ := pairState(t, raw, "a-wait"); status != "idle" {
		t.Errorf("pair state after the run = %q, want idle", status)
	}
}

// TestManualRunWaitsInline: app Run now and `syncter pair run` keep waiting
// inline (leaves them as built).
func TestManualRunWaitsInline(t *testing.T) {
	st, raw := newTestStore(t)
	insertDueMirrorPair(t, raw, "manual-wait", "/data/wait")

	eng := newStepAsideEngine()
	r := &Runner{
		Store:          st,
		Engine:         eng,
		RegisterRemote: (&remoteRecorder{}).add,
		PollInterval:   time.Millisecond,
		WorkDir:        t.TempDir(),
	}
	returned := make(chan store.SyncRun, 1)
	go func() {
		run, err := r.Run(context.Background(), "manual-wait", Options{})
		if err != nil {
			returned <- store.SyncRun{Status: "error: " + err.Error()}
			return
		}
		returned <- run
	}()

	// The run is waiting inside Run: it must not have stepped aside.
	waitFor(t, 5*time.Second, "the manual run to reach the wait", func() bool {
		eng.mu.Lock()
		defer eng.mu.Unlock()
		return len(eng.polls) > 0
	})
	select {
	case run := <-returned:
		t.Fatalf("Run returned while the pair waits: status %q", run.Status)
	case <-time.After(200 * time.Millisecond):
	}
	// And nothing took the run over in the background.
	r.WaitBackground()

	close(eng.release)
	select {
	case run := <-returned:
		if run.Status != "success" {
			t.Fatalf("run status = %q, want success", run.Status)
		}
	case <-time.After(5 * time.Second):
		t.Fatal("Run did not return after the wait ended")
	}
}

// TestRunBackgroundStepsAsideAndCallsEnd: the file-trigger path returns at
// once and releases the pair when the stepped-aside run finally finishes.
func TestRunBackgroundStepsAsideAndCallsEnd(t *testing.T) {
	st, raw := newTestStore(t)
	insertDueMirrorPair(t, raw, "trigger-wait", "/data/wait")

	eng := newStepAsideEngine()
	r := &Runner{
		Store:          st,
		Engine:         eng,
		RegisterRemote: (&remoteRecorder{}).add,
		PollInterval:   time.Millisecond,
		WorkDir:        t.TempDir(),
	}
	pair, err := st.SyncPair("trigger-wait")
	if err != nil {
		t.Fatalf("SyncPair: %v", err)
	}
	ended := make(chan struct{}, 1)
	end := func() { ended <- struct{}{} }

	stepped, run, err := r.RunBackground(context.Background(), pair, Options{Trigger: "fileChange"}, end)
	if err != nil {
		t.Fatalf("RunBackground: %v", err)
	}
	if !stepped {
		t.Fatal("the waiting run did not step aside")
	}
	if run.Status != "running" {
		t.Fatalf("stepped run status = %q, want running", run.Status)
	}
	select {
	case <-ended:
		t.Fatal("end ran before the stepped-aside run finished")
	default:
	}
	close(eng.release)
	select {
	case <-ended:
	case <-time.After(5 * time.Second):
		t.Fatal("end did not run after the stepped-aside run finished")
	}
	r.WaitBackground()
	final, _, err := st.LatestSyncRun("trigger-wait")
	if err != nil || final.Status != "success" {
		t.Fatalf("finished run = %q (%v), want success", final.Status, err)
	}
}

// A panic while a run is followed ends that run and frees its pair, also when
// the run waits in the background.
func TestPanicEndsTheRunAndFreesThePair(t *testing.T) {
	st, raw := newTestStore(t)
	insertDueMirrorPair(t, raw, "p1", "/data/wait")
	polls := 0
	eng := &fakeEngine{pollFn: func(string) (map[string]any, error) {
		if polls++; polls == 1 {
			return map[string]any{"status": "running", "phase": "waiting_empty_side", "waiting": map[string]any{}}, nil
		}
		panic("cannot read top-secret-value")
	}}
	r := &Runner{Store: st, Engine: eng, RegisterRemote: (&remoteRecorder{}).add, PollInterval: time.Millisecond, WorkDir: t.TempDir()}
	pair, err := st.SyncPair("p1")
	if err != nil {
		t.Fatal(err)
	}
	ended := false
	check := func() {
		t.Helper()
		run, _, err := st.LatestSyncRun("p1")
		if err != nil || run.Status != "failed" || run.ErrorMessage != crash.Code+": "+crash.Message {
			t.Fatalf("run = %q %q (%v)", run.Status, run.ErrorMessage, err)
		}
		if len(eng.cancelled) == 0 || eng.cancelled[len(eng.cancelled)-1] != run.ID {
			t.Fatalf("the engine was not told to stop the run: %v", eng.cancelled)
		}
	}
	if stepped, _, err := r.RunBackground(context.Background(), pair, Options{}, func() { ended = true }); err != nil || !stepped {
		t.Fatalf("stepped aside = %v (%v)", stepped, err)
	}
	r.WaitBackground()
	if !ended {
		t.Fatal("the scheduler still counts the pair as running")
	}
	check()

	// The pair can start again. A run that is not in the background ends the
	// same way and says so.
	if run, err := r.Run(context.Background(), "p1", Options{}); !errors.Is(err, crash.Err) || run.Status != "failed" {
		t.Fatalf("run = %q (%v)", run.Status, err)
	}
	check()
}
