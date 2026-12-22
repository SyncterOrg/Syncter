//go:build !js

package engine

import (
	"os"
	"path/filepath"
	"testing"
)

// Replace moves the current item to the Trash first, then restores the backup
// copy under the same name, so nothing is kept beside it.
func TestRestoreReplaceTrashesCurrentFirst(t *testing.T) {
	home, _ := filesEnv(t)
	root := b7Repo(t)
	src := filepath.Join(t.TempDir(), "docs")
	if err := os.Mkdir(src, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(src, "a.txt"), []byte("one"), 0o644); err != nil {
		t.Fatal(err)
	}
	b7Backup(t, src)
	live := filepath.Join(home, "a.txt")
	if err := os.WriteFile(live, []byte("mine"), 0o644); err != nil {
		t.Fatal(err)
	}
	snap := b7Snapshots(t, root)[0].id.String()
	trashed := withRecordedTrash(t)

	if env := decodeLocations(t, TransfersStart()); !env.Success {
		t.Fatalf("start: %s", env.Error)
	}
	defer TransfersStop()
	env := decodeLocations(t, TransfersAddRestore(filesJSON(t, map[string]any{
		"id":      b7SnapLocation(root, snap, b7SnapPath(src, "a.txt")),
		"dest":    "local:home",
		"choice":  "replace",
		"current": "local:home/a.txt",
	})))
	if !env.Success {
		t.Fatalf("replace: %s (%s)", env.Error, env.Code)
	}
	waitQueueDone(t, 1)

	if len(*trashed) != 1 || filepath.Base((*trashed)[0]) != "a.txt" {
		t.Fatalf("trashed %v", *trashed)
	}
	if got, err := os.ReadFile(live); err != nil || string(got) != "one" {
		t.Fatalf("replaced a.txt = %q, %v", got, err)
	}
	if matches, _ := filepath.Glob(filepath.Join(home, "a (*")); len(matches) != 0 {
		t.Fatalf("dated copy made on replace: %v", matches)
	}
}

// Choose a folder restores into the given folder and leaves the live item alone.
func TestRestoreChosenFolderLeavesCurrentAlone(t *testing.T) {
	home, _ := filesEnv(t)
	root := b7Repo(t)
	src := filepath.Join(t.TempDir(), "docs")
	if err := os.Mkdir(src, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(src, "a.txt"), []byte("one"), 0o644); err != nil {
		t.Fatal(err)
	}
	b7Backup(t, src)
	if err := os.WriteFile(filepath.Join(home, "a.txt"), []byte("mine"), 0o644); err != nil {
		t.Fatal(err)
	}
	taxes := filepath.Join(home, "Taxes")
	if err := os.Mkdir(taxes, 0o755); err != nil {
		t.Fatal(err)
	}
	snap := b7Snapshots(t, root)[0].id.String()
	trashed := withRecordedTrash(t)

	if env := decodeLocations(t, TransfersStart()); !env.Success {
		t.Fatalf("start: %s", env.Error)
	}
	defer TransfersStop()
	env := decodeLocations(t, TransfersAddRestore(filesJSON(t, map[string]any{
		"id":     b7SnapLocation(root, snap, b7SnapPath(src, "a.txt")),
		"dest":   "local:home/Taxes",
		"choice": "folder",
	})))
	if !env.Success {
		t.Fatalf("folder: %s (%s)", env.Error, env.Code)
	}
	waitQueueDone(t, 1)
	if got, err := os.ReadFile(filepath.Join(taxes, "a.txt")); err != nil || string(got) != "one" {
		t.Fatalf("restored copy = %q, %v", got, err)
	}
	if got, _ := os.ReadFile(filepath.Join(home, "a.txt")); string(got) != "mine" {
		t.Fatalf("live a.txt changed: %q", got)
	}
	if len(*trashed) != 0 {
		t.Fatalf("folder choice trashed %v", *trashed)
	}
}
