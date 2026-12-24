package transfers

import (
	"context"
	"os"
	"path/filepath"
	"runtime"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/crash"
	"github.com/SyncterOrg/Syncter/go/internal/locations"
	"github.com/SyncterOrg/Syncter/go/internal/store"
)

// fakeSources maps two local places to temporary folders, and remote names to
// rclone backend types. A remote's type is the one the Location rules read; its
// rclone config points at the in-memory backend, so no network is used.
type fakeSources struct {
	places  map[string]string
	remotes map[string]string
	repos   []locations.Repository
}

func (f fakeSources) LocalPlaces() map[string]string { return f.places }
func (f fakeSources) Remotes() []string {
	var out []string
	for name := range f.remotes {
		out = append(out, name)
	}
	return out
}
func (f fakeSources) RemoteType(remote string) string { return f.remotes[remote] }
func (f fakeSources) Repositories() []locations.Repository {
	return f.repos
}
func (fakeSources) Pair(string) (string, string, bool) { return "", "", false }

// fixture is a queue on a temporary database with two temporary places, "a"
// (source) and "b" (destination).
type fixture struct {
	t      *testing.T
	dbPath string
	a, b   string
	src    *fakeSources // the queue reads it; tests may add repositories before they add jobs
	m      *Manager
}

func newFixture(t *testing.T) *fixture {
	return newFixtureWith(t, nil)
}

// newFixtureWith is newFixture with remote names and their backend types.
func newFixtureWith(t *testing.T, remotes map[string]string) *fixture {
	t.Helper()
	dir := t.TempDir()
	f := &fixture{t: t, dbPath: filepath.Join(dir, "app.sqlite"), a: filepath.Join(dir, "a"), b: filepath.Join(dir, "b")}
	for _, d := range []string{f.a, f.b} {
		if err := os.MkdirAll(d, 0o755); err != nil {
			t.Fatal(err)
		}
	}
	f.src = &fakeSources{places: map[string]string{"a": f.a, "b": f.b}, remotes: remotes}
	f.m = New(func() (*store.Store, error) { return store.OpenOrCreate(f.dbPath, "") }, f.src)
	if err := f.m.Start(); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(f.m.Stop)
	return f
}

func writeFile(t *testing.T, path, body string) {
	t.Helper()
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, []byte(body), 0o644); err != nil {
		t.Fatal(err)
	}
}

func readFile(t *testing.T, path string) string {
	t.Helper()
	b, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	return string(b)
}

// job returns the stored job with id.
func (f *fixture) job(id string) store.TransferJob {
	f.t.Helper()
	jobs, err := f.m.List()
	if err != nil {
		f.t.Fatal(err)
	}
	for _, j := range jobs {
		if j.ID == id {
			return j
		}
	}
	f.t.Fatalf("job %s not found", id)
	return store.TransferJob{}
}

// waitState polls until the job reaches state, or fails the test.
func (f *fixture) waitState(id, state string) store.TransferJob {
	f.t.Helper()
	deadline := time.Now().Add(15 * time.Second)
	for {
		j := f.job(id)
		if j.State == state {
			return j
		}
		if time.Now().After(deadline) {
			f.t.Fatalf("job %s is %q (%s %s), want %q", id, j.State, j.ErrorCode, j.ErrorMessage, state)
		}
		time.Sleep(5 * time.Millisecond)
	}
}

func (f *fixture) add(kind, from, to string) string {
	f.t.Helper()
	j, err := f.m.Add(context.Background(), kind, from, to)
	if err != nil {
		f.t.Fatalf("add %s: %v", kind, err)
	}
	return j.ID
}

// holdAt makes the job wait before the step where pred is true, and returns a
// channel that receives when it is held there.
func holdAt(t *testing.T, pred func(n int) bool, act func(id string)) (restore func()) {
	t.Helper()
	old := beforeStep
	var n atomic.Int32
	beforeStep = func(ctx context.Context, id string) {
		if pred(int(n.Add(1))) {
			act(id)
		}
	}
	return func() { beforeStep = old }
}

func TestCopyFolderTreeAndMove(t *testing.T) {
	f := newFixture(t)
	writeFile(t, filepath.Join(f.a, "photos", "one.txt"), "1")
	writeFile(t, filepath.Join(f.a, "photos", "sub", "two.txt"), "22")

	id := f.add("copy", "local:a/photos", "local:b")
	j := f.waitState(id, StateDone)
	if got := readFile(t, filepath.Join(f.b, "photos", "sub", "two.txt")); got != "22" {
		t.Fatalf("copied file = %q", got)
	}
	if _, err := os.Stat(filepath.Join(f.a, "photos", "one.txt")); err != nil {
		t.Fatalf("copy removed the source: %v", err)
	}
	if j.ItemsTotal != 2 || j.ItemsDone != 2 || j.BytesTotal != 3 || j.BytesDone != 3 {
		t.Fatalf("progress items %d/%d bytes %d/%d", j.ItemsDone, j.ItemsTotal, j.BytesDone, j.BytesTotal)
	}
	if j.Mode != "local" {
		t.Fatalf("mode = %q, want local", j.Mode)
	}

	moveID := f.add("move", "local:a/photos/sub/two.txt", "local:b")
	f.waitState(moveID, StateDone)
	if _, err := os.Stat(filepath.Join(f.a, "photos", "sub", "two.txt")); !os.IsNotExist(err) {
		t.Fatalf("move left the source: %v", err)
	}
	if got := readFile(t, filepath.Join(f.b, "two.txt")); got != "22" {
		t.Fatalf("moved file = %q", got)
	}
}

func TestMoveFolderRemovesSourceFolder(t *testing.T) {
	f := newFixture(t)
	writeFile(t, filepath.Join(f.a, "trip", "x", "pic.txt"), "p")
	id := f.add("move", "local:a/trip", "local:b")
	f.waitState(id, StateDone)
	if _, err := os.Stat(filepath.Join(f.a, "trip")); !os.IsNotExist(err) {
		t.Fatalf("move left the emptied source folder: %v", err)
	}
	if got := readFile(t, filepath.Join(f.b, "trip", "x", "pic.txt")); got != "p" {
		t.Fatalf("moved file = %q", got)
	}
}

func TestClashReplaceSkipKeepBoth(t *testing.T) {
	f := newFixture(t)
	writeFile(t, filepath.Join(f.a, "doc.txt"), "new")
	writeFile(t, filepath.Join(f.b, "doc.txt"), "old")

	id := f.add("copy", "local:a/doc.txt", "local:b")
	j := f.waitState(id, StateNeedsAnswer)
	if j.Clash == nil || j.Clash.Name != "doc.txt" || j.Clash.SourceSize != 3 || j.Clash.TargetSize != 3 || j.Clash.More != 0 {
		t.Fatalf("clash = %+v", j.Clash)
	}
	if err := f.m.Answer(id, "keep", false, ""); err != nil {
		t.Fatal(err)
	}
	f.waitState(id, StateDone)
	if got := readFile(t, filepath.Join(f.b, "doc (2).txt")); got != "new" {
		t.Fatalf("keep both wrote %q", got)
	}
	if got := readFile(t, filepath.Join(f.b, "doc.txt")); got != "old" {
		t.Fatalf("keep both changed the original to %q", got)
	}

	// Replace on a local item moves the old file to the Trash first.
	var trashed []string
	restoreTrash := swapTrash(func(path string) error {
		trashed = append(trashed, path)
		return os.Remove(path)
	})
	defer restoreTrash()
	writeFile(t, filepath.Join(f.a, "doc.txt"), "newer")
	id = f.add("copy", "local:a/doc.txt", "local:b")
	f.waitState(id, StateNeedsAnswer)
	if err := f.m.Answer(id, "replace", false, ""); err != nil {
		t.Fatal(err)
	}
	f.waitState(id, StateDone)
	if got := readFile(t, filepath.Join(f.b, "doc.txt")); got != "newer" {
		t.Fatalf("replace wrote %q", got)
	}
	if len(trashed) != 1 || filepath.Base(trashed[0]) != "doc.txt" {
		t.Fatalf("replace trashed %v", trashed)
	}

	// Skip leaves the destination file and finishes the job.
	writeFile(t, filepath.Join(f.a, "doc.txt"), "skipped")
	id = f.add("copy", "local:a/doc.txt", "local:b")
	f.waitState(id, StateNeedsAnswer)
	if err := f.m.Answer(id, "skip", false, ""); err != nil {
		t.Fatal(err)
	}
	f.waitState(id, StateDone)
	if got := readFile(t, filepath.Join(f.b, "doc.txt")); got != "newer" {
		t.Fatalf("skip changed the file to %q", got)
	}
}

func TestKeepBothCountsUp(t *testing.T) {
	f := newFixture(t)
	writeFile(t, filepath.Join(f.a, "notes.md"), "n")
	writeFile(t, filepath.Join(f.b, "notes.md"), "old")
	writeFile(t, filepath.Join(f.b, "notes (2).md"), "older")
	id := f.add("copy", "local:a/notes.md", "local:b")
	f.waitState(id, StateNeedsAnswer)
	if err := f.m.Answer(id, "keep", false, ""); err != nil {
		t.Fatal(err)
	}
	f.waitState(id, StateDone)
	if got := readFile(t, filepath.Join(f.b, "notes (3).md")); got != "n" {
		t.Fatalf("third copy = %q", got)
	}
}

func TestApplyToRestAnswersLaterClashes(t *testing.T) {
	f := newFixture(t)
	for _, name := range []string{"a1.txt", "a2.txt", "a3.txt"} {
		writeFile(t, filepath.Join(f.a, "batch", name), name)
		writeFile(t, filepath.Join(f.b, "batch", name), "old")
	}
	id := f.add("copy", "local:a/batch", "local:b")
	j := f.waitState(id, StateNeedsAnswer)
	if j.Clash.More != 2 {
		t.Fatalf("more = %d, want 2", j.Clash.More)
	}
	if err := f.m.Answer(id, "skip", true, ""); err != nil {
		t.Fatal(err)
	}
	f.waitState(id, StateDone)
	for _, name := range []string{"a1.txt", "a2.txt", "a3.txt"} {
		if got := readFile(t, filepath.Join(f.b, "batch", name)); got != "old" {
			t.Fatalf("%s = %q, want skipped", name, got)
		}
	}
}

func TestAnswerNeedsWaitingJob(t *testing.T) {
	f := newFixture(t)
	writeFile(t, filepath.Join(f.a, "x.txt"), "x")
	id := f.add("copy", "local:a/x.txt", "local:b")
	f.waitState(id, StateDone)
	if err := f.m.Answer(id, "skip", false, ""); codeOf(err) != "JOB_STATE" {
		t.Fatalf("answer on done job = %v", err)
	}
	if err := f.m.Answer(id, "bogus", false, ""); codeOf(err) != "INVALID_INPUT" {
		t.Fatalf("bad answer = %v", err)
	}
}

func TestPauseFinishesCurrentFileThenWaits(t *testing.T) {
	f := newFixture(t)
	for _, name := range []string{"f1", "f2", "f3"} {
		writeFile(t, filepath.Join(f.a, "set", name), name)
	}
	// Steps are: the folder, f1, f2, f3. Pause is requested before f2, so f1
	// (already finished) is the current file and f2 and f3 wait.
	restore := holdAt(t, func(n int) bool { return n == 3 }, func(jobID string) {
		if err := f.m.Pause(jobID); err != nil {
			t.Errorf("pause: %v", err)
		}
	})
	defer restore()
	id := f.add("copy", "local:a/set", "local:b")
	f.waitState(id, StatePaused)
	if got := readFile(t, filepath.Join(f.b, "set", "f1")); got != "f1" {
		t.Fatalf("current file = %q, want it finished", got)
	}
	if _, err := os.Stat(filepath.Join(f.b, "set", "f2")); !os.IsNotExist(err) {
		t.Fatalf("paused job copied the next file: %v", err)
	}
	restore()
	if err := f.m.Resume(id); err != nil {
		t.Fatal(err)
	}
	f.waitState(id, StateDone)
	if got := readFile(t, filepath.Join(f.b, "set", "f3")); got != "f3" {
		t.Fatalf("resumed copy = %q", got)
	}
}

func TestCancelStopsJob(t *testing.T) {
	f := newFixture(t)
	writeFile(t, filepath.Join(f.a, "c", "one"), "1")
	writeFile(t, filepath.Join(f.a, "c", "two"), "2")
	restore := holdAt(t, func(n int) bool { return n == 2 }, func(id string) {
		if err := f.m.Cancel(id); err != nil {
			t.Errorf("cancel: %v", err)
		}
	})
	defer restore()
	id := f.add("copy", "local:a/c", "local:b")
	f.waitState(id, StateCancelled)
	restore()
	if err := f.m.Retry(id); err != nil {
		t.Fatal(err)
	}
	f.waitState(id, StateDone)
}

// TestLookFollowsAnotherProcess changes the list as the command line does while
// the app runs it: from a second queue on the same database that is not started.
func TestLookFollowsAnotherProcess(t *testing.T) {
	f := newFixture(t)
	other := New(func() (*store.Store, error) { return store.Open(f.dbPath) }, f.src)
	t.Cleanup(other.Stop)
	for _, name := range []string{"one", "two", "three"} {
		writeFile(t, filepath.Join(f.a, "c", name), name)
	}
	act := func(change func(string) error) func(string) {
		return func(id string) {
			if err := change(id); err != nil {
				t.Error(err)
			}
			f.m.Look()
		}
	}

	restore := holdAt(t, func(n int) bool { return n == 2 }, act(other.Pause))
	defer func() { restore() }()
	j, err := other.Add(context.Background(), "copy", "local:a/c", "local:b")
	if err != nil {
		t.Fatal(err)
	}
	if got := f.job(j.ID).State; got != StateQueued {
		t.Fatalf("a job of another process is %s before the queue looks", got)
	}
	f.m.Look()
	f.waitState(j.ID, StatePaused)

	restore()
	restore = holdAt(t, func(n int) bool { return n == 1 }, act(other.Cancel))
	if err := other.Resume(j.ID); err != nil {
		t.Fatal(err)
	}
	f.m.Look()
	f.waitState(j.ID, StateCancelled)

	restore()
	if err := other.Retry(j.ID); err != nil {
		t.Fatal(err)
	}
	f.m.Look()
	f.waitState(j.ID, StateDone)
}

// The runner has decided to pause or go on, and another process changes the job
// before the runner has stored how it stopped.
func TestChangeOfAnotherProcessWhileAJobStops(t *testing.T) {
	f := newFixture(t)
	other := New(func() (*store.Store, error) { return store.Open(f.dbPath) }, f.src)
	t.Cleanup(other.Stop)
	for _, name := range []string{"one", "two", "three"} {
		writeFile(t, filepath.Join(f.a, "c", name), name)
	}
	for _, c := range []struct {
		change func(string) error
		want   string
	}{{other.Resume, StateDone}, {other.Cancel, StateCancelled}} {
		ids := make(chan string, 1)
		var once sync.Once
		f.m.SetHooks(Hooks{KeepLogins: func() func() {
			return func() {
				once.Do(func() {
					if err := c.change(<-ids); err != nil {
						t.Error(err)
					}
				})
			}
		}})
		restore := holdAt(t, func(n int) bool { return n == 2 }, func(id string) {
			if err := f.m.Pause(id); err != nil {
				t.Error(err)
			}
			ids <- id
		})
		id := f.add("copy", "local:a/c", "local:b")
		f.waitState(id, c.want)
		restore()
		if err := os.RemoveAll(filepath.Join(f.b, "c")); err != nil {
			t.Fatal(err)
		}
	}
}

// A job is changed twice before its current file has stopped. The last change counts.
func TestLastChangeCountsWhileAJobStops(t *testing.T) {
	f := newFixture(t)
	other := New(func() (*store.Store, error) { return store.Open(f.dbPath) }, f.src)
	t.Cleanup(other.Stop)
	look := func(string) error { f.m.Look(); return nil }
	for _, name := range []string{"one", "two", "three"} {
		writeFile(t, filepath.Join(f.a, "c", name), name)
	}
	for _, c := range []struct {
		changes []func(string) error
		want    string
	}{
		{[]func(string) error{other.Cancel, look, other.Retry, look}, StateDone},
		{[]func(string) error{other.Cancel, look, other.Retry}, StateDone},
		{[]func(string) error{other.Pause, other.Resume, f.m.Cancel}, StateCancelled},
	} {
		changed := make(chan struct{})
		restore := holdAt(t, func(n int) bool { return n == 2 }, func(id string) {
			defer close(changed)
			for _, change := range c.changes {
				if err := change(id); err != nil {
					t.Error(err)
				}
			}
		})
		id := f.add("copy", "local:a/c", "local:b")
		<-changed
		f.waitState(id, c.want)
		restore()
		if err := os.RemoveAll(filepath.Join(f.b, "c")); err != nil {
			t.Fatal(err)
		}
	}
}

func TestStartOnlyRunsTheNamedJobs(t *testing.T) {
	f := newFixture(t)
	f.m.Stop()
	writeFile(t, filepath.Join(f.a, "x"), "x")
	writeFile(t, filepath.Join(f.a, "y"), "y")
	x, y := f.add("copy", "local:a/x", "local:b"), f.add("copy", "local:a/y", "local:b")
	if err := f.m.StartOnly([]string{y}); err != nil {
		t.Fatal(err)
	}
	f.waitState(y, StateDone)
	if got := f.job(x).State; got != StateQueued {
		t.Fatalf("the other job is %s, want it queued", got)
	}
	f.m.Stop()
	if err := f.m.Start(); err != nil {
		t.Fatal(err)
	}
	f.waitState(x, StateDone)
}

func TestRetryAfterFailureCopiesFileAgain(t *testing.T) {
	if runtime.GOOS == "windows" {
		t.Skip("file rights do not stop this user")
	}
	f := newFixture(t)
	writeFile(t, filepath.Join(f.a, "r", "a"), "a")
	writeFile(t, filepath.Join(f.a, "r", "b"), "b")
	// Close the target folder before b's step so the copy fails.
	target := filepath.Join(f.b, "r")
	restore := holdAt(t, func(n int) bool { return n == 3 }, func(string) { _ = os.Chmod(target, 0o500) })
	defer restore()
	defer os.Chmod(target, 0o700)
	id := f.add("copy", "local:a/r", "local:b")
	j := f.waitState(id, StateFailed)
	if j.ErrorCode == "" {
		t.Fatal("failed job has no error code")
	}
	restore()
	_ = os.Chmod(target, 0o700)
	writeFile(t, filepath.Join(f.a, "r", "b"), "b2")
	if err := f.m.Retry(id); err != nil {
		t.Fatal(err)
	}
	f.waitState(id, StateDone)
	if got := readFile(t, filepath.Join(f.b, "r", "b")); got != "b2" {
		t.Fatalf("retried copy = %q", got)
	}
}

func TestPauseAllAndResumeAllClearFinished(t *testing.T) {
	f := newFixture(t)
	writeFile(t, filepath.Join(f.a, "p1"), "1")
	writeFile(t, filepath.Join(f.a, "p2"), "2")
	// Both jobs stop at their first step until the gate opens.
	gate := make(chan struct{})
	restore := holdAt(t, func(n int) bool { return n == 1 || n == 2 }, func(string) { <-gate })
	defer restore()
	id1 := f.add("copy", "local:a/p1", "local:b")
	id2 := f.add("copy", "local:a/p2", "local:b")
	if err := f.m.PauseAll(); err != nil {
		t.Fatal(err)
	}
	close(gate)
	f.waitState(id1, StatePaused)
	f.waitState(id2, StatePaused)
	if err := f.m.ResumeAll(); err != nil {
		t.Fatal(err)
	}
	f.waitState(id1, StateDone)
	f.waitState(id2, StateDone)
	n, err := f.m.ClearFinished()
	if err != nil || n != 2 {
		t.Fatalf("clear finished = %d, %v", n, err)
	}
	if jobs, _ := f.m.List(); len(jobs) != 0 {
		t.Fatalf("jobs left after clear: %d", len(jobs))
	}
}

func TestQueuedJobsSurviveRestart(t *testing.T) {
	f := newFixture(t)
	for _, name := range []string{"1", "2", "3"} {
		writeFile(t, filepath.Join(f.a, "tree", name), name)
	}
	// The first queue stops while the job waits before its third step, after
	// the first file is copied.
	reached := make(chan struct{})
	calls := 0
	beforeStep = func(ctx context.Context, id string) {
		calls++
		if calls == 3 {
			close(reached)
			<-ctx.Done()
		}
	}
	id := f.add("copy", "local:a/tree", "local:b")
	<-reached
	f.m.Stop()
	beforeStep = func(context.Context, string) {}

	second := New(func() (*store.Store, error) { return store.OpenOrCreate(f.dbPath, "") },
		fakeSources{places: map[string]string{"a": f.a, "b": f.b}})
	if err := second.Start(); err != nil {
		t.Fatal(err)
	}
	defer second.Stop()
	f.m = second
	j := f.waitState(id, StateDone)
	if j.ItemsDone != 3 {
		t.Fatalf("items done = %d, want 3", j.ItemsDone)
	}
	for _, name := range []string{"1", "2", "3"} {
		if got := readFile(t, filepath.Join(f.b, "tree", name)); got != name {
			t.Fatalf("after restart %s = %q", name, got)
		}
	}
}

func TestAddRefusesBadRequests(t *testing.T) {
	f := newFixture(t)
	writeFile(t, filepath.Join(f.a, "d", "x"), "x")
	cases := []struct {
		kind, from, to, code string
	}{
		{"download", "local:a/d", "local:b", "INVALID_INPUT"},
		{"copy", "local:a/d", "local:a/d/inside", "NOT_FOUND"},
		{"copy", "local:a/d", "local:a/d", "INVALID_INPUT"},
		{"copy", "local:a", "local:b", "INVALID_INPUT"},
		{"copy", "local:a/d", "local:nowhere", "UNKNOWN_LOCATION"},
	}
	for _, c := range cases {
		_, err := f.m.Add(context.Background(), c.kind, c.from, c.to)
		if codeOf(err) != c.code {
			t.Errorf("%s %s -> %s: code %q, want %q (%v)", c.kind, c.from, c.to, codeOf(err), c.code, err)
		}
	}
}

func TestFitsRespectsPerLocationLimits(t *testing.T) {
	busy := map[string]int{"local": LocalLimit - 1, "s3": RemoteLimit}
	if !fits([]string{"local"}, busy) {
		t.Fatal("local job refused with a free slot")
	}
	if fits([]string{"s3"}, busy) {
		t.Fatal("remote job started over its limit")
	}
	if fits([]string{"local", "s3"}, busy) {
		t.Fatal("a job across two Locations ignored one full limit")
	}
	if LocalLimit != 4 || RemoteLimit != 2 {
		t.Fatalf("limits changed: local %d remote %d", LocalLimit, RemoteLimit)
	}
}

func TestTransferModeChoosesServerSideCopy(t *testing.T) {
	s3a := locations.Resolved{ID: locations.ID{Kind: locations.KindConn, Head: "x"}, Backend: "s3", Remote: "remote-a"}
	s3b := s3a
	s3b.Remote = "remote-a"
	other := locations.Resolved{ID: locations.ID{Kind: locations.KindConn, Head: "y"}, Backend: "sftp", Remote: "remote-b"}
	local := locations.Resolved{ID: locations.ID{Kind: locations.KindLocal, Head: "a"}, Backend: "local", Remote: "local"}
	if got := locations.TransferMode(s3a, s3b); got != "server" {
		t.Errorf("same s3 backend: %q", got)
	}
	if got := locations.TransferMode(s3a, other); got != "stream" {
		t.Errorf("s3 to sftp: %q", got)
	}
	if got := locations.TransferMode(local, local); got != "local" {
		t.Errorf("local to local: %q", got)
	}
	sftp := other
	sftp.ID.Head = "z"
	if got := locations.TransferMode(other, sftp); got != "stream" {
		t.Errorf("sftp has no server copy but got %q", got)
	}
}

func TestKeepBothNameRule(t *testing.T) {
	dir := t.TempDir()
	writeFile(t, filepath.Join(dir, "photo.jpg"), "1")
	writeFile(t, filepath.Join(dir, "photo (2).jpg"), "2")
	parent := locations.Resolved{ID: locations.ID{Kind: locations.KindLocal, Head: "x"}, Remote: "local", Root: dir}
	got, err := locations.KeepBothName(context.Background(), parent, "photo.jpg", false)
	if err != nil || got != "photo (3).jpg" {
		t.Fatalf("keep both = %q, %v", got, err)
	}
	writeFile(t, filepath.Join(dir, ".env"), "e")
	got, err = locations.KeepBothName(context.Background(), parent, ".env", false)
	if err != nil || got != ".env (2)" {
		t.Fatalf("dotfile keep both = %q, %v", got, err)
	}
	writeFile(t, filepath.Join(dir, "Trip.v1"), "t")
	got, err = locations.KeepBothName(context.Background(), parent, "Trip.v1", true)
	if err != nil || got != "Trip.v1 (2)" {
		t.Fatalf("folder keep both = %q, %v", got, err)
	}
}

func swapTrash(fn func(string) error) (restore func()) {
	old := locations.TrashFunc
	locations.TrashFunc = func(_ context.Context, path string) error { return fn(path) }
	return func() { locations.TrashFunc = old }
}

func codeOf(err error) string {
	if err == nil {
		return ""
	}
	if le, ok := err.(*locations.Error); ok {
		return le.Code
	}
	return "other"
}

// A panic in one job fails that job, and the next one runs.
func TestPanicInAJobFailsThatJobOnly(t *testing.T) {
	f := newFixture(t)
	f.m.SetHooks(Hooks{Pin: func(context.Context, store.TransferJob) error { panic("cannot read top-secret-value") }})
	pin, err := f.m.AddPin("local:a/x", "p1")
	if err != nil {
		t.Fatal(err)
	}
	j := f.waitState(pin.ID, StateFailed)
	if j.ErrorCode != crash.Code || j.ErrorMessage != crash.Message {
		t.Fatalf("error = %q %q", j.ErrorCode, j.ErrorMessage)
	}
	writeFile(t, filepath.Join(f.a, "one"), "1")
	f.waitState(f.add("copy", "local:a/one", "local:b"), StateDone)
}
