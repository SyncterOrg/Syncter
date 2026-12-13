package main

import (
	"database/sql"
	"encoding/json"
	"io"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"charm.land/lipgloss/v2"
	"github.com/SyncterOrg/Syncter/go/internal/instance"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	"github.com/charmbracelet/colorprofile"
)

// newSandboxDB builds a schema-11 database in a fresh SYNCTER_DATA_DIR and
// returns the directory and the database path.
func newSandboxDB(t *testing.T) (dir, path string) {
	t.Helper()
	dir = t.TempDir()
	t.Setenv("SYNCTER_DATA_DIR", dir)
	path = filepath.Join(dir, "syncter.sqlite")

	db, err := sql.Open("sqlite3", path)
	if err != nil {
		t.Fatalf("open: %v", err)
	}
	schema, err := os.ReadFile(filepath.Join("..", "..", "internal", "store", "testdata", "schema.sql"))
	if err != nil {
		db.Close()
		t.Fatalf("read schema: %v", err)
	}
	for _, stmt := range strings.Split(string(schema), ";") {
		stmt = strings.TrimSpace(stmt)
		if stmt == "" {
			continue
		}
		if _, err := db.Exec(stmt); err != nil {
			db.Close()
			t.Fatalf("exec schema statement %q: %v", stmt, err)
		}
	}
	if _, err := db.Exec(`PRAGMA user_version = 11`); err != nil {
		db.Close()
		t.Fatalf("set user_version: %v", err)
	}
	if err := db.Close(); err != nil {
		t.Fatalf("close: %v", err)
	}
	return dir, path
}

// resetNewFlags zeroes every flag the new commands register. The globals
// persist between runs of newRootCmd in one test process.
func resetNewFlags() {
	jsonFlag = false
	dataDirFlag = ""
	repoFlag = ""
	vaultPasswordFile = ""
	callListFlag = false

	forgetKeepLast = 0
	forgetKeepHourly = 0
	forgetKeepDaily = 0
	forgetKeepWeekly = 0
	forgetKeepMonthly = 0
	forgetKeepYearly = 0
	forgetGroupBy = "host,path"
	forgetDryRun = false
	forgetYes = false

	pruneMaxUnused = ""
	pruneDryRun = false
	pruneRepackUncomp = false

	checkReadData = false

	unlockRemoveAll = false
	unlockYes = false

	dumpOut = ""
	dumpForce = false

	keyUser = ""
	keyHost = ""
	keyYes = false

	repairReadAllPacks = false
	repairYes = false
	repairForget = false
	repairDryRun = false

	pairLimit = 10

	repoAddName = ""
	repoAddPath = ""
	repoAddType = "local"
	repoAddRemote = ""
	repoAddConfig = ""
	repoAddInit = false
	repoAddExisting = false
	repoRemoveYes = false
	repoRemoveForgetKey = false

	installDir = ""
	installForce = false
}

// captureStdout runs fn with os.Stdout swapped for a pipe and returns what
// it wrote. lipgloss writes through its own package-level Writer, captured
// at init, so that is swapped too.
func captureStdout(t *testing.T, fn func() error) (string, error) {
	t.Helper()
	r, w, err := os.Pipe()
	if err != nil {
		t.Fatalf("pipe: %v", err)
	}
	oldStdout := os.Stdout
	oldWriter := lipgloss.Writer
	os.Stdout = w
	lipgloss.Writer = colorprofile.NewWriter(w, os.Environ())
	done := make(chan string, 1)
	go func() {
		out, _ := io.ReadAll(r)
		done <- string(out)
	}()
	runErr := fn()
	os.Stdout = oldStdout
	lipgloss.Writer = oldWriter
	w.Close()
	out := <-done
	r.Close()
	return out, runErr
}

// runCLI executes the root command with args in a clean flag state and
// captures stdout.
func runCLI(t *testing.T, args ...string) (string, error) {
	t.Helper()
	resetNewFlags()
	return captureStdout(t, func() error {
		root := newRootCmd()
		root.SetArgs(args)
		return root.Execute()
	})
}

func TestPrefsCommands(t *testing.T) {
	newSandboxDB(t)

	if out, err := runCLI(t, "prefs", "set", "theme", "dark"); err != nil {
		t.Fatalf("prefs set: %v (out %q)", err, out)
	}
	out, err := runCLI(t, "prefs", "get", "theme")
	if err != nil {
		t.Fatalf("prefs get: %v", err)
	}
	if got := strings.TrimSpace(out); got != "dark" {
		t.Errorf("prefs get output = %q, want dark", got)
	}

	out, err = runCLI(t, "prefs", "list")
	if err != nil {
		t.Fatalf("prefs list: %v", err)
	}
	if !strings.Contains(out, "theme") || !strings.Contains(out, "dark") {
		t.Errorf("prefs list output = %q, want theme and dark", out)
	}

	if out, err := runCLI(t, "prefs", "unset", "theme"); err != nil {
		t.Fatalf("prefs unset: %v (out %q)", err, out)
	}
	if _, err := runCLI(t, "prefs", "get", "theme"); err == nil {
		t.Fatal("prefs get after unset succeeded, want an error")
	}

	// A running app no longer blocks writes: it reloads what the CLI wrote.
	dir := os.Getenv("SYNCTER_DATA_DIR")
	release, err := instance.Acquire(dir)
	if err != nil {
		t.Fatalf("Acquire: %v", err)
	}
	t.Cleanup(release)
	if out, err := runCLI(t, "prefs", "set", "theme", "light"); err != nil {
		t.Fatalf("prefs set with the app lock held: %v (out %q)", err, out)
	}
}

func TestRepoRemove(t *testing.T) {
	_, path := newSandboxDB(t)

	st, err := store.Open(path)
	if err != nil {
		t.Fatalf("Open: %v", err)
	}
	for _, r := range []store.Repository{
		{ID: "repo-alpha-id", Name: "alpha", Path: "/srv/alpha", Type: "local"},
		{ID: "repo-beta-id", Name: "beta", Path: "/srv/beta", Type: "local"},
	} {
		if err := st.UpsertRepository(r); err != nil {
			t.Fatalf("UpsertRepository(%q): %v", r.Name, err)
		}
	}
	if err := st.SetPreference("selected_repository_id", "repo-alpha-id"); err != nil {
		t.Fatalf("SetPreference: %v", err)
	}
	if err := st.Close(); err != nil {
		t.Fatalf("close: %v", err)
	}

	// Without --yes nothing changes.
	if _, err := runCLI(t, "repo", "remove", "alpha"); err == nil {
		t.Fatal("repo remove without --yes succeeded, want an error")
	} else if !strings.Contains(err.Error(), "--yes") {
		t.Errorf("error = %q, want it to mention --yes", err)
	}
	assertRepoState(t, path, "alpha", true, "repo-alpha-id")

	// With --yes the row is gone and the selection moves on.
	if out, err := runCLI(t, "repo", "remove", "alpha", "--yes"); err != nil {
		t.Fatalf("repo remove: %v (out %q)", err, out)
	}
	assertRepoState(t, path, "alpha", false, "repo-beta-id")
}

// assertRepoState checks whether a repository row exists and what
// selected_repository_id points at.
func assertRepoState(t *testing.T, path, name string, wantExists bool, wantSelected string) {
	t.Helper()
	st, err := store.Open(path)
	if err != nil {
		t.Fatalf("Open: %v", err)
	}
	defer st.Close()
	_, err = st.Repository(name)
	if wantExists && err != nil {
		t.Fatalf("Repository(%q): %v", name, err)
	}
	if !wantExists && err == nil {
		t.Fatalf("Repository(%q) still exists, want it deleted", name)
	}
	selected, err := st.Preference("selected_repository_id")
	if err != nil {
		t.Fatalf("Preference(selected_repository_id): %v", err)
	}
	if selected != wantSelected {
		t.Errorf("selected_repository_id = %q, want %q", selected, wantSelected)
	}
}

func TestPrintDataSortedKeys(t *testing.T) {
	resetNewFlags()
	out, err := captureStdout(t, func() error {
		return printData(json.RawMessage(`{"b":1,"a":"x","c":{"n":1}}`))
	})
	if err != nil {
		t.Fatalf("printData: %v", err)
	}
	lines := strings.Split(strings.TrimSpace(out), "\n")
	if len(lines) != 3 {
		t.Fatalf("output = %q, want 3 lines", out)
	}
	var keys []string
	for _, line := range lines {
		fields := strings.Fields(line)
		if len(fields) < 2 {
			t.Fatalf("line %q is not a key/value pair", line)
		}
		keys = append(keys, fields[0])
	}
	if keys[0] != "a" || keys[1] != "b" || keys[2] != "c" {
		t.Errorf("key order = %v, want a, b, c", keys)
	}
	if !strings.Contains(lines[0], "x") {
		t.Errorf("line for a = %q, want the value x", lines[0])
	}
	if !strings.Contains(lines[2], `{"n":1}`) {
		t.Errorf("line for c = %q, want compact JSON {\"n\":1}", lines[2])
	}
}

func TestInstall(t *testing.T) {
	dir := t.TempDir()

	if out, err := runCLI(t, "install", "--dir", dir); err != nil {
		t.Fatalf("install: %v (out %q)", err, out)
	} else if !strings.Contains(out, "linked") {
		t.Errorf("install output = %q, want it to mention linked", out)
	}

	exe, err := os.Executable()
	if err != nil {
		t.Fatalf("Executable: %v", err)
	}
	resolved, err := filepath.EvalSymlinks(exe)
	if err != nil {
		t.Fatalf("EvalSymlinks: %v", err)
	}
	target := filepath.Join(dir, "syncter")
	link, err := os.Readlink(target)
	if err != nil {
		t.Fatalf("Readlink: %v", err)
	}
	if link != resolved {
		t.Errorf("link = %q, want %q", link, resolved)
	}

	// A second run reports it is already installed.
	out, err := runCLI(t, "install", "--dir", dir)
	if err != nil {
		t.Fatalf("second install: %v (out %q)", err, out)
	}
	if !strings.Contains(out, "already installed") {
		t.Errorf("second install output = %q, want already installed", out)
	}

	// A regular file at the target is refused without --force.
	other := t.TempDir()
	otherTarget := filepath.Join(other, "syncter")
	if err := os.WriteFile(otherTarget, []byte("not a link"), 0o644); err != nil {
		t.Fatalf("WriteFile: %v", err)
	}
	if _, err := runCLI(t, "install", "--dir", other); err == nil {
		t.Fatal("install over a regular file succeeded, want an error")
	} else if !strings.Contains(err.Error(), "--force") {
		t.Errorf("error = %q, want it to mention --force", err)
	}
	if fi, err := os.Lstat(otherTarget); err != nil {
		t.Fatalf("Lstat: %v", err)
	} else if fi.Mode()&os.ModeSymlink != 0 {
		t.Error("regular file was replaced without --force")
	}

	// --force replaces it.
	if out, err := runCLI(t, "install", "--dir", other, "--force"); err != nil {
		t.Fatalf("install --force: %v (out %q)", err, out)
	}
	if link, err := os.Readlink(otherTarget); err != nil {
		t.Fatalf("Readlink: %v", err)
	} else if link != resolved {
		t.Errorf("link = %q, want %q", link, resolved)
	}
}

func TestJobsCancelAndResume(t *testing.T) {
	_, path := newSandboxDB(t)
	st, err := store.Open(path)
	if err != nil {
		t.Fatalf("store.Open: %v", err)
	}
	id, err := st.InsertSyncJob("repo-1", "backup", "scheduled")
	st.Close()
	if err != nil {
		t.Fatalf("InsertSyncJob: %v", err)
	}
	status := func() string {
		t.Helper()
		st, err := store.Open(path)
		if err != nil {
			t.Fatalf("store.Open: %v", err)
		}
		defer st.Close()
		s, err := st.SyncJobStatus(id)
		if err != nil {
			t.Fatalf("SyncJobStatus: %v", err)
		}
		return s
	}

	if out, err := runCLI(t, "jobs", "cancel", id[:8]); err != nil {
		t.Fatalf("jobs cancel: %v (out %q)", err, out)
	}
	if got := status(); got != "paused" {
		t.Errorf("after cancel status = %q, want paused", got)
	}
	if _, err := runCLI(t, "jobs", "cancel", id[:8]); err == nil {
		t.Error("cancelling a paused job succeeded, want an error")
	}
	if out, err := runCLI(t, "jobs", "resume", id); err != nil {
		t.Fatalf("jobs resume: %v (out %q)", err, out)
	}
	if got := status(); got != "queued" {
		t.Errorf("after resume status = %q, want queued", got)
	}
	out, err := runCLI(t, "jobs", "list")
	if err != nil || !strings.Contains(out, id[:8]) || !strings.Contains(out, "queued") {
		t.Errorf("jobs list = %q, %v; want the queued job", out, err)
	}
	if _, err := runCLI(t, "jobs", "resume", "nope"); err == nil {
		t.Error("resuming an unknown job succeeded, want an error")
	}
}
