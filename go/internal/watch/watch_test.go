package watch

import (
	"fmt"
	"os"
	"path/filepath"
	"testing"
	"time"
)

const testDebounce = 100 * time.Millisecond

func newTestWatcher(t *testing.T) (*Watcher, chan string) {
	t.Helper()
	got := make(chan string, 16)
	w, err := New(func(key string) { got <- key }, t.Logf)
	if err != nil {
		t.Fatalf("New: %v", err)
	}
	t.Cleanup(func() { _ = w.Close() })
	return w, got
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
