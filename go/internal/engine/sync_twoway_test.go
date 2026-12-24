//go:build !js

package engine

import (
	"context"
	"fmt"
	"log/slog"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/rclone/rclone/fs"
	fsconfig "github.com/rclone/rclone/fs/config"
	"github.com/rclone/rclone/fs/filter"
	rclonelog "github.com/rclone/rclone/fs/log"
)

func runSync(t *testing.T, req *syncStartRequest) error {
	t.Helper()
	return (&rcloneSyncRunner{}).Run(context.Background(), req, &syncReviewTestReporter{})
}

func mustSync(t *testing.T, req *syncStartRequest) {
	t.Helper()
	if err := runSync(t, req); err != nil {
		t.Fatalf("run %s: %v", req.RunID, err)
	}
}

// ageFile sets the last edit of a file to days ago.
func ageFile(t *testing.T, path string, days int) {
	t.Helper()
	at := time.Now().AddDate(0, 0, -days)
	if err := os.Chtimes(path, at, at); err != nil {
		t.Fatal(err)
	}
}

func writeSyncFiles(t *testing.T, root string, names ...string) {
	t.Helper()
	for _, name := range names {
		writeSyncFile(t, filepath.Join(root, name), "content of "+name)
	}
}

func numbered(prefix string, count int) []string {
	names := make([]string, count)
	for i := range names {
		names[i] = fmt.Sprintf("%s%02d.txt", prefix, i)
	}
	return names
}

func readSyncFile(t *testing.T, path string) string {
	t.Helper()
	raw, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	return string(raw)
}

// trashed returns the files below a trash folder without their date.
func trashed(t *testing.T, root string) []string {
	t.Helper()
	if _, err := os.Stat(root); err != nil {
		return nil
	}
	var names []string
	for _, name := range dirEntries(t, root) {
		if _, dated := trashEntryTime(name); !dated {
			t.Errorf("trash entry %q has no date", name)
		}
		names = append(names, strings.TrimSuffix(name, filepath.Ext(name)))
	}
	return names
}

func wantNames(t *testing.T, what string, got []string, want ...string) {
	t.Helper()
	if strings.Join(got, "|") != strings.Join(want, "|") {
		t.Fatalf("%s = %v, want %v", what, got, want)
	}
}

func withTrash(req *syncStartRequest) *syncStartRequest {
	req.TrashPath, req.TrashRetentionDays = "_syncter-trash", 30
	return req
}

// A file last edited long ago stays in the trash after the run that put it
// there, whatever way it got there.
func TestTwoWayTrashKeepsOldFiles(t *testing.T) {
	t.Run("deleted and overwritten", func(t *testing.T) {
		root, left, right, _, _, newReq := newTwoWayPair(t)
		writeSyncFiles(t, left, "deleted.jpg", "edited.txt", "same.txt")
		for _, name := range []string{"deleted.jpg", "edited.txt"} {
			ageFile(t, filepath.Join(left, name), 90)
		}
		emptySyncDir(t, right)
		mustSync(t, withTrash(newReq("prime")))
		if err := os.Remove(filepath.Join(left, "deleted.jpg")); err != nil {
			t.Fatal(err)
		}
		writeSyncFile(t, filepath.Join(left, "edited.txt"), "a new version")
		mustSync(t, withTrash(newReq("next")))
		wantFiles(t, right, "edited.txt", "same.txt")
		wantNames(t, "trash", trashed(t, filepath.Join(root, "_syncter-trash", "right")), "deleted.jpg", "edited.txt")
	})
	t.Run("loser of a first run", func(t *testing.T) {
		root, left, right, _, _, newReq := newTwoWayPair(t)
		writeSyncFile(t, filepath.Join(left, "doc.txt"), "older, only here")
		ageFile(t, filepath.Join(left, "doc.txt"), 45)
		writeSyncFile(t, filepath.Join(right, "doc.txt"), "newer")
		mustSync(t, withTrash(newReq("prime")))
		wantNames(t, "trash", trashed(t, filepath.Join(root, "_syncter-trash", "left")), "doc.txt")
	})
	t.Run("confirmed delete", func(t *testing.T) {
		root, left, right, _, _, newReq := newTwoWayPair(t)
		writeSyncFiles(t, left, "a.txt", "b.txt")
		ageFile(t, filepath.Join(left, "a.txt"), 200)
		emptySyncDir(t, right)
		mustSync(t, withTrash(newReq("prime")))
		emptySyncDir(t, left)
		confirm := withTrash(newReq("confirm"))
		confirm.ConfirmReviewID = runStopEmptySide(t, withTrash(newReq("stop"))).gotReview().ID
		mustSync(t, confirm)
		writeSyncFiles(t, left, "new.txt")
		mustSync(t, withTrash(newReq("next")))
		wantFiles(t, right, "new.txt")
		wantNames(t, "trash", trashed(t, filepath.Join(root, "_syncter-trash", "right")), "a.txt", "b.txt")
	})
}

func TestConfirmedTwoWayDeleteNeedsItsTrash(t *testing.T) {
	root, left, right, _, _, newReq := newTwoWayPair(t)
	writeSyncFiles(t, left, "a.txt", "b.txt")
	emptySyncDir(t, right)
	mustSync(t, withTrash(newReq("prime")))
	emptySyncDir(t, left)
	confirm := withTrash(newReq("confirm"))
	confirm.ConfirmReviewID = runStopEmptySide(t, withTrash(newReq("stop"))).gotReview().ID
	// A file where the trash folder should be.
	writeSyncFile(t, filepath.Join(root, "_syncter-trash"), "in the way")
	if err := runSync(t, confirm); err == nil {
		t.Fatal("the confirmed delete ran without a trash folder")
	}
	wantFiles(t, right, "a.txt", "b.txt")
}

func TestDryRunKeepsOldTrash(t *testing.T) {
	root := t.TempDir()
	src, dst := filepath.Join(root, "src"), filepath.Join(root, "dst")
	writeSyncFiles(t, src, "x.txt")
	emptySyncDir(t, dst)
	old := filepath.Join(root, "_syncter-trash", "dst", "gone.txt"+time.Now().AddDate(0, 0, -40).Format(".20060102-150405"))
	writeSyncFile(t, old, "gone")
	mustSync(t, withTrash(syncRequestFor(syncModeMirror, src, dst, "dry", func(r *syncStartRequest) { r.DryRun = true })))
	if _, err := os.Stat(old); err != nil {
		t.Fatalf("the dry run emptied the trash: %v", err)
	}
	mustSync(t, withTrash(syncRequestFor(syncModeMirror, src, dst, "real", nil)))
	if _, err := os.Stat(old); !os.IsNotExist(err) {
		t.Fatalf("the real run kept an expired file: %v", err)
	}
}

// The folder beside a mounted disk belongs to the system.
func TestTrashInsideARootWithoutWritableParent(t *testing.T) {
	if runtime.GOOS == "windows" {
		t.Skip("a mode does not make a folder read-only on Windows")
	}
	root := t.TempDir()
	volumes := filepath.Join(root, "Volumes")
	src, disk := filepath.Join(root, "src"), filepath.Join(volumes, "Disk")
	writeSyncFile(t, filepath.Join(src, "x.txt"), "new content")
	writeSyncFile(t, filepath.Join(disk, "x.txt"), "old")
	writeSyncFiles(t, disk, "extra.txt")
	if err := os.Chmod(volumes, 0o555); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = os.Chmod(volumes, 0o755) })
	for _, id := range []string{"first", "second"} {
		mustSync(t, withTrash(syncRequestFor(syncModeMirror, src, disk, id, nil)))
		if got := readSyncFile(t, filepath.Join(disk, "x.txt")); got != "new content" {
			t.Fatalf("x.txt = %q", got)
		}
		wantNames(t, "trash", trashed(t, filepath.Join(disk, "_syncter-trash", "Disk")), "extra.txt", "x.txt")
	}
}

// A new computer starts with an empty folder: the files come from the other
// side, and nothing is offered for deletion.
func TestFirstTwoWayRunOnlyCopies(t *testing.T) {
	for _, empty := range []string{"left", "right"} {
		t.Run(empty+" empty", func(t *testing.T) {
			root, left, right, _, _, newReq := newTwoWayPair(t)
			full := map[string]string{"left": right, "right": left}[empty]
			emptySyncDir(t, filepath.Join(root, empty))
			writeSyncFiles(t, full, "a.txt", "b.txt")
			mustSync(t, newReq("prime"))
			wantFiles(t, left, "a.txt", "b.txt")
			wantFiles(t, right, "a.txt", "b.txt")
		})
	}
}

func wantNeedsResync(t *testing.T, req *syncStartRequest) {
	t.Helper()
	if err := runSync(t, req); syncErrorCode(err) != syncCodeNeedsResync {
		t.Fatalf("run %s = %v (%s), want %s", req.RunID, err, syncErrorCode(err), syncCodeNeedsResync)
	}
}

// Each of these used to end in "bisync aborted" on every later run.
func TestTwoWayWithoutUsableListings(t *testing.T) {
	t.Run("after a dry run", func(t *testing.T) {
		_, left, right, _, _, newReq := newTwoWayPair(t)
		writeSyncFiles(t, left, "a.txt")
		emptySyncDir(t, right)
		dry := newReq("prime-dry")
		dry.DryRun = true
		mustSync(t, dry)
		wantNeedsResync(t, newReq("next1"))
		mustSync(t, newReq("prime"))
		wantFiles(t, right, "a.txt")
	})
	t.Run("both empty, then a file", func(t *testing.T) {
		_, left, right, _, _, newReq := newTwoWayPair(t)
		emptySyncDir(t, left)
		emptySyncDir(t, right)
		mustSync(t, newReq("prime"))
		writeSyncFiles(t, left, "a.txt")
		mustSync(t, newReq("next1"))
		wantFiles(t, right, "a.txt")
		writeSyncFiles(t, right, "b.txt")
		mustSync(t, newReq("next2"))
		wantFiles(t, left, "a.txt", "b.txt")
	})
	t.Run("both emptied, then a file", func(t *testing.T) {
		_, left, right, _, _, newReq := newTwoWayPair(t)
		writeSyncFiles(t, left, "a.txt", "b.txt")
		emptySyncDir(t, right)
		mustSync(t, newReq("prime"))
		emptySyncDir(t, left)
		emptySyncDir(t, right)
		mustSync(t, newReq("next1"))
		writeSyncFiles(t, right, "c.txt")
		mustSync(t, newReq("next2"))
		wantFiles(t, left, "c.txt")
	})
	t.Run("another folder", func(t *testing.T) {
		root, left, right, _, _, newReq := newTwoWayPair(t)
		writeSyncFiles(t, left, "a.txt", "b.txt")
		emptySyncDir(t, right)
		mustSync(t, newReq("prime"))
		other := filepath.Join(root, "other")
		writeSyncFiles(t, other, "c.txt")
		moved := newReq("next1")
		moved.Sources[0].Path = other
		wantNeedsResync(t, moved)
		wantFiles(t, right, "a.txt", "b.txt")
	})
	t.Run("another mode in between", func(t *testing.T) {
		_, left, right, _, _, newReq := newTwoWayPair(t)
		writeSyncFiles(t, left, "a.txt", "b.txt")
		emptySyncDir(t, right)
		mustSync(t, newReq("prime"))
		copyRun := newReq("copy")
		copyRun.Mode = syncModeCopy
		mustSync(t, copyRun)
		// While the pair only copies, clearing the source keeps the copies.
		if err := os.Remove(filepath.Join(left, "a.txt")); err != nil {
			t.Fatal(err)
		}
		wantNeedsResync(t, newReq("next1"))
		wantFiles(t, right, "a.txt", "b.txt")
	})
}

// The other modes make a destination folder that is not there yet.
func TestTwoWayMakesANewDestinationFolder(t *testing.T) {
	_, left, right, _, _, newReq := newTwoWayPair(t)
	writeSyncFiles(t, left, "a.txt")
	mustSync(t, newReq("prime"))
	wantFiles(t, right, "a.txt")
}

// The remote of an encrypted destination keeps its name when the person picks
// another folder; the listings of the old folder must not be used on it.
func TestTwoWayEncryptedDestinationMoved(t *testing.T) {
	root, left, _, _, _, newReq := newTwoWayPair(t)
	const remote = "syncter_moved_crypt"
	t.Cleanup(func() { fsconfig.DeleteRemote(remote) })
	register := func(base string) {
		if err := os.MkdirAll(base, 0o755); err != nil {
			t.Fatal(err)
		}
		registerTestRemote(t, remote, map[string]string{
			"type": "crypt", "remote": "local:" + base, "password": "some password value",
			"filename_encryption": "standard", "directory_name_encryption": "true",
			"filename_encoding": "base64", "suffix": "none",
		})
	}
	fsconfig.FileSetValue("local", "type", "local")
	t.Cleanup(func() { fsconfig.DeleteRemote("local") })
	request := func(id string) *syncStartRequest {
		req := withTrash(newReq(id))
		req.Destinations = []syncEndpoint{{Remote: remote}}
		return req
	}
	writeSyncFiles(t, left, "a.txt", "b.txt", "c.txt")
	register(filepath.Join(root, "cloud", "one"))
	mustSync(t, request("prime"))
	mustSync(t, request("next1"))
	register(filepath.Join(root, "cloud", "two"))
	wantNeedsResync(t, request("next2"))
	mustSync(t, request("prime2"))
	mustSync(t, request("next3"))
	wantFiles(t, left, "a.txt", "b.txt", "c.txt")
	if got := dirEntries(t, filepath.Join(root, "cloud", "two")); len(got) != 3 {
		t.Fatalf("new folder holds %d files, want 3", len(got))
	}
}

// Once its trash exists inside the encrypted folder, an emptied destination
// still counts as empty.
func TestTwoWayEncryptedDestinationEmptied(t *testing.T) {
	root, left, _, _, _, newReq := newTwoWayPair(t)
	const remote = "syncter_emptied_crypt"
	t.Cleanup(func() { fsconfig.DeleteRemote(remote) })
	cloud := filepath.Join(root, "cloud")
	emptySyncDir(t, cloud)
	registerTestRemote(t, remote, map[string]string{
		"type": "crypt", "remote": cloud, "password": "some password value",
		"filename_encryption": "off", "directory_name_encryption": "false", "suffix": "none",
	})
	request := func(id string) *syncStartRequest {
		req := withTrash(newReq(id))
		req.Destinations = []syncEndpoint{{Remote: remote}}
		return req
	}
	writeSyncFiles(t, left, "a.txt", "b.txt", "c.txt")
	mustSync(t, request("prime"))
	if err := os.Remove(filepath.Join(left, "c.txt")); err != nil {
		t.Fatal(err)
	}
	mustSync(t, request("next1"))
	for _, name := range []string{"a.txt", "b.txt"} {
		if err := os.Remove(filepath.Join(cloud, name)); err != nil {
			t.Fatal(err)
		}
	}
	review := runStopEmptySide(t, request("stop")).gotReview()
	if review == nil || review.Side != syncSideDestination || review.Count != 2 {
		t.Fatalf("review = %+v, want the 2 files of the source", review)
	}
}

// Stop, quitting and a deadline all cancel the context in the middle of the
// transfers. The next run goes on from there.
func TestCancelledTwoWayRunGoesOn(t *testing.T) {
	for _, first := range []bool{true, false} {
		t.Run(fmt.Sprintf("first run %v", first), func(t *testing.T) {
			_, left, right, _, _, newReq := newTwoWayPair(t)
			emptySyncDir(t, right)
			writeSyncFiles(t, left, "stable.txt")
			if !first {
				mustSync(t, newReq("prime"))
			}
			files := numbered("sub/n", 2000)
			writeSyncFiles(t, left, files...)
			ctx, cancel := context.WithCancel(context.Background())
			defer cancel()
			go func() {
				for ctx.Err() == nil {
					if done, _ := os.ReadDir(filepath.Join(right, "sub")); len(done) > 20 {
						cancel()
					}
					time.Sleep(time.Millisecond)
				}
			}()
			id := "next-cancelled"
			if first {
				id = "prime"
			}
			if err := (&rcloneSyncRunner{}).Run(ctx, newReq(id), &syncReviewTestReporter{}); err == nil {
				t.Skip("the run ended before it could be cancelled")
			}
			mustSync(t, newReq("next"))
			if got := len(dirEntries(t, right)); got != len(files)+1 {
				t.Fatalf("%d files arrived, want %d", got, len(files)+1)
			}
		})
	}
}

// One edit in a small folder is a large share of it.
func TestSmallTwoWayFolderIsNotStopped(t *testing.T) {
	_, left, right, _, _, newReq := newTwoWayPair(t)
	emptySyncDir(t, right)
	writeSyncFile(t, filepath.Join(left, "passwords.kdbx"), "v1")
	request := func(id string) *syncStartRequest {
		req := newReq(id)
		req.MaxDelete = 10
		return req
	}
	mustSync(t, request("prime"))
	writeSyncFile(t, filepath.Join(left, "passwords.kdbx"), "v2 edited")
	mustSync(t, request("next1"))
	if got := readSyncFile(t, filepath.Join(right, "passwords.kdbx")); got != "v2 edited" {
		t.Fatalf("other side = %q", got)
	}
	writeSyncFiles(t, left, "b.txt", "c.txt")
	mustSync(t, request("next2"))
	if err := os.Remove(filepath.Join(left, "b.txt")); err != nil {
		t.Fatal(err)
	}
	mustSync(t, request("next3"))
	wantFiles(t, right, "c.txt", "passwords.kdbx")
}

func TestManyTwoWayDeletesAskFirst(t *testing.T) {
	_, left, right, _, _, newReq := newTwoWayPair(t)
	emptySyncDir(t, right)
	names := numbered("f", 20)
	writeSyncFiles(t, left, names...)
	request := func(id string) *syncStartRequest {
		req := newReq(id)
		req.MaxDelete = 10
		return req
	}
	mustSync(t, request("prime"))
	for _, name := range names[:5] {
		if err := os.Remove(filepath.Join(left, name)); err != nil {
			t.Fatal(err)
		}
	}
	dry := request("stop-dry")
	dry.DryRun = true
	if review := runStopEmptySide(t, dry).gotReview(); review == nil || review.Count != 5 {
		t.Fatalf("dry run review = %+v, want 5 files", review)
	}
	review := runStopEmptySide(t, request("stop")).gotReview()
	if review == nil || review.Kind != syncReviewKindDelete || review.Reason != syncReviewReasonDeleted ||
		review.Side != syncSideSource || review.Count != 5 || review.Files[0].Path != "f00.txt" {
		t.Fatalf("review = %+v, want the 5 deleted files", review)
	}
	wantFiles(t, right, names...)

	// One more file went since the person looked: they see the longer list.
	if err := os.Remove(filepath.Join(left, names[5])); err != nil {
		t.Fatal(err)
	}
	confirm := request("confirm1")
	confirm.ConfirmReviewID = review.ID
	review = runStopEmptySide(t, confirm).gotReview()
	if review == nil || review.Count != 6 {
		t.Fatalf("second review = %+v, want 6 files", review)
	}
	wantFiles(t, right, names...)

	confirm = request("confirm2")
	confirm.ConfirmReviewID = review.ID
	mustSync(t, confirm)
	wantFiles(t, right, names[6:]...)
	mustSync(t, request("next"))
}

func TestEveryFileChangedAsksFirst(t *testing.T) {
	_, left, right, _, _, newReq := newTwoWayPair(t)
	emptySyncDir(t, right)
	names := numbered("f", 12)
	writeSyncFiles(t, left, names...)
	mustSync(t, newReq("prime"))
	for _, name := range names {
		writeSyncFile(t, filepath.Join(left, name), "scrambled")
	}
	review := runStopEmptySide(t, newReq("stop")).gotReview()
	if review == nil || review.Kind != syncReviewKindCopy || review.Reason != syncReviewReasonChanged || review.Count != 12 {
		t.Fatalf("review = %+v, want 12 changed files", review)
	}
	if got := readSyncFile(t, filepath.Join(right, names[0])); got != "content of "+names[0] {
		t.Fatalf("other side changed without a confirm: %q", got)
	}
	confirm := newReq("confirm")
	confirm.ConfirmReviewID = review.ID
	mustSync(t, confirm)
	if got := readSyncFile(t, filepath.Join(right, names[0])); got != "scrambled" {
		t.Fatalf("other side = %q after the confirm", got)
	}
}

// A confirmed empty folder is a fresh start: the next file is copied.
func TestNewFileAfterConfirmedTwoWayDelete(t *testing.T) {
	for _, pause := range []bool{false, true} {
		t.Run(fmt.Sprintf("run in between %v", pause), func(t *testing.T) {
			_, left, right, _, _, newReq := newTwoWayPair(t)
			emptySyncDir(t, right)
			writeSyncFiles(t, left, "a.txt", "b.txt", "c.txt")
			mustSync(t, newReq("prime"))
			emptySyncDir(t, left)
			confirm := newReq("confirm")
			confirm.ConfirmReviewID = runStopEmptySide(t, newReq("stop")).gotReview().ID
			mustSync(t, confirm)
			if pause {
				mustSync(t, newReq("next0"))
			}
			writeSyncFiles(t, left, "new.txt")
			mustSync(t, newReq("next1"))
			wantFiles(t, right, "new.txt")
		})
	}
}

func TestAllowEmptySideForTwoWay(t *testing.T) {
	root, left, right, _, _, newReq := newTwoWayPair(t)
	emptySyncDir(t, right)
	writeSyncFiles(t, left, "a.txt", "b.txt")
	mustSync(t, withTrash(newReq("prime")))
	emptySyncDir(t, left)
	req := withTrash(newReq("next1"))
	req.AllowEmptySide = true
	mustSync(t, req)
	wantFiles(t, right)
	wantNames(t, "trash", trashed(t, filepath.Join(root, "_syncter-trash", "right")), "a.txt", "b.txt")
	writeSyncFiles(t, left, "c.txt")
	mustSync(t, withTrash(newReq("next2")))
	wantFiles(t, right, "c.txt")
}

// A killed run leaves its lock behind; the next run waits for its end.
func TestTwoWayRunWaitsForTheLockOfAKilledRun(t *testing.T) {
	for name, lock := range map[string]string{
		"with an end": fmt.Sprintf(`{"TimeExpires":%q}`, time.Now().Add(1500*time.Millisecond).Format(time.RFC3339Nano)),
		"cut off":     "4242",
	} {
		t.Run(name, func(t *testing.T) {
			_, left, right, workdir, _, newReq := newTwoWayPair(t)
			emptySyncDir(t, right)
			writeSyncFiles(t, left, "a.txt", "b.txt")
			mustSync(t, newReq("prime"))
			path := strings.TrimSuffix(syncListingPath(t, workdir, ".path1.lst"), ".path1.lst") + ".lck"
			writeSyncFile(t, path, lock)
			if name == "cut off" {
				at := time.Now().Add(-121 * time.Second)
				if err := os.Chtimes(path, at, at); err != nil {
					t.Fatal(err)
				}
			}
			writeSyncFiles(t, left, "c.txt")
			req := newReq("next")
			req.MaxLockSeconds, req.Recover, req.Resilient = 120, true, true
			mustSync(t, req)
			wantFiles(t, right, "a.txt", "b.txt", "c.txt")
		})
	}
	t.Run("of a live run", func(t *testing.T) {
		_, left, right, workdir, _, newReq := newTwoWayPair(t)
		emptySyncDir(t, right)
		writeSyncFiles(t, left, "a.txt")
		mustSync(t, newReq("prime"))
		path := strings.TrimSuffix(syncListingPath(t, workdir, ".path1.lst"), ".path1.lst") + ".lck"
		writeSyncFile(t, path, fmt.Sprintf(`{"TimeExpires":%q}`, time.Now().Add(time.Hour).Format(time.RFC3339Nano)))
		req := newReq("next")
		req.MaxLockSeconds = 120
		if err := runSync(t, req); syncErrorCode(err) != syncCodeRunExists {
			t.Fatalf("run = %v, want %s", err, syncCodeRunExists)
		}
	})
}

// rclone joins both paths into one file name.
func TestTwoWayLongPaths(t *testing.T) {
	root, _, _, _, _, newReq := newTwoWayPair(t)
	left := filepath.Join(root, strings.Repeat("a long folder name ", 4)+"x", strings.Repeat("and one more below ", 4)+"x", "left")
	right := filepath.Join(root, strings.Repeat("Проекты и документы ", 3)+"x", "right") // Windows drops a space at the end of a name
	emptySyncDir(t, right)
	writeSyncFiles(t, left, "a.txt", "b.txt")
	request := func(id string) *syncStartRequest {
		req := withTrash(newReq(id))
		req.Sources[0].Path, req.Destinations[0].Path = left, right
		return req
	}
	mustSync(t, request("prime"))
	writeSyncFiles(t, right, "c.txt")
	if err := os.Remove(filepath.Join(left, "a.txt")); err != nil {
		t.Fatal(err)
	}
	mustSync(t, request("next"))
	wantFiles(t, left, "b.txt", "c.txt")
	wantFiles(t, right, "b.txt", "c.txt")
	wantNames(t, "trash", trashed(t, filepath.Join(filepath.Dir(right), "_syncter-trash", "right")), "a.txt")
}

func TestUnsafeFolderCombinationsAreRefused(t *testing.T) {
	root := t.TempDir()
	at := func(name string) syncEndpoint { return syncEndpoint{Path: filepath.Join(root, name)} }
	two := syncRequestFor(syncModeMirror, at("a").Path, at("dst").Path, "two-sources", func(r *syncStartRequest) {
		r.Sources = append(r.Sources, at("b"))
	})
	if err := validateSyncRequest(two); err == nil {
		t.Fatal("two folders may mirror into one and delete each other's files")
	}
	two.IncludeSourceFolder = true
	if err := validateSyncRequest(two); err != nil {
		t.Fatalf("two folders with their own names: %v", err)
	}
	move := syncRequestFor(syncModeMove, at("a").Path, at("dst").Path, "two-destinations", func(r *syncStartRequest) {
		r.Destinations = append(r.Destinations, at("dst2"))
	})
	if err := validateSyncRequest(move); err == nil {
		t.Fatal("a move to two destinations was accepted")
	}
}

// The cost of the excluded files must not grow with the listed ones, so they
// may not become filter rules.
func TestExcludedFilesAreNotFilterRules(t *testing.T) {
	root := t.TempDir()
	src, dst := filepath.Join(root, "src"), filepath.Join(root, "dst")
	emptySyncDir(t, dst)
	writeSyncFiles(t, src, append(numbered("keep", 30), "a/x.log", "b/x.log", "skipped/deep/y.txt")...)
	req := syncRequestFor(syncModeMirror, src, dst, "rules", func(r *syncStartRequest) {
		r.ExcludeRules = []byte(`{"entries":[{"kind":"pattern","value":"*.log"},{"kind":"pattern","value":"skipped/"}]}`)
	})
	ctx, err := buildSyncRunContext(context.Background(), req)
	if err != nil {
		t.Fatal(err)
	}
	plans, _, err := (&rcloneSyncRunner{}).preflight(ctx, req, syncTestReporter{}, newSyncSkipList())
	if err != nil {
		t.Fatal(err)
	}
	plain, err := buildSyncFilter(&syncStartRequest{})
	if err != nil {
		t.Fatal(err)
	}
	if filter.GetConfig(ctx).DumpFilters() != plain.DumpFilters() {
		t.Fatal("the run's filter carries rules for excluded paths")
	}
	var listed []string
	for _, dir := range []string{"", "a", "b"} {
		entries, err := plans[0].srcFs.List(ctx, dir)
		if err != nil {
			t.Fatal(err)
		}
		entries.ForObject(func(o fs.Object) { listed = append(listed, o.Remote()) })
	}
	if len(listed) != 30 {
		t.Fatalf("rclone sees %d files, want the 30 kept ones: %v", len(listed), listed)
	}
	mustSync(t, req)
	wantFiles(t, dst, numbered("keep", 30)...)
}

func TestWalkIgnoresVanishedFiles(t *testing.T) {
	root := t.TempDir()
	writeSyncFiles(t, root, numbered("f", 50)...)
	writeSyncFiles(t, root, "sub/a.txt")
	removed := false
	res, err := prewalkLocalSyncTree(context.Background(), root, nil, nil, true, false, func(abs, rel string) string {
		if !removed { // the rest of the folder goes away under the walk
			removed = true
			for _, name := range append(numbered("f", 50), "sub") {
				if other := filepath.Join(root, name); other != abs {
					_ = os.RemoveAll(other)
				}
			}
		}
		return ""
	})
	if err != nil {
		t.Fatalf("a file that went away failed the walk: %v", err)
	}
	if len(res.files) != 1 {
		t.Fatalf("walk found %d files, want the one that is left", len(res.files))
	}
}

// A restore that is still running builds its result in a hidden folder. A sync
// of the same place neither copies that folder nor removes it.
func TestRunningRestoreIsLeftAlone(t *testing.T) {
	const partial = ".syncter-0a1b2c3d4e5f.partial"
	t.Run("two-way", func(t *testing.T) {
		_, left, right, _, _, newReq := newTwoWayPair(t)
		writeSyncFiles(t, left, "a.txt")
		emptySyncDir(t, right)
		mustSync(t, newReq("prime"))
		writeSyncFiles(t, left, "sub/"+partial+"/half.txt", "b.txt")
		mustSync(t, newReq("next"))
		wantFiles(t, right, "a.txt", "b.txt")
		if _, err := os.Stat(filepath.Join(right, "sub", partial)); !os.IsNotExist(err) {
			t.Errorf("the hidden folder was made on the other side: %v", err)
		}
		readSyncFile(t, filepath.Join(left, "sub", partial, "half.txt"))
	})
	t.Run("mirror", func(t *testing.T) {
		root := t.TempDir()
		src, dst := filepath.Join(root, "src"), filepath.Join(root, "dst")
		writeSyncFiles(t, src, "a.txt")
		writeSyncFiles(t, dst, "old.txt", partial+"/half.txt")
		mustSync(t, withTrash(syncRequestFor(syncModeMirror, src, dst, "mirror", nil)))
		wantFiles(t, dst, partial+"/half.txt", "a.txt")
	})
}

// A first run makes the folder it copies into. The dry run says what it would
// copy there and makes nothing.
func TestTwoWayDryRunIntoAMissingFolder(t *testing.T) {
	_, left, right, _, _, newReq := newTwoWayPair(t)
	writeSyncFiles(t, left, "a.txt", "sub/b.txt")
	var mu sync.Mutex
	var log strings.Builder
	rclonelog.Handler.SetOutput(func(_ slog.Level, text string) {
		mu.Lock()
		defer mu.Unlock()
		log.WriteString(text)
	})
	defer rclonelog.Handler.ResetOutput()
	dry := newReq("prime-dry")
	dry.DryRun = true
	mustSync(t, dry)
	mu.Lock()
	said := log.String()
	mu.Unlock()
	for _, name := range []string{"a.txt", "sub/b.txt"} {
		if !strings.Contains(said, name+": Skipped copy") {
			t.Errorf("the dry run does not name %s: %s", name, said)
		}
	}
	if _, err := os.Stat(right); !os.IsNotExist(err) {
		t.Fatalf("the dry run made the folder (%v)", err)
	}
	mustSync(t, newReq("prime"))
	wantFiles(t, right, "a.txt", "sub/b.txt")
}
