package locations

import (
	"context"
	"os"
	"path/filepath"
	"runtime"
	"testing"
)

// windowsNameProblem is pure, so these run on every OS.
func TestWindowsNameProblem(t *testing.T) {
	for _, bad := range []string{
		"CON", "con", "PRN", "AUX", "NUL", "COM1", "com9", "LPT1", "LPT9",
		"CON.txt", "nul.tar.gz", "Com3.log", "lpt2.", "photo.", "notes ", "dir.   ",
	} {
		if !windowsNameProblem(bad) {
			t.Errorf("%q not refused", bad)
		}
	}
	for _, good := range []string{
		"COM0", "LPT10", "CONSOLE", "console.txt", "NULL", ".CON", "photo.jpg", "a.b.c", "CON-1", "My Notes",
	} {
		if windowsNameProblem(good) {
			t.Errorf("%q refused", good)
		}
	}
}

// Off Windows a reserved name is a plain name, so the local check is only
// about Windows hosts; the pure rule above covers the Windows behaviour.
func TestCheckNameLocalReservedOnlyOnWindows(t *testing.T) {
	err := checkName("CON", true)
	if isWindows() {
		if codeOf(err) != "INVALID_NAME" {
			t.Fatalf("CON on Windows = %v", err)
		}
		return
	}
	if err != nil {
		t.Fatalf("CON refused off Windows: %v", err)
	}
}

func TestNewFolderRefusesWindowsReservedNameOnLocalWindows(t *testing.T) {
	if !isWindows() {
		t.Skip("local reserved names are checked on Windows hosts only")
	}
	src, _ := opsSources(t)
	if _, err := NewFolder(context.Background(), src, localRes(src, ""), "NUL"); codeOf(err) != "INVALID_NAME" {
		t.Fatalf("NUL folder = %v", err)
	}
}

// Move, for the drive: a rename inside a folder, a move to another folder, a
// folder move, a move onto an existing name (clash-free), and the refusals.
func TestMoveFileFolderAndRename(t *testing.T) {
	src, dir := opsSources(t)
	ctx := context.Background()
	must := func(err error) {
		t.Helper()
		if err != nil {
			t.Fatal(err)
		}
	}
	must(os.MkdirAll(filepath.Join(dir, "a", "sub"), 0o755))
	must(os.WriteFile(filepath.Join(dir, "a", "one.txt"), []byte("1"), 0o644))
	must(os.WriteFile(filepath.Join(dir, "a", "sub", "two.txt"), []byte("2"), 0o644))
	must(os.MkdirAll(filepath.Join(dir, "b"), 0o755))
	must(os.WriteFile(filepath.Join(dir, "b", "one.txt"), []byte("old"), 0o644))

	// Rename in place.
	must(Move(ctx, src, localRes(src, "a/one.txt"), localRes(src, "a/uno.txt")))
	if _, err := os.Stat(filepath.Join(dir, "a", "uno.txt")); err != nil {
		t.Fatalf("rename: %v", err)
	}
	// Move a file onto an existing name: the target is overwritten, not refused.
	must(Move(ctx, src, localRes(src, "a/uno.txt"), localRes(src, "b/one.txt")))
	if data, _ := os.ReadFile(filepath.Join(dir, "b", "one.txt")); string(data) != "1" {
		t.Fatalf("overwrite: got %q", data)
	}
	// Move a folder to another folder: its contents come along and the source goes.
	must(Move(ctx, src, localRes(src, "a/sub"), localRes(src, "b/sub")))
	if _, err := os.Stat(filepath.Join(dir, "b", "sub", "two.txt")); err != nil {
		t.Fatalf("folder move: %v", err)
	}
	if _, err := os.Stat(filepath.Join(dir, "a", "sub")); !os.IsNotExist(err) {
		t.Fatalf("source folder still there: %v", err)
	}
	// Rename a folder in place.
	must(Move(ctx, src, localRes(src, "b/sub"), localRes(src, "b/renamed")))
	if _, err := os.Stat(filepath.Join(dir, "b", "renamed", "two.txt")); err != nil {
		t.Fatalf("folder rename: %v", err)
	}

	// Moving an item onto its own path changes nothing and keeps it.
	must(Move(ctx, src, localRes(src, "b/renamed"), localRes(src, "b/renamed")))
	if _, err := os.Stat(filepath.Join(dir, "b", "renamed", "two.txt")); err != nil {
		t.Fatalf("move onto itself lost the folder: %v", err)
	}
	if err := Move(ctx, src, localRes(src, "b/renamed"), localRes(src, "b/renamed/inside")); codeOf(err) != "INVALID_INPUT" {
		t.Fatalf("move into itself = %v", err)
	}
	if err := Move(ctx, src, localRes(src, ""), localRes(src, "b/root")); codeOf(err) != "INVALID_INPUT" {
		t.Fatalf("move of a root = %v", err)
	}
}

func isWindows() bool { return runtime.GOOS == "windows" }

// Replace loses the old file unless the storage keeps one: a local file goes
// to the Trash, a storage with its own trash or versions keeps it.
func TestReplaceLosesOld(t *testing.T) {
	cases := []struct {
		backend, remote string
		want            bool
	}{
		{"local", "local", false},
		{"s3", "bucket", true},
		{"sftp", "box", true},
		{"webdav", "dav", true},
		{"ftp", "ftp", true},
		{"smb", "smb", true},
		{"drive", "gd", false},
		{"onedrive", "od", false},
		{"dropbox", "db", false},
		{"b2", "b2", false},
	}
	for _, c := range cases {
		r := Resolved{Backend: c.backend, Remote: c.remote}
		if got := ReplaceLosesOld(r); got != c.want {
			t.Errorf("%s: ReplaceLosesOld = %v, want %v", c.backend, got, c.want)
		}
	}
}
