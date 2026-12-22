package main

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"reflect"
	"runtime"
	"strings"
	"testing"
	"time"

	"charm.land/lipgloss/v2"
	"github.com/SyncterOrg/Syncter/go/internal/instance"
	"github.com/SyncterOrg/Syncter/go/internal/opcancel"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	"github.com/charmbracelet/colorprofile"
	"github.com/rclone/rclone/lib/atexit"
	"github.com/spf13/cobra"
	"github.com/spf13/pflag"
)

func TestCancelOnInterruptCancelsEngineOperation(t *testing.T) {
	if runtime.GOOS == "windows" {
		t.Skip("os.Interrupt cannot be delivered to the own process on Windows; " +
			"the CLI's Ctrl-C handling is covered by the POSIX-only signal test")
	}
	ctx, release := opcancel.Start(context.Background(), opcancel.Unlock)
	defer release()
	stop := cancelOnInterrupt()
	defer stop()
	proc, err := os.FindProcess(os.Getpid())
	if err != nil {
		t.Fatalf("FindProcess: %v", err)
	}
	if err := proc.Signal(os.Interrupt); err != nil {
		t.Fatalf("Signal: %v", err)
	}
	select {
	case <-ctx.Done():
	case <-time.After(2 * time.Second):
		t.Fatal("Ctrl-C did not cancel the running engine operation")
	}
}

// TestSigINTAfterFolderSyncKeepsSyncterCancel runs a real folder sync in this
// process first. rclone's lib/atexit registers a SIGINT/SIGTERM handler with
// its first operation and would leave the process with os.Exit(130) on the
// first signal, so the first Ctrl-C must reach Syncter's own graceful cancel
// instead of killing the process.
func TestSigINTAfterFolderSyncKeepsSyncterCancel(t *testing.T) {
	if runtime.GOOS == "windows" {
		t.Skip("POSIX signals are not available")
	}
	_, dbPath := newSandboxDB(t)
	srcDir := t.TempDir()
	dstDir := t.TempDir()
	if err := os.WriteFile(filepath.Join(srcDir, "keep.txt"), []byte("keep"), 0o600); err != nil {
		t.Fatal(err)
	}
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
		ID:             "pair-sigint",
		RepositoryID:   "repo-1",
		Name:           "sigint-sync",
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

	if _, _, err := runCLICapture(t, "pair", "run", "sigint-sync"); err != nil {
		t.Fatalf("pair run: %v", err)
	}
	if _, err := os.Stat(filepath.Join(dstDir, "keep.txt")); err != nil {
		t.Fatalf("folder sync did not copy the file: %v", err)
	}
	// rclone registers an at-exit function from inside its operations, and
	// that registration installs its own signal handler. Register one here
	// too, so the check does not depend on which copy path a given platform
	// takes for a local-to-local sync.
	atexit.Register(func() {})

	ctx, release := opcancel.Start(context.Background(), opcancel.Unlock)
	defer release()
	stop := cancelOnInterrupt()
	defer stop()
	proc, err := os.FindProcess(os.Getpid())
	if err != nil {
		t.Fatalf("FindProcess: %v", err)
	}
	if err := proc.Signal(os.Interrupt); err != nil {
		t.Fatalf("Signal: %v", err)
	}
	select {
	case <-ctx.Done():
	case <-time.After(3 * time.Second):
		t.Fatal("Ctrl-C after a folder sync did not cancel the engine operation")
	}
}

// newSandboxDB builds a current-schema database in a fresh SYNCTER_DATA_DIR and
// returns the directory and the database path.
func newSandboxDB(t *testing.T) (dir, path string) {
	t.Helper()
	dir = t.TempDir()
	t.Setenv("SYNCTER_DATA_DIR", dir)
	t.Cleanup(resetNewFlags)
	path = filepath.Join(dir, "syncter.sqlite")
	if err := store.Create(path, ""); err != nil {
		t.Fatalf("create: %v", err)
	}
	return dir, path
}

// resetNewFlags puts every flag back to its default. The flag variables persist
// between runs of newRootCmd in one test process.
func resetNewFlags() {
	var reset func(c *cobra.Command)
	reset = func(c *cobra.Command) {
		// cobra keeps the context of a command's first run.
		var none context.Context
		c.SetContext(none)
		for _, set := range []*pflag.FlagSet{c.Flags(), c.PersistentFlags()} {
			set.VisitAll(func(f *pflag.Flag) {
				if list, ok := f.Value.(pflag.SliceValue); ok {
					_ = list.Replace(nil)
				} else {
					_ = f.Value.Set(f.DefValue)
				}
				f.Changed = false
			})
		}
		for _, sub := range c.Commands() {
			reset(sub)
		}
	}
	reset(newRootCmd())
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

	// A running app does not block writes: it reloads what the CLI wrote.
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

	out, err := runCLI(t, "install", "--dir", dir)
	if err != nil {
		t.Fatalf("install: %v (out %q)", err, out)
	}
	exe, err := os.Executable()
	if err != nil {
		t.Fatalf("Executable: %v", err)
	}
	if runtime.GOOS == "windows" {
		// Windows has no symlink install: the command prints a PATH hint
		// for its own folder instead, and --dir is a no-op by design
		// (cmd_install.go).
		if !strings.Contains(out, "Add this folder to PATH") {
			t.Errorf("install output = %q, want the PATH hint", out)
		}
		if !strings.Contains(out, filepath.Dir(exe)) {
			t.Errorf("install output = %q, want the folder %q", out, filepath.Dir(exe))
		}
		return
	}
	if !strings.Contains(out, "linked") {
		t.Errorf("install output = %q, want it to mention linked", out)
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
	out, err = runCLI(t, "install", "--dir", dir)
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

	if out, err := runCLI(t, "jobs", "pause", id[:8]); err != nil {
		t.Fatalf("jobs pause: %v (out %q)", err, out)
	}
	if got := status(); got != "paused" {
		t.Errorf("after pause status = %q, want paused", got)
	}
	if _, err := runCLI(t, "jobs", "pause", id[:8]); err == nil {
		t.Error("pausing a paused job succeeded, want an error")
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
	if out, err := runCLI(t, "jobs", "cancel", id[:8]); err != nil {
		t.Fatalf("jobs cancel: %v (out %q)", err, out)
	}
	if got := status(); got != "cancelled" {
		t.Errorf("after cancel status = %q, want cancelled", got)
	}
	if _, err := runCLI(t, "jobs", "cancel", id[:8]); err == nil {
		t.Error("cancelling a cancelled job succeeded, want an error")
	}
	if _, err := runCLI(t, "jobs", "resume", id); err == nil {
		t.Error("resuming a cancelled job succeeded, want an error")
	}
	// Pause --all pauses every queued or active job.
	second, err := store.Open(path)
	if err != nil {
		t.Fatalf("store.Open: %v", err)
	}
	secondID, err := second.InsertSyncJob("repo-1", "backup", "scheduled")
	second.Close()
	if err != nil {
		t.Fatalf("InsertSyncJob: %v", err)
	}
	if out, err := runCLI(t, "jobs", "pause", "--all"); err != nil || !strings.Contains(out, "1") {
		t.Errorf("jobs pause --all = %q, %v; want 1 paused", out, err)
	}
	st, openErr := store.Open(path)
	if openErr != nil {
		t.Fatalf("store.Open: %v", openErr)
	}
	got, _ := st.SyncJobStatus(secondID)
	st.Close()
	if got != "paused" {
		t.Errorf("pause --all status = %q, want paused", got)
	}
	if _, err := runCLI(t, "jobs", "resume", "nope"); err == nil {
		t.Error("resuming an unknown job succeeded, want an error")
	}
}

func TestPairAddEditRemove(t *testing.T) {
	_, path := newSandboxDB(t)

	// Fixtures: one repository (so pair add resolves it without --repo) and
	// one connection holding a secret the CLI must never print.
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
		"conn-1", "google", "Google", `{"token":"SECRET"}`,
		int64(1), int64(1)); err != nil {
		raw.Close()
		t.Fatalf("insert connection: %v", err)
	}
	if err := raw.Close(); err != nil {
		t.Fatalf("close: %v", err)
	}

	srcDir := t.TempDir()
	abs, err := filepath.Abs(srcDir)
	if err != nil {
		t.Fatalf("Abs: %v", err)
	}
	// Compared as JSON, not as text: a Windows path holds backslashes,
	// which the stored JSON escapes (keeps the path itself
	// native in the pair's source list).
	wantSources := []map[string]any{{
		"kind": "local", "connectionId": nil, "remoteName": nil,
		"path": abs, "localPath": abs,
	}}
	wantDestinations := `[{"kind":"remote","connectionId":"conn-1",` +
		`"remoteName":"conn-1","path":"backup","localPath":null}]`
	jsonEqual := func(raw json.RawMessage, want any) bool {
		encoded, err := json.Marshal(want)
		if err != nil {
			return false
		}
		var gotValue, wantValue any
		if json.Unmarshal(raw, &gotValue) != nil || json.Unmarshal(encoded, &wantValue) != nil {
			return false
		}
		return reflect.DeepEqual(gotValue, wantValue)
	}

	if out, err := runCLI(t, "pair", "add", "nightly",
		"--from", srcDir, "--to", "conn-1:backup"); err != nil {
		t.Fatalf("pair add: %v (out %q)", err, out)
	}

	openPair := func(t *testing.T, name string) store.SyncPair {
		t.Helper()
		st, err := store.Open(path)
		if err != nil {
			t.Fatalf("store.Open: %v", err)
		}
		defer st.Close()
		p, err := st.SyncPair(name)
		if err != nil {
			t.Fatalf("SyncPair(%q): %v", name, err)
		}
		return p
	}

	p := openPair(t, "nightly")
	if p.RepositoryID != "repo-1" {
		t.Errorf("RepositoryID = %q, want repo-1", p.RepositoryID)
	}
	if !jsonEqual(p.Sources, wantSources) {
		t.Errorf("Sources = %s, want %s", p.Sources, wantSources)
	}
	if string(p.Destinations) != wantDestinations {
		t.Errorf("Destinations = %s, want %s", p.Destinations, wantDestinations)
	}
	// App SyncPair defaults.
	if p.Mode != "copy" || p.ScheduleType != "onChange" || p.Status != "idle" {
		t.Errorf("mode/schedule/status = %q/%q/%q, want copy/onChange/idle",
			p.Mode, p.ScheduleType, p.Status)
	}
	if p.IntervalMinutes != 30 || p.DebounceSeconds != 5 ||
		p.MaxDeleteCount != 100 || p.MaxDeletePercent != 10 {
		t.Errorf("interval/debounce/maxDelete = %d/%d/%d/%v, want 30/5/100/10",
			p.IntervalMinutes, p.DebounceSeconds, p.MaxDeleteCount, p.MaxDeletePercent)
	}
	if p.ConflictPolicy != "ask" || p.ConflictSuffix != ".syncter-conflict" ||
		p.TrashPath != "_syncter-trash" || p.TrashRetentionDays != 30 ||
		p.EncryptionMode != "required" || p.NetworkConstraint != "any" {
		t.Errorf("pair defaults wrong: %+v", p)
	}
	if !p.Enabled || !p.IncludeSourceFolder || !p.TrashEnabled ||
		!p.BatteryAware || p.ChargingOnly || p.NeedsResync {
		t.Errorf("boolean defaults wrong: %+v", p)
	}
	if string(p.Filters) != "[]" {
		t.Errorf("Filters = %s, want []", p.Filters)
	}
	createdAt := p.CreatedAt

	// Edit touches only the flags that were passed.
	if out, err := runCLI(t, "pair", "edit", "nightly",
		"--interval", "60", "--schedule", "interval"); err != nil {
		t.Fatalf("pair edit: %v (out %q)", err, out)
	}
	edited := openPair(t, "nightly")
	if edited.IntervalMinutes != 60 || edited.ScheduleType != "interval" {
		t.Errorf("interval/schedule = %d/%q, want 60/interval",
			edited.IntervalMinutes, edited.ScheduleType)
	}
	if edited.Mode != "copy" || edited.DebounceSeconds != 5 ||
		edited.Name != "nightly" || !jsonEqual(edited.Sources, wantSources) {
		t.Errorf("edit changed other fields: %+v", edited)
	}
	if edited.CreatedAt != createdAt {
		t.Errorf("CreatedAt = %d, want %d kept", edited.CreatedAt, createdAt)
	}
	if edited.UpdatedAt < p.UpdatedAt {
		t.Errorf("UpdatedAt = %d, want >= %d", edited.UpdatedAt, p.UpdatedAt)
	}

	if out, err := runCLI(t, "pair", "edit", "nightly",
		"--network", "wifiOnly", "--battery-aware=false", "--charging-only"); err != nil {
		t.Fatalf("pair edit: %v (out %q)", err, out)
	}
	edited = openPair(t, "nightly")
	if edited.NetworkConstraint != "wifiOnly" || edited.BatteryAware || !edited.ChargingOnly ||
		edited.EncryptionMode != "required" || edited.IntervalMinutes != 60 {
		t.Errorf("conditions after the edit: %+v", edited)
	}

	// Files stay encrypted until the person says yes to the opposite.
	if _, err := runCLI(t, "pair", "edit", "nightly", "--encryption", "none"); err == nil || !strings.Contains(err.Error(), "--yes") {
		t.Errorf("encryption off without --yes: %v", err)
	}
	if _, err := runCLI(t, "pair", "add", "plain", "--from", srcDir, "--to", "conn-1:plain", "--encryption", "none"); err == nil || !strings.Contains(err.Error(), "--yes") {
		t.Errorf("a pair without encryption and without --yes: %v", err)
	}
	if got := openPair(t, "nightly").EncryptionMode; got != "required" {
		t.Errorf("encryption = %q after a refused edit", got)
	}
	if out, err := runCLI(t, "pair", "edit", "nightly", "--encryption", "none", "--yes"); err != nil {
		t.Fatalf("pair edit: %v (out %q)", err, out)
	}
	if got := openPair(t, "nightly").EncryptionMode; got != "none" {
		t.Errorf("encryption = %q, want none", got)
	}

	// A sync into a backup's storage, or over it, can destroy the backup.
	for _, args := range [][]string{
		{"pair", "add", "bad", "--from", srcDir, "--to", "conn-1:srv/alpha/data"},
		{"pair", "add", "bad", "--from", srcDir, "--to", "conn-1:/srv"},
		{"pair", "add", "bad", "--from", srcDir, "--to", "conn-1:./srv/alpha"},
		{"pair", "add", "bad", "--from", srcDir, "--to", "conn-1:other/../srv/alpha"},
		{"pair", "add", "bad", "--from", "conn-1:srv/alpha", "--to", "conn-1:other", "--mode", "move"},
		{"pair", "edit", "nightly", "--to", "conn-1:srv/alpha"},
	} {
		if _, err := runCLI(t, args...); err == nil || !strings.Contains(err.Error(), "can destroy the backup") {
			t.Errorf("%v: %v", args, err)
		}
	}

	// Unknown destination connection fails and names the way to find ids.
	out, err := runCLI(t, "pair", "add", "broken",
		"--from", srcDir, "--to", "nope:backup")
	if err == nil {
		t.Fatalf("pair add with unknown connection succeeded (out %q)", out)
	}
	if !strings.Contains(err.Error(), "syncter connection list") {
		t.Errorf("error = %q, want it to mention `syncter connection list`", err)
	}

	// Removal needs --yes, then deletes the row and writes a tombstone.
	if _, err := runCLI(t, "pair", "remove", "nightly"); err == nil {
		t.Fatal("pair remove without --yes succeeded, want an error")
	} else if !strings.Contains(err.Error(), "--yes") {
		t.Errorf("error = %q, want it to mention --yes", err)
	}
	if out, err := runCLI(t, "pair", "remove", "nightly", "--yes"); err != nil {
		t.Fatalf("pair remove: %v (out %q)", err, out)
	}
	st, err := store.Open(path)
	if err != nil {
		t.Fatalf("store.Open: %v", err)
	}
	if _, err := st.SyncPair("nightly"); !errors.Is(err, store.ErrNotFound) {
		t.Errorf("SyncPair after remove err = %v, want ErrNotFound", err)
	}
	st.Close()
	raw, err = sql.Open("sqlite3", path)
	if err != nil {
		t.Fatalf("open: %v", err)
	}
	defer raw.Close()
	var tombs int
	if err := raw.QueryRow(
		`SELECT COUNT(*) FROM sync_pair_tombstones WHERE id = ?`,
		edited.ID).Scan(&tombs); err != nil {
		t.Fatalf("count tombstones: %v", err)
	}
	if tombs != 1 {
		t.Errorf("tombstones = %d, want 1", tombs)
	}
}

func TestConnectionList(t *testing.T) {
	_, path := newSandboxDB(t)

	raw, err := sql.Open("sqlite3", path)
	if err != nil {
		t.Fatalf("open: %v", err)
	}
	if _, err := raw.Exec(
		`INSERT INTO connections
			(id, provider, display_name, rclone_config, created_at, updated_at)
		 VALUES (?, ?, ?, ?, ?, ?)`,
		"conn-1", "google", "Google", `{"token":"SECRET"}`,
		int64(1), int64(2)); err != nil {
		raw.Close()
		t.Fatalf("insert connection: %v", err)
	}
	if err := raw.Close(); err != nil {
		t.Fatalf("close: %v", err)
	}

	out, err := runCLI(t, "connection", "list")
	if err != nil {
		t.Fatalf("connection list: %v (out %q)", err, out)
	}
	for _, want := range []string{"conn-1", "Google", "google"} {
		if !strings.Contains(out, want) {
			t.Errorf("connection list output %q missing %q", out, want)
		}
	}
	if strings.Contains(out, "SECRET") {
		t.Errorf("connection list leaked a secret: %q", out)
	}
	if out, err := runCLI(t, "connection", "ls"); err != nil {
		t.Errorf("connection ls alias: %v (out %q)", err, out)
	}

	jsonOut, err := runCLI(t, "connection", "list", "--json")
	if err != nil {
		t.Fatalf("connection list --json: %v", err)
	}
	var conns []store.Connection
	if err := json.Unmarshal([]byte(jsonOut), &conns); err != nil {
		t.Fatalf("unmarshal %q: %v", jsonOut, err)
	}
	if len(conns) != 1 || conns[0].ID != "conn-1" || conns[0].RcloneConfig != "" {
		t.Errorf("connections = %+v, want one row without rclone config", conns)
	}
	if strings.Contains(jsonOut, "SECRET") {
		t.Errorf("connection list --json leaked a secret: %q", jsonOut)
	}
}

func TestPairConflictsAndResolve(t *testing.T) {
	_, path := newSandboxDB(t)

	st, err := store.Open(path)
	if err != nil {
		t.Fatalf("store.Open: %v", err)
	}
	if err := st.SaveSyncPair(store.SyncPair{
		ID: "pair-1", RepositoryID: "repo-1", Name: "conflicts-pair",
		Mode: "copy", Status: "idle", EncryptionMode: "none",
		ConflictSuffix: ".syncter-conflict",
		Sources:        json.RawMessage(`[{"kind":"local","localPath":"/data/src"}]`),
		Destinations:   json.RawMessage(`[{"kind":"local","localPath":"/data/dst"}]`),
	}); err != nil {
		st.Close()
		t.Fatalf("SaveSyncPair: %v", err)
	}
	if err := st.SaveSyncPair(store.SyncPair{
		ID: "pair-empty", RepositoryID: "repo-1", Name: "no-conflicts",
		Mode: "copy", Status: "idle", EncryptionMode: "none",
		Sources:      json.RawMessage(`[{"kind":"local","localPath":"/data/src"}]`),
		Destinations: json.RawMessage(`[{"kind":"local","localPath":"/data/dst"}]`),
	}); err != nil {
		st.Close()
		t.Fatalf("SaveSyncPair (empty): %v", err)
	}
	for _, c := range []store.SyncConflict{
		{ID: "pair-1:path1:a.txt", PairID: "pair-1", RunID: "run-1", Path: "a.txt"},
		{ID: "pair-1:path1:b.txt", PairID: "pair-1", RunID: "run-1", Path: "b.txt"},
	} {
		if err := st.SaveSyncConflict(c); err != nil {
			st.Close()
			t.Fatalf("SaveSyncConflict: %v", err)
		}
	}
	if err := st.Close(); err != nil {
		t.Fatalf("close: %v", err)
	}

	// Both unresolved conflicts are listed, without a RESOLUTION column.
	out, err := runCLI(t, "pair", "conflicts", "pair-1")
	if err != nil {
		t.Fatalf("pair conflicts: %v (out %q)", err, out)
	}
	if !strings.Contains(out, "a.txt") || !strings.Contains(out, "b.txt") {
		t.Errorf("out = %q, want both conflict paths", out)
	}
	if strings.Contains(out, "RESOLUTION") {
		t.Errorf("out = %q, want no RESOLUTION column without --all", out)
	}
	// Each row has an ID of its own, and resolve takes it.
	for _, ref := range []string{"path1:a.txt", "path1:b.txt"} {
		if !strings.Contains(out, ref) {
			t.Errorf("out = %q, want the ID %s", out, ref)
		}
	}
	st, err = store.Open(path)
	if err != nil {
		t.Fatal(err)
	}
	conflicts, err := st.SyncConflicts("pair-1")
	st.Close()
	if err != nil {
		t.Fatal(err)
	}
	if c, err := matchConflict(conflicts, "path1:b.txt"); err != nil || c.Path != "b.txt" {
		t.Errorf("matchConflict = %+v, %v", c, err)
	}

	// A pair without conflicts says so.
	out, err = runCLI(t, "pair", "conflicts", "pair-empty")
	if err != nil {
		t.Fatalf("pair conflicts (empty): %v (out %q)", err, out)
	}
	if !strings.Contains(out, "No conflicts.") {
		t.Errorf("out = %q, want \"No conflicts.\"", out)
	}

	// Dismissing by exact path records the decision without touching files.
	out, err = runCLI(t, "pair", "resolve", "pair-1", "a.txt", "--dismiss")
	if err != nil {
		t.Fatalf("pair resolve --dismiss: %v (out %q)", err, out)
	}
	if !strings.Contains(out, "dismissed") {
		t.Errorf("out = %q, want it to say dismissed", out)
	}

	checkConflicts := func() []store.SyncConflict {
		t.Helper()
		st, err := store.Open(path)
		if err != nil {
			t.Fatalf("store.Open: %v", err)
		}
		defer st.Close()
		list, err := st.SyncConflicts("pair-1")
		if err != nil {
			t.Fatalf("SyncConflicts: %v", err)
		}
		return list
	}
	list := checkConflicts()
	if len(list) != 2 {
		t.Fatalf("conflicts = %d, want 2", len(list))
	}
	if list[0].Path != "a.txt" || list[0].Resolution != "dismissed" ||
		list[0].ResolvedAt == 0 {
		t.Errorf("a.txt = resolution %q resolvedAt %d, want dismissed/nonzero",
			list[0].Resolution, list[0].ResolvedAt)
	}
	if list[1].Resolution != "unresolved" {
		t.Errorf("b.txt resolution = %q, want unresolved", list[1].Resolution)
	}

	// The default listing drops the dismissed conflict; --all keeps it.
	out, err = runCLI(t, "pair", "conflicts", "pair-1")
	if err != nil {
		t.Fatalf("pair conflicts (after dismiss): %v (out %q)", err, out)
	}
	if strings.Contains(out, "a.txt") || !strings.Contains(out, "b.txt") {
		t.Errorf("out = %q, want only b.txt", out)
	}
	out, err = runCLI(t, "pair", "conflicts", "pair-1", "--all")
	if err != nil {
		t.Fatalf("pair conflicts --all: %v (out %q)", err, out)
	}
	if !strings.Contains(out, "a.txt") || !strings.Contains(out, "b.txt") ||
		!strings.Contains(out, "RESOLUTION") || !strings.Contains(out, "dismissed") {
		t.Errorf("out = %q, want both conflicts with their resolutions", out)
	}

	// An ambiguous prefix is rejected instead of guessing.
	if _, err := runCLI(t, "pair", "resolve", "pair-1", "pair-1",
		"--keep", "local"); err == nil {
		t.Error("ambiguous conflict prefix succeeded, want an error")
	}
	// --keep and --dismiss are mutually exclusive.
	if _, err := runCLI(t, "pair", "resolve", "pair-1", "b.txt",
		"--keep", "local", "--dismiss"); err == nil {
		t.Fatal("resolve with --keep and --dismiss succeeded, want an error")
	}
	// Neither flag is an error too.
	if _, err := runCLI(t, "pair", "resolve", "pair-1", "b.txt"); err == nil {
		t.Fatal("resolve without --keep or --dismiss succeeded, want an error")
	}
}

// TestPairRunAllowEmptySideFlag: the flag is registered on `pair run` and
// described in help.
func TestPairRunAllowEmptySideFlag(t *testing.T) {
	newSandboxDB(t)
	out, err := runCLI(t, "pair", "run", "--help")
	if err != nil {
		t.Fatalf("pair run --help: %v (out %q)", err, out)
	}
	if !strings.Contains(out, "--allow-empty-side") {
		t.Errorf("help output does not mention --allow-empty-side: %s", out)
	}
	if !strings.Contains(out, "deleting whatever the sync would delete") {
		t.Errorf("help output does not describe --allow-empty-side: %s", out)
	}
}

// TestPrintPairRunEmptyReview: a stopped run prints what it would delete or
// copy, the first 20 paths, then "... and N more".
func TestPrintPairRunEmptyReview(t *testing.T) {
	files := make([]map[string]any, 0, 25)
	for i := 0; i < 25; i++ {
		files = append(files, map[string]any{
			"path": fmt.Sprintf("file-%02d.txt", i),
			"size": 1,
		})
	}
	stats, err := json.Marshal(map[string]any{
		"review": map[string]any{"kind": "delete", "files": files, "count": 25},
	})
	if err != nil {
		t.Fatal(err)
	}
	out, runErr := captureStdout(t, func() error {
		if !printPairRunEmptyReview(stats) {
			t.Error("delete review not reported")
		}
		return nil
	})
	if runErr != nil {
		t.Fatalf("capture: %v", runErr)
	}
	for _, want := range []string{"would delete 25 file(s):", "  file-00.txt", "  file-19.txt", "  ... and 5 more"} {
		if !strings.Contains(out, want) {
			t.Errorf("output missing %q: %s", want, out)
		}
	}
	if strings.Contains(out, "file-20.txt") {
		t.Errorf("output lists past the first 20 paths: %s", out)
	}

	copyStats, err := json.Marshal(map[string]any{
		"review": map[string]any{
			"kind":  "copy",
			"files": []map[string]any{{"path": "a.txt", "size": 1}},
			"count": 1,
		},
	})
	if err != nil {
		t.Fatal(err)
	}
	out, runErr = captureStdout(t, func() error {
		if !printPairRunEmptyReview(copyStats) {
			t.Error("copy review not reported")
		}
		return nil
	})
	if runErr != nil {
		t.Fatalf("capture: %v", runErr)
	}
	if !strings.Contains(out, "would copy 1 file(s):") || !strings.Contains(out, "  a.txt") {
		t.Errorf("copy output = %s", out)
	}

	plain, err := json.Marshal(map[string]any{"status": "success"})
	if err != nil {
		t.Fatal(err)
	}
	if printPairRunEmptyReview(plain) {
		t.Error("a run without a review reported one")
	}
}

// TestPairRunExitCodeUnchanged: every non-success status of `pair run` - an
// empty-side stop among them - returns the command's failure error, whose
// exit code is 1 (keeps the command's existing failure exit
// code). A successful run returns nil, and main then exits 0 without calling
// exitCodeOf at all.
func TestPairRunExitCodeUnchanged(t *testing.T) {
	for _, status := range []string{"failed", "cancelled", "interrupted"} {
		err := &engineError{
			Code:     "SYNC_" + strings.ToUpper(status),
			Message:  "sync " + status,
			ExitCode: 1,
		}
		if code := exitCodeOf(err); code != 1 {
			t.Errorf("exit code for a %s run = %d, want 1", status, code)
		}
	}
}

// TestPrintPairRunStopReportHint: a stop that carried a review prints the
// status, the list and the flag hint; a stop without one prints neither the
// list nor the hint.
func TestPrintPairRunStopReportHint(t *testing.T) {
	withReview, err := json.Marshal(map[string]any{
		"status": "failed",
		"review": map[string]any{
			"kind":  "delete",
			"files": []map[string]any{{"path": "a.txt", "size": 1}},
			"count": 1,
		},
	})
	if err != nil {
		t.Fatal(err)
	}
	out, runErr := captureStdout(t, func() error {
		printPairRunStopReport("docs", "failed",
			"SOURCE_EMPTY: source folder is empty; nothing was changed", withReview)
		return nil
	})
	if runErr != nil {
		t.Fatalf("capture: %v", runErr)
	}
	for _, want := range []string{
		"docs: failed",
		"SOURCE_EMPTY: source folder is empty; nothing was changed",
		"would delete 1 file(s):",
		"  a.txt",
		"hint: run again with --allow-empty-side to do it anyway",
	} {
		if !strings.Contains(out, want) {
			t.Errorf("output missing %q: %s", want, out)
		}
	}

	withoutReview, err := json.Marshal(map[string]any{"status": "failed"})
	if err != nil {
		t.Fatal(err)
	}
	out, runErr = captureStdout(t, func() error {
		printPairRunStopReport("docs", "failed", "SYNC_ERROR: boom", withoutReview)
		return nil
	})
	if runErr != nil {
		t.Fatalf("capture: %v", runErr)
	}
	if !strings.Contains(out, "docs: failed") || !strings.Contains(out, "SYNC_ERROR: boom") {
		t.Errorf("output missing the status or error: %s", out)
	}
	if strings.Contains(out, "hint:") || strings.Contains(out, "would delete") {
		t.Errorf("a stop without a review printed the list or the hint: %s", out)
	}
}
