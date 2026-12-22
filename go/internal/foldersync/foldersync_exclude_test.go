package foldersync

import (
	"context"
	"encoding/json"
	"testing"
)

func TestRunStoresIgnoreProblems(t *testing.T) {
	st, raw := newTestStore(t)
	insertConnection(t, raw, "conn-1", `{"type":"s3"}`)
	insertPair(t, raw, "pair-ignore", map[string]any{
		"sources_json":      `[{"kind":"local","path":"/data/src"}]`,
		"destinations_json": `[{"kind":"remote","connectionId":"conn-1","path":"backups"}]`,
	})
	eng := &fakeEngine{pollFn: func(string) (map[string]any, error) {
		return map[string]any{
			"status": "success",
			"ignore_problems": []map[string]any{
				{"file": "/data/src/.stignore", "line": 1, "kind": "invalid_line"},
			},
			// The engine caps the list at 200 and sends the exact total.
			"ignore_problems_count": 205,
		}, nil
	}}
	remotes := &remoteRecorder{}
	r := newRunner(t, st, eng, remotes)
	run, err := r.Run(context.Background(), "pair-ignore", Options{DryRun: true})
	if err != nil {
		t.Fatalf("Run: %v", err)
	}
	stored, ok, err := st.LatestSyncRun("pair-ignore")
	if err != nil || !ok {
		t.Fatalf("LatestSyncRun: %v ok=%v", err, ok)
	}
	if stored.Status != "success" {
		t.Fatalf("status = %q, want success (problems do not fail the run)", stored.Status)
	}
	var report struct {
		IgnoreProblems []struct {
			File string `json:"file"`
			Line int    `json:"line"`
			Kind string `json:"kind"`
		} `json:"ignore_problems"`
		IgnoreProblemsCount int `json:"ignore_problems_count"`
	}
	if err := json.Unmarshal(stored.Stats, &report); err != nil {
		t.Fatalf("stats %s: %v", stored.Stats, err)
	}
	if len(report.IgnoreProblems) != 1 {
		t.Fatalf("stored ignore_problems = %#v, want one", report.IgnoreProblems)
	}
	if report.IgnoreProblemsCount != 205 {
		t.Fatalf("stored ignore_problems_count = %d, want 205", report.IgnoreProblemsCount)
	}
	problem := report.IgnoreProblems[0]
	if problem.File != "/data/src/.stignore" || problem.Line != 1 || problem.Kind != "invalid_line" {
		t.Fatalf("problem = %+v", problem)
	}
	var warnings struct {
		Warnings []string `json:"warnings"`
	}
	_ = json.Unmarshal(stored.Stats, &warnings)
	if len(warnings.Warnings) != 0 {
		t.Fatalf("warnings = %v, want problems kept out of warnings", warnings.Warnings)
	}
	if run.Status != "success" {
		t.Fatalf("returned run status = %q, want success", run.Status)
	}
}

// TestRunStoresSkippedFiles: the skipped list of a finished folder sync
// reaches sync_runs.stats_json with its exact count and the run reads as
// success, the same way ignore problems do (contract section 5).
func TestRunStoresSkippedFiles(t *testing.T) {
	st, raw := newTestStore(t)
	insertConnection(t, raw, "conn-1", `{"type":"s3"}`)
	insertPair(t, raw, "pair-skipped", map[string]any{
		"sources_json":      `[{"kind":"local","path":"/data/src"}]`,
		"destinations_json": `[{"kind":"remote","connectionId":"conn-1","path":"backups"}]`,
	})
	eng := &fakeEngine{pollFn: func(string) (map[string]any, error) {
		return map[string]any{
			"status": "success",
			"skipped": []map[string]any{
				{"path": "/data/src/locked.txt", "reason": "permission"},
			},
			"skipped_count": 1,
		}, nil
	}}
	remotes := &remoteRecorder{}
	r := newRunner(t, st, eng, remotes)
	run, err := r.Run(context.Background(), "pair-skipped", Options{DryRun: true})
	if err != nil {
		t.Fatalf("Run: %v", err)
	}
	if run.Status != "success" {
		t.Fatalf("run status = %q, want success (skipped files do not fail the run)", run.Status)
	}
	stored, ok, err := st.LatestSyncRun("pair-skipped")
	if err != nil || !ok {
		t.Fatalf("LatestSyncRun: %v ok=%v", err, ok)
	}
	if stored.Status != "success" {
		t.Fatalf("stored status = %q, want success", stored.Status)
	}
	var report struct {
		Skipped []struct {
			Path   string `json:"path"`
			Reason string `json:"reason"`
		} `json:"skipped"`
		SkippedCount int `json:"skipped_count"`
	}
	if err := json.Unmarshal(stored.Stats, &report); err != nil {
		t.Fatalf("stats %s: %v", stored.Stats, err)
	}
	if report.SkippedCount != 1 || len(report.Skipped) != 1 {
		t.Fatalf("stored skipped = %+v (count %d), want one", report.Skipped, report.SkippedCount)
	}
	if report.Skipped[0].Path != "/data/src/locked.txt" || report.Skipped[0].Reason != "permission" {
		t.Fatalf("stored skipped entry = %+v", report.Skipped[0])
	}
}

func TestRunCarriesExcludeRules(t *testing.T) {
	st, raw := newTestStore(t)
	insertConnection(t, raw, "conn-1", `{"type":"s3"}`)
	excludeJSON := `{"entries":[{"kind":"pattern","value":"*.tmp"}],"follow_gitignore":true,"follow_stignore":null}`
	insertPair(t, raw, "pair-excl", map[string]any{
		"sources_json":      `[{"kind":"local","path":"/data/src"}]`,
		"destinations_json": `[{"kind":"remote","connectionId":"conn-1","path":"backups"}]`,
		"exclude_json":      excludeJSON,
	})
	eng := &fakeEngine{}
	remotes := &remoteRecorder{}
	r := newRunner(t, st, eng, remotes)
	if _, err := r.Run(context.Background(), "pair-excl", Options{DryRun: true}); err != nil {
		t.Fatalf("Run: %v", err)
	}
	if len(eng.requests) != 1 {
		t.Fatalf("requests = %d, want 1", len(eng.requests))
	}
	got, ok := eng.requests[0]["exclude_rules"].(json.RawMessage)
	if !ok {
		t.Fatalf("exclude_rules = %#v, want json.RawMessage", eng.requests[0]["exclude_rules"])
	}
	if string(got) != excludeJSON {
		t.Errorf("exclude_rules = %s, want %s", got, excludeJSON)
	}
}

func TestRunCarriesEmptyExcludeRulesDefault(t *testing.T) {
	st, raw := newTestStore(t)
	insertConnection(t, raw, "conn-1", `{"type":"s3"}`)
	insertPair(t, raw, "pair-default", map[string]any{
		"sources_json":      `[{"kind":"local","path":"/data/src"}]`,
		"destinations_json": `[{"kind":"remote","connectionId":"conn-1","path":"backups"}]`,
	})
	eng := &fakeEngine{}
	remotes := &remoteRecorder{}
	r := newRunner(t, st, eng, remotes)
	if _, err := r.Run(context.Background(), "pair-default", Options{DryRun: true}); err != nil {
		t.Fatalf("Run: %v", err)
	}
	got, ok := eng.requests[0]["exclude_rules"].(json.RawMessage)
	if !ok || string(got) != "{}" {
		t.Fatalf("exclude_rules = %#v, want {}", eng.requests[0]["exclude_rules"])
	}
}

func TestRunCarriesInvalidStoredExcludeRulesAsEmpty(t *testing.T) {
	st, raw := newTestStore(t)
	insertConnection(t, raw, "conn-1", `{"type":"s3"}`)
	insertPair(t, raw, "pair-invalid", map[string]any{
		"sources_json":      `[{"kind":"local","path":"/data/src"}]`,
		"destinations_json": `[{"kind":"remote","connectionId":"conn-1","path":"backups"}]`,
		"exclude_json":      `not json`,
	})
	eng := &fakeEngine{}
	remotes := &remoteRecorder{}
	r := newRunner(t, st, eng, remotes)
	if _, err := r.Run(context.Background(), "pair-invalid", Options{DryRun: true}); err != nil {
		t.Fatalf("Run: %v", err)
	}
	got, ok := eng.requests[0]["exclude_rules"].(json.RawMessage)
	if !ok || string(got) != "{}" {
		t.Fatalf("exclude_rules = %#v, want {}", eng.requests[0]["exclude_rules"])
	}
}
