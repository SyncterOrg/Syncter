//go:build !js

package engine

import (
	"context"
	"os"
	"path/filepath"
	"runtime"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/locations"
)

// Through the drive, a broken link is listed and removed as itself, and a
// link to a folder is removed without its folder.
func TestDriveRemovesSymlinksAsThemselves(t *testing.T) {
	if runtime.GOOS == "windows" {
		t.Skip("creating symlinks needs privileges on Windows")
	}
	setupDrive(t)
	src, dst := t.TempDir(), t.TempDir()
	insertPair(t, "pair-link", src, dst)
	ctx := context.Background()
	files := driveFiles{}
	sideA := locations.ID{Kind: locations.KindPair, Head: "pair-link", Side: "a"}.Format()

	broken := filepath.Join(src, "broken")
	if err := os.Symlink(filepath.Join(src, "missing"), broken); err != nil {
		t.Fatal(err)
	}
	entry, err := files.Stat(ctx, sideA+"/broken")
	if err != nil || entry.IsDir {
		t.Fatalf("broken link stat = %+v, %v", entry, err)
	}
	trashed := fakeTrash(t, nil)
	if err := files.Remove(ctx, sideA+"/broken", false); err != nil {
		t.Fatalf("remove broken link: %v", err)
	}
	if len(trashed.paths) != 1 || trashed.paths[0] != broken {
		t.Fatalf("trash calls = %v", trashed.paths)
	}
	if _, err := os.Lstat(broken); !os.IsNotExist(err) {
		t.Fatalf("broken link still there: %v", err)
	}

	real := filepath.Join(src, "real")
	if err := os.Mkdir(real, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(real, "f.txt"), []byte("keep"), 0o644); err != nil {
		t.Fatal(err)
	}
	link := filepath.Join(src, "link")
	if err := os.Symlink(real, link); err != nil {
		t.Fatal(err)
	}
	if err := files.Remove(ctx, sideA+"/link", false); err != nil {
		t.Fatalf("remove link to folder: %v", err)
	}
	if _, err := os.Lstat(link); !os.IsNotExist(err) {
		t.Fatalf("link still there: %v", err)
	}
	if got, err := os.ReadFile(filepath.Join(real, "f.txt")); err != nil || string(got) != "keep" {
		t.Fatalf("folder behind the link changed: %q, %v", got, err)
	}
}
