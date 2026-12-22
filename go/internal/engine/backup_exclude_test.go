//go:build !js

package engine

import (
	"context"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/ignore"
	"github.com/restic/restic/pkg/client_adapter"
)

func writeBackupTestFile(t *testing.T, path, content string) {
	t.Helper()
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, []byte(content), 0o600); err != nil {
		t.Fatal(err)
	}
}

func latestBackupSnapshotExcludes(t *testing.T, repo *client_adapter.Repository, snapshotID interface{}) ([]string, int) {
	t.Helper()
	idText, _ := snapshotID.(string)
	if idText == "" {
		return nil, 0
	}
	id, err := client_adapter.ParseID(idText)
	if err != nil {
		t.Fatal(err)
	}
	sn, err := client_adapter.LoadSnapshot(context.Background(), repo, id)
	if err != nil {
		t.Fatal(err)
	}
	files := 0
	if sn.Summary != nil {
		files = int(sn.Summary.TotalFilesProcessed)
	}
	return append([]string(nil), sn.Excludes...), files
}

func TestBackupExcludeRulesSnapshotDescriptors(t *testing.T) {
	_, open := setupSafetyRepo(t)
	source := sourceDir(t)
	writeBackupTestFile(t, filepath.Join(source, ".gitignore"), "*.log\n")
	writeBackupTestFile(t, filepath.Join(source, ".stignore"), "*.sttmp\n")
	writeBackupTestFile(t, filepath.Join(source, ".syncterignore"), "*.bak\n!keep.bak\n")
	writeBackupTestFile(t, filepath.Join(source, "sub", ".syncterignore"), "*.nested\n")
	writeBackupTestFile(t, filepath.Join(source, "a.log"), "log")
	writeBackupTestFile(t, filepath.Join(source, "a.sttmp"), "st")
	writeBackupTestFile(t, filepath.Join(source, "drop.bak"), "bak")
	writeBackupTestFile(t, filepath.Join(source, "keep.bak"), "keep")
	writeBackupTestFile(t, filepath.Join(source, "sub", "drop.nested"), "nested")
	writeBackupTestFile(t, filepath.Join(source, "sub", "ok.txt"), "ok")
	writeBackupTestFile(t, filepath.Join(source, "picked", "secret.txt"), "secret")
	writeBackupTestFile(t, filepath.Join(source, "typed.typed"), "typed")
	writeBackupTestFile(t, filepath.Join(source, "keep.typed"), "keep typed")

	picked := filepath.Join(source, "picked", "secret.txt")
	rules := ignore.Rules{
		Entries: []ignore.Entry{
			{Kind: ignore.KindPath, Value: picked},
			{Kind: ignore.KindPattern, Value: "*.typed"},
			{Kind: ignore.KindPattern, Value: "!keep.typed"},
		},
		FollowGitignore: ignore.BoolPtr(true),
		FollowStignore:  ignore.BoolPtr(true),
	}
	rawRules, err := json.Marshal(rules)
	if err != nil {
		t.Fatal(err)
	}
	res := runSafetyBackup(t, backupRequest{
		Sources:      []string{source},
		Password:     "pw",
		ExcludeRules: rawRules,
	})
	if !res.Success {
		t.Fatalf("backup = %+v, want success", res)
	}
	excludes, files := latestBackupSnapshotExcludes(t, open(), res.Data["snapshot_id"])
	if files == 0 {
		t.Fatal("snapshot has no files")
	}
	joined := strings.Join(excludes, "\n")
	for _, want := range []string{
		"never:path:" + picked,
		"never:pattern:*.typed",
		"never:pattern:!keep.typed",
		"ignore:" + filepath.Join(source, ".gitignore"),
		"ignore:" + filepath.Join(source, ".stignore"),
		"ignore:" + filepath.Join(source, ".syncterignore"),
		"ignore:" + filepath.Join(source, "sub", ".syncterignore"),
	} {
		if !strings.Contains(joined, want) {
			t.Errorf("snapshot excludes = %v, want %q", excludes, want)
		}
	}
	for _, forbidden := range []string{"*.log", "*.sttmp", "*.bak", "*.nested"} {
		if strings.Contains(joined, forbidden) {
			t.Errorf("snapshot excludes leak ignore content %q: %v", forbidden, excludes)
		}
	}
	effective, _ := res.Data["effective_excludes"].([]interface{})
	if len(effective) != len(excludes) {
		t.Errorf("effective_excludes = %v, snapshot excludes = %v", effective, excludes)
	}
}

func TestBackupExcludeRulesAllExcludedStopsWithSourceEmpty(t *testing.T) {
	_, open := setupSafetyRepo(t)
	source := sourceDir(t)
	writeBackupTestFile(t, filepath.Join(source, ".syncterignore"), "*\n")
	writeBackupTestFile(t, filepath.Join(source, "a.txt"), "a")
	writeBackupTestFile(t, filepath.Join(source, "sub", "b.txt"), "b")
	res := runSafetyBackup(t, backupRequest{
		Sources:  []string{source},
		Password: "pw",
	})
	if res.Success || res.Code != "SOURCE_EMPTY" {
		t.Fatalf("backup = %+v, want SOURCE_EMPTY", res)
	}
	if res.Data["all_excluded"] != true || res.Data["skipped_count"] != float64(0) {
		t.Fatalf("data = %+v, want all_excluded true and skipped_count 0", res.Data)
	}
	if excludes, _ := latestBackupSnapshotExcludes(t, open(), res.Data["snapshot_id"]); len(excludes) != 0 {
		t.Fatalf("snapshot was saved: %v", excludes)
	}
}

func TestBackupExcludeRulesUnansweredFollowIncludesEverything(t *testing.T) {
	_, open := setupSafetyRepo(t)
	source := sourceDir(t)
	writeBackupTestFile(t, filepath.Join(source, ".gitignore"), "*.log\n")
	writeBackupTestFile(t, filepath.Join(source, "a.log"), "log")
	writeBackupTestFile(t, filepath.Join(source, "plain.txt"), "plain")
	res := runSafetyBackup(t, backupRequest{Sources: []string{source}, Password: "pw"})
	if !res.Success {
		t.Fatalf("backup = %+v", res)
	}
	excludes, files := latestBackupSnapshotExcludes(t, open(), res.Data["snapshot_id"])
	if len(excludes) != 0 {
		t.Errorf("unanswered follow must not apply .gitignore: excludes = %v", excludes)
	}
	if files < 3 { // .gitignore, a.log, plain.txt
		t.Errorf("files = %d, want .gitignore + a.log + plain.txt", files)
	}

	// Turning the answer on applies .gitignore; .gitignore itself remains an
	// ordinary backed-up file unless excluded.
	rawRules, _ := json.Marshal(ignore.Rules{Entries: []ignore.Entry{}, FollowGitignore: ignore.BoolPtr(true)})
	res = runSafetyBackup(t, backupRequest{
		Sources:      []string{source},
		Password:     "pw",
		ExcludeRules: rawRules,
	})
	if !res.Success {
		t.Fatalf("second backup = %+v", res)
	}
	excludes, files = latestBackupSnapshotExcludes(t, open(), res.Data["snapshot_id"])
	if !strings.Contains(strings.Join(excludes, "\n"), "ignore:"+filepath.Join(source, ".gitignore")) {
		t.Errorf("excludes = %v, want .gitignore descriptor", excludes)
	}
	if files != 2 { // .gitignore + plain.txt
		t.Errorf("files = %d, want 2 (a.log excluded)", files)
	}
}

func TestBackupExcludeRulesWarningsForMalformedIgnoreFile(t *testing.T) {
	_, open := setupSafetyRepo(t)
	source := sourceDir(t)
	writeBackupTestFile(t, filepath.Join(source, ".stignore"), "[bad\n*.tmp\n")
	writeBackupTestFile(t, filepath.Join(source, "keep.txt"), "keep")
	rawRules, _ := json.Marshal(ignore.Rules{Entries: []ignore.Entry{}, FollowStignore: ignore.BoolPtr(true)})
	res := runSafetyBackup(t, backupRequest{
		Sources:      []string{source},
		Password:     "pw",
		ExcludeRules: rawRules,
	})
	// An ignore-file problem is reported as structured data and
	// the version that was saved still counts as a success.
	if !res.Success || res.ExitCode != 0 || res.Code != "" {
		t.Fatalf("backup = %+v, want success", res)
	}
	if _, ok := res.Data["warnings"]; ok {
		t.Fatalf("ignore problem leaked into warnings: %v", res.Data["warnings"])
	}
	problems, _ := res.Data["ignore_problems"].([]interface{})
	if len(problems) != 1 {
		t.Fatalf("ignore_problems = %#v, want one invalid_line", res.Data["ignore_problems"])
	}
	problem, _ := problems[0].(map[string]interface{})
	if problem["kind"] != ignore.ProblemInvalidLine || problem["line"] != float64(1) || problem["file"] != filepath.Join(source, ".stignore") {
		t.Fatalf("problem = %#v, want invalid_line at .stignore line 1", problem)
	}
	if n := len(snapshotIDs(t, open())); n != 1 {
		t.Fatalf("snapshots saved = %d, want the version saved", n)
	}
}

func TestBackupIgnoreProblemsCappedWithExactCount(t *testing.T) {
	_, open := setupSafetyRepo(t)
	source := sourceDir(t)
	lines := make([]string, 0, 205)
	for i := 0; i < 205; i++ {
		lines = append(lines, "[bad")
	}
	writeBackupTestFile(t, filepath.Join(source, ".stignore"), strings.Join(lines, "\n")+"\n")
	writeBackupTestFile(t, filepath.Join(source, "keep.txt"), "keep")
	rawRules, _ := json.Marshal(ignore.Rules{Entries: []ignore.Entry{}, FollowStignore: ignore.BoolPtr(true)})
	res := runSafetyBackup(t, backupRequest{
		Sources:      []string{source},
		Password:     "pw",
		ExcludeRules: rawRules,
	})
	if !res.Success || res.ExitCode != 0 || res.Code != "" {
		t.Fatalf("backup = %+v, want success", res)
	}
	problems, _ := res.Data["ignore_problems"].([]interface{})
	if len(problems) != 200 {
		t.Fatalf("ignore_problems = %d, want 200", len(problems))
	}
	if got := res.Data["ignore_problems_count"]; got != float64(205) {
		t.Fatalf("ignore_problems_count = %#v, want 205", got)
	}
	if n := len(snapshotIDs(t, open())); n != 1 {
		t.Fatalf("snapshots saved = %d, want the version saved", n)
	}
}

func TestBackupExcludeRulesOtherWarningsUnchanged(t *testing.T) {
	_, open := setupSafetyRepo(t)
	source := sourceDir(t)
	writeBackupTestFile(t, filepath.Join(source, "keep.txt"), "keep")
	rawRules, _ := json.Marshal(ignore.Rules{Entries: []ignore.Entry{{Kind: ignore.KindPattern, Value: "[bad"}}})
	res := runSafetyBackup(t, backupRequest{
		Sources:      []string{source},
		Password:     "pw",
		ExcludeRules: rawRules,
	})
	// A typed pattern that cannot be parsed keeps today's warning behaviour:
	// the version is saved but the run reports incomplete source data.
	if res.Success || res.ExitCode != 3 || res.Code != "INCOMPLETE_SOURCE_DATA" {
		t.Fatalf("backup = %+v, want saved with warnings (exit 3)", res)
	}
	warnings, _ := res.Data["warnings"].([]interface{})
	joined := ""
	for _, warning := range warnings {
		if text, ok := warning.(string); ok {
			joined += text + "\n"
		}
	}
	if !strings.Contains(joined, "[bad") {
		t.Fatalf("warnings = %v, want the invalid pattern", res.Data["warnings"])
	}
	if _, ok := res.Data["ignore_problems"]; ok {
		t.Fatalf("typed pattern warning became an ignore problem: %v", res.Data["ignore_problems"])
	}
	if n := len(snapshotIDs(t, open())); n != 1 {
		t.Fatalf("snapshots saved = %d, want the version saved", n)
	}
}

func TestBackupExcludeRulesSkippedAndProblemsKeepBothLists(t *testing.T) {
	skipPermissionTest(t)
	_, open := setupSafetyRepo(t)
	source := sourceDir(t)
	writeBackupTestFile(t, filepath.Join(source, ".stignore"), "[bad\n*.tmp\n")
	writeBackupTestFile(t, filepath.Join(source, "keep.txt"), "keep")
	private := filepath.Join(source, "private")
	writeBackupTestFile(t, filepath.Join(private, "secret.txt"), "secret")
	chmodCleanup(t, private, 0)
	rawRules, _ := json.Marshal(ignore.Rules{Entries: []ignore.Entry{}, FollowStignore: ignore.BoolPtr(true)})
	res := runSafetyBackup(t, backupRequest{
		Sources:      []string{source},
		Password:     "pw",
		ExcludeRules: rawRules,
	})
	if !res.Success || res.ExitCode != 3 || res.Code != "INCOMPLETE_SOURCE_DATA" {
		t.Fatalf("backup = %+v, want success with exit 3 (skipped files)", res)
	}
	if _, ok := res.Data["warnings"]; ok {
		t.Fatalf("ignore problem leaked into warnings: %v", res.Data["warnings"])
	}
	problems, _ := res.Data["ignore_problems"].([]interface{})
	if len(problems) != 1 {
		t.Fatalf("ignore_problems = %#v, want one invalid_line", res.Data["ignore_problems"])
	}
	problem, _ := problems[0].(map[string]interface{})
	if problem["kind"] != ignore.ProblemInvalidLine || problem["line"] != float64(1) {
		t.Fatalf("problem = %#v, want invalid_line line 1", problem)
	}
	if got := res.Data["skipped_count"]; got != float64(1) {
		t.Fatalf("skipped_count = %#v, want 1", got)
	}
	skipped, _ := res.Data["skipped"].([]interface{})
	if len(skipped) != 1 {
		t.Fatalf("skipped = %#v, want one entry", res.Data["skipped"])
	}
	if n := len(snapshotIDs(t, open())); n != 1 {
		t.Fatalf("snapshots saved = %d, want the version saved", n)
	}
}
