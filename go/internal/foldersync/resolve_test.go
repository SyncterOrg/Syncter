package foldersync

import (
	"context"
	"errors"
	"testing"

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
	if !ok || destination["remote"] != "" || destination["path"] != "/data/dst/src" {
		t.Errorf("destination = %#v, want path /data/dst/src", req["destination"])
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

// TestCombineDestinationPath covers the _combineDestinationPath port.
func TestCombineDestinationPath(t *testing.T) {
	for _, test := range []struct {
		dest, source string
		include      bool
		want         string
	}{
		{"/data/dst", "/data/src", false, "/data/dst"},
		{"/data/dst", "/data/src", true, "/data/dst/src"},
		{"", "/data/src", true, "src"},
		{"", "/data/src", false, ""},
		{`a\b`, "/x/y", false, "a/b"},
		{"data/", "/x/y/", true, "data/y"},
		{".", "/x/y", false, ""},
		{"/data/dst", "/", true, "/data/dst"},
	} {
		got := combineDestinationPath(test.dest, test.source, test.include)
		if got != test.want {
			t.Errorf("combineDestinationPath(%q, %q, %v) = %q, want %q",
				test.dest, test.source, test.include, got, test.want)
		}
	}
}
