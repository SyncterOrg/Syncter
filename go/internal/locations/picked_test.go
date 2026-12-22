package locations

import (
	"path/filepath"
	"runtime"
	"strings"
	"testing"
)

// A picked item's Location is its own folder's entry: the folder is the root,
// the item is the name, and the ID carries neither the path nor the folder.
func TestPickedAtShape(t *testing.T) {
	dir := t.TempDir()
	item := filepath.Join(dir, "Trip 2026")
	r, err := PickedAt(item)
	if err != nil {
		t.Fatal(err)
	}
	if r.Name() != "Trip 2026" || r.Path() != item {
		t.Fatalf("name %q path %q, want %q at %q", r.Name(), r.Path(), "Trip 2026", item)
	}
	if strings.Contains(r.ID.Format(), dir) {
		t.Fatalf("ID names the path: %q", r.ID.Format())
	}
	again, _ := PickedAt(filepath.Clean(item + "/"))
	if again.ID.Format() != r.ID.Format() {
		t.Fatalf("ID not stable: %q vs %q", again.ID.Format(), r.ID.Format())
	}
}

func TestPickedAtRefusesBadPaths(t *testing.T) {
	if _, err := PickedAt("relative/file.txt"); codeOf(err) != "INVALID_INPUT" {
		t.Fatalf("relative path code = %q", codeOf(err))
	}
	if _, err := PickedAt(""); codeOf(err) != "INVALID_INPUT" {
		t.Fatalf("empty path code = %q", codeOf(err))
	}
	root := "/"
	if runtime.GOOS == "windows" {
		root = `C:\`
	}
	if _, err := PickedAt(root); codeOf(err) != "INVALID_INPUT" {
		t.Fatalf("disk root code = %q", codeOf(err))
	}
}
