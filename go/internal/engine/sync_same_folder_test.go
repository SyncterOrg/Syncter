//go:build !js

package engine

import (
	"os"
	"path/filepath"
	"runtime"
	"testing"

	_ "github.com/rclone/rclone/backend/memory"
	"github.com/rclone/rclone/fs"
	fsconfig "github.com/rclone/rclone/fs/config"
	"github.com/rclone/rclone/fs/operations"
	"github.com/rclone/rclone/fs/sync"
)

func linkFolder(t *testing.T, target, link string) {
	t.Helper()
	if runtime.GOOS == "windows" {
		t.Skip("links need a privilege on Windows")
	}
	if err := os.Symlink(target, link); err != nil {
		t.Fatal(err)
	}
}

// A linked folder makes two paths of one folder. A move onto itself deletes its files.
func TestSameFolderThroughALinkIsRefused(t *testing.T) {
	root := t.TempDir()
	home := filepath.Join(root, "real-home")
	writeSyncFiles(t, home, "docs/only.txt", "photos/p.jpg")
	linkFolder(t, home, filepath.Join(root, "home"))
	linkFolder(t, filepath.Join(home, "docs"), filepath.Join(root, "docs"))
	docs := filepath.Join(home, "docs")
	run := func(mode, src, dst string) error {
		req := syncRequestFor(mode, src, dst, "same-folder", nil)
		if err := validateSyncRequest(req); err != nil { // as the start of a run does
			return err
		}
		return runSync(t, req)
	}
	for _, c := range []struct{ name, mode, src, dst, want string }{
		{"move to the linked folder", syncModeMove, docs, filepath.Join(root, "docs"), syncCodeSourceDestSame},
		{"move from the linked folder", syncModeMove, filepath.Join(root, "docs"), docs, syncCodeSourceDestSame},
		{"move below a linked parent", syncModeMove, docs, filepath.Join(root, "home", "docs"), syncCodeSourceDestSame},
		{"mirror onto the linked parent", syncModeMirror, docs, filepath.Join(root, "home"), syncCodeSourceDestNested},
		{"mirror into a new folder of the linked source", syncModeMirror, home, filepath.Join(root, "home", "new", "copy"), syncCodeSourceDestNested},
	} {
		t.Run(c.name, func(t *testing.T) {
			if err := run(c.mode, c.src, c.dst); syncErrorCode(err) != c.want {
				t.Errorf("run = %v, want %s", err, c.want)
			}
			wantFiles(t, home, "docs/only.txt", "photos/p.jpg")
		})
	}
	// Two folders beside each other are fine, whatever way they are reached.
	for _, name := range []string{"copy", "linked"} {
		if name == "linked" {
			emptySyncDir(t, filepath.Join(home, name))
			linkFolder(t, filepath.Join(home, name), filepath.Join(root, name))
			if err := run(syncModeMirror, docs, filepath.Join(root, name)); err != nil {
				t.Fatalf("a linked destination: %v", err)
			}
		} else if err := run(syncModeMirror, docs, filepath.Join(root, "home", name)); err != nil {
			t.Fatalf("a new folder below a link: %v", err)
		}
		wantFiles(t, filepath.Join(home, name), "only.txt")
	}
}

// One storage saved twice: nothing in the settings says that both are one folder.
func TestMoveBetweenTwoConnectionsOfOneStorage(t *testing.T) {
	ctx := t.Context()
	// rclone's memory storage is one for the whole process.
	for _, name := range []string{"syncter-same-one", "syncter-same-two"} {
		fsconfig.FileSetValue(name, "type", "memory")
		t.Cleanup(func() { fsconfig.LoadedData().DeleteSection(name) })
	}
	local := t.TempDir()
	writeSyncFiles(t, local, "a.txt", "sub/b.txt")
	localFs, err := fs.NewFs(ctx, local)
	if err != nil {
		t.Fatal(err)
	}
	at := func(remote, path string) (syncEndpoint, func() int) {
		f, err := fs.NewFs(ctx, remote+":"+path)
		if err != nil {
			t.Fatal(err)
		}
		return syncEndpoint{Remote: remote, Path: path}, func() int {
			n := 0
			if err := operations.ListFn(ctx, f, func(fs.Object) { n++ }); err != nil {
				t.Fatal(err)
			}
			return n
		}
	}
	photos, err := fs.NewFs(ctx, "syncter-same-one:same-folder/photos")
	if err != nil {
		t.Fatal(err)
	}
	if err := sync.CopyDir(ctx, photos, localFs, false); err != nil {
		t.Fatal(err)
	}
	one, count := at("syncter-same-one", "same-folder/photos")
	two, _ := at("syncter-same-two", "same-folder/photos")
	move := func(id string, from, to syncEndpoint) *syncStartRequest {
		return syncRequestFor(syncModeMove, "", "", id, func(r *syncStartRequest) {
			r.Sources, r.Destinations = []syncEndpoint{from}, []syncEndpoint{to}
		})
	}
	if err := runSync(t, move("one-to-two", one, two)); syncErrorCode(err) != syncCodeSourceDestSame {
		t.Errorf("run = %v, want %s", err, syncCodeSourceDestSame)
	}
	if n := count(); n != 2 {
		t.Fatalf("%d files are left, want the 2 there were", n)
	}

	// A second folder that holds the same files already is still a move.
	other, countOther := at("syncter-same-two", "same-folder/other")
	mustSync(t, syncRequestFor(syncModeCopy, local, "", "fill", func(r *syncStartRequest) {
		r.Destinations = []syncEndpoint{other}
	}))
	mustSync(t, move("one-to-other", one, other))
	if n, m := count(), countOther(); n != 0 || m != 2 {
		t.Fatalf("after the move %d files are left and %d arrived, want 0 and 2", n, m)
	}
}

// A chosen folder may be a link itself. It is not an empty folder: a mirror of an empty
// folder would delete everything on the other side.
func TestLinkedSourceFolderIsRead(t *testing.T) {
	for _, mode := range []string{syncModeCopy, syncModeMirror, syncModeTwoWay, syncModeMove} {
		t.Run(mode, func(t *testing.T) {
			root := t.TempDir()
			real, link, dst := filepath.Join(root, "real"), filepath.Join(root, "link"), filepath.Join(root, "dst")
			writeSyncFiles(t, real, "a.txt", "sub/b.txt")
			linkFolder(t, real, link)
			emptySyncDir(t, dst)
			mustSync(t, syncRequestFor(mode, link, dst, "linked", nil))
			wantFiles(t, dst, "a.txt", "sub/b.txt")
			if mode == syncModeMove {
				wantFiles(t, real)
				return
			}
			mustSync(t, syncRequestFor(mode, link, dst, "linked", func(r *syncStartRequest) { r.Resync = false }))
			wantFiles(t, dst, "a.txt", "sub/b.txt")
			wantFiles(t, real, "a.txt", "sub/b.txt")
		})
	}
}
