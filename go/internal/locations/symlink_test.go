package locations

import (
	"context"
	"os"
	"path/filepath"
	"runtime"
	"testing"
)

// A symlink is one entry: a broken link is found, and delete, rename and move
// act on the link itself, never on the folder or file it points to.

func skipWithoutSymlinks(t *testing.T) {
	t.Helper()
	if runtime.GOOS == "windows" {
		t.Skip("creating symlinks needs privileges on Windows")
	}
}

func TestBrokenSymlinkIsAnEntry(t *testing.T) {
	skipWithoutSymlinks(t)
	src, dir := opsSources(t)
	if err := os.Symlink(filepath.Join(dir, "missing"), filepath.Join(dir, "broken")); err != nil {
		t.Fatal(err)
	}
	info, ok, err := Stat(context.Background(), localRes(src, "broken"))
	if err != nil || !ok || info.IsDir {
		t.Fatalf("broken link stat = %+v, %v, %v", info, ok, err)
	}
}

func TestDeleteBrokenSymlinkTrashesTheLink(t *testing.T) {
	skipWithoutSymlinks(t)
	src, dir := opsSources(t)
	link := filepath.Join(dir, "broken")
	if err := os.Symlink(filepath.Join(dir, "missing"), link); err != nil {
		t.Fatal(err)
	}
	withTrash(t, func(path string) error {
		if path != link {
			t.Errorf("trashed %q, want the link", path)
		}
		return os.Remove(path)
	})
	if err := Delete(context.Background(), src, localRes(src, "broken")); err != nil {
		t.Fatalf("delete broken link: %v", err)
	}
	if _, err := os.Lstat(link); !os.IsNotExist(err) {
		t.Fatalf("link still there: %v", err)
	}
}

func TestDeleteSymlinkToFolderLeavesTheFolder(t *testing.T) {
	skipWithoutSymlinks(t)
	src, dir := opsSources(t)
	real := filepath.Join(dir, "real")
	if err := os.Mkdir(real, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(real, "f.txt"), []byte("keep"), 0o644); err != nil {
		t.Fatal(err)
	}
	link := filepath.Join(dir, "link")
	if err := os.Symlink(real, link); err != nil {
		t.Fatal(err)
	}
	withTrash(t, func(path string) error {
		if path != link {
			t.Errorf("trashed %q, want the link", path)
		}
		return os.Remove(path)
	})
	if err := Delete(context.Background(), src, localRes(src, "link")); err != nil {
		t.Fatalf("delete link: %v", err)
	}
	if _, err := os.Lstat(link); !os.IsNotExist(err) {
		t.Fatalf("link still there: %v", err)
	}
	if got, err := os.ReadFile(filepath.Join(real, "f.txt")); err != nil || string(got) != "keep" {
		t.Fatalf("target changed: %q, %v", got, err)
	}
}

func TestRenameAndMoveSymlinkKeepTheTarget(t *testing.T) {
	skipWithoutSymlinks(t)
	src, dir := opsSources(t)
	ctx := context.Background()
	real := filepath.Join(dir, "real")
	if err := os.Mkdir(real, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(real, "f.txt"), []byte("keep"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink(real, filepath.Join(dir, "link")); err != nil {
		t.Fatal(err)
	}
	if err := os.Mkdir(filepath.Join(dir, "sub"), 0o755); err != nil {
		t.Fatal(err)
	}

	renamed, err := Rename(ctx, src, localRes(src, "link"), "link2")
	if err != nil {
		t.Fatalf("rename link: %v", err)
	}
	if target, err := os.Readlink(filepath.Join(dir, "link2")); err != nil || target != real {
		t.Fatalf("renamed link points to %q, %v", target, err)
	}
	if err := Move(ctx, src, renamed, localRes(src, "sub/link2")); err != nil {
		t.Fatalf("move link: %v", err)
	}
	if target, err := os.Readlink(filepath.Join(dir, "sub", "link2")); err != nil || target != real {
		t.Fatalf("moved link points to %q, %v", target, err)
	}
	if err := os.WriteFile(filepath.Join(dir, "taken"), []byte("other"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := Move(ctx, src, localRes(src, "sub/link2"), localRes(src, "taken")); err == nil {
		t.Fatal("a link moved over another item")
	}
	if got, err := os.ReadFile(filepath.Join(dir, "taken")); err != nil || string(got) != "other" {
		t.Fatalf("the other item changed: %q, %v", got, err)
	}
	if got, err := os.ReadFile(filepath.Join(real, "f.txt")); err != nil || string(got) != "keep" {
		t.Fatalf("target changed: %q, %v", got, err)
	}
}
