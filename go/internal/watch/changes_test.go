package watch

import (
	"os"
	"path/filepath"
	"testing"
	"time"
)

func TestNewWithChangesReportsChangedPaths(t *testing.T) {
	got := make(chan []Change, 4)
	w, err := NewWithChanges(func(key string, changes []Change) {
		if key == "sync" {
			got <- changes
		}
	}, t.Logf)
	if err != nil {
		t.Fatalf("NewWithChanges: %v", err)
	}
	t.Cleanup(func() { _ = w.Close() })
	root := t.TempDir()
	if err := w.Set("sync", root, testDebounce); err != nil {
		t.Fatalf("Set: %v", err)
	}
	file := filepath.Join(root, "doc.txt")
	if err := os.WriteFile(file, []byte("x"), 0o644); err != nil {
		t.Fatalf("write: %v", err)
	}
	select {
	case changes := <-got:
		found := false
		for _, change := range changes {
			if change.Path == file && !change.IsDir {
				found = true
			}
		}
		if !found {
			t.Fatalf("changes = %+v, want %s", changes, file)
		}
	case <-time.After(3 * time.Second):
		t.Fatal("no callback within 3s")
	}
}
