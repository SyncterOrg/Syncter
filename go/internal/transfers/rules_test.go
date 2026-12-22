package transfers

import (
	"context"
	"os"
	"path/filepath"
	"runtime"
	"testing"
)

// A folder copied onto a folder of the same name merges into it. Only a
// clashing file inside gets the prompt.
func TestFolderMergesIntoSameNameFolder(t *testing.T) {
	f := newFixture(t)
	writeFile(t, filepath.Join(f.a, "tree", "keep.txt"), "new")
	writeFile(t, filepath.Join(f.a, "tree", "sub", "y.txt"), "y")
	writeFile(t, filepath.Join(f.b, "tree", "keep.txt"), "old")

	id := f.add("copy", "local:a/tree", "local:b")
	j := f.waitState(id, StateNeedsAnswer)
	if j.Clash == nil || j.Clash.Name != "keep.txt" {
		t.Fatalf("clash = %+v, want keep.txt only", j.Clash)
	}
	if err := f.m.Answer(id, "skip", false, ""); err != nil {
		t.Fatal(err)
	}
	f.waitState(id, StateDone)
	if got := readFile(t, filepath.Join(f.b, "tree", "keep.txt")); got != "old" {
		t.Fatalf("skip changed the clashing file: %q", got)
	}
	if got := readFile(t, filepath.Join(f.b, "tree", "sub", "y.txt")); got != "y" {
		t.Fatalf("merged folder child = %q", got)
	}
}

// A file copied into the folder it is in gets the next free name, with no prompt.
func TestCopyFileOntoItselfMakesName(t *testing.T) {
	f := newFixture(t)
	writeFile(t, filepath.Join(f.a, "d", "x.txt"), "x")

	id := f.add("copy", "local:a/d/x.txt", "local:a/d")
	f.waitState(id, StateDone)
	if got := readFile(t, filepath.Join(f.a, "d", "x (2).txt")); got != "x" {
		t.Fatalf("self copy = %q", got)
	}
	if got := readFile(t, filepath.Join(f.a, "d", "x.txt")); got != "x" {
		t.Fatalf("original changed: %q", got)
	}
}

// A folder copied into the folder that holds it gets " (2)" on its whole name,
// and its children go into the new folder.
func TestCopyFolderOntoItselfMakesName(t *testing.T) {
	f := newFixture(t)
	writeFile(t, filepath.Join(f.a, "d", "x.txt"), "x")
	writeFile(t, filepath.Join(f.a, "d", "sub", "y.txt"), "y")

	id := f.add("copy", "local:a/d", "local:a")
	f.waitState(id, StateDone)
	if got := readFile(t, filepath.Join(f.a, "d (2)", "sub", "y.txt")); got != "y" {
		t.Fatalf("self copy child = %q", got)
	}
	if got := readFile(t, filepath.Join(f.a, "d", "x.txt")); got != "x" {
		t.Fatalf("original changed: %q", got)
	}
}

// A move onto the folder the item is in does nothing: no prompt, nothing moves.
func TestMoveOntoItselfDoesNothing(t *testing.T) {
	f := newFixture(t)
	writeFile(t, filepath.Join(f.a, "d", "x.txt"), "x")

	id := f.add("move", "local:a/d/x.txt", "local:a/d")
	j := f.waitState(id, StateDone)
	if j.Clash != nil {
		t.Fatalf("move onto itself asked a clash: %+v", j.Clash)
	}
	if got := readFile(t, filepath.Join(f.a, "d", "x.txt")); got != "x" {
		t.Fatalf("move onto itself changed the file: %q", got)
	}
	if _, err := os.Stat(filepath.Join(f.a, "d", "x (2).txt")); !os.IsNotExist(err) {
		t.Fatalf("move onto itself made a copy: %v", err)
	}
}

// A folder cannot be copied or moved into one of its own subfolders.
func TestFolderIntoOwnSubfolderRefused(t *testing.T) {
	f := newFixture(t)
	writeFile(t, filepath.Join(f.a, "d", "inside", "x.txt"), "x")
	for _, kind := range []string{"copy", "move"} {
		_, err := f.m.Add(context.Background(), kind, "local:a/d", "local:a/d/inside")
		if codeOf(err) != "INVALID_INPUT" {
			t.Fatalf("%s into own subfolder: code %q, want INVALID_INPUT (%v)", kind, codeOf(err), err)
		}
	}
	if _, err := os.Stat(filepath.Join(f.a, "d", "inside", "d")); !os.IsNotExist(err) {
		t.Fatalf("refused copy still made a folder: %v", err)
	}
}

// A file in the way of a file deep in the tree takes the next free name in its
// own folder, and nothing else moves.
func TestKeepBothNestedFile(t *testing.T) {
	f := newFixture(t)
	writeFile(t, filepath.Join(f.a, "tree", "sub", "n.txt"), "new")
	writeFile(t, filepath.Join(f.b, "tree", "sub", "n.txt"), "old")

	id := f.add("copy", "local:a/tree", "local:b")
	f.waitState(id, StateNeedsAnswer)
	if err := f.m.Answer(id, "keep", false, ""); err != nil {
		t.Fatal(err)
	}
	f.waitState(id, StateDone)
	if got := readFile(t, filepath.Join(f.b, "tree", "sub", "n.txt")); got != "old" {
		t.Fatalf("keep both changed the old file: %q", got)
	}
	if got := readFile(t, filepath.Join(f.b, "tree", "sub", "n (2).txt")); got != "new" {
		t.Fatalf("kept nested file = %q", got)
	}
}

// Symlinks stay links on a copy between two places on this device.
func TestLinksKeptOnLocalCopy(t *testing.T) {
	if runtime.GOOS == "windows" {
		t.Skip("symbolic links need Windows privileges")
	}
	f := newFixture(t)
	writeFile(t, filepath.Join(f.a, "tree", "f.txt"), "f")
	if err := os.Symlink("f.txt", filepath.Join(f.a, "tree", "link")); err != nil {
		t.Fatal(err)
	}

	id := f.add("copy", "local:a/tree", "local:b")
	j := f.waitState(id, StateDone)
	if n := SkippedLinks(j); n != 0 {
		t.Fatalf("skipped links = %d, want 0", n)
	}
	got, err := os.Readlink(filepath.Join(f.b, "tree", "link"))
	if err != nil || got != "f.txt" {
		t.Fatalf("copied link = %q, %v", got, err)
	}
}

// A move between places keeps the link and removes the source link.
func TestLinksKeptOnLocalMove(t *testing.T) {
	if runtime.GOOS == "windows" {
		t.Skip("symbolic links need Windows privileges")
	}
	f := newFixture(t)
	writeFile(t, filepath.Join(f.a, "tree", "f.txt"), "f")
	if err := os.Symlink("f.txt", filepath.Join(f.a, "tree", "link")); err != nil {
		t.Fatal(err)
	}

	id := f.add("move", "local:a/tree", "local:b")
	f.waitState(id, StateDone)
	if got, err := os.Readlink(filepath.Join(f.b, "tree", "link")); err != nil || got != "f.txt" {
		t.Fatalf("moved link = %q, %v", got, err)
	}
	if _, err := os.Lstat(filepath.Join(f.a, "tree", "link")); !os.IsNotExist(err) {
		t.Fatalf("source link left behind: %v", err)
	}
	if _, err := os.Stat(filepath.Join(f.a, "tree")); !os.IsNotExist(err) {
		t.Fatalf("source folder left behind: %v", err)
	}
}

// A link cannot be held by a storage: it is left out and counted on the job.
func TestLinksSkippedToStorage(t *testing.T) {
	if runtime.GOOS == "windows" {
		t.Skip("symbolic links need Windows privileges")
	}
	f := newStorageFixture(t)
	writeFile(t, filepath.Join(f.a, "tree", "f.txt"), "f")
	if err := os.Symlink("f.txt", filepath.Join(f.a, "tree", "link")); err != nil {
		t.Fatal(err)
	}

	jobs, err := f.m.AddPicked(context.Background(), []string{filepath.Join(f.a, "tree")}, f.storage)
	if err != nil {
		t.Fatal(err)
	}
	j := f.waitState(jobs[0].ID, StateDone)
	if n := SkippedLinks(j); n != 1 {
		t.Fatalf("skipped links = %d, want 1", n)
	}
	f.assertStored("tree/f.txt")
	f.assertNotStored("tree/link")
}
