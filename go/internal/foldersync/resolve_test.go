package foldersync

import (
	"context"
	"database/sql"
	"errors"
	"maps"
	"strings"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/session"
	"github.com/SyncterOrg/Syncter/go/internal/store"
)

// resolveFakeEngine is the Engine plus the conflictResolver seam: it records
// the resolve request and plays a scripted failure.
type resolveFakeEngine struct {
	requests   []map[string]any
	resolveErr error
}

func (f *resolveFakeEngine) Start(map[string]any) error { return nil }

func (f *resolveFakeEngine) Poll(string) (map[string]any, error) {
	return map[string]any{"status": "success"}, nil
}

func (f *resolveFakeEngine) Cancel(string) error { return nil }

func (f *resolveFakeEngine) ResolveConflict(request map[string]any) (map[string]any, error) {
	f.requests = append(f.requests, request)
	if f.resolveErr != nil {
		return nil, f.resolveErr
	}
	return map[string]any{"kept": "x"}, nil
}

func newResolveRunner(t *testing.T, st *store.Store, eng *resolveFakeEngine) *Runner {
	t.Helper()
	remotes := &remoteRecorder{}
	return &Runner{
		Store:          st,
		Engine:         eng,
		RegisterRemote: remotes.add,
		WorkDir:        t.TempDir(),
	}
}

// TestResolveConflictValidation covers the stable error codes: bad choice,
// missing pair, missing endpoints and a missing conflict.
func TestResolveConflictValidation(t *testing.T) {
	st, raw := newTestStore(t)
	sources, destinations := localEndpoints()
	insertPair(t, raw, "pair-ok", map[string]any{
		"sources_json":      sources,
		"destinations_json": destinations,
	})
	insertPair(t, raw, "pair-empty", map[string]any{})

	eng := &resolveFakeEngine{}
	r := newResolveRunner(t, st, eng)
	ctx := context.Background()

	err := r.ResolveConflict(ctx, "pair-ok", "pair-ok:path1:a.txt", "keep")
	wantCode(t, err, "INVALID_CONFLICT_CHOICE")

	err = r.ResolveConflict(ctx, "no-such-pair", "x", "local")
	wantCode(t, err, "PAIR_NOT_FOUND")

	err = r.ResolveConflict(ctx, "pair-empty", "x", "local")
	wantCode(t, err, "NO_ENDPOINTS")

	err = r.ResolveConflict(ctx, "pair-ok", "pair-ok:path1:missing.txt", "local")
	if !errors.Is(err, store.ErrNotFound) {
		t.Errorf("missing conflict err = %v, want store.ErrNotFound", err)
	}
	if len(eng.requests) != 0 {
		t.Errorf("engine called %d times, want 0", len(eng.requests))
	}
}

// TestResolveConflictKeep covers the success path: the engine request like
// the Dart runner builds, and the choice recorded as the resolution.
func TestResolveConflictKeep(t *testing.T) {
	st, raw := newTestStore(t)
	insertPair(t, raw, "pair-keep", map[string]any{
		"sources_json":      `[{"kind":"local","path":"/data/src"}]`,
		"destinations_json": `[{"kind":"local","path":"/data/dst"}]`,
	})
	conflictID := "pair-keep:path1:docs/a.txt"
	if err := st.SaveSyncConflict(store.SyncConflict{
		ID: conflictID, PairID: "pair-keep", RunID: "run-1", Path: "docs/a.txt",
	}); err != nil {
		t.Fatalf("SaveSyncConflict: %v", err)
	}

	eng := &resolveFakeEngine{}
	r := newResolveRunner(t, st, eng)
	if err := r.ResolveConflict(context.Background(), "pair-keep", conflictID, "remote"); err != nil {
		t.Fatalf("ResolveConflict: %v", err)
	}
	if len(eng.requests) != 1 {
		t.Fatalf("engine called %d times, want 1", len(eng.requests))
	}
	req := eng.requests[0]
	source, ok := req["source"].(map[string]any)
	if !ok || source["remote"] != "" || source["path"] != "/data/src" {
		t.Errorf("source = %#v", req["source"])
	}
	destination, ok := req["destination"].(map[string]any)
	if !ok || destination["remote"] != "" || destination["path"] != "/data/dst" {
		t.Errorf("destination = %#v, want path /data/dst", req["destination"])
	}
	if req["trashPath"] != "_syncter-trash" {
		t.Errorf("trashPath = %v, want the pair's", req["trashPath"])
	}
	if req["path"] != "docs/a.txt" || req["choice"] != "remote" {
		t.Errorf("path = %v choice = %v, want docs/a.txt/remote", req["path"], req["choice"])
	}
	if req["conflictSuffix"] != ".syncter-conflict" {
		t.Errorf("conflictSuffix = %v, want .syncter-conflict", req["conflictSuffix"])
	}

	conflicts, err := st.SyncConflicts("pair-keep")
	if err != nil {
		t.Fatalf("SyncConflicts: %v", err)
	}
	if len(conflicts) != 1 {
		t.Fatalf("conflicts = %d, want 1", len(conflicts))
	}
	if conflicts[0].Resolution != "remote" || conflicts[0].ResolvedAt == 0 {
		t.Errorf("resolution = %q resolvedAt %d, want remote/nonzero",
			conflicts[0].Resolution, conflicts[0].ResolvedAt)
	}
}

// TestResolveConflictEngineFailure: the engine's failure code survives and
// the conflict stays unresolved.
func TestResolveConflictEngineFailure(t *testing.T) {
	st, raw := newTestStore(t)
	insertPair(t, raw, "pair-fail", map[string]any{
		"sources_json":      `[{"kind":"local","path":"/data/src"}]`,
		"destinations_json": `[{"kind":"local","path":"/data/dst"}]`,
	})
	if err := st.SaveSyncConflict(store.SyncConflict{
		ID: "pair-fail:path1:a.txt", PairID: "pair-fail", RunID: "run-1", Path: "a.txt",
	}); err != nil {
		t.Fatalf("SaveSyncConflict: %v", err)
	}

	eng := &resolveFakeEngine{
		resolveErr: &session.EngineError{Code: "CONFLICT_MISSING", Message: "conflict copy is missing"},
	}
	r := newResolveRunner(t, st, eng)
	err := r.ResolveConflict(context.Background(), "pair-fail", "pair-fail:path1:a.txt", "local")
	wantCode(t, err, "CONFLICT_MISSING")

	conflicts, err := st.SyncConflicts("pair-fail")
	if err != nil {
		t.Fatalf("SyncConflicts: %v", err)
	}
	if conflicts[0].Resolution != "unresolved" || conflicts[0].ResolvedAt != 0 {
		t.Errorf("resolution = %q resolvedAt %d, want unresolved/0 after failure",
			conflicts[0].Resolution, conflicts[0].ResolvedAt)
	}
}

// conflictStates runs a two-way pair that reports copies, and returns the path
// and resolution of every conflict row by id.
func conflictStates(t *testing.T, st *store.Store, status string, copies ...string) map[string]string {
	t.Helper()
	list := make([]any, len(copies))
	for i, path := range copies {
		list[i] = map[string]any{"path": path, "side": "path1"}
	}
	eng := &fakeEngine{pollFn: func(string) (map[string]any, error) {
		return map[string]any{"status": status, "conflicts": list}, nil
	}}
	if _, err := newRunner(t, st, eng, &remoteRecorder{}).Run(context.Background(), "pair", Options{}); err != nil {
		t.Fatal(err)
	}
	rows, err := st.SyncConflicts("pair")
	if err != nil {
		t.Fatal(err)
	}
	states := map[string]string{}
	for _, row := range rows {
		states[row.ID] = row.Path + " " + row.Resolution
	}
	return states
}

func wantStates(t *testing.T, what string, got, want map[string]string) {
	t.Helper()
	if !maps.Equal(got, want) {
		t.Fatalf("%s: %v, want %v", what, got, want)
	}
}

func insertTwoWayPair(t *testing.T, raw *sql.DB) {
	t.Helper()
	insertPair(t, raw, "pair", map[string]any{
		"mode":              "twoWay",
		"sources_json":      `[{"kind":"local","path":"/data/src"}]`,
		"destinations_json": `[{"kind":"local","path":"/data/dst"}]`,
	})
}

// One conflict is one row, however many copies and runs there are.
func TestConflictRowsFollowTheFile(t *testing.T) {
	st, raw := newTestStore(t)
	insertTwoWayPair(t, raw)
	const id = "pair:a.txt"
	wantStates(t, "first conflict", conflictStates(t, st, "success", "a.txt..syncter-conflict2"),
		map[string]string{id: "a.txt..syncter-conflict2 unresolved"})
	if err := st.ResolveSyncConflict(id, "dismissed"); err != nil {
		t.Fatal(err)
	}
	wantStates(t, "same copies after a dismissal", conflictStates(t, st, "success", "a.txt..syncter-conflict2"),
		map[string]string{id: "a.txt..syncter-conflict2 dismissed"})
	wantStates(t, "a new conflict of the file", conflictStates(t, st, "success", "a.txt..syncter-conflict4"),
		map[string]string{id: "a.txt..syncter-conflict4 unresolved"})
	wantStates(t, "a failed run", conflictStates(t, st, "failed"),
		map[string]string{id: "a.txt..syncter-conflict4 unresolved"})
	if err := st.ResolveSyncConflict(id, "dismissed"); err != nil {
		t.Fatal(err)
	}
	wantStates(t, "the copies are gone", conflictStates(t, st, "success"),
		map[string]string{id: "a.txt..syncter-conflict4 resolved"})
	wantStates(t, "the same names again", conflictStates(t, st, "success", "a.txt..syncter-conflict4"),
		map[string]string{id: "a.txt..syncter-conflict4 unresolved"})
}

// Rows of older versions, one per copy and side, end with the next run or with
// the first of them that is resolved.
func TestOldConflictRowsClose(t *testing.T) {
	st, raw := newTestStore(t)
	insertTwoWayPair(t, raw)
	old := func() {
		for _, id := range []string{"path1:a.txt..syncter-conflict1", "path2:a.txt..syncter-conflict1", "path1:a.txt..syncter-conflict2", "path1:b.txt..syncter-conflict1"} {
			_, path, _ := strings.Cut(id, ":")
			if err := st.SaveSyncConflict(store.SyncConflict{ID: "pair:" + id, PairID: "pair", RunID: "run-0", Path: path}); err != nil {
				t.Fatal(err)
			}
		}
	}
	old()
	if err := newResolveRunner(t, st, &resolveFakeEngine{}).ResolveConflict(
		context.Background(), "pair", "pair:path2:a.txt..syncter-conflict1", "local"); err != nil {
		t.Fatal(err)
	}
	rows, err := st.SyncConflicts("pair")
	if err != nil {
		t.Fatal(err)
	}
	for _, row := range rows {
		want := "local"
		if strings.HasPrefix(row.Path, "b.txt") {
			want = "unresolved"
		}
		if row.Resolution != want {
			t.Errorf("%s = %s, want %s", row.ID, row.Resolution, want)
		}
	}

	old()
	wantStates(t, "next run", conflictStates(t, st, "success", "a.txt..syncter-conflict2"), map[string]string{
		"pair:a.txt":                          "a.txt..syncter-conflict2 unresolved",
		"pair:path1:a.txt..syncter-conflict1": "a.txt..syncter-conflict1 resolved",
		"pair:path2:a.txt..syncter-conflict1": "a.txt..syncter-conflict1 resolved",
		"pair:path1:a.txt..syncter-conflict2": "a.txt..syncter-conflict2 resolved",
		"pair:path1:b.txt..syncter-conflict1": "b.txt..syncter-conflict1 resolved",
	})
}

func TestResolveConflictWaitsForARun(t *testing.T) {
	st, raw := newTestStore(t)
	insertTwoWayPair(t, raw)
	conflictStates(t, st, "success", "a.txt..syncter-conflict2")
	insertRun(t, raw, "run-now", "pair", "running", time.Now().Add(time.Second).UnixMilli())
	eng := &resolveFakeEngine{}
	err := newResolveRunner(t, st, eng).ResolveConflict(context.Background(), "pair", "pair:a.txt", "local")
	wantCode(t, err, "ALREADY_RUNNING")
	if len(eng.requests) != 0 {
		t.Error("the conflict was resolved in the middle of a run")
	}
}
