//go:build !js

package engine

// Tests for what a confirmed empty-side delete leaves behind: the bisync listings the confirm writes by hand, the files it
// keeps, and the states a crash, a second confirm or a grown list can
// produce. Every claim here is data safety: a fault deletes user files.

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"runtime"
	"strings"
	"sync"
	"testing"
	"time"
)

// syncListingTimeRe matches the timestamp field of a bisync listing line
// (rclone cmd/bisync/listing.go timeFormat).
var syncListingTimeRe = regexp.MustCompile(`\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{9}[+-]\d{4}`)

// newTwoWayPair builds a two-way pair of local directories in a short temp
// root (bisync's lock file name embeds both side paths) and returns its
// roots plus a request builder. Both runs share one workdir, so the pair's
// listings live there.
func newTwoWayPair(t *testing.T) (root, left, right, workdir, stateDir string, newReq func(string) *syncStartRequest) {
	t.Helper()
	root = syncTempDir(t, "syncter-tw-listing-")
	left = filepath.Join(root, "left")
	right = filepath.Join(root, "right")
	workdir = filepath.Join(root, "bisync")
	stateDir = filepath.Join(root, "guard")
	newReq = func(runID string) *syncStartRequest {
		return syncRequestFor(syncModeTwoWay, left, right, runID, func(r *syncStartRequest) {
			r.Workdir = workdir
			r.StateDir = stateDir
			// Every run after the first one must not resync: a resync would
			// hide a listing this confirm got wrong.
			if strings.HasPrefix(runID, "stop") || strings.HasPrefix(runID, "confirm") ||
				strings.HasPrefix(runID, "next") || strings.HasPrefix(runID, "after") {
				r.Resync = false
				r.ResyncMode = "none"
			}
		})
	}
	return root, left, right, workdir, stateDir, newReq
}

// syncListingPath is the one listing file of a pair with the given suffix.
func syncListingPath(t *testing.T, workdir, suffix string) string {
	t.Helper()
	matches, err := filepath.Glob(filepath.Join(workdir, "*"+suffix))
	if err != nil {
		t.Fatalf("glob %s: %v", suffix, err)
	}
	if len(matches) != 1 {
		t.Fatalf("listing %s in %s: found %d, want 1 (%v)", suffix, workdir, len(matches), matches)
	}
	return matches[0]
}

func readSyncListingLines(t *testing.T, path string) []string {
	t.Helper()
	raw, err := os.ReadFile(path)
	if err != nil {
		t.Fatalf("read listing %s: %v", path, err)
	}
	return strings.Split(strings.TrimSuffix(string(raw), "\n"), "\n")
}

// wantSameListing asserts a hand-written listing holds the same lines rclone
// itself writes for the same files: same header format, same order, same
// flags, sizes, hashes and times. Only directory times may differ: a
// directory created on the side that lost it carries its own time, and
// bisync never compares directory times (cmd/bisync/deltas.go skips them,
// listing.go fileInfoEqual returns early for two directories).
func wantSameListing(t *testing.T, ours, rcloneWritten []string) {
	t.Helper()
	const header = "# bisync listing v1 from "
	if len(ours) == 0 || len(rcloneWritten) == 0 {
		t.Fatalf("empty listing: ours=%d rclone=%d", len(ours), len(rcloneWritten))
	}
	if !strings.HasPrefix(ours[0], header) || !strings.HasPrefix(rcloneWritten[0], header) {
		t.Fatalf("listing header = %q / %q, want %q...", ours[0], rcloneWritten[0], header)
	}
	if len(ours) != len(rcloneWritten) {
		t.Fatalf("listing lines = %d, rclone writes %d\nours:\n%s\nrclone:\n%s",
			len(ours), len(rcloneWritten), strings.Join(ours, "\n"), strings.Join(rcloneWritten, "\n"))
	}
	for i := 1; i < len(ours); i++ {
		if ours[i] == rcloneWritten[i] {
			continue
		}
		if strings.HasPrefix(ours[i], "d ") && strings.HasPrefix(rcloneWritten[i], "d ") &&
			syncListingTimeRe.ReplaceAllString(ours[i], "") == syncListingTimeRe.ReplaceAllString(rcloneWritten[i], "") {
			continue
		}
		t.Errorf("listing line %d =\n  ours:  %q\n  rclone:%q", i+1, ours[i], rcloneWritten[i])
	}
}

// wantFiles asserts the files (not directories) of a directory, sorted.
func wantFiles(t *testing.T, root string, want ...string) {
	t.Helper()
	got := dirEntries(t, root)
	if len(got) != len(want) {
		t.Fatalf("%s files = %v, want %v", root, got, want)
	}
	for i := range want {
		if got[i] != want[i] {
			t.Fatalf("%s files = %v, want %v", root, got, want)
		}
	}
}

func wantDir(t *testing.T, root, rel string) {
	t.Helper()
	info, err := os.Stat(filepath.Join(root, filepath.FromSlash(rel)))
	if err != nil || !info.IsDir() {
		t.Fatalf("%s/%s is not a directory: %v", root, rel, err)
	}
}

// TestConfirmedTwoWayListingsMatchRclone proves the listings a confirmed
// two-way delete writes by hand are the listings rclone v1.72.1 writes: the
// next normal run neither resyncs nor sees a change, and its own listing is
// the same file line for line.
func TestConfirmedTwoWayListingsMatchRclone(t *testing.T) {
	_, left, right, workdir, stateDir, newReq := newTwoWayPair(t)
	if err := os.MkdirAll(right, 0o755); err != nil {
		t.Fatal(err)
	}
	writeSyncFile(t, filepath.Join(left, "a.txt"), "alpha")
	writeSyncFile(t, filepath.Join(left, "sub", "b.bin"), strings.Repeat("x", 1000))
	writeSyncFile(t, filepath.Join(left, "empty.txt"), "")
	writeSyncFile(t, filepath.Join(left, "space name.txt"), "spaced")
	if err := os.Mkdir(filepath.Join(left, "empty-dir"), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := (&rcloneSyncRunner{}).Run(context.Background(), newReq("prime"), syncTestReporter{}); err != nil {
		t.Fatalf("first two-way run: %v", err)
	}

	// The source side becomes empty: the guard stops with a delete review
	// of the four destination files.
	if err := os.RemoveAll(left); err != nil {
		t.Fatal(err)
	}
	if err := os.MkdirAll(left, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := (&rcloneSyncRunner{}).Run(context.Background(), newReq("stop"), &syncReviewTestReporter{}); err == nil {
		t.Fatal("empty source did not stop the two-way run")
	}
	saved := loadSyncReviewFile(stateDir)
	if saved == nil || saved.Count != 4 {
		t.Fatalf("saved review = %+v, want 4 files", saved)
	}

	// A file appears on the surviving side after the review: the confirm
	// keeps it and copies it to the empty side.
	writeSyncFile(t, filepath.Join(right, "new.txt"), "new")

	confirmReq := newReq("confirm")
	confirmReq.ConfirmReviewID = saved.ID
	confirmReporter := &syncReviewTestReporter{}
	if err := (&rcloneSyncRunner{}).Run(context.Background(), confirmReq, confirmReporter); err == nil {
		t.Fatal("kept file did not stop the confirm again")
	}
	wantFiles(t, right, "new.txt")
	wantFiles(t, left, "new.txt")
	wantDir(t, right, "sub")
	wantDir(t, right, "empty-dir")
	wantDir(t, left, "sub")
	wantDir(t, left, "empty-dir")
	keptReview := confirmReporter.gotReview()
	if keptReview == nil || keptReview.Count != 1 || keptReview.Files[0].Path != "new.txt" {
		t.Fatalf("stop-again review = %+v, want the kept new.txt", keptReview)
	}

	ours1 := readSyncListingLines(t, syncListingPath(t, workdir, ".path1.lst"))
	ours2 := readSyncListingLines(t, syncListingPath(t, workdir, ".path2.lst"))
	if strings.Join(ours1, "\n") != strings.Join(ours2, "\n") {
		t.Fatalf("the two listings must be identical:\npath1:\n%s\npath2:\n%s",
			strings.Join(ours1, "\n"), strings.Join(ours2, "\n"))
	}
	// Our listing describes the surviving side exactly.
	wantLine := map[string]bool{"empty-dir": false, "new.txt": false, "sub": false}
	for _, line := range ours1[1:] {
		name := strings.TrimSuffix(strings.TrimPrefix(line[strings.LastIndex(line, " ")+1:], `"`), `"`)
		if _, ok := wantLine[name]; ok {
			wantLine[name] = true
		}
	}
	for name, seen := range wantLine {
		if !seen {
			t.Errorf("our listing has no entry for %q:\n%s", name, strings.Join(ours1, "\n"))
		}
	}

	// The next normal run must not answer NEEDS_RESYNC and must not move a
	// byte: no transfers are reported at all.
	nextReq := newReq("next")
	nextReporter := &syncReviewTestReporter{}
	if err := (&rcloneSyncRunner{}).Run(context.Background(), nextReq, nextReporter); err != nil {
		t.Fatalf("next two-way run failed (a false NEEDS_RESYNC?): %v", err)
	}
	if nextReporter.gotReview() != nil {
		t.Fatalf("next run reported a review: %+v", nextReporter.gotReview())
	}
	if got := dirEntries(t, left); strings.Join(got, ",") != "new.txt" {
		t.Fatalf("left after next run = %v, want only new.txt", got)
	}
	if got := dirEntries(t, right); strings.Join(got, ",") != "new.txt" {
		t.Fatalf("right after next run = %v, want only new.txt", got)
	}

	// rclone rewrote both listings from the same files: line for line they
	// are what our confirm wrote.
	wantSameListing(t, ours1, readSyncListingLines(t, syncListingPath(t, workdir, ".path1.lst")))
	wantSameListing(t, ours2, readSyncListingLines(t, syncListingPath(t, workdir, ".path2.lst")))
}

// registerTestAliasRemote points an rclone alias remote at root through
// rclone's environment configuration, so the test gets a non-local side
// without writing a config file.
func registerTestAliasRemote(t *testing.T, root string) string {
	t.Helper()
	t.Setenv("RCLONE_CONFIG_SYNCTESTALIAS_TYPE", "alias")
	t.Setenv("RCLONE_CONFIG_SYNCTESTALIAS_REMOTE", ":local:"+root)
	return "synctestalias"
}

// TestConfirmedTwoWayListingsMatchRcloneOnRemoteSide is the same proof with
// a remote side: the surviving side is behind an rclone remote, so the
// confirm lists it, deletes from it and writes its listings through the
// remote's own filesystem.
func TestConfirmedTwoWayListingsMatchRcloneOnRemoteSide(t *testing.T) {
	root := syncTempDir(t, "syncter-tw-remote-")
	left := filepath.Join(root, "left")
	remoteRoot := filepath.Join(root, "remote")
	right := filepath.Join(remoteRoot, "sub")
	workdir := filepath.Join(root, "bisync")
	stateDir := filepath.Join(root, "guard")
	remote := registerTestAliasRemote(t, remoteRoot)
	if err := os.MkdirAll(right, 0o755); err != nil {
		t.Fatal(err)
	}

	writeSyncFile(t, filepath.Join(left, "a.txt"), "alpha")
	writeSyncFile(t, filepath.Join(left, "sub", "b.bin"), strings.Repeat("y", 512))
	writeSyncFile(t, filepath.Join(left, "empty.txt"), "")
	newReq := func(runID string) *syncStartRequest {
		return syncRequestFor(syncModeTwoWay, left, right, runID, func(r *syncStartRequest) {
			r.Destinations = []syncEndpoint{{Remote: remote, Path: "/sub"}}
			r.Workdir = workdir
			r.StateDir = stateDir
			if runID != "prime" {
				r.Resync = false
				r.ResyncMode = "none"
			}
		})
	}
	if err := (&rcloneSyncRunner{}).Run(context.Background(), newReq("prime"), syncTestReporter{}); err != nil {
		t.Fatalf("first two-way run to the remote: %v", err)
	}
	if err := os.RemoveAll(left); err != nil {
		t.Fatal(err)
	}
	if err := os.MkdirAll(left, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := (&rcloneSyncRunner{}).Run(context.Background(), newReq("stop"), &syncReviewTestReporter{}); err == nil {
		t.Fatal("empty source did not stop the two-way run")
	}
	saved := loadSyncReviewFile(stateDir)
	if saved == nil || saved.Count != 3 {
		t.Fatalf("saved review = %+v, want 3 files", saved)
	}
	// A file appears on the remote side after the review: the confirm keeps
	// it and copies it to the empty side.
	writeSyncFile(t, filepath.Join(right, "new.txt"), "new")
	confirmReq := newReq("confirm")
	confirmReq.ConfirmReviewID = saved.ID
	if err := (&rcloneSyncRunner{}).Run(context.Background(), confirmReq, &syncReviewTestReporter{}); err == nil {
		t.Fatal("kept file did not stop the confirm again")
	}
	// The remote side lost the listed files and kept the new one.
	wantFiles(t, right, "new.txt")
	wantFiles(t, left, "new.txt")
	wantDir(t, right, "sub")

	ours1 := readSyncListingLines(t, syncListingPath(t, workdir, ".path1.lst"))
	ours2 := readSyncListingLines(t, syncListingPath(t, workdir, ".path2.lst"))
	if strings.Join(ours1, "\n") != strings.Join(ours2, "\n") {
		t.Fatalf("the two listings must be identical:\npath1:\n%s\npath2:\n%s",
			strings.Join(ours1, "\n"), strings.Join(ours2, "\n"))
	}
	nextReq := newReq("next")
	if err := (&rcloneSyncRunner{}).Run(context.Background(), nextReq, &syncReviewTestReporter{}); err != nil {
		t.Fatalf("next two-way run against the remote failed: %v", err)
	}
	wantSameListing(t, ours1, readSyncListingLines(t, syncListingPath(t, workdir, ".path1.lst")))
	wantSameListing(t, ours2, readSyncListingLines(t, syncListingPath(t, workdir, ".path2.lst")))
	if got := dirEntries(t, left); strings.Join(got, ",") != "new.txt" {
		t.Fatalf("left after next run = %v, want only new.txt", got)
	}
}

// newMirrorPair builds a mirror pair of local directories under a named temp
// root and returns its roots plus a request builder.
func newMirrorPair(t *testing.T, name string) (src, dst, stateDir string, newReq func(string) *syncStartRequest) {
	t.Helper()
	root := filepath.Join(t.TempDir(), name)
	src = filepath.Join(root, "src")
	dst = filepath.Join(root, "dst")
	stateDir = filepath.Join(root, "guard")
	newReq = func(runID string) *syncStartRequest {
		return syncRequestFor(syncModeMirror, src, dst, runID, func(r *syncStartRequest) {
			r.StateDir = stateDir
		})
	}
	return src, dst, stateDir, newReq
}

// emptySyncDir removes everything under root and keeps the directory itself.
func emptySyncDir(t *testing.T, root string) {
	t.Helper()
	if err := os.MkdirAll(root, 0o755); err != nil {
		t.Fatal(err)
	}
	entries, err := os.ReadDir(root)
	if err != nil {
		t.Fatal(err)
	}
	for _, entry := range entries {
		if err := os.RemoveAll(filepath.Join(root, entry.Name())); err != nil {
			t.Fatal(err)
		}
	}
}

// runStopEmptySide runs the request and requires the empty-side stop.
func runStopEmptySide(t *testing.T, req *syncStartRequest) *syncReviewTestReporter {
	t.Helper()
	reporter := &syncReviewTestReporter{}
	err := (&rcloneSyncRunner{}).Run(context.Background(), req, reporter)
	if err == nil || syncErrorCode(err) != syncCodeSourceEmpty {
		t.Fatalf("run = %v (code %q), want %s", err, syncErrorCode(err), syncCodeSourceEmpty)
	}
	return reporter
}

func hashSyncTestFile(t *testing.T, path string) string {
	t.Helper()
	raw, err := os.ReadFile(path)
	if err != nil {
		t.Fatalf("read %s: %v", path, err)
	}
	sum := sha256.Sum256(raw)
	return hex.EncodeToString(sum[:])
}

// TestConfirmedTwoWayDeleteGoesToTrash: the files a confirmed two-way
// delete removes land in the pair's trash.
func TestConfirmedTwoWayDeleteGoesToTrash(t *testing.T) {
	root, left, right, _, stateDir, newReq := newTwoWayPair(t)
	if err := os.MkdirAll(right, 0o755); err != nil {
		t.Fatal(err)
	}
	writeSyncFile(t, filepath.Join(left, "a.txt"), "alpha")
	writeSyncFile(t, filepath.Join(left, "b.txt"), "bravo")
	if err := (&rcloneSyncRunner{}).Run(context.Background(), newReq("prime"), syncTestReporter{}); err != nil {
		t.Fatalf("first two-way run: %v", err)
	}
	emptySyncDir(t, left)
	runStopEmptySide(t, newReq("stop"))
	saved := loadSyncReviewFile(stateDir)
	if saved == nil || saved.Count != 2 {
		t.Fatalf("saved review = %+v, want 2 files", saved)
	}
	confirm := newReq("confirm")
	confirm.ConfirmReviewID = saved.ID
	confirm.TrashPath = "_syncter-trash"
	// Nothing is kept, so the confirmed run finishes as a success.
	if err := (&rcloneSyncRunner{}).Run(context.Background(), confirm, &syncReviewTestReporter{}); err != nil {
		t.Fatalf("confirmed run: %v", err)
	}
	wantFiles(t, right)
	trash := filepath.Join(root, "_syncter-trash", "right")
	wantNames(t, "trash", trashed(t, trash), "a.txt", "b.txt")
	for i, want := range []string{"alpha", "bravo"} {
		name := dirEntries(t, trash)[i]
		raw, err := os.ReadFile(filepath.Join(trash, name))
		if err != nil || string(raw) != want {
			t.Errorf("trashed %s = %q, %v; want %q", name, raw, err, want)
		}
	}
}

// TestCrashBetweenDeletesAndListingsIsSafe: a confirm that dies after the
// deletions but before the listings were rewritten must leave a state the
// next run handles safely - it stops again instead of deleting anything
// (never delete when unsure).
func TestCrashBetweenDeletesAndListingsIsSafe(t *testing.T) {
	setup := func(t *testing.T) (left, right, workdir, stateDir string, newReq func(string) *syncStartRequest) {
		t.Helper()
		_, left, right, workdir, stateDir, newReq = newTwoWayPair(t)
		if err := os.MkdirAll(right, 0o755); err != nil {
			t.Fatal(err)
		}
		writeSyncFile(t, filepath.Join(left, "a.txt"), "alpha")
		writeSyncFile(t, filepath.Join(left, "b.txt"), "bravo")
		if err := (&rcloneSyncRunner{}).Run(context.Background(), newReq("prime"), syncTestReporter{}); err != nil {
			t.Fatalf("first two-way run: %v", err)
		}
		emptySyncDir(t, left)
		runStopEmptySide(t, newReq("stop"))
		return left, right, workdir, stateDir, newReq
	}
	listings := func(t *testing.T, workdir string) [2]string {
		t.Helper()
		return [2]string{
			hashSyncTestFile(t, syncListingPath(t, workdir, ".path1.lst")),
			hashSyncTestFile(t, syncListingPath(t, workdir, ".path2.lst")),
		}
	}

	t.Run("a listed file is still there", func(t *testing.T) {
		_, right, workdir, stateDir, newReq := setup(t)
		// The confirm deleted one file and died before writing the
		// listings: they still describe both files.
		if err := os.Remove(filepath.Join(right, "a.txt")); err != nil {
			t.Fatal(err)
		}
		before := listings(t, workdir)
		runStopEmptySide(t, newReq("next"))
		wantFiles(t, right, "b.txt")
		if got := listings(t, workdir); got != before {
			t.Errorf("the crash changed the listings: %v -> %v", before, got)
		}
		review := loadSyncReviewFile(stateDir)
		if review == nil || review.Count != 1 || review.Files[0].Path != "b.txt" {
			t.Fatalf("new review = %+v, want the surviving b.txt", review)
		}
	})

	t.Run("every listed file is already gone", func(t *testing.T) {
		left, right, _, _, newReq := setup(t)
		for _, name := range []string{"a.txt", "b.txt"} {
			if err := os.Remove(filepath.Join(right, name)); err != nil {
				t.Fatal(err)
			}
		}
		// Both sides are empty now: nothing would be deleted or copied, so
		// the run finishes as a normal success instead of stopping with an
		// empty review.
		if err := (&rcloneSyncRunner{}).Run(context.Background(), newReq("next"), &syncReviewTestReporter{}); err != nil {
			t.Fatalf("run with both sides empty: %v", err)
		}
		wantFiles(t, right)
		// The old listings still named both files. A file that comes back
		// under such a name is new, not one the other side has deleted.
		writeSyncFile(t, filepath.Join(left, "a.txt"), "alpha")
		if err := (&rcloneSyncRunner{}).Run(context.Background(), newReq("after"), &syncReviewTestReporter{}); err != nil {
			t.Fatalf("run after a file came back: %v", err)
		}
		wantFiles(t, left, "a.txt")
		wantFiles(t, right, "a.txt")
	})
}

// TestConfirmLeavesOtherPairListingsAlone: one pair's confirmed run writes
// only its own bisync listings, even when another pair shares the workdir,
// and that pair's next run still needs no resync.
func TestConfirmLeavesOtherPairListingsAlone(t *testing.T) {
	root, leftA, rightA, workdir, stateDirA, newReqA := newTwoWayPair(t)
	if err := os.MkdirAll(rightA, 0o755); err != nil {
		t.Fatal(err)
	}
	leftB := filepath.Join(root, "b-left")
	rightB := filepath.Join(root, "b-right")
	stateDirB := filepath.Join(root, "b-guard")
	if err := os.MkdirAll(rightB, 0o755); err != nil {
		t.Fatal(err)
	}
	writeSyncFile(t, filepath.Join(leftB, "b-only.txt"), "b")
	newReqB := func(runID string) *syncStartRequest {
		return syncRequestFor(syncModeTwoWay, leftB, rightB, runID, func(r *syncStartRequest) {
			r.Workdir = workdir
			r.StateDir = stateDirB
			if runID != "prime" {
				r.Resync = false
				r.ResyncMode = "none"
			}
		})
	}
	writeSyncFile(t, filepath.Join(leftA, "a.txt"), "a")
	if err := (&rcloneSyncRunner{}).Run(context.Background(), newReqA("prime"), syncTestReporter{}); err != nil {
		t.Fatalf("pair A first run: %v", err)
	}
	if err := (&rcloneSyncRunner{}).Run(context.Background(), newReqB("prime"), syncTestReporter{}); err != nil {
		t.Fatalf("pair B first run: %v", err)
	}
	hashListings := func() map[string]string {
		matches, err := filepath.Glob(filepath.Join(workdir, "*.lst"))
		if err != nil || len(matches) != 4 {
			t.Fatalf("listing files in %s: %v (%v)", workdir, err, matches)
		}
		out := map[string]string{}
		for _, match := range matches {
			out[match] = hashSyncTestFile(t, match)
		}
		return out
	}
	before := hashListings()

	emptySyncDir(t, leftA)
	runStopEmptySide(t, newReqA("stop"))
	saved := loadSyncReviewFile(stateDirA)
	if saved == nil {
		t.Fatal("no saved review for pair A")
	}
	// A file pair A's list does not name: the confirm keeps it, so the
	// surviving set is not empty and the listings are rewritten.
	writeSyncFile(t, filepath.Join(rightA, "new.txt"), "new")
	confirm := newReqA("confirm")
	confirm.ConfirmReviewID = saved.ID
	runStopEmptySide(t, confirm)

	after := hashListings()
	changed, untouched := 0, 0
	for path, sum := range after {
		if before[path] == sum {
			untouched++
			raw, err := os.ReadFile(path)
			if err != nil || !strings.Contains(string(raw), "b-only.txt") {
				t.Errorf("the untouched listing %s is not pair B's (%v)", filepath.Base(path), err)
			}
		} else {
			changed++
		}
	}
	if changed != 2 || untouched != 2 {
		t.Fatalf("listings changed = %d, untouched = %d; want 2 and 2", changed, untouched)
	}
	// Pair B's next run is unaffected.
	if err := (&rcloneSyncRunner{}).Run(context.Background(), newReqB("next"), syncTestReporter{}); err != nil {
		t.Fatalf("pair B next run: %v", err)
	}
}

// TestConfirmKeepsFileChangedSinceReview: a listed file whose size changed
// after the review is not the file the user saw, so the confirm keeps it,
// copies it to the empty side (two-way) and stops again with a new review.
func TestConfirmKeepsFileChangedSinceReview(t *testing.T) {
	t.Run("twoWay", func(t *testing.T) {
		_, left, right, _, stateDir, newReq := newTwoWayPair(t)
		if err := os.MkdirAll(right, 0o755); err != nil {
			t.Fatal(err)
		}
		writeSyncFile(t, filepath.Join(left, "a.txt"), "alpha")
		writeSyncFile(t, filepath.Join(left, "b.txt"), "bravo")
		if err := (&rcloneSyncRunner{}).Run(context.Background(), newReq("prime"), syncTestReporter{}); err != nil {
			t.Fatalf("first two-way run: %v", err)
		}
		emptySyncDir(t, left)
		runStopEmptySide(t, newReq("stop"))
		saved := loadSyncReviewFile(stateDir)
		if saved == nil || saved.Count != 2 {
			t.Fatalf("saved review = %+v, want 2 files", saved)
		}
		writeSyncFile(t, filepath.Join(right, "a.txt"), "alpha changed")
		confirm := newReq("confirm")
		confirm.ConfirmReviewID = saved.ID
		reporter := runStopEmptySide(t, confirm)
		wantFiles(t, right, "a.txt")
		wantFiles(t, left, "a.txt")
		for _, side := range []string{left, right} {
			raw, err := os.ReadFile(filepath.Join(side, "a.txt"))
			if err != nil || string(raw) != "alpha changed" {
				t.Errorf("%s/a.txt = %q, %v; want the changed content kept", side, raw, err)
			}
		}
		review := reporter.gotReview()
		if review == nil || review.Count != 1 || review.Files[0].Path != "a.txt" ||
			review.Files[0].Size != int64(len("alpha changed")) {
			t.Fatalf("stop-again review = %+v, want a.txt at its new size", review)
		}
	})
	t.Run("mirror", func(t *testing.T) {
		src, dst, stateDir, newReq := newMirrorPair(t, "changed-mirror")
		writeSyncFile(t, filepath.Join(src, "a.txt"), "alpha")
		writeSyncFile(t, filepath.Join(src, "b.txt"), "bravo")
		if err := (&rcloneSyncRunner{}).Run(context.Background(), newReq("prime"), syncTestReporter{}); err != nil {
			t.Fatalf("first mirror run: %v", err)
		}
		emptySyncDir(t, src)
		runStopEmptySide(t, newReq("stop"))
		saved := loadSyncReviewFile(stateDir)
		if saved == nil || saved.Count != 2 {
			t.Fatalf("saved review = %+v, want 2 files", saved)
		}
		writeSyncFile(t, filepath.Join(dst, "a.txt"), "alpha changed")
		confirm := newReq("confirm")
		confirm.ConfirmReviewID = saved.ID
		reporter := runStopEmptySide(t, confirm)
		wantFiles(t, dst, "a.txt")
		raw, err := os.ReadFile(filepath.Join(dst, "a.txt"))
		if err != nil || string(raw) != "alpha changed" {
			t.Fatalf("dst/a.txt = %q, %v; want the changed content kept", raw, err)
		}
		review := reporter.gotReview()
		if review == nil || review.Count != 1 || review.Files[0].Path != "a.txt" {
			t.Fatalf("stop-again review = %+v, want a.txt", review)
		}
	})
}

// TestConfirmKeepsDirectoryThatReplacedAListedFile: a listed file that has
// become a directory since the review is not deleted, its contents are kept
// and re-reviewed, and the next run needs no resync.
func TestConfirmKeepsDirectoryThatReplacedAListedFile(t *testing.T) {
	t.Run("twoWay", func(t *testing.T) {
		_, left, right, _, stateDir, newReq := newTwoWayPair(t)
		if err := os.MkdirAll(right, 0o755); err != nil {
			t.Fatal(err)
		}
		writeSyncFile(t, filepath.Join(left, "a.txt"), "alpha")
		if err := (&rcloneSyncRunner{}).Run(context.Background(), newReq("prime"), syncTestReporter{}); err != nil {
			t.Fatalf("first two-way run: %v", err)
		}
		emptySyncDir(t, left)
		runStopEmptySide(t, newReq("stop"))
		saved := loadSyncReviewFile(stateDir)
		if saved == nil || saved.Count != 1 || saved.Files[0].Path != "a.txt" {
			t.Fatalf("saved review = %+v, want a.txt", saved)
		}
		// The listed file is gone; a directory with the same name is there.
		if err := os.Remove(filepath.Join(right, "a.txt")); err != nil {
			t.Fatal(err)
		}
		writeSyncFile(t, filepath.Join(right, "a.txt", "inner.txt"), "inner")
		confirm := newReq("confirm")
		confirm.ConfirmReviewID = saved.ID
		reporter := runStopEmptySide(t, confirm)
		for _, side := range []string{left, right} {
			wantFiles(t, side, "a.txt/inner.txt")
		}
		review := reporter.gotReview()
		if review == nil || review.Count != 1 || review.Files[0].Path != "a.txt/inner.txt" {
			t.Fatalf("stop-again review = %+v, want a.txt/inner.txt", review)
		}
		// The next run converges without a resync and keeps the file.
		if err := (&rcloneSyncRunner{}).Run(context.Background(), newReq("next"), syncTestReporter{}); err != nil {
			t.Fatalf("next two-way run: %v", err)
		}
		for _, side := range []string{left, right} {
			wantFiles(t, side, "a.txt/inner.txt")
		}
	})
	t.Run("mirror", func(t *testing.T) {
		src, dst, stateDir, newReq := newMirrorPair(t, "dir-mirror")
		writeSyncFile(t, filepath.Join(src, "a.txt"), "alpha")
		if err := (&rcloneSyncRunner{}).Run(context.Background(), newReq("prime"), syncTestReporter{}); err != nil {
			t.Fatalf("first mirror run: %v", err)
		}
		emptySyncDir(t, src)
		runStopEmptySide(t, newReq("stop"))
		saved := loadSyncReviewFile(stateDir)
		if saved == nil || saved.Count != 1 {
			t.Fatalf("saved review = %+v, want 1 file", saved)
		}
		if err := os.Remove(filepath.Join(dst, "a.txt")); err != nil {
			t.Fatal(err)
		}
		writeSyncFile(t, filepath.Join(dst, "a.txt", "inner.txt"), "inner")
		confirm := newReq("confirm")
		confirm.ConfirmReviewID = saved.ID
		reporter := runStopEmptySide(t, confirm)
		wantFiles(t, dst, "a.txt/inner.txt")
		review := reporter.gotReview()
		if review == nil || review.Count != 1 || review.Files[0].Path != "a.txt/inner.txt" {
			t.Fatalf("stop-again review = %+v, want a.txt/inner.txt", review)
		}
	})
}

// TestConfirmRejectsReviewFromAnotherPair: a review id belongs to the state
// dir it was saved in, so another pair's id fails before anything runs.
func TestConfirmRejectsReviewFromAnotherPair(t *testing.T) {
	srcA, dstA, stateA, newReqA := newMirrorPair(t, "pair-a")
	srcB, dstB, stateB, newReqB := newMirrorPair(t, "pair-b")
	writeSyncFile(t, filepath.Join(srcA, "a.txt"), "a")
	writeSyncFile(t, filepath.Join(srcB, "b.txt"), "b")
	if err := (&rcloneSyncRunner{}).Run(context.Background(), newReqA("prime"), syncTestReporter{}); err != nil {
		t.Fatalf("pair A prime: %v", err)
	}
	if err := (&rcloneSyncRunner{}).Run(context.Background(), newReqB("prime"), syncTestReporter{}); err != nil {
		t.Fatalf("pair B prime: %v", err)
	}
	emptySyncDir(t, srcA)
	emptySyncDir(t, srcB)
	runStopEmptySide(t, newReqA("stop"))
	runStopEmptySide(t, newReqB("stop"))
	reviewA := loadSyncReviewFile(stateA)
	reviewB := loadSyncReviewFile(stateB)
	if reviewA == nil || reviewB == nil || reviewA.ID == reviewB.ID {
		t.Fatalf("saved reviews = %+v / %+v, want two different ids", reviewA, reviewB)
	}
	confirm := newReqA("confirm")
	confirm.ConfirmReviewID = reviewB.ID
	err := (&rcloneSyncRunner{}).Run(context.Background(), confirm, &syncReviewTestReporter{})
	if err == nil || syncErrorCode(err) != syncCodeReviewMismatch {
		t.Fatalf("confirm with the other pair's id = %v (code %q), want %s",
			err, syncErrorCode(err), syncCodeReviewMismatch)
	}
	wantFiles(t, dstA, "a.txt")
	wantFiles(t, dstB, "b.txt")
	if loaded := loadSyncReviewFile(stateA); loaded == nil || loaded.ID != reviewA.ID {
		t.Fatalf("pair A's own review = %+v, want it kept", loaded)
	}
}

// TestConfirmRejectsReviewFromBeforeANewStop: a stop replaces the saved
// review, so the id of the stop before it is stale and deletes nothing.
func TestConfirmRejectsReviewFromBeforeANewStop(t *testing.T) {
	src, dst, stateDir, newReq := newMirrorPair(t, "stale-review")
	writeSyncFile(t, filepath.Join(src, "a.txt"), "alpha")
	if err := (&rcloneSyncRunner{}).Run(context.Background(), newReq("prime"), syncTestReporter{}); err != nil {
		t.Fatalf("prime: %v", err)
	}
	emptySyncDir(t, src)
	runStopEmptySide(t, newReq("stop-1"))
	first := loadSyncReviewFile(stateDir)
	if first == nil {
		t.Fatal("no saved review after the first stop")
	}
	runStopEmptySide(t, newReq("stop-2"))
	second := loadSyncReviewFile(stateDir)
	if second == nil || second.ID == first.ID {
		t.Fatalf("saved review after the second stop = %+v, want a new id", second)
	}
	confirm := newReq("confirm-stale")
	confirm.ConfirmReviewID = first.ID
	err := (&rcloneSyncRunner{}).Run(context.Background(), confirm, &syncReviewTestReporter{})
	if err == nil || syncErrorCode(err) != syncCodeReviewMismatch {
		t.Fatalf("confirm with the old id = %v (code %q), want %s",
			err, syncErrorCode(err), syncCodeReviewMismatch)
	}
	wantFiles(t, dst, "a.txt")
	// The current review still works: it lists a.txt, and a file that
	// appears after it is kept.
	writeSyncFile(t, filepath.Join(dst, "extra.txt"), "extra")
	confirm = newReq("confirm-current")
	confirm.ConfirmReviewID = second.ID
	reporter := runStopEmptySide(t, confirm)
	wantFiles(t, dst, "extra.txt")
	review := reporter.gotReview()
	if review == nil || review.Count != 1 || review.Files[0].Path != "extra.txt" {
		t.Fatalf("stop-again review = %+v, want extra.txt", review)
	}
}

// TestTwoConfirmsAtOnceDeleteOnlyListedFiles: two confirms of one review
// running at the same time may both pass the check, but neither may delete
// anything outside the list, and the listings they write stay usable.
// TestTwoConfirmsAtOnceDeleteOnlyListedFiles: two confirms of one review
// running at the same time must not both delete. The saved review is
// claimed before anything is changed, so exactly one confirm runs and the
// other fails with REVIEW_MISMATCH without touching a file (contract
// section 9: a confirm is used once).
func TestTwoConfirmsAtOnceDeleteOnlyListedFiles(t *testing.T) {
	src, dst, stateDir, newReq := newMirrorPair(t, "double-confirm")
	writeSyncFile(t, filepath.Join(src, "a.txt"), "alpha")
	writeSyncFile(t, filepath.Join(src, "b.txt"), "bravo")
	if err := (&rcloneSyncRunner{}).Run(context.Background(), newReq("prime"), syncTestReporter{}); err != nil {
		t.Fatalf("first mirror run: %v", err)
	}
	emptySyncDir(t, src)
	runStopEmptySide(t, newReq("stop"))
	saved := loadSyncReviewFile(stateDir)
	if saved == nil || saved.Count != 2 {
		t.Fatalf("saved review = %+v, want 2 files", saved)
	}
	// A file the list does not name: the winner keeps it.
	writeSyncFile(t, filepath.Join(dst, "extra.txt"), "extra")

	requests := []*syncStartRequest{newReq("confirm-1"), newReq("confirm-2")}
	for _, req := range requests {
		req.ConfirmReviewID = saved.ID
	}
	errs := make([]error, len(requests))
	var wg sync.WaitGroup
	for i, req := range requests {
		wg.Add(1)
		go func(i int, req *syncStartRequest) {
			defer wg.Done()
			errs[i] = (&rcloneSyncRunner{}).Run(context.Background(), req, &syncReviewTestReporter{})
		}(i, req)
	}
	wg.Wait()
	stops, mismatches := 0, 0
	for i, err := range errs {
		if err == nil {
			t.Errorf("confirm %d succeeded: the review must be used once", i+1)
			continue
		}
		switch code := syncErrorCode(err); code {
		case syncCodeSourceEmpty:
			stops++
		case syncCodeReviewMismatch:
			mismatches++
		default:
			t.Errorf("confirm %d failed with %s: %v", i+1, code, err)
		}
	}
	if stops != 1 || mismatches != 1 {
		t.Fatalf("outcomes = %d stops and %d mismatches, want one of each", stops, mismatches)
	}
	// Nothing outside the list was deleted.
	wantFiles(t, dst, "extra.txt")
	// The winner stopped again with a new review of the kept file, so the
	// used review is gone from the state dir.
	current := loadSyncReviewFile(stateDir)
	if current == nil || current.ID == saved.ID || current.Count != 1 ||
		current.Files[0].Path != "extra.txt" {
		t.Fatalf("saved review after the confirms = %+v, want a new one-file review", current)
	}
}

// TestConfirmIgnoredWhenTheSideCameBack: the id is only checked when the
// guard trips. A run whose sides are both populated ignores it, changes
// nothing out of the ordinary and keeps the saved review.
func TestConfirmIgnoredWhenTheSideCameBack(t *testing.T) {
	src, dst, stateDir, newReq := newMirrorPair(t, "side-came-back")
	writeSyncFile(t, filepath.Join(src, "a.txt"), "alpha")
	if err := (&rcloneSyncRunner{}).Run(context.Background(), newReq("prime"), syncTestReporter{}); err != nil {
		t.Fatalf("prime: %v", err)
	}
	emptySyncDir(t, src)
	runStopEmptySide(t, newReq("stop"))
	saved := loadSyncReviewFile(stateDir)
	if saved == nil {
		t.Fatal("no saved review")
	}
	// The drive comes back with its file.
	writeSyncFile(t, filepath.Join(src, "a.txt"), "alpha")
	confirm := newReq("confirm")
	confirm.ConfirmReviewID = saved.ID
	if err := (&rcloneSyncRunner{}).Run(context.Background(), confirm, &syncReviewTestReporter{}); err != nil {
		t.Fatalf("run with a confirm id and no trip: %v", err)
	}
	wantFiles(t, src, "a.txt")
	wantFiles(t, dst, "a.txt")
	if loaded := loadSyncReviewFile(stateDir); loaded == nil || loaded.ID != saved.ID {
		t.Fatalf("saved review = %+v, want it kept (the guard never tripped)", loaded)
	}
}

// TestConfirmDeletesTheWholeListPastTheReportCap: the poll caps the list at
// syncReviewFilesCap, the saved review does not, and the confirm deletes the
// whole saved list while keeping a file that is not on it.
func TestConfirmDeletesTheWholeListPastTheReportCap(t *testing.T) {
	src, dst, stateDir, newReq := newMirrorPair(t, "long-list")
	count := syncReviewFilesCap + 5
	for i := 0; i < count; i++ {
		writeSyncFile(t, filepath.Join(src, fmt.Sprintf("file-%03d.txt", i)), "x")
	}
	if err := (&rcloneSyncRunner{}).Run(context.Background(), newReq("prime"), syncTestReporter{}); err != nil {
		t.Fatalf("prime: %v", err)
	}
	emptySyncDir(t, src)
	reporter := runStopEmptySide(t, newReq("stop"))
	view := reporter.gotReview()
	if view == nil {
		t.Fatal("no reported review")
	}
	if view.Count != count || len(view.Files) != syncReviewFilesCap {
		t.Fatalf("reported review = count %d, %d files; want %d and %d",
			view.Count, len(view.Files), count, syncReviewFilesCap)
	}
	saved := loadSyncReviewFile(stateDir)
	if saved == nil || saved.Count != count || len(saved.Files) != count {
		t.Fatalf("saved review = count %d, %d files; want the whole list", saved.Count, len(saved.Files))
	}
	writeSyncFile(t, filepath.Join(dst, "extra.txt"), "extra")
	confirm := newReq("confirm")
	confirm.ConfirmReviewID = saved.ID
	confirm.MaxDelete = int64(count) + 10
	confirmReporter := runStopEmptySide(t, confirm)
	wantFiles(t, dst, "extra.txt")
	kept := confirmReporter.gotReview()
	if kept == nil || kept.Count != 1 || kept.Files[0].Path != "extra.txt" {
		t.Fatalf("stop-again review = %+v, want extra.txt", kept)
	}
}

// TestMaxDeleteAppliesAgainAfterConfirm: a confirmed run passes the pair's
// maxDelete once; every later run has the pair's value again.
func TestMaxDeleteAppliesAgainAfterConfirm(t *testing.T) {
	src, dst, stateDir, newReq := newMirrorPair(t, "maxdelete-after")
	writeSyncFile(t, filepath.Join(src, "a.txt"), "a")
	writeSyncFile(t, filepath.Join(src, "b.txt"), "b")
	prime := newReq("prime")
	prime.MaxDelete = 1
	if err := (&rcloneSyncRunner{}).Run(context.Background(), prime, syncTestReporter{}); err != nil {
		t.Fatalf("prime: %v", err)
	}
	emptySyncDir(t, src)
	runStopEmptySide(t, newReq("stop"))
	saved := loadSyncReviewFile(stateDir)
	if saved == nil || saved.Count != 2 {
		t.Fatalf("saved review = %+v, want 2 files", saved)
	}
	// The confirm deletes two files although the pair allows one: it passes
	// for that run only.
	confirm := newReq("confirm")
	confirm.ConfirmReviewID = saved.ID
	confirm.MaxDelete = 1
	if err := (&rcloneSyncRunner{}).Run(context.Background(), confirm, &syncReviewTestReporter{}); err != nil {
		t.Fatalf("confirmed run: %v", err)
	}
	wantFiles(t, dst)
	// The next run has the pair's value again: two destination-only files
	// against a limit of one is refused before anything is deleted.
	writeSyncFile(t, filepath.Join(src, "keep.txt"), "keep")
	writeSyncFile(t, filepath.Join(dst, "p.txt"), "p")
	writeSyncFile(t, filepath.Join(dst, "q.txt"), "q")
	next := newReq("next")
	next.MaxDelete = 1
	err := (&rcloneSyncRunner{}).Run(context.Background(), next, &syncReviewTestReporter{})
	if err == nil || syncErrorCode(err) != syncCodeMaxDeleteExceeded {
		t.Fatalf("run = %v (code %q), want %s", err, syncErrorCode(err), syncCodeMaxDeleteExceeded)
	}
	wantFiles(t, dst, "p.txt", "q.txt")
}

// TestTwoWayPercentGuardStillAppliesToANormalRun: the pair's two-way
// percent is a bisync option, and a normal run still aborts on it; only the
// confirmed run bypasses it by not running bisync at all.
func TestTwoWayPercentGuardStillAppliesToANormalRun(t *testing.T) {
	_, left, right, _, _, newReq := newTwoWayPair(t)
	if err := os.MkdirAll(right, 0o755); err != nil {
		t.Fatal(err)
	}
	for i := 0; i < 10; i++ {
		writeSyncFile(t, filepath.Join(left, "f-"+string(rune('a'+i))+".txt"), "x")
	}
	prime := newReq("prime")
	prime.MaxDelete = 10
	if err := (&rcloneSyncRunner{}).Run(context.Background(), prime, syncTestReporter{}); err != nil {
		t.Fatalf("first two-way run: %v", err)
	}
	// Nine of ten files vanish from one side: 90% of the prior listing is
	// over the pair's 10%, so bisync refuses before deleting.
	for i := 1; i < 10; i++ {
		if err := os.Remove(filepath.Join(left, "f-"+string(rune('a'+i))+".txt")); err != nil {
			t.Fatal(err)
		}
	}
	next := newReq("next")
	next.MaxDelete = 10
	err := (&rcloneSyncRunner{}).Run(context.Background(), next, &syncReviewTestReporter{})
	if err == nil {
		t.Fatal("a run over the two-way percent limit succeeded")
	}
	if got := dirEntries(t, right); len(got) != 10 {
		t.Fatalf("right = %d files, want all 10 kept (nothing deleted)", len(got))
	}
}

// cancelOnScanReporter cancels the run the first time the preflight reports
// the pair it is scanning, so a test can cancel while the run is still
// listing the trees.
type cancelOnScanReporter struct {
	inner syncReporter
	fn    func()
	once  sync.Once
}

func (r *cancelOnScanReporter) reportPhase(phase string)   { r.inner.reportPhase(phase) }
func (r *cancelOnScanReporter) reportTotals(f, b uint64)   { r.inner.reportTotals(f, b) }
func (r *cancelOnScanReporter) reportProgress(f, b uint64) { r.inner.reportProgress(f, b) }
func (r *cancelOnScanReporter) reportCurrentPath(path string) {
	r.inner.reportCurrentPath(path)
	r.once.Do(r.fn)
}

type cancelDuringScanRunner struct {
	inner   syncRunner
	manager *syncRunManager
	runID   string
}

func (r *cancelDuringScanRunner) Run(ctx context.Context, req *syncStartRequest, reporter syncReporter) error {
	return r.inner.Run(ctx, req, &cancelOnScanReporter{
		inner: reporter,
		fn:    func() { _, _ = r.manager.Cancel(r.runID) },
	})
}

// TestEmptySideCancelWhileScanningDeletesNothing: a cancel that lands while
// the pair is still being scanned ends the run cancelled, with no review and
// nothing deleted.
func TestEmptySideCancelWhileScanningDeletesNothing(t *testing.T) {
	req, root := mirrorEmptySourceTrip(t, "cancel-scan")
	dst := filepath.Join(root, "dst")
	wrapped := &cancelDuringScanRunner{inner: &rcloneSyncRunner{}, runID: req.RunID}
	manager := newSyncRunManager(wrapped)
	wrapped.manager = manager
	raw, err := json.Marshal(req)
	if err != nil {
		t.Fatal(err)
	}
	runID, err := manager.Start(string(raw))
	if err != nil {
		t.Fatalf("Start: %v", err)
	}
	waitForSyncStatus(t, manager, runID, syncStatusCancelled)
	if got := dirEntries(t, dst); strings.Join(got, ",") != "a.txt" {
		t.Fatalf("destination = %v, want a.txt untouched", got)
	}
	if _, err := os.Stat(filepath.Join(req.StateDir, "review.json")); !os.IsNotExist(err) {
		t.Errorf("a cancelled run saved a review file: %v", err)
	}
}

// TestEmptySideCancelDuringTheLastWait: the third wait is the last chance to
// cancel before the review is written; cancelling there saves no review and
// deletes nothing.
func TestEmptySideCancelDuringTheLastWait(t *testing.T) {
	req, root := mirrorEmptySourceTrip(t, "cancel-last-wait")
	dst := filepath.Join(root, "dst")
	entered := make(chan struct{}, 1)
	calls := 0
	stubEmptySideWait(t, func(ctx context.Context, d time.Duration) error {
		calls++
		if calls < syncEmptySideTries {
			return nil
		}
		entered <- struct{}{}
		<-ctx.Done()
		return ctx.Err()
	})
	manager := newSyncRunManager(&rcloneSyncRunner{})
	raw, err := json.Marshal(req)
	if err != nil {
		t.Fatal(err)
	}
	runID, err := manager.Start(string(raw))
	if err != nil {
		t.Fatalf("Start: %v", err)
	}
	select {
	case <-entered:
	case <-time.After(3 * time.Second):
		t.Fatal("run never reached the last wait")
	}
	if _, err := manager.Cancel(runID); err != nil {
		t.Fatalf("Cancel: %v", err)
	}
	waitForSyncStatus(t, manager, runID, syncStatusCancelled)
	if got := dirEntries(t, dst); strings.Join(got, ",") != "a.txt" {
		t.Fatalf("destination = %v, want a.txt untouched", got)
	}
	if _, err := os.Stat(filepath.Join(req.StateDir, "review.json")); !os.IsNotExist(err) {
		t.Errorf("a cancelled run saved a review file: %v", err)
	}
}

// TestEmptySideWaitDoesNotHoldTheManagerLock: a pair waiting before a
// re-check must not stop another run from starting, polling and finishing.
func TestEmptySideWaitDoesNotHoldTheManagerLock(t *testing.T) {
	req1, root := mirrorEmptySourceTrip(t, "waiting-run")
	src2 := filepath.Join(root, "src2")
	dst2 := filepath.Join(root, "dst2")
	writeSyncFile(t, filepath.Join(src2, "c.txt"), "c")
	req2 := syncRequestFor(syncModeCopy, src2, dst2, "other-run", nil)

	entered := make(chan struct{}, 1)
	release := make(chan struct{})
	stubEmptySideWait(t, func(ctx context.Context, d time.Duration) error {
		select {
		case entered <- struct{}{}:
		default:
		}
		select {
		case <-ctx.Done():
			return ctx.Err()
		case <-release:
			return nil
		}
	})
	manager := newSyncRunManager(&rcloneSyncRunner{})
	raw1, err := json.Marshal(req1)
	if err != nil {
		t.Fatal(err)
	}
	run1, err := manager.Start(string(raw1))
	if err != nil {
		t.Fatalf("Start waiting run: %v", err)
	}
	select {
	case <-entered:
	case <-time.After(3 * time.Second):
		t.Fatal("run never reached the wait")
	}
	raw2, err := json.Marshal(req2)
	if err != nil {
		t.Fatal(err)
	}
	run2, err := manager.Start(string(raw2))
	if err != nil {
		t.Fatalf("Start second run while another waits: %v", err)
	}
	waitForSyncStatus(t, manager, run2, syncStatusSuccess)
	snapshot, err := manager.Poll(run1)
	if err != nil {
		t.Fatalf("Poll waiting run: %v", err)
	}
	if snapshot.Status != syncStatusRunning || snapshot.Phase != "waiting_empty_side" {
		t.Fatalf("waiting run = %q/%q, want running/waiting_empty_side", snapshot.Status, snapshot.Phase)
	}
	close(release)
	waitForSyncStatus(t, manager, run1, syncStatusFailed)
}

// TestSavedReviewFileIsPrivateAndRemovedOnConfirm: the full list is written
// 0600 in one step, with no temp file left behind, and its confirm consumes
// it (contract section 9, "Storage and loading").
func TestSavedReviewFileIsPrivateAndRemovedOnConfirm(t *testing.T) {
	req, _ := mirrorEmptySourceTrip(t, "review-file-mode")
	runStopEmptySide(t, req)
	path := filepath.Join(req.StateDir, "review.json")
	info, err := os.Stat(path)
	if err != nil {
		t.Fatalf("saved review: %v", err)
	}
	// Windows has no POSIX mode bits: Go reports a synthetic mode there and
	// the file's privacy comes from the ACL, so only POSIX checks the mode.
	if runtime.GOOS != "windows" {
		if perm := info.Mode().Perm(); perm != 0o600 {
			t.Errorf("review.json mode = %o, want 600", perm)
		}
		if dir, err := os.Stat(req.StateDir); err != nil {
			t.Fatalf("state dir: %v", err)
		} else if perm := dir.Mode().Perm(); perm != 0o700 {
			t.Errorf("state dir mode = %o, want 700", perm)
		}
	}
	entries, err := os.ReadDir(req.StateDir)
	if err != nil {
		t.Fatal(err)
	}
	for _, entry := range entries {
		if strings.Contains(entry.Name(), ".tmp") {
			t.Errorf("leftover temp file %s: the write is not atomic", entry.Name())
		}
	}
	loaded := loadSyncReviewFile(req.StateDir)
	if loaded == nil {
		t.Fatal("saved review does not load")
	}
	confirm := *req
	confirm.RunID = "review-file-mode-confirm"
	confirm.ConfirmReviewID = loaded.ID
	if err := (&rcloneSyncRunner{}).Run(context.Background(), &confirm, &syncReviewTestReporter{}); err != nil {
		t.Fatalf("confirmed run: %v", err)
	}
	if _, err := os.Stat(path); !os.IsNotExist(err) {
		t.Errorf("review file still present after its confirm was used: %v", err)
	}
}

// touchSyncFile moves a file's modified time forward without changing its
// content, so only the modified time differs from the review.
func touchSyncFile(t *testing.T, path string) {
	t.Helper()
	when := time.Now().Add(2 * time.Hour)
	if err := os.Chtimes(path, when, when); err != nil {
		t.Fatal(err)
	}
}

// wantReviewTimes asserts a review recorded every file's modified time.
func wantReviewTimes(t *testing.T, review *syncReview) {
	t.Helper()
	if review == nil {
		t.Fatal("no review")
	}
	for _, file := range review.Files {
		if file.ModTime <= 0 {
			t.Errorf("review file %s has no modified time: %+v", file.Path, file)
		}
	}
}

// TestConfirmKeepsFileTouchedSinceReview: a listed file whose size is
// unchanged but whose modified time moved after the review is not the file
// the user saw, so the confirm keeps it and stops again with a new review. The review saves each file's modified time, and the check
// allows for the rclone precision of the side that holds the file.
func TestConfirmKeepsFileTouchedSinceReview(t *testing.T) {
	assertKeptTouchedFile := func(t *testing.T, reporter *syncReviewTestReporter, side string) {
		t.Helper()
		wantFiles(t, side, "a.txt")
		raw, err := os.ReadFile(filepath.Join(side, "a.txt"))
		if err != nil || string(raw) != "alpha" {
			t.Fatalf("%s/a.txt = %q, %v; want the touched file kept", side, raw, err)
		}
		review := reporter.gotReview()
		if review == nil || review.Count != 1 || review.Files[0].Path != "a.txt" {
			t.Fatalf("stop-again review = %+v, want a.txt", review)
		}
	}
	t.Run("mirror local", func(t *testing.T) {
		src, dst, stateDir, newReq := newMirrorPair(t, "touched-mirror")
		writeSyncFile(t, filepath.Join(src, "a.txt"), "alpha")
		writeSyncFile(t, filepath.Join(src, "b.txt"), "bravo")
		if err := (&rcloneSyncRunner{}).Run(context.Background(), newReq("prime"), syncTestReporter{}); err != nil {
			t.Fatalf("prime: %v", err)
		}
		emptySyncDir(t, src)
		runStopEmptySide(t, newReq("stop"))
		saved := loadSyncReviewFile(stateDir)
		if saved == nil || saved.Count != 2 {
			t.Fatalf("saved review = %+v, want 2 files", saved)
		}
		wantReviewTimes(t, saved)
		touchSyncFile(t, filepath.Join(dst, "a.txt"))
		confirm := newReq("confirm")
		confirm.ConfirmReviewID = saved.ID
		reporter := runStopEmptySide(t, confirm)
		assertKeptTouchedFile(t, reporter, dst)
	})
	t.Run("mirror remote", func(t *testing.T) {
		root := syncTempDir(t, "touched-mirror-remote-")
		src := filepath.Join(root, "src")
		remoteRoot := filepath.Join(root, "remote")
		dst := filepath.Join(remoteRoot, "sub")
		stateDir := filepath.Join(root, "guard")
		remote := registerTestAliasRemote(t, remoteRoot)
		newReq := func(runID string) *syncStartRequest {
			return syncRequestFor(syncModeMirror, src, dst, runID, func(r *syncStartRequest) {
				r.Destinations = []syncEndpoint{{Remote: remote, Path: "/sub"}}
				r.StateDir = stateDir
			})
		}
		writeSyncFile(t, filepath.Join(src, "a.txt"), "alpha")
		writeSyncFile(t, filepath.Join(src, "b.txt"), "bravo")
		if err := (&rcloneSyncRunner{}).Run(context.Background(), newReq("prime"), syncTestReporter{}); err != nil {
			t.Fatalf("prime to the remote: %v", err)
		}
		emptySyncDir(t, src)
		runStopEmptySide(t, newReq("stop"))
		saved := loadSyncReviewFile(stateDir)
		if saved == nil || saved.Count != 2 {
			t.Fatalf("saved review = %+v, want 2 files on the remote", saved)
		}
		wantReviewTimes(t, saved)
		touchSyncFile(t, filepath.Join(dst, "a.txt"))
		confirm := newReq("confirm")
		confirm.ConfirmReviewID = saved.ID
		reporter := runStopEmptySide(t, confirm)
		assertKeptTouchedFile(t, reporter, dst)
	})
	t.Run("twoWay local", func(t *testing.T) {
		_, left, right, _, stateDir, newReq := newTwoWayPair(t)
		if err := os.MkdirAll(right, 0o755); err != nil {
			t.Fatal(err)
		}
		writeSyncFile(t, filepath.Join(left, "a.txt"), "alpha")
		writeSyncFile(t, filepath.Join(left, "b.txt"), "bravo")
		if err := (&rcloneSyncRunner{}).Run(context.Background(), newReq("prime"), syncTestReporter{}); err != nil {
			t.Fatalf("prime: %v", err)
		}
		emptySyncDir(t, left)
		runStopEmptySide(t, newReq("stop"))
		saved := loadSyncReviewFile(stateDir)
		if saved == nil || saved.Count != 2 {
			t.Fatalf("saved review = %+v, want 2 files", saved)
		}
		wantReviewTimes(t, saved)
		touchSyncFile(t, filepath.Join(right, "a.txt"))
		confirm := newReq("confirm")
		confirm.ConfirmReviewID = saved.ID
		reporter := runStopEmptySide(t, confirm)
		assertKeptTouchedFile(t, reporter, right)
		wantFiles(t, left, "a.txt")
	})
	t.Run("twoWay remote", func(t *testing.T) {
		root := syncTempDir(t, "touched-tw-remote-")
		left := filepath.Join(root, "left")
		remoteRoot := filepath.Join(root, "remote")
		right := filepath.Join(remoteRoot, "sub")
		workdir := filepath.Join(root, "bisync")
		stateDir := filepath.Join(root, "guard")
		remote := registerTestAliasRemote(t, remoteRoot)
		if err := os.MkdirAll(right, 0o755); err != nil {
			t.Fatal(err)
		}
		newReq := func(runID string) *syncStartRequest {
			return syncRequestFor(syncModeTwoWay, left, right, runID, func(r *syncStartRequest) {
				r.Destinations = []syncEndpoint{{Remote: remote, Path: "/sub"}}
				r.Workdir = workdir
				r.StateDir = stateDir
				if runID != "prime" {
					r.Resync = false
					r.ResyncMode = "none"
				}
			})
		}
		writeSyncFile(t, filepath.Join(left, "a.txt"), "alpha")
		writeSyncFile(t, filepath.Join(left, "b.txt"), "bravo")
		if err := (&rcloneSyncRunner{}).Run(context.Background(), newReq("prime"), syncTestReporter{}); err != nil {
			t.Fatalf("prime to the remote: %v", err)
		}
		emptySyncDir(t, left)
		runStopEmptySide(t, newReq("stop"))
		saved := loadSyncReviewFile(stateDir)
		if saved == nil || saved.Count != 2 {
			t.Fatalf("saved review = %+v, want 2 files on the remote", saved)
		}
		wantReviewTimes(t, saved)
		touchSyncFile(t, filepath.Join(right, "a.txt"))
		confirm := newReq("confirm")
		confirm.ConfirmReviewID = saved.ID
		reporter := runStopEmptySide(t, confirm)
		assertKeptTouchedFile(t, reporter, right)
		wantFiles(t, left, "a.txt")
	})
}
