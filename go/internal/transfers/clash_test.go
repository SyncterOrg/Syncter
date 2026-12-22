package transfers

import (
	"context"
	"os"
	"path/filepath"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/store"
)

// A file in the way of a folder, and a folder in the way of a file, go through
// the same clash prompt as two files do.
func TestFileInTheWayOfFolderClash(t *testing.T) {
	f := newFixture(t)
	writeFile(t, filepath.Join(f.a, "trip"), "a file, not a folder")
	writeFile(t, filepath.Join(f.b, "trip", "old.txt"), "old")

	var trashed []string
	restore := swapTrash(func(path string) error {
		trashed = append(trashed, path)
		return os.RemoveAll(path)
	})
	defer restore()

	id := f.add("copy", "local:a/trip", "local:b")
	j := f.waitState(id, StateNeedsAnswer)
	if j.Clash == nil || j.Clash.Name != "trip" || j.Clash.TargetSize != 0 {
		t.Fatalf("clash = %+v", j.Clash)
	}
	if err := f.m.Answer(id, "skip", false, ""); err != nil {
		t.Fatal(err)
	}
	f.waitState(id, StateDone)
	if got := readFile(t, filepath.Join(f.b, "trip", "old.txt")); got != "old" {
		t.Fatalf("skip changed the folder: %q", got)
	}

	id = f.add("copy", "local:a/trip", "local:b")
	f.waitState(id, StateNeedsAnswer)
	if err := f.m.Answer(id, "replace", false, ""); err != nil {
		t.Fatal(err)
	}
	f.waitState(id, StateDone)
	if len(trashed) != 1 || filepath.Base(trashed[0]) != "trip" {
		t.Fatalf("replace trashed %v", trashed)
	}
	if got := readFile(t, filepath.Join(f.b, "trip")); got != "a file, not a folder" {
		t.Fatalf("replace did not put the file in place: %q", got)
	}

	id = f.add("copy", "local:a/trip", "local:b")
	f.waitState(id, StateNeedsAnswer)
	if err := f.m.Answer(id, "keep", false, ""); err != nil {
		t.Fatal(err)
	}
	f.waitState(id, StateDone)
	if got := readFile(t, filepath.Join(f.b, "trip (2)")); got != "a file, not a folder" {
		t.Fatalf("keep both wrote %q", got)
	}
}

func TestFolderInTheWayOfFileClash(t *testing.T) {
	f := newFixture(t)
	writeFile(t, filepath.Join(f.a, "tree", "a.txt"), "a")
	writeFile(t, filepath.Join(f.a, "tree", "sub", "b.txt"), "b")
	writeFile(t, filepath.Join(f.b, "tree"), "file in the way")

	id := f.add("copy", "local:a/tree", "local:b")
	j := f.waitState(id, StateNeedsAnswer)
	if j.Clash == nil || j.Clash.Name != "tree" {
		t.Fatalf("clash = %+v", j.Clash)
	}
	if err := f.m.Answer(id, "skip", false, ""); err != nil {
		t.Fatal(err)
	}
	f.waitState(id, StateDone)
	if got := readFile(t, filepath.Join(f.b, "tree")); got != "file in the way" {
		t.Fatalf("skip changed the file: %q", got)
	}
	if _, err := os.Stat(filepath.Join(f.b, "tree", "sub")); err == nil {
		t.Fatal("skipped folder got children")
	}

	restore := swapTrash(func(path string) error { return os.Remove(path) })
	defer restore()
	id = f.add("copy", "local:a/tree", "local:b")
	f.waitState(id, StateNeedsAnswer)
	if err := f.m.Answer(id, "replace", false, ""); err != nil {
		t.Fatal(err)
	}
	f.waitState(id, StateDone)
	if got := readFile(t, filepath.Join(f.b, "tree", "sub", "b.txt")); got != "b" {
		t.Fatalf("replace copied %q", got)
	}
}

// Keep both on a folder copies the whole folder under " (2)", then " (3)" when
// that name is taken too. The clash is a file in the way of the folder.
func TestKeepBothFolderCopy(t *testing.T) {
	f := newFixture(t)
	writeFile(t, filepath.Join(f.a, "trip", "a.txt"), "a")
	writeFile(t, filepath.Join(f.a, "trip", "sub", "b.txt"), "b")
	writeFile(t, filepath.Join(f.b, "trip"), "file in the way")

	id := f.add("copy", "local:a/trip", "local:b")
	f.waitState(id, StateNeedsAnswer)
	if err := f.m.Answer(id, "keep", false, ""); err != nil {
		t.Fatal(err)
	}
	f.waitState(id, StateDone)
	if got := readFile(t, filepath.Join(f.b, "trip")); got != "file in the way" {
		t.Fatalf("keep both changed the file in the way: %q", got)
	}
	if got := readFile(t, filepath.Join(f.b, "trip (2)", "sub", "b.txt")); got != "b" {
		t.Fatalf("kept folder child = %q", got)
	}
	if got := readFile(t, filepath.Join(f.b, "trip (2)", "a.txt")); got != "a" {
		t.Fatalf("kept folder file = %q", got)
	}

	writeFile(t, filepath.Join(f.b, "trip"), "file in the way again")
	id = f.add("copy", "local:a/trip", "local:b")
	f.waitState(id, StateNeedsAnswer)
	if err := f.m.Answer(id, "keep", false, ""); err != nil {
		t.Fatal(err)
	}
	f.waitState(id, StateDone)
	if got := readFile(t, filepath.Join(f.b, "trip (3)", "sub", "b.txt")); got != "b" {
		t.Fatalf("second keep both = %q", got)
	}
}

// Keep both on a folder moves the whole folder under the new name and removes
// the emptied source.
func TestKeepBothFolderMove(t *testing.T) {
	f := newFixture(t)
	writeFile(t, filepath.Join(f.a, "mv", "x.txt"), "x")
	writeFile(t, filepath.Join(f.a, "mv", "deep", "y.txt"), "y")
	writeFile(t, filepath.Join(f.b, "mv"), "file in the way")

	id := f.add("move", "local:a/mv", "local:b")
	f.waitState(id, StateNeedsAnswer)
	if err := f.m.Answer(id, "keep", false, ""); err != nil {
		t.Fatal(err)
	}
	f.waitState(id, StateDone)
	if got := readFile(t, filepath.Join(f.b, "mv (2)", "deep", "y.txt")); got != "y" {
		t.Fatalf("moved child = %q", got)
	}
	if _, err := os.Stat(filepath.Join(f.a, "mv")); !os.IsNotExist(err) {
		t.Fatalf("source folder left behind: %v", err)
	}
}

// A job that stops after the folder was kept resumes inside the renamed folder.
func TestKeepBothFolderSurvivesRestart(t *testing.T) {
	f := newFixture(t)
	for _, name := range []string{"1", "2", "3"} {
		writeFile(t, filepath.Join(f.a, "rs", name), name)
	}
	writeFile(t, filepath.Join(f.b, "rs"), "file in the way")

	// Steps: the folder (call 2 after the clash), file 1, file 2. The queue
	// stops before file 2, so the folder and file 1 are done.
	reached := make(chan struct{})
	calls := 0
	beforeStep = func(ctx context.Context, id string) {
		calls++
		if calls == 4 {
			close(reached)
			<-ctx.Done()
		}
	}
	t.Cleanup(func() { beforeStep = func(context.Context, string) {} })

	id := f.add("copy", "local:a/rs", "local:b")
	f.waitState(id, StateNeedsAnswer)
	if err := f.m.Answer(id, "keep", false, ""); err != nil {
		t.Fatal(err)
	}
	<-reached
	f.m.Stop()
	beforeStep = func(context.Context, string) {}

	second := New(func() (*store.Store, error) { return store.OpenOrCreate(f.dbPath, "") }, f.src)
	if err := second.Start(); err != nil {
		t.Fatal(err)
	}
	defer second.Stop()
	f.m = second
	f.waitState(id, StateDone)
	for _, name := range []string{"1", "2", "3"} {
		if got := readFile(t, filepath.Join(f.b, "rs (2)", name)); got != name {
			t.Fatalf("after restart %s = %q", name, got)
		}
	}
	if got := readFile(t, filepath.Join(f.b, "rs")); got != "file in the way" {
		t.Fatalf("restart changed the file in the way: %q", got)
	}
}

// Keep both works below the item too: a folder inside the copied item that is
// in the way takes " (2)", and everything below it lands in the new folder.
func TestKeepBothNestedFolder(t *testing.T) {
	f := newFixture(t)
	writeFile(t, filepath.Join(f.a, "tree", "sub", "a.txt"), "a")
	writeFile(t, filepath.Join(f.a, "tree", "sub", "deep", "b.txt"), "b")
	writeFile(t, filepath.Join(f.b, "tree", "sub"), "file in the way")

	id := f.add("copy", "local:a/tree", "local:b")
	f.waitState(id, StateNeedsAnswer)
	if err := f.m.Answer(id, "keep", false, ""); err != nil {
		t.Fatal(err)
	}
	f.waitState(id, StateDone)
	if got := readFile(t, filepath.Join(f.b, "tree", "sub")); got != "file in the way" {
		t.Fatalf("keep both changed the file in the way: %q", got)
	}
	if got := readFile(t, filepath.Join(f.b, "tree", "sub (2)", "a.txt")); got != "a" {
		t.Fatalf("kept folder file = %q", got)
	}
	if got := readFile(t, filepath.Join(f.b, "tree", "sub (2)", "deep", "b.txt")); got != "b" {
		t.Fatalf("kept folder deep file = %q", got)
	}
}
