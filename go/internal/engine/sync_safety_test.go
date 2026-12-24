//go:build !js

package engine

import (
	"context"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/ignore"
)

func writeSyncFile(t *testing.T, path, content string) {
	t.Helper()
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, []byte(content), 0o600); err != nil {
		t.Fatal(err)
	}
}

func dirEntries(t *testing.T, root string) []string {
	t.Helper()
	var out []string
	err := filepath.WalkDir(root, func(path string, d os.DirEntry, err error) error {
		if err != nil {
			return err
		}
		if !d.IsDir() {
			rel, _ := filepath.Rel(root, path)
			out = append(out, filepath.ToSlash(rel))
		}
		return nil
	})
	if err != nil {
		t.Fatal(err)
	}
	return out
}

func syncRequestFor(mode string, src, dst string, runID string, mutate func(*syncStartRequest)) *syncStartRequest {
	req := &syncStartRequest{
		RunID:        runID,
		Mode:         mode,
		Sources:      []syncEndpoint{{Path: src}},
		Destinations: []syncEndpoint{{Path: dst}},
		MaxDelete:    100,
	}
	if mode == syncModeTwoWay {
		req.Workdir = filepath.Join(filepath.Dir(src), "bisync-"+runID)
		req.Resync = true
		req.ResyncMode = "newer"
	}
	if mutate != nil {
		mutate(req)
	}
	return req
}

func TestFolderSyncCopyEmptySourceIsNormal(t *testing.T) {
	root := t.TempDir()
	src := filepath.Join(root, "src")
	dst := filepath.Join(root, "dst")
	if err := os.MkdirAll(src, 0o755); err != nil {
		t.Fatal(err)
	}
	writeSyncFile(t, filepath.Join(dst, "keep.txt"), "keep")
	req := syncRequestFor(syncModeCopy, src, dst, "copy-empty", nil)
	if err := (&rcloneSyncRunner{}).Run(context.Background(), req, syncTestReporter{}); err != nil {
		t.Fatalf("copy empty source: %v", err)
	}
	if got := dirEntries(t, dst); len(got) != 1 || got[0] != "keep.txt" {
		t.Fatalf("destination files = %v, want keep.txt", got)
	}
}

// A file that is only in iCloud looks deleted to a sync, which would then delete
// the copy.
func TestFolderSyncStopsAtFilesThatAreOnlyInICloud(t *testing.T) {
	if runtime.GOOS != "darwin" {
		t.Skip("iCloud Drive is only on Apple systems")
	}
	root := t.TempDir()
	src, dst := filepath.Join(root, "src"), filepath.Join(root, "dst")
	writeSyncFile(t, filepath.Join(src, "here.txt"), "here")
	writeSyncFile(t, filepath.Join(src, "photos", ".trip.jpg.icloud"), "bplist00")
	writeSyncFile(t, filepath.Join(dst, "photos", "trip.jpg"), "the only copy on this disk")
	req := syncRequestFor(syncModeMirror, src, dst, "icloud", nil)
	err := (&rcloneSyncRunner{}).Run(context.Background(), req, syncTestReporter{})
	if err == nil || !strings.Contains(err.Error(), "only in iCloud") {
		t.Errorf("error = %v", err)
	}
	if got := dirEntries(t, dst); len(got) != 1 || got[0] != "photos/trip.jpg" {
		t.Errorf("the destination has %v, want it untouched", got)
	}

	// A file the rules leave out does not matter.
	req = syncRequestFor(syncModeMirror, src, dst, "icloud-left-out", func(r *syncStartRequest) {
		r.ExcludeRules = rulesJSONFor(t, ignore.Rules{Entries: []ignore.Entry{{Kind: "pattern", Value: "*.jpg"}}})
	})
	if err := (&rcloneSyncRunner{}).Run(context.Background(), req, syncTestReporter{}); err != nil {
		t.Errorf("a file that is left out stopped the sync: %v", err)
	}
}

func TestFolderSyncUnreadableSourceAndDestinationAreTyped(t *testing.T) {
	skipPermissionTest(t)
	t.Run("source", func(t *testing.T) {
		root := t.TempDir()
		src := filepath.Join(root, "src")
		dst := filepath.Join(root, "dst")
		writeSyncFile(t, filepath.Join(src, "a.txt"), "a")
		writeSyncFile(t, filepath.Join(dst, "keep.txt"), "keep")
		chmodCleanup(t, src, 0)
		req := syncRequestFor(syncModeMirror, src, dst, "src-denied", nil)
		err := (&rcloneSyncRunner{}).Run(context.Background(), req, syncTestReporter{})
		if err == nil || syncErrorCode(err) != syncCodeSourceUnreadable {
			t.Fatalf("error = %v (code %q), want %s", err, syncErrorCode(err), syncCodeSourceUnreadable)
		}
		if got := dirEntries(t, dst); len(got) != 1 || got[0] != "keep.txt" {
			t.Fatalf("destination changed: %v", got)
		}
	})
	t.Run("destination", func(t *testing.T) {
		root := t.TempDir()
		src := filepath.Join(root, "src")
		dst := filepath.Join(root, "dst")
		writeSyncFile(t, filepath.Join(src, "a.txt"), "a")
		writeSyncFile(t, filepath.Join(dst, "keep.txt"), "keep")
		chmodCleanup(t, dst, 0o555)
		req := syncRequestFor(syncModeCopy, src, dst, "dst-denied", nil)
		err := (&rcloneSyncRunner{}).Run(context.Background(), req, syncTestReporter{})
		if err == nil || syncErrorCode(err) != syncCodeDestPermissionDenied {
			t.Fatalf("error = %v (code %q), want %s", err, syncErrorCode(err), syncCodeDestPermissionDenied)
		}
		if got := dirEntries(t, dst); len(got) != 1 || got[0] != "keep.txt" {
			t.Fatalf("destination changed: %v", got)
		}
	})
}

func TestFolderSyncErroredSubfolderListingNeverDeletes(t *testing.T) {
	skipPermissionTest(t)
	root := t.TempDir()
	src := filepath.Join(root, "src")
	dst := filepath.Join(root, "dst")
	writeSyncFile(t, filepath.Join(src, "keep.txt"), "keep")
	writeSyncFile(t, filepath.Join(src, "sub", "hidden.txt"), "hidden")
	writeSyncFile(t, filepath.Join(dst, "keep.txt"), "keep")
	writeSyncFile(t, filepath.Join(dst, "sub", "hidden.txt"), "hidden")
	writeSyncFile(t, filepath.Join(dst, "only-destination.txt"), "d")
	chmodCleanup(t, filepath.Join(src, "sub"), 0)
	req := syncRequestFor(syncModeMirror, src, dst, "mirror-sub-denied", nil)
	err := (&rcloneSyncRunner{}).Run(context.Background(), req, syncTestReporter{})
	if err == nil || syncErrorCode(err) != syncCodeSourceUnreadable {
		t.Fatalf("error = %v (code %q), want %s", err, syncErrorCode(err), syncCodeSourceUnreadable)
	}
	want := []string{"keep.txt", "only-destination.txt", "sub/hidden.txt"}
	if got := dirEntries(t, dst); strings.Join(got, ",") != strings.Join(want, ",") {
		t.Fatalf("destination files = %v, want %v", got, want)
	}
}

func TestFolderSyncMirrorSuddenlyEmptySourceNeverDeletes(t *testing.T) {
	root := t.TempDir()
	src := filepath.Join(root, "src")
	dst := filepath.Join(root, "dst")
	writeSyncFile(t, filepath.Join(src, "a.txt"), "a")
	writeSyncFile(t, filepath.Join(dst, "extra.txt"), "extra")
	req := syncRequestFor(syncModeMirror, src, dst, "mirror-empty-src-1", nil)
	if err := (&rcloneSyncRunner{}).Run(context.Background(), req, syncTestReporter{}); err != nil {
		t.Fatalf("first mirror: %v", err)
	}
	if err := os.Remove(filepath.Join(src, "a.txt")); err != nil {
		t.Fatal(err)
	}
	req.RunID = "mirror-empty-src-2"
	err := (&rcloneSyncRunner{}).Run(context.Background(), req, syncTestReporter{})
	if err == nil || syncErrorCode(err) != syncCodeSourceEmpty {
		t.Fatalf("error = %v (code %q), want %s", err, syncErrorCode(err), syncCodeSourceEmpty)
	}
	got := dirEntries(t, dst)
	if strings.Join(got, ",") != "a.txt" {
		t.Fatalf("destination files = %v, want a.txt unchanged (no deletes)", got)
	}
}

// Finder and Windows leave their own files behind in an empty folder.
func TestFolderSyncSourceWithOnlySystemFilesIsEmpty(t *testing.T) {
	for _, mode := range []string{syncModeMirror, syncModeTwoWay} {
		for _, name := range []string{".DS_Store", "._a.txt", "Thumbs.db", "desktop.ini"} {
			root := t.TempDir()
			src, dst := filepath.Join(root, "src"), filepath.Join(root, "dst")
			writeSyncFile(t, filepath.Join(src, name), "system")
			if err := os.Mkdir(dst, 0o755); err != nil {
				t.Fatal(err)
			}
			resync := mode == syncModeTwoWay
			run := func() error {
				req := syncRequestFor(mode, src, dst, "system-files", nil)
				req.Resync, resync = resync, false
				return (&rcloneSyncRunner{}).Run(context.Background(), req, syncTestReporter{})
			}
			// A folder that had only system files may get its first real file.
			if err := run(); err != nil {
				t.Fatalf("%s %s: first run: %v", mode, name, err)
			}
			writeSyncFile(t, filepath.Join(src, "a.txt"), "a")
			if err := run(); err != nil {
				t.Fatalf("%s %s: run with a file: %v", mode, name, err)
			}
			if err := os.Remove(filepath.Join(src, "a.txt")); err != nil {
				t.Fatal(err)
			}
			if err := run(); syncErrorCode(err) != syncCodeSourceEmpty {
				t.Errorf("%s %s: error = %v, want %s", mode, name, err, syncCodeSourceEmpty)
			}
			if _, err := os.Stat(filepath.Join(dst, "a.txt")); err != nil {
				t.Errorf("%s %s: the file is gone: %v", mode, name, err)
			}
		}
	}
}

func TestFolderSyncMirrorSuddenlyEmptyDestinationNeverDeletes(t *testing.T) {
	root := t.TempDir()
	src := filepath.Join(root, "src")
	dst := filepath.Join(root, "dst")
	writeSyncFile(t, filepath.Join(src, "a.txt"), "a")
	writeSyncFile(t, filepath.Join(dst, "extra.txt"), "extra")
	req := syncRequestFor(syncModeMirror, src, dst, "mirror-empty-dst-1", nil)
	if err := (&rcloneSyncRunner{}).Run(context.Background(), req, syncTestReporter{}); err != nil {
		t.Fatalf("first mirror: %v", err)
	}
	for _, name := range dirEntries(t, dst) {
		if err := os.Remove(filepath.Join(dst, filepath.FromSlash(name))); err != nil {
			t.Fatal(err)
		}
	}
	req.RunID = "mirror-empty-dst-2"
	err := (&rcloneSyncRunner{}).Run(context.Background(), req, syncTestReporter{})
	if err == nil || syncErrorCode(err) != syncCodeSourceEmpty {
		t.Fatalf("error = %v (code %q), want %s", err, syncErrorCode(err), syncCodeSourceEmpty)
	}
	if got := dirEntries(t, dst); len(got) != 0 {
		t.Fatalf("destination files = %v, want still empty", got)
	}
	if got := dirEntries(t, src); len(got) != 1 || got[0] != "a.txt" {
		t.Fatalf("source files = %v, want a.txt unchanged", got)
	}
}

func TestFolderSyncMoveSuddenlyEmptySideNeverDeletes(t *testing.T) {
	root := t.TempDir()
	src := filepath.Join(root, "src")
	dst := filepath.Join(root, "dst")
	writeSyncFile(t, filepath.Join(src, "a.txt"), "a")
	if err := os.MkdirAll(dst, 0o755); err != nil {
		t.Fatal(err)
	}
	req := syncRequestFor(syncModeMove, src, dst, "move-empty-src-1", nil)
	if err := (&rcloneSyncRunner{}).Run(context.Background(), req, syncTestReporter{}); err != nil {
		t.Fatalf("first move: %v", err)
	}
	// An empty source has nothing to move: the run finishes as a normal
	// success with no tries and no stop.
	req.RunID = "move-empty-src-2"
	if err := (&rcloneSyncRunner{}).Run(context.Background(), req, syncTestReporter{}); err != nil {
		t.Fatalf("move with empty source: %v", err)
	}
	if got := dirEntries(t, dst); len(got) != 1 || got[0] != "a.txt" {
		t.Fatalf("destination files = %v, want a.txt unchanged", got)
	}

	// Destination suddenly empty while source has files: nothing is moved or
	// deleted from the source.
	writeSyncFile(t, filepath.Join(src, "b.txt"), "b")
	if err := os.Remove(filepath.Join(dst, "a.txt")); err != nil {
		t.Fatal(err)
	}
	req.RunID = "move-empty-dst-3"
	err := (&rcloneSyncRunner{}).Run(context.Background(), req, syncTestReporter{})
	if err == nil || syncErrorCode(err) != syncCodeSourceEmpty {
		t.Fatalf("error = %v (code %q), want %s", err, syncErrorCode(err), syncCodeSourceEmpty)
	}
	if got := dirEntries(t, src); len(got) != 1 || got[0] != "b.txt" {
		t.Fatalf("source files = %v, want b.txt unchanged", got)
	}
	if got := dirEntries(t, dst); len(got) != 0 {
		t.Fatalf("destination files = %v, want still empty", got)
	}
}

func TestFolderSyncTwoWaySuddenlyEmptySideNeverDeletes(t *testing.T) {
	root := syncTempDir(t, "syncter-safety-")
	left := filepath.Join(root, "left")
	right := filepath.Join(root, "right")
	workdir := filepath.Join(root, "bisync")
	writeSyncFile(t, filepath.Join(left, "left.txt"), "left")
	writeSyncFile(t, filepath.Join(right, "right.txt"), "right")
	req := syncRequestFor(syncModeTwoWay, left, right, "twoway-empty-1", func(r *syncStartRequest) {
		r.Workdir = workdir
		r.Resync = true
	})
	if err := (&rcloneSyncRunner{}).Run(context.Background(), req, syncTestReporter{}); err != nil {
		t.Fatalf("first two-way: %v", err)
	}
	leftBefore := len(dirEntries(t, left))
	rightBefore := len(dirEntries(t, right))
	if leftBefore != 2 || rightBefore != 2 {
		t.Fatalf("after resync left=%d right=%d, want 2 each", leftBefore, rightBefore)
	}

	// Source side suddenly empty.
	leftBackup := filepath.Join(root, "left-backup")
	for _, name := range dirEntries(t, left) {
		if err := os.Rename(filepath.Join(left, filepath.FromSlash(name)), filepath.Join(leftBackup, name)); err != nil {
			if err := os.MkdirAll(filepath.Dir(filepath.Join(leftBackup, name)), 0o755); err != nil {
				t.Fatal(err)
			}
			if err := os.Rename(filepath.Join(left, filepath.FromSlash(name)), filepath.Join(leftBackup, name)); err != nil {
				t.Fatal(err)
			}
		}
	}
	req.RunID = "twoway-empty-2"
	req.Resync = false
	req.ResyncMode = "none"
	err := (&rcloneSyncRunner{}).Run(context.Background(), req, syncTestReporter{})
	if err == nil || syncErrorCode(err) != syncCodeSourceEmpty {
		t.Fatalf("error = %v (code %q), want %s", err, syncErrorCode(err), syncCodeSourceEmpty)
	}
	if got := dirEntries(t, right); len(got) != rightBefore {
		t.Fatalf("right files = %v, want unchanged", got)
	}

	// Restore left, then empty the destination side.
	if err := os.RemoveAll(left); err != nil {
		t.Fatal(err)
	}
	if err := os.Rename(leftBackup, left); err != nil {
		t.Fatal(err)
	}
	if err := os.RemoveAll(right); err != nil {
		t.Fatal(err)
	}
	if err := os.MkdirAll(right, 0o755); err != nil {
		t.Fatal(err)
	}
	req.RunID = "twoway-empty-3"
	err = (&rcloneSyncRunner{}).Run(context.Background(), req, syncTestReporter{})
	if err == nil || syncErrorCode(err) != syncCodeSourceEmpty {
		t.Fatalf("error = %v (code %q), want %s", err, syncErrorCode(err), syncCodeSourceEmpty)
	}
	if got := dirEntries(t, left); len(got) != rightBefore {
		t.Fatalf("left files = %v, want unchanged", got)
	}
	if got := dirEntries(t, right); len(got) != 0 {
		t.Fatalf("right files = %v, want still empty", got)
	}
}

func TestFolderSyncDeleteGuardPersistsAndAllowsRealDeletes(t *testing.T) {
	root := t.TempDir()
	src := filepath.Join(root, "src")
	dst := filepath.Join(root, "dst")
	stateDir := filepath.Join(root, "guard-state")
	writeSyncFile(t, filepath.Join(src, "a.txt"), "a")
	writeSyncFile(t, filepath.Join(src, "b.txt"), "b")
	if err := os.MkdirAll(dst, 0o755); err != nil {
		t.Fatal(err)
	}
	newReq := func(runID string) *syncStartRequest {
		return syncRequestFor(syncModeMirror, src, dst, runID, func(r *syncStartRequest) {
			r.StateDir = stateDir
		})
	}
	if err := (&rcloneSyncRunner{}).Run(context.Background(), newReq("guard-1"), syncTestReporter{}); err != nil {
		t.Fatalf("first mirror: %v", err)
	}
	if _, err := os.Stat(filepath.Join(stateDir, "delete-guard.json")); err != nil {
		t.Fatalf("guard state was not saved: %v", err)
	}
	// Deleting some files is legitimate and updates the guard.
	if err := os.Remove(filepath.Join(src, "a.txt")); err != nil {
		t.Fatal(err)
	}
	if err := (&rcloneSyncRunner{}).Run(context.Background(), newReq("guard-2"), syncTestReporter{}); err != nil {
		t.Fatalf("mirror after partial delete: %v", err)
	}
	if got := dirEntries(t, dst); len(got) != 1 || got[0] != "b.txt" {
		t.Fatalf("destination files = %v, want b.txt", got)
	}
	// The destination emptied while the source still has files: a fresh
	// runner stops from the persisted guard (the counts survive a process
	// restart) with the copy review.
	if err := os.Remove(filepath.Join(dst, "b.txt")); err != nil {
		t.Fatal(err)
	}
	err := (&rcloneSyncRunner{}).Run(context.Background(), newReq("guard-3"), syncTestReporter{})
	if err == nil || syncErrorCode(err) != syncCodeSourceEmpty {
		t.Fatalf("error = %v (code %q), want %s", err, syncErrorCode(err), syncCodeSourceEmpty)
	}
	if got := dirEntries(t, dst); len(got) != 0 {
		t.Fatalf("destination files = %v, want still empty", got)
	}
	// Both sides now empty: with nothing to delete or copy the run is a
	// normal success and the guard forgets the old counts.
	if err := os.Remove(filepath.Join(src, "b.txt")); err != nil {
		t.Fatal(err)
	}
	if err := (&rcloneSyncRunner{}).Run(context.Background(), newReq("guard-4"), syncTestReporter{}); err != nil {
		t.Fatalf("both sides empty: %v", err)
	}
	if guard := loadSyncGuard(newReq("guard-5")); guard[syncSideKey("", src)] != 0 ||
		guard[syncSideKey("", combineSyncDestinationPath(dst, src, false))] != 0 {
		t.Errorf("guard after both sides empty = %v, want both counts forgotten", guard)
	}
}

func TestFolderSyncPollCarriesTypedPermissionCode(t *testing.T) {
	skipPermissionTest(t)
	root := t.TempDir()
	src := filepath.Join(root, "src")
	dst := filepath.Join(root, "dst")
	writeSyncFile(t, filepath.Join(src, "a.txt"), "a")
	if err := os.MkdirAll(dst, 0o755); err != nil {
		t.Fatal(err)
	}
	chmodCleanup(t, src, 0)
	manager := newSyncRunManager(&rcloneSyncRunner{})
	raw := validSyncRequestJSON(t, func(req map[string]interface{}) {
		req["runId"] = "typed-permission"
		req["mode"] = "mirror"
		req["sources"] = []map[string]string{{"remote": "", "path": src}}
		req["destinations"] = []map[string]string{{"remote": "", "path": dst}}
	})
	runID, err := manager.Start(raw)
	if err != nil {
		t.Fatalf("Start: %v", err)
	}
	snapshot := waitForSyncStatus(t, manager, runID, syncStatusFailed)
	if !strings.HasPrefix(snapshot.Error, syncCodeSourceUnreadable+":") {
		t.Fatalf("poll error = %q, want prefix %s:", snapshot.Error, syncCodeSourceUnreadable)
	}
	if strings.Contains(snapshot.Error, "permission denied") {
		t.Fatalf("poll error should not leak raw rclone text: %q", snapshot.Error)
	}
}
