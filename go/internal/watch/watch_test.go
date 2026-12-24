package watch

import (
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"runtime"
	"sync/atomic"
	"testing"
	"time"

	"github.com/fsnotify/fsnotify"
)

const testDebounce = 100 * time.Millisecond

func newTestWatcher(t *testing.T) (*Watcher, chan string) {
	t.Helper()
	got := make(chan string, 16)
	w, err := New(func(key string) { got <- key }, t.Logf)
	if err != nil {
		t.Fatalf("New: %v", err)
	}
	t.Cleanup(func() { closeInTime(t, w) })
	return w, got
}

func closeInTime(t *testing.T, w *Watcher) {
	t.Helper()
	closed := make(chan struct{})
	go func() {
		_ = w.Close()
		close(closed)
	}()
	select {
	case <-closed:
	case <-time.After(10 * time.Second):
		t.Fatal("Close did not return")
	}
}

func waitCallback(t *testing.T, got chan string) string {
	t.Helper()
	select {
	case key := <-got:
		return key
	case <-time.After(3 * time.Second):
		t.Fatal("no callback within 3s")
		return ""
	}
}

func expectNoCallback(t *testing.T, got chan string, d time.Duration) {
	t.Helper()
	select {
	case key := <-got:
		t.Fatalf("unexpected callback for key %q", key)
	case <-time.After(d):
	}
}

func TestWriteTriggersOneCallback(t *testing.T) {
	w, got := newTestWatcher(t)
	root := t.TempDir()
	if err := w.Set("sync", root, testDebounce); err != nil {
		t.Fatalf("Set: %v", err)
	}
	for i := 0; i < 5; i++ {
		path := filepath.Join(root, fmt.Sprintf("f%d.txt", i))
		if err := os.WriteFile(path, []byte("x"), 0o644); err != nil {
			t.Fatalf("write %s: %v", path, err)
		}
	}
	if key := waitCallback(t, got); key != "sync" {
		t.Fatalf("callback key = %q, want sync", key)
	}
	// Five quick writes must debounce into a single callback.
	expectNoCallback(t, got, 500*time.Millisecond)
}

func TestNewNestedDirectoryGetsWatched(t *testing.T) {
	w, got := newTestWatcher(t)
	root := t.TempDir()
	if err := w.Set("sync", root, testDebounce); err != nil {
		t.Fatalf("Set: %v", err)
	}
	if err := os.WriteFile(filepath.Join(root, "a.txt"), []byte("x"), 0o644); err != nil {
		t.Fatalf("write: %v", err)
	}
	if key := waitCallback(t, got); key != "sync" {
		t.Fatalf("first callback key = %q, want sync", key)
	}
	sub := filepath.Join(root, "nested")
	if err := os.Mkdir(sub, 0o755); err != nil {
		t.Fatalf("mkdir: %v", err)
	}
	if err := os.WriteFile(filepath.Join(sub, "b.txt"), []byte("x"), 0o644); err != nil {
		t.Fatalf("write in nested: %v", err)
	}
	if key := waitCallback(t, got); key != "sync" {
		t.Fatalf("second callback key = %q, want sync", key)
	}
	expectNoCallback(t, got, 500*time.Millisecond)
}

func TestRemoveStopsCallbacks(t *testing.T) {
	w, got := newTestWatcher(t)
	root := t.TempDir()
	if err := w.Set("sync", root, testDebounce); err != nil {
		t.Fatalf("Set: %v", err)
	}
	w.Remove("sync")
	if keys := w.Keys(); len(keys) != 0 {
		t.Fatalf("Keys() = %v, want empty", keys)
	}
	if err := os.WriteFile(filepath.Join(root, "a.txt"), []byte("x"), 0o644); err != nil {
		t.Fatalf("write: %v", err)
	}
	expectNoCallback(t, got, 500*time.Millisecond)
}

func TestTwoKeysFireIndependently(t *testing.T) {
	w, got := newTestWatcher(t)
	a, b := t.TempDir(), t.TempDir()
	if err := w.Set("a", a, testDebounce); err != nil {
		t.Fatalf("Set a: %v", err)
	}
	if err := w.Set("b", b, testDebounce); err != nil {
		t.Fatalf("Set b: %v", err)
	}
	if keys := w.Keys(); len(keys) != 2 || keys[0] != "a" || keys[1] != "b" {
		t.Fatalf("Keys() = %v, want [a b]", keys)
	}
	if err := os.WriteFile(filepath.Join(a, "f.txt"), []byte("x"), 0o644); err != nil {
		t.Fatalf("write: %v", err)
	}
	if key := waitCallback(t, got); key != "a" {
		t.Fatalf("callback key = %q, want a", key)
	}
	expectNoCallback(t, got, 500*time.Millisecond)
}

func TestSetMissingDirFails(t *testing.T) {
	w, _ := newTestWatcher(t)
	missing := filepath.Join(t.TempDir(), "nope")
	if err := w.Set("k", missing, testDebounce); err == nil {
		t.Fatal("Set on missing dir: want error, got nil")
	}
	if keys := w.Keys(); len(keys) != 0 {
		t.Fatalf("Keys() = %v, want empty", keys)
	}
}

func TestCloseStopsPendingCallback(t *testing.T) {
	w, got := newTestWatcher(t)
	root := t.TempDir()
	if err := w.Set("sync", root, testDebounce); err != nil {
		t.Fatalf("Set: %v", err)
	}
	// White-box: leave a debounce timer pending regardless of fsnotify timing.
	w.mu.Lock()
	w.scheduleLocked("sync", w.keys["sync"])
	w.mu.Unlock()
	if err := w.Close(); err != nil {
		t.Fatalf("Close: %v", err)
	}
	expectNoCallback(t, got, 500*time.Millisecond)
}

// Syncter's own folders inside a watched tree must never trigger it, or a
// backup of a folder that holds them would start itself forever.
func TestIgnoredTreeNeverTriggers(t *testing.T) {
	w, got := newTestWatcher(t)
	root := t.TempDir()
	own := filepath.Join(root, "syncter-data")
	if err := os.Mkdir(own, 0o755); err != nil {
		t.Fatal(err)
	}
	w.Ignore(own)
	if err := w.Set("backup", root, testDebounce); err != nil {
		t.Fatalf("Set: %v", err)
	}
	if err := os.WriteFile(filepath.Join(own, "db"), []byte("x"), 0o644); err != nil {
		t.Fatal(err)
	}
	expectNoCallback(t, got, 500*time.Millisecond)
	if err := os.WriteFile(filepath.Join(root, "doc.txt"), []byte("x"), 0o644); err != nil {
		t.Fatal(err)
	}
	if key := waitCallback(t, got); key != "backup" {
		t.Fatalf("callback key = %q, want backup", key)
	}
}

// A timer that fired while its key was rescheduled must not deliver a second
// empty change set; that would trigger a spurious run for the same edit.
func TestRescheduleWhileCallbackPendingFiresOnce(t *testing.T) {
	w, got := newTestWatcher(t)
	root := t.TempDir()
	if err := w.Set("sync", root, testDebounce); err != nil {
		t.Fatalf("Set: %v", err)
	}
	w.mu.Lock()
	st := w.keys["sync"]
	w.scheduleLocked("sync", st, Change{Path: filepath.Join(root, "a.txt")})
	// Let the timer fire and block on w.mu while the debounce is extended.
	time.Sleep(testDebounce + 150*time.Millisecond)
	w.scheduleLocked("sync", st, Change{Path: filepath.Join(root, "b.txt")})
	w.mu.Unlock()
	if key := waitCallback(t, got); key != "sync" {
		t.Fatalf("callback key = %q, want sync", key)
	}
	expectNoCallback(t, got, testDebounce+250*time.Millisecond)
}

// A folder with a log in it is never quiet. It still gets its callback.
func TestFolderThatKeepsChangingFires(t *testing.T) {
	w, got := newTestWatcher(t)
	root := t.TempDir()
	const debounce = 60 * time.Millisecond
	if err := w.Set("sync", root, debounce); err != nil {
		t.Fatal(err)
	}
	stop := time.After(20 * debounce)
	tick := time.NewTicker(debounce / 6)
	defer tick.Stop()
	for {
		select {
		case <-got:
			return
		case <-stop:
			t.Fatal("no callback in 20 debounces of a folder that keeps changing")
		case <-tick.C:
			w.mu.Lock()
			w.scheduleLocked("sync", w.keys["sync"], Change{Path: filepath.Join(root, "app.log")})
			w.mu.Unlock()
		}
	}
}

func TestLongestWait(t *testing.T) {
	for debounce, want := range map[time.Duration]time.Duration{
		2 * time.Second:  20 * time.Second,
		time.Minute:      10 * time.Minute,
		10 * time.Minute: time.Hour,
		time.Hour:        time.Hour,
		2 * time.Hour:    2 * time.Hour,
	} {
		if got := longestWait(debounce); got != want {
			t.Errorf("longestWait(%v) = %v, want %v", debounce, got, want)
		}
	}
}

// A chosen folder can be a link. Its changes count, and they are named below
// the path the owner knows.
func TestLinkedRootIsWatched(t *testing.T) {
	real := t.TempDir()
	link := filepath.Join(t.TempDir(), "link")
	if err := os.Symlink(real, link); err != nil {
		t.Skip(err)
	}
	got := make(chan []Change, 4)
	w, err := NewWithChanges(func(_ string, changes []Change) { got <- changes }, nil)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = w.Close() })
	if err := w.Set("sync", link, testDebounce); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(real, "a.txt"), []byte("x"), 0o600); err != nil {
		t.Fatal(err)
	}
	select {
	case changes := <-got:
		if len(changes) != 1 || changes[0].Path != filepath.Join(link, "a.txt") {
			t.Fatalf("changes = %v, want %s", changes, filepath.Join(link, "a.txt"))
		}
	case <-time.After(5 * time.Second):
		t.Fatal("a change in a linked folder was not noticed")
	}
}

// After lost events nobody knows what was missed, so the owner must set the
// keys again. Other errors keep them.
func TestLostEventsDropTheKeys(t *testing.T) {
	w, _ := newTestWatcher(t)
	if err := w.Set("sync", t.TempDir(), testDebounce); err != nil {
		t.Fatal(err)
	}
	w.failed(errors.New("other"))
	if keys := w.Keys(); len(keys) != 1 {
		t.Fatalf("keys after another error = %v, want the one", keys)
	}
	w.failed(fsnotify.ErrEventOverflow)
	if keys := w.Keys(); len(keys) != 0 {
		t.Fatalf("keys after lost events = %v, want none", keys)
	}
}

// A new folder that cannot be watched must not pass for a watched one.
func TestNewFolderThatCannotBeWatched(t *testing.T) {
	for _, onlyDir := range []bool{true, false} {
		w, _ := newTestWatcher(t)
		root := t.TempDir()
		dir := filepath.Join(root, "new")
		if err := os.Mkdir(dir, 0o700); err != nil {
			t.Fatal(err)
		}
		if err := w.Set("sync", root, testDebounce); err != nil {
			t.Fatal(err)
		}
		w.mu.Lock()
		w.leaveOutLocked(dir, onlyDir)
		_, counted := w.refs[dir]
		w.mu.Unlock()
		if counted {
			t.Error("the folder still counts as watched")
		}
		if kept := len(w.Keys()) == 1; kept != onlyDir {
			t.Errorf("only this folder = %v: key kept = %v", onlyDir, kept)
		}
	}
}

// Renaming the watched root drops the key; the path is no longer watched by a
// dead directory handle, and Set watches a replacement folder again.
func TestRenamedRootDropsKeyAndNewRootCanBeWatched(t *testing.T) {
	w, _ := newTestWatcher(t)
	parent := t.TempDir()
	root := filepath.Join(parent, "root")
	if err := os.Mkdir(root, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := w.Set("sync", root, testDebounce); err != nil {
		t.Fatalf("Set: %v", err)
	}
	moved := filepath.Join(parent, "moved")
	if err := os.Rename(root, moved); err != nil {
		t.Fatal(err)
	}
	deadline := time.Now().Add(3 * time.Second)
	for len(w.Keys()) != 0 && time.Now().Before(deadline) {
		time.Sleep(10 * time.Millisecond)
	}
	if keys := w.Keys(); len(keys) != 0 {
		t.Fatalf("keys after root rename = %v, want none (missing roots %v)", keys, w.MissingRoots())
	}
	if err := os.Mkdir(root, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := w.Set("sync", root, testDebounce); err != nil {
		t.Fatalf("Set replacement root: %v", err)
	}
	if missing := w.MissingRoots(); len(missing) != 0 {
		t.Fatalf("MissingRoots after replacement = %v, want none", missing)
	}
}

// A root path replaced by another directory at the same path is reported
// missing so Reconcile re-adds it.
func TestMissingRootsDetectsReplacedDirectory(t *testing.T) {
	w, _ := newTestWatcher(t)
	parent := t.TempDir()
	root := filepath.Join(parent, "root")
	if err := os.Mkdir(root, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := w.Set("sync", root, testDebounce); err != nil {
		t.Fatalf("Set: %v", err)
	}
	if missing := w.MissingRoots(); len(missing) != 0 {
		t.Fatalf("MissingRoots with folder present = %v, want none", missing)
	}
	// Replace the directory in place. Quiet the remove event by checking the
	// identity even if the event loop has not dropped the key yet.
	if err := os.Rename(root, filepath.Join(parent, "old")); err != nil {
		t.Fatal(err)
	}
	if err := os.Mkdir(root, 0o755); err != nil {
		t.Fatal(err)
	}
	deadline := time.Now().Add(3 * time.Second)
	for time.Now().Before(deadline) {
		if len(w.Keys()) == 0 || len(w.MissingRoots()) > 0 {
			return
		}
		time.Sleep(10 * time.Millisecond)
	}
	t.Fatal("replaced root not detected as missing")
}

// One folder that may not be read must not turn off the watch of the others.
func TestUnreadableFolderIsLeftOut(t *testing.T) {
	if runtime.GOOS == "windows" || os.Geteuid() == 0 {
		t.Skip("needs a folder without read permission")
	}
	w, got := newTestWatcher(t)
	root := t.TempDir()
	closed, open := filepath.Join(root, "closed"), filepath.Join(root, "open")
	for _, dir := range []string{closed, open} {
		if err := os.Mkdir(dir, 0o755); err != nil {
			t.Fatal(err)
		}
	}
	if err := os.Chmod(closed, 0); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = os.Chmod(closed, 0o755) })
	if err := w.Set("sync", root, testDebounce); err != nil {
		t.Fatalf("Set: %v", err)
	}
	if err := os.WriteFile(filepath.Join(open, "a.txt"), []byte("x"), 0o644); err != nil {
		t.Fatal(err)
	}
	if key := waitCallback(t, got); key != "sync" {
		t.Fatalf("callback key = %q, want sync", key)
	}

	// The folder itself is another matter: without it nothing is watched.
	if err := w.Set("closed", closed, testDebounce); err == nil {
		t.Error("an unreadable root is watched")
	}
	if keys := w.Keys(); len(keys) != 1 || keys[0] != "sync" {
		t.Errorf("keys = %v, want [sync]", keys)
	}
}

// A panic in the callback does not end the watcher: the next change calls it
// again, and Close does not wait for the call that broke.
func TestPanicInTheCallbackKeepsWatching(t *testing.T) {
	calls := make(chan string, 4)
	var first atomic.Bool
	first.Store(true)
	w, err := New(func(key string) {
		calls <- key
		if first.CompareAndSwap(true, false) {
			panic("callback")
		}
	}, t.Logf)
	if err != nil {
		t.Fatal(err)
	}
	root := t.TempDir()
	if err := w.Set("sync", root, testDebounce); err != nil {
		t.Fatal(err)
	}
	for _, name := range []string{"a.txt", "b.txt"} {
		if err := os.WriteFile(filepath.Join(root, name), []byte("x"), 0o644); err != nil {
			t.Fatal(err)
		}
		waitCallback(t, calls)
	}
	if err := w.Close(); err != nil {
		t.Fatal(err)
	}
}

func TestCloseReturnsWhileFilesChange(t *testing.T) {
	root := t.TempDir()
	for i := range 30 {
		w, err := New(nil, t.Logf)
		if err != nil {
			t.Fatal(err)
		}
		if err := w.Set("sync", root, testDebounce); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(filepath.Join(root, fmt.Sprintf("f%d.txt", i)), []byte("x"), 0o644); err != nil {
			t.Fatal(err)
		}
		closeInTime(t, w)
	}
}

// While the watcher is busy, more events wait than fsnotify's channel holds. The
// first of them needs a new watch.
func TestManyFoldersWhileTheWatcherIsBusy(t *testing.T) {
	w, got := newTestWatcher(t)
	root := t.TempDir()
	if err := w.Set("sync", root, testDebounce); err != nil {
		t.Fatal(err)
	}
	last := ""
	w.mu.Lock()
	for i := range 200 {
		last = filepath.Join(root, fmt.Sprintf("d%03d", i))
		if err := os.Mkdir(last, 0o755); err != nil {
			t.Error(err)
		}
	}
	time.Sleep(testDebounce)
	w.mu.Unlock()
	waitCallback(t, got)
	for quiet := false; !quiet; {
		select {
		case <-got:
		case <-time.After(5 * testDebounce):
			quiet = true
		}
	}
	if err := os.WriteFile(filepath.Join(last, "late.txt"), []byte("x"), 0o644); err != nil {
		t.Fatal(err)
	}
	waitCallback(t, got)
}
