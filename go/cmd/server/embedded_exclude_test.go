package main

import (
	"context"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/ignore"
)

func TestEmbeddedLocalBackupExcludeRules(t *testing.T) {
	repoPath := newEmbeddedTestRepo(t)
	s := &SyncServer{}
	src := t.TempDir()
	write := func(rel, content string) {
		t.Helper()
		full := filepath.Join(src, filepath.FromSlash(rel))
		if err := os.MkdirAll(filepath.Dir(full), 0o755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(full, []byte(content), 0o600); err != nil {
			t.Fatal(err)
		}
	}
	write(".syncterignore", "*.tmp\n!keep.tmp\n")
	write("keep.txt", "keep")
	write("drop.tmp", "drop")
	write("keep.tmp", "keep")
	write("typed.log", "log")

	rules := json.RawMessage(`{"entries":[{"kind":"pattern","value":"*.log"}],"follow_gitignore":null,"follow_stignore":null}`)
	result := runEmbeddedLocalBackup(context.Background(), repoPath, embeddedLocalBackupRequest{
		Sources:      []string{src},
		Password:     "pw",
		ExcludeRules: rules,
	})
	if result["success"] != true {
		t.Fatalf("backup = %#v, want success", result)
	}
	data, _ := result["data"].(map[string]interface{})
	excludes, _ := data["effective_excludes"].([]string)
	joined := strings.Join(excludes, "\n")
	if !strings.Contains(joined, "never:pattern:*.log") {
		t.Errorf("effective_excludes = %v, want never:pattern:*.log", excludes)
	}
	if !strings.Contains(joined, "ignore:"+filepath.Join(src, ".syncterignore")) {
		t.Errorf("effective_excludes = %v, want .syncterignore descriptor", excludes)
	}
	if strings.Contains(joined, "*.tmp") {
		t.Errorf("effective_excludes leaked ignore file contents: %v", excludes)
	}
	if n := embeddedSnapshotCount(t, s, repoPath); n != 1 {
		t.Fatalf("snapshots = %d, want 1", n)
	}
	snapshotID, _ := data["snapshot_id"].(string)
	summaries, _ := s.executeEmbeddedLocalRepositoryOperation(context.Background(), "getSnapshotSummariesBatch", map[string]interface{}{
		"path":        repoPath,
		"password":    "pw",
		"snapshotIDs": []interface{}{snapshotID},
	})
	raw, _ := json.Marshal(summaries["data"])
	if !strings.Contains(string(raw), "excludes") || !strings.Contains(string(raw), "never:pattern:*.log") {
		t.Errorf("snapshot summaries data = %s, want excludes descriptor", raw)
	}
}

func TestEmbeddedLocalBackupExcludeRulesAllExcluded(t *testing.T) {
	repoPath := newEmbeddedTestRepo(t)
	s := &SyncServer{}
	src := t.TempDir()
	if err := os.WriteFile(filepath.Join(src, ".syncterignore"), []byte("*\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(src, "a.txt"), []byte("a"), 0o600); err != nil {
		t.Fatal(err)
	}
	result := runEmbeddedLocalBackup(context.Background(), repoPath, embeddedLocalBackupRequest{
		Sources:  []string{src},
		Password: "pw",
	})
	if result["success"] == true || result["code"] != "SOURCE_EMPTY" {
		t.Fatalf("backup = %#v, want SOURCE_EMPTY", result)
	}
	data, _ := result["data"].(map[string]interface{})
	if data["all_excluded"] != true {
		t.Fatalf("data = %#v, want all_excluded true", data)
	}
	if n := embeddedSnapshotCount(t, s, repoPath); n != 0 {
		t.Fatalf("snapshots = %d, want 0", n)
	}
}

func TestEmbeddedLocalBackupIgnoreProblemsKeepSuccess(t *testing.T) {
	repoPath := newEmbeddedTestRepo(t)
	s := &SyncServer{}
	src := t.TempDir()
	if err := os.WriteFile(filepath.Join(src, ".stignore"), []byte("[bad\n*.tmp\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(src, "keep.txt"), []byte("keep"), 0o600); err != nil {
		t.Fatal(err)
	}
	result := runEmbeddedLocalBackup(context.Background(), repoPath, embeddedLocalBackupRequest{
		Sources:      []string{src},
		Password:     "pw",
		ExcludeRules: json.RawMessage(`{"entries":[],"follow_gitignore":null,"follow_stignore":true}`),
	})
	// An ignore-file problem keeps success and the saved
	// version; it never becomes a generic warning.
	if result["success"] != true || result["exit_code"] != 0 {
		t.Fatalf("backup = %#v, want success exit 0", result)
	}
	if code, _ := result["code"].(string); code != "" {
		t.Fatalf("code = %q, want none", code)
	}
	data, _ := result["data"].(map[string]interface{})
	if _, ok := data["warnings"]; ok {
		t.Fatalf("warnings = %#v, want ignore problem kept out", data["warnings"])
	}
	problems, _ := data["ignore_problems"].([]ignore.Problem)
	if len(problems) != 1 {
		t.Fatalf("ignore_problems = %#v, want one invalid_line", data["ignore_problems"])
	}
	problem := problems[0]
	if problem.Kind != ignore.ProblemInvalidLine || problem.Line != 1 {
		t.Fatalf("problem = %+v, want invalid_line line 1", problem)
	}
	if n := embeddedSnapshotCount(t, s, repoPath); n != 1 {
		t.Fatalf("snapshots = %d, want the version saved", n)
	}
}

func TestEmbeddedLocalDetectIgnoreFiles(t *testing.T) {
	s := &SyncServer{}
	root := t.TempDir()
	nested := filepath.Join(root, "sub", "deep")
	if err := os.MkdirAll(nested, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(nested, ".gitignore"), []byte("x"), 0o600); err != nil {
		t.Fatal(err)
	}
	result, status := s.executeEmbeddedLocalRepositoryOperation(context.Background(), "detectIgnoreFiles", map[string]interface{}{
		"paths":     []interface{}{root, filepath.Join(root, "missing")},
		"recursive": false,
	})
	if status != 200 || result["success"] != true {
		t.Fatalf("detect top = %#v status %d", result, status)
	}
	raw, _ := json.Marshal(result["data"])
	if strings.Contains(string(raw), `"has_gitignore":true`) {
		t.Fatalf("top-level detect = %s, want false before recursive scan", raw)
	}

	result, status = s.executeEmbeddedLocalRepositoryOperation(context.Background(), "detectIgnoreFiles", map[string]interface{}{
		"paths":     []interface{}{root},
		"recursive": true,
	})
	if status != 200 || result["success"] != true {
		t.Fatalf("detect recursive = %#v status %d", result, status)
	}
	raw, _ = json.Marshal(result["data"])
	if !strings.Contains(string(raw), `"has_gitignore":true`) {
		t.Fatalf("recursive detect = %s, want has_gitignore true", raw)
	}

	result, status = s.executeEmbeddedLocalRepositoryOperation(context.Background(), "detectIgnoreFiles", map[string]interface{}{
		"paths": "not-an-array",
	})
	if status != 400 || result["success"] != false || result["code"] != "INVALID_INPUT" {
		t.Fatalf("invalid detect = %#v status %d, want 400 INVALID_INPUT", result, status)
	}
}
