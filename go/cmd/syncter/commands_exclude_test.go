package main

import (
	"database/sql"
	"encoding/json"
	"io"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
	"time"

	"charm.land/lipgloss/v2"
	"github.com/SyncterOrg/Syncter/go/internal/ignore"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	"github.com/charmbracelet/colorprofile"
	"github.com/spf13/cobra"
)

func TestRepoEditAndShowExcludeRules(t *testing.T) {
	_, path := newSandboxDB(t)
	raw, err := sql.Open("sqlite3", path)
	if err != nil {
		t.Fatalf("open: %v", err)
	}
	if _, err := raw.Exec(
		`INSERT INTO repositories (id, name, path, password, remote_name, type)
		 VALUES (?, ?, ?, ?, ?, ?)`,
		"repo-1", "alpha", "/srv/alpha", "", "local", "local"); err != nil {
		raw.Close()
		t.Fatalf("insert repository: %v", err)
	}
	raw.Close()

	excludedDir := t.TempDir()
	if out, err := runCLI(t, "repo", "edit", "alpha",
		"--exclude-pattern", "*.tmp",
		"--exclude-path", excludedDir,
		"--follow-gitignore", "follow",
		"--follow-stignore", "skip",
		"--json"); err != nil {
		t.Fatalf("repo edit: %v (out %q)", err, out)
	}
	st, err := store.Open(path)
	if err != nil {
		t.Fatal(err)
	}
	repo, err := st.Repository("alpha")
	st.Close()
	if err != nil {
		t.Fatal(err)
	}
	rules := ignore.ParseRules(repo.ExcludeJSON)
	if len(rules.Entries) != 2 ||
		rules.Entries[0].Kind != ignore.KindPath ||
		rules.Entries[0].Value != filepath.ToSlash(filepath.Clean(excludedDir)) ||
		rules.Entries[1].Kind != ignore.KindPattern ||
		rules.Entries[1].Value != "*.tmp" {
		t.Fatalf("entries = %+v", rules.Entries)
	}
	if rules.FollowGitignore == nil || !*rules.FollowGitignore ||
		rules.FollowStignore == nil || *rules.FollowStignore {
		t.Fatalf("follow answers = %v/%v, want true/false", rules.FollowGitignore, rules.FollowStignore)
	}

	out, err := runCLI(t, "repo", "show", "alpha")
	if err != nil {
		t.Fatalf("repo show: %v", err)
	}
	// The stored list keeps slash form on every platform,
	// and the human output prints the stored value.
	for _, want := range []string{"Never back up", filepath.ToSlash(filepath.Clean(excludedDir)), "*.tmp", "Follow .gitignore", "yes", "Follow .stignore", "no"} {
		if !strings.Contains(out, want) {
			t.Errorf("repo show output = %q, want %q", out, want)
		}
	}
	out, err = runCLI(t, "repo", "show", "alpha", "--json")
	if err != nil {
		t.Fatalf("repo show --json: %v", err)
	}
	var shown store.Repository
	if err := json.Unmarshal([]byte(out), &shown); err != nil {
		t.Fatalf("show json: %v (%q)", err, out)
	}
	if !strings.Contains(string(shown.ExcludeJSON), "*.tmp") {
		t.Errorf("excludeRules = %s, want *.tmp", shown.ExcludeJSON)
	}

	// Unspecified flags preserve saved rules; new entries append.
	if out, err := runCLI(t, "repo", "edit", "alpha", "--exclude-pattern", "build/**"); err != nil {
		t.Fatalf("repo edit preserve: %v (out %q)", err, out)
	}
	st, _ = store.Open(path)
	repo, _ = st.Repository("alpha")
	st.Close()
	rules = ignore.ParseRules(repo.ExcludeJSON)
	if len(rules.Entries) != 3 || rules.Entries[2].Value != "build/**" ||
		rules.FollowGitignore == nil || !*rules.FollowGitignore {
		t.Fatalf("after preserve edit entries = %+v follow = %v", rules.Entries, rules.FollowGitignore)
	}

	// Clear resets entries and both answers before applying other flags.
	if out, err := runCLI(t, "repo", "edit", "alpha", "--clear-excludes", "--follow-gitignore", "skip"); err != nil {
		t.Fatalf("repo edit clear: %v (out %q)", err, out)
	}
	st, _ = store.Open(path)
	repo, _ = st.Repository("alpha")
	st.Close()
	rules = ignore.ParseRules(repo.ExcludeJSON)
	if len(rules.Entries) != 0 || rules.FollowGitignore == nil || *rules.FollowGitignore ||
		rules.FollowStignore != nil {
		t.Fatalf("after clear rules = %+v", rules)
	}
	if _, err := runCLI(t, "repo", "edit", "alpha", "--follow-gitignore", "maybe"); err == nil ||
		!strings.Contains(err.Error(), "follow") {
		t.Fatalf("bad follow flag error = %v, want follow/skip error", err)
	}
}

func TestPairAddEditExcludeRules(t *testing.T) {
	_, path := newSandboxDB(t)
	raw, err := sql.Open("sqlite3", path)
	if err != nil {
		t.Fatalf("open: %v", err)
	}
	if _, err := raw.Exec(
		`INSERT INTO repositories (id, name, path, password, remote_name, type)
		 VALUES (?, ?, ?, ?, ?, ?)`,
		"repo-1", "alpha", "/srv/alpha", "", "local", "local"); err != nil {
		raw.Close()
		t.Fatalf("insert repository: %v", err)
	}
	if _, err := raw.Exec(
		`INSERT INTO connections
			(id, provider, display_name, rclone_config, created_at, updated_at)
		 VALUES (?, ?, ?, ?, ?, ?)`,
		"conn-1", "google", "Google", `{"token":"SECRET"}`, int64(1), int64(1)); err != nil {
		raw.Close()
		t.Fatalf("insert connection: %v", err)
	}
	raw.Close()
	srcDir := t.TempDir()
	excludedDir := t.TempDir()

	if out, err := runCLI(t, "pair", "add", "nightly",
		"--from", srcDir, "--to", "conn-1:backup",
		"--exclude-pattern", "*.tmp", "--exclude-path", excludedDir,
		"--follow-gitignore", "follow"); err != nil {
		t.Fatalf("pair add: %v (out %q)", err, out)
	}
	openPair := func() store.SyncPair {
		t.Helper()
		st, err := store.Open(path)
		if err != nil {
			t.Fatal(err)
		}
		defer st.Close()
		p, err := st.SyncPair("nightly")
		if err != nil {
			t.Fatal(err)
		}
		return p
	}
	p := openPair()
	rules := ignore.ParseRules(p.ExcludeJSON)
	if len(rules.Entries) != 2 ||
		rules.Entries[0].Value != filepath.ToSlash(filepath.Clean(excludedDir)) ||
		rules.Entries[1].Value != "*.tmp" || rules.FollowGitignore == nil || !*rules.FollowGitignore {
		t.Fatalf("pair add rules = %+v", rules)
	}
	out, err := runCLI(t, "pair", "show", "nightly")
	if err != nil {
		t.Fatalf("pair show: %v", err)
	}
	for _, want := range []string{"Never sync", "*.tmp", "Follow .gitignore", "yes", "Follow .stignore", "-"} {
		if !strings.Contains(out, want) {
			t.Errorf("pair show = %q, want %q", out, want)
		}
	}
	out, err = runCLI(t, "pair", "show", "nightly", "--json")
	if err != nil {
		t.Fatalf("pair show --json: %v", err)
	}
	if !strings.Contains(out, "excludeRules") || !strings.Contains(out, "*.tmp") {
		t.Errorf("pair show --json = %q, want excludeRules", out)
	}

	// Editing another field preserves saved rules.
	if out, err := runCLI(t, "pair", "edit", "nightly", "--interval", "60"); err != nil {
		t.Fatalf("pair edit: %v (out %q)", err, out)
	}
	p = openPair()
	rules = ignore.ParseRules(p.ExcludeJSON)
	if len(rules.Entries) != 2 || rules.FollowGitignore == nil || !*rules.FollowGitignore {
		t.Fatalf("pair edit lost rules: %+v", rules)
	}
	// Adding a pattern keeps existing rules and appends.
	if out, err := runCLI(t, "pair", "edit", "nightly", "--exclude-pattern", "build/**"); err != nil {
		t.Fatalf("pair edit add: %v (out %q)", err, out)
	}
	p = openPair()
	rules = ignore.ParseRules(p.ExcludeJSON)
	if len(rules.Entries) != 3 || rules.Entries[2].Value != "build/**" {
		t.Fatalf("pair edit append = %+v", rules.Entries)
	}
	// Clear resets entries and answers.
	if out, err := runCLI(t, "pair", "edit", "nightly", "--clear-excludes", "--follow-stignore", "skip"); err != nil {
		t.Fatalf("pair edit clear: %v (out %q)", err, out)
	}
	p = openPair()
	rules = ignore.ParseRules(p.ExcludeJSON)
	if len(rules.Entries) != 0 || rules.FollowGitignore != nil ||
		rules.FollowStignore == nil || *rules.FollowStignore {
		t.Fatalf("pair edit clear = %+v", rules)
	}
	out, err = runCLI(t, "pair", "list", "--json")
	if err != nil {
		t.Fatalf("pair list --json: %v", err)
	}
	if !strings.Contains(out, "excludeRules") {
		t.Errorf("pair list --json = %q, want excludeRules", out)
	}
	if _, err := runCLI(t, "pair", "edit", "nightly", "--follow-gitignore", "nope"); err == nil ||
		!strings.Contains(err.Error(), "follow") {
		t.Fatalf("bad pair follow flag error = %v", err)
	}
	// The rclone filter rules work beside the pair's own rules.
	if out, err := runCLI(t, "pair", "edit", "nightly", "--filter", "- .git/**"); err != nil {
		t.Fatalf("pair edit filter: %v (out %q)", err, out)
	}
	if got := string(openPair().Filters); got != `["- .git/**"]` {
		t.Errorf("filters = %s, want the rclone filter kept", got)
	}
}

func TestBackupAndEditHelpAndFlagValidation(t *testing.T) {
	_, _ = newSandboxDB(t)
	srcDir := t.TempDir()
	if _, err := runCLI(t, "backup", srcDir, "--follow-gitignore", "bogus"); err == nil ||
		!strings.Contains(err.Error(), "follow") {
		t.Fatalf("backup bad follow flag error = %v, want follow/skip error", err)
	}
	resetHelpFlags := func() {
		var walk func(*cobra.Command)
		walk = func(c *cobra.Command) {
			if fl := c.Flags().Lookup("help"); fl != nil {
				fl.Changed = false
				_ = fl.Value.Set("false")
			}
			for _, sub := range c.Commands() {
				walk(sub)
			}
		}
		walk(newRootCmd())
	}
	for _, args := range [][]string{
		{"backup", "--help"},
		{"repo", "edit", "--help"},
		{"pair", "add", "--help"},
		{"pair", "edit", "--help"},
	} {
		out, err := runCLI(t, args...)
		resetHelpFlags()
		if err != nil {
			t.Fatalf("%v: %v", args, err)
		}
		for _, flag := range []string{"--exclude-path", "--exclude-pattern", "--follow-gitignore", "--follow-stignore"} {
			if !strings.Contains(out, flag) {
				t.Errorf("%v help = %q, want %s", args, out, flag)
			}
		}
		if args[0] != "backup" {
			if !strings.Contains(out, "--clear-excludes") {
				t.Errorf("%v help = %q, want --clear-excludes", args, out)
			}
		}
		if args[0] == "backup" {
			for _, want := range []string{".syncterignore", "Saved Never back up rules always apply"} {
				if !strings.Contains(out, want) {
					t.Errorf("%v help = %q, want %q", args, out, want)
				}
			}
		}
	}
}

func runCLICapture(t *testing.T, args ...string) (string, string, error) {
	t.Helper()
	resetNewFlags()
	outR, outW, err := os.Pipe()
	if err != nil {
		t.Fatalf("stdout pipe: %v", err)
	}
	errR, errW, err := os.Pipe()
	if err != nil {
		t.Fatalf("stderr pipe: %v", err)
	}
	oldStdout, oldStderr, oldWriter := os.Stdout, os.Stderr, lipgloss.Writer
	os.Stdout, os.Stderr = outW, errW
	lipgloss.Writer = colorprofile.NewWriter(outW, os.Environ())
	outDone := make(chan string, 1)
	errDone := make(chan string, 1)
	go func() { b, _ := io.ReadAll(outR); outDone <- string(b) }()
	go func() { b, _ := io.ReadAll(errR); errDone <- string(b) }()
	root := newRootCmd()
	root.SetArgs(args)
	runErr := root.Execute()
	os.Stdout, os.Stderr, lipgloss.Writer = oldStdout, oldStderr, oldWriter
	outW.Close()
	errW.Close()
	stdout, stderr := <-outDone, <-errDone
	outR.Close()
	errR.Close()
	return stdout, stderr, runErr
}

// TestPairRunCLIPrintsSkippedWarningsAndExitsThree: `syncter pair run` with
// skipped files prints one warning line per file on stderr and exits 3, like
// `syncter backup`.
func TestPairRunCLIPrintsSkippedWarningsAndExitsThree(t *testing.T) {
	if runtime.GOOS == "windows" || os.Geteuid() == 0 {
		t.Skip("POSIX permissions are not available")
	}
	_, dbPath := newSandboxDB(t)
	srcDir := t.TempDir()
	dstDir := t.TempDir()
	if err := os.WriteFile(filepath.Join(srcDir, "keep.txt"), []byte("keep"), 0o600); err != nil {
		t.Fatal(err)
	}
	locked := filepath.Join(srcDir, "locked.txt")
	if err := os.WriteFile(locked, []byte("locked"), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.Chmod(locked, 0); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = os.Chmod(locked, 0o644) })

	sources, err := json.Marshal([]map[string]string{{"kind": "local", "localPath": srcDir}})
	if err != nil {
		t.Fatal(err)
	}
	destinations, err := json.Marshal([]map[string]string{{"kind": "local", "localPath": dstDir}})
	if err != nil {
		t.Fatal(err)
	}
	now := time.Now().UnixMilli()
	st, err := store.Open(dbPath)
	if err != nil {
		t.Fatal(err)
	}
	if err := st.SaveSyncPair(store.SyncPair{
		ID:             "pair-skippy",
		RepositoryID:   "repo-1",
		Name:           "skippy",
		Mode:           "copy",
		Enabled:        true,
		ScheduleType:   "manual",
		Status:         "idle",
		Sources:        sources,
		Destinations:   destinations,
		Filters:        json.RawMessage("[]"),
		EncryptionMode: "none",
		CreatedAt:      now,
		UpdatedAt:      now,
	}); err != nil {
		st.Close()
		t.Fatalf("SaveSyncPair: %v", err)
	}
	st.Close()

	stdout, stderr, err := runCLICapture(t, "pair", "run", "skippy")
	if code := exitCodeOf(err); code != 3 {
		t.Fatalf("exit = %d (err %v), want 3 (stdout %q stderr %q)", code, err, stdout, stderr)
	}
	if !strings.Contains(stderr, "warning: skipped ") || !strings.Contains(stderr, "locked.txt") ||
		!strings.Contains(stderr, "(permission)") {
		t.Fatalf("stderr = %q, want a warning line naming the skipped file", stderr)
	}
	if !strings.Contains(stdout, "synced skippy") {
		t.Fatalf("stdout = %q, want the synced line", stdout)
	}
	if _, err := os.Stat(filepath.Join(dstDir, "keep.txt")); err != nil {
		t.Fatalf("keep.txt not synced: %v", err)
	}
	if _, err := os.Stat(filepath.Join(dstDir, "locked.txt")); !os.IsNotExist(err) {
		t.Fatalf("locked.txt was copied to the destination: %v", err)
	}
}

// A pair that this device did not check when it was saved is stopped by its run.
func TestPairRunRefusesTheStorageOfABackup(t *testing.T) {
	_, dbPath := newSandboxDB(t)
	srcDir, repoDir := t.TempDir(), t.TempDir()
	if err := os.WriteFile(filepath.Join(srcDir, "a.txt"), []byte("a"), 0o600); err != nil {
		t.Fatal(err)
	}
	st, err := store.Open(dbPath)
	if err != nil {
		t.Fatal(err)
	}
	defer st.Close()
	if err := st.UpsertRepository(store.Repository{ID: "repo-near", Name: "Near", Path: repoDir, Type: "local"}); err != nil {
		t.Fatal(err)
	}
	side := func(dir string) json.RawMessage {
		raw, _ := json.Marshal([]map[string]string{{"kind": "local", "localPath": dir}})
		return raw
	}
	now := time.Now().UnixMilli()
	if err := st.SaveSyncPair(store.SyncPair{
		ID: "pair-risky", RepositoryID: "repo-near", Name: "risky", Mode: "mirror", Enabled: true,
		ScheduleType: "manual", Status: "idle", Sources: side(srcDir), Destinations: side(filepath.Join(repoDir, "data")),
		Filters: json.RawMessage("[]"), EncryptionMode: "none", TrashEnabled: true, TrashPath: "_trash", CreatedAt: now, UpdatedAt: now,
	}); err != nil {
		t.Fatal(err)
	}
	out, _, err := runCLICapture(t, "pair", "run", "risky")
	if exitCodeOf(err) != 1 || !strings.Contains(out, "risky: failed") ||
		!strings.Contains(out, "a sync there can destroy the backup") {
		t.Fatalf("exit %d (%v), out %q", exitCodeOf(err), err, out)
	}
	if left, err := os.ReadDir(repoDir); err != nil || len(left) != 0 {
		t.Fatalf("the backup's storage holds %v, %v", left, err)
	}
}

func TestBackupCLIPrintsIgnoreProblemsAsWarningsAndExitsZero(t *testing.T) {
	_, _ = newSandboxDB(t)
	repoDir := filepath.Join(t.TempDir(), "repo")
	srcDir := t.TempDir()
	for rel, content := range map[string]string{
		".stignore": "[bad\n*.tmp\n",
		"keep.txt":  "keep",
	} {
		if err := os.WriteFile(filepath.Join(srcDir, rel), []byte(content), 0o600); err != nil {
			t.Fatal(err)
		}
	}
	if out, err := runCLI(t, "vault", "init"); err != nil {
		t.Fatalf("vault init: %v (out %q)", err, out)
	}
	if out, err := runCLI(t, "repo", "add", "--name", "r", "--path", repoDir, "--init"); err != nil {
		t.Fatalf("repo add: %v (out %q)", err, out)
	}
	for _, jsonFlag := range []bool{false, true} {
		args := []string{"backup", srcDir, "--follow-stignore", "follow"}
		if jsonFlag {
			args = append(args, "--json")
		}
		stdout, stderr, err := runCLICapture(t, args...)
		if err != nil {
			t.Fatalf("backup json=%v err = %v (stdout %q stderr %q)", jsonFlag, err, stdout, stderr)
		}
		if err != nil {
			t.Fatalf("backup json=%v err = %v (exit %d stdout %q stderr %q)", jsonFlag, err, exitCodeOf(err), stdout, stderr)
		}
		if !strings.Contains(stderr, "warning: ignore file ") || !strings.Contains(stderr, ".stignore") || !strings.Contains(stderr, "line 1") {
			t.Fatalf("stderr = %q, want warning line naming .stignore line 1", stderr)
		}
		if jsonFlag {
			var data map[string]interface{}
			if err := json.Unmarshal([]byte(stdout), &data); err != nil {
				t.Fatalf("backup json: %v (%q)", err, stdout)
			}
			problems, _ := data["ignore_problems"].([]interface{})
			if len(problems) != 1 {
				t.Fatalf("ignore_problems = %#v, want one", data["ignore_problems"])
			}
		} else if !strings.Contains(stdout, "snapshot ") {
			t.Fatalf("stdout = %q, want saved snapshot line", stdout)
		}
	}
}

func TestBackupCLISkippedAndProblemsExitsThreeWithBothLists(t *testing.T) {
	if runtime.GOOS == "windows" || os.Geteuid() == 0 {
		t.Skip("POSIX permissions are not available")
	}
	_, _ = newSandboxDB(t)
	repoDir := filepath.Join(t.TempDir(), "repo")
	srcDir := t.TempDir()
	if err := os.WriteFile(filepath.Join(srcDir, ".stignore"), []byte("[bad\n*.tmp\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(srcDir, "keep.txt"), []byte("keep"), 0o600); err != nil {
		t.Fatal(err)
	}
	private := filepath.Join(srcDir, "private")
	if err := os.MkdirAll(private, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(private, "secret.txt"), []byte("secret"), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.Chmod(private, 0); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = os.Chmod(private, 0o755) })
	if out, err := runCLI(t, "vault", "init"); err != nil {
		t.Fatalf("vault init: %v (out %q)", err, out)
	}
	if out, err := runCLI(t, "repo", "add", "--name", "r", "--path", repoDir, "--init"); err != nil {
		t.Fatalf("repo add: %v (out %q)", err, out)
	}
	stdout, stderr, err := runCLICapture(t, "backup", srcDir, "--follow-stignore", "follow", "--json")
	if code := exitCodeOf(err); code != 3 {
		t.Fatalf("exit = %d (err %v), want 3 (stdout %q stderr %q)", code, err, stdout, stderr)
	}
	if !strings.Contains(stderr, "warning: ignore file ") {
		t.Fatalf("stderr = %q, want ignore problem warning line", stderr)
	}
	var data map[string]interface{}
	if err := json.Unmarshal([]byte(stdout), &data); err != nil {
		t.Fatalf("backup json: %v (%q)", err, stdout)
	}
	if problems, _ := data["ignore_problems"].([]interface{}); len(problems) != 1 {
		t.Fatalf("ignore_problems = %#v, want one", data["ignore_problems"])
	}
	if got := data["skipped_count"]; got != float64(1) {
		t.Fatalf("skipped_count = %#v, want 1", got)
	}
	if skipped, _ := data["skipped"].([]interface{}); len(skipped) != 1 {
		t.Fatalf("skipped = %#v, want one entry", data["skipped"])
	}
}

func TestBackupCLIAppliesSavedAndFlagExcludeRules(t *testing.T) {
	_, _ = newSandboxDB(t)
	repoDir := filepath.Join(t.TempDir(), "repo")
	srcDir := t.TempDir()
	for rel, content := range map[string]string{
		".gitignore": "*.log\n",
		"a.log":      "log",
		"b.tmp":      "tmp",
		"c.txt":      "txt",
	} {
		full := filepath.Join(srcDir, filepath.FromSlash(rel))
		if err := os.WriteFile(full, []byte(content), 0o600); err != nil {
			t.Fatal(err)
		}
	}
	if out, err := runCLI(t, "vault", "init"); err != nil {
		t.Fatalf("vault init: %v (out %q)", err, out)
	}
	if out, err := runCLI(t, "repo", "add", "--name", "r", "--path", repoDir, "--init"); err != nil {
		t.Fatalf("repo add: %v (out %q)", err, out)
	}
	if out, err := runCLI(t, "repo", "edit", "r", "--exclude-pattern", "*.bak", "--follow-gitignore", "follow"); err != nil {
		t.Fatalf("repo edit: %v (out %q)", err, out)
	}
	out, err := runCLI(t, "backup", srcDir, "--dry-run", "--json", "--exclude-pattern", "*.tmp")
	if err != nil {
		t.Fatalf("backup --dry-run: %v (out %q)", err, out)
	}
	var data map[string]interface{}
	if err := json.Unmarshal([]byte(out), &data); err != nil {
		t.Fatalf("backup json: %v (%q)", err, out)
	}
	raw, _ := json.Marshal(data["effective_excludes"])
	joined := string(raw)
	// The descriptor carries a native path; the JSON escapes its
	// backslashes, so the expectation is encoded the same way.
	ignoreDescriptor, _ := json.Marshal("ignore:" + filepath.Join(srcDir, ".gitignore"))
	for _, want := range []string{
		"never:pattern:*.bak",
		"never:pattern:*.tmp",
		string(ignoreDescriptor),
	} {
		if !strings.Contains(joined, want) {
			t.Errorf("effective_excludes = %s, want %q", joined, want)
		}
	}
}
