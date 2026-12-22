//go:build !js

package engine

// Tests for the empty-side guard's tries, waiting status, review and
// confirm-once.

import (
	"context"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/rclone/rclone/fs"
)

// init replaces the empty-side wait with an immediate one, so every test in
// this package that trips the guard finishes in milliseconds instead of
// waiting three minutes. Tests that need the wait override it again.
func init() {
	syncEmptySideWait = func(ctx context.Context, d time.Duration) error {
		return ctx.Err()
	}
}

// stubEmptySideWait swaps the wait seam for one test and restores it after.
func stubEmptySideWait(t *testing.T, fn func(ctx context.Context, d time.Duration) error) {
	t.Helper()
	previous := syncEmptySideWait
	syncEmptySideWait = fn
	t.Cleanup(func() { syncEmptySideWait = previous })
}

// syncReviewTestReporter records the waiting status and the review a run
// reports, plus the phases it went through.
type syncReviewTestReporter struct {
	syncTestReporter
	mu       sync.Mutex
	waitings []syncWaitingInfo
	review   *syncReview
	phases   []string
}

func (r *syncReviewTestReporter) reportPhase(phase string) {
	r.mu.Lock()
	defer r.mu.Unlock()
	r.phases = append(r.phases, phase)
}

func (r *syncReviewTestReporter) reportWaiting(waiting *syncWaitingInfo) {
	r.mu.Lock()
	defer r.mu.Unlock()
	if waiting == nil {
		return
	}
	r.waitings = append(r.waitings, *waiting)
}

func (r *syncReviewTestReporter) reportReview(review *syncReview) {
	r.mu.Lock()
	defer r.mu.Unlock()
	r.review = review
}

func (r *syncReviewTestReporter) waitingList() []syncWaitingInfo {
	r.mu.Lock()
	defer r.mu.Unlock()
	return append([]syncWaitingInfo(nil), r.waitings...)
}

func (r *syncReviewTestReporter) gotReview() *syncReview {
	r.mu.Lock()
	defer r.mu.Unlock()
	return r.review
}

// wantEmptySideWait asserts the run waited syncEmptySideTries times, one
// minute apart, before re-checking.
func wantEmptySideWait(t *testing.T, reporter *syncReviewTestReporter, waits []time.Duration) {
	t.Helper()
	if len(waits) != syncEmptySideTries {
		t.Fatalf("wait count = %d, want %d", len(waits), syncEmptySideTries)
	}
	for i, d := range waits {
		if d != syncEmptySideWaitInterval {
			t.Errorf("wait %d = %v, want %v", i+1, d, syncEmptySideWaitInterval)
		}
	}
	waitings := reporter.waitingList()
	if len(waitings) != syncEmptySideTries {
		t.Fatalf("reported waits = %d, want %d", len(waitings), syncEmptySideTries)
	}
	for i, waiting := range waitings {
		if waiting.Try != i+1 || waiting.Tries != syncEmptySideTries {
			t.Errorf("waiting %d = try %d of %d, want try %d of %d",
				i, waiting.Try, waiting.Tries, i+1, syncEmptySideTries)
		}
		if waiting.Side != syncSideSource && waiting.Side != syncSideDestination {
			t.Errorf("waiting side = %q", waiting.Side)
		}
		if waiting.Name == "" {
			t.Errorf("waiting %d has no folder name", i)
		}
		next, err := time.Parse(time.RFC3339, waiting.NextCheckAt)
		if err != nil {
			t.Errorf("next_check_at %q is not RFC3339: %v", waiting.NextCheckAt, err)
		} else if !next.After(time.Now().Add(-time.Minute)) {
			t.Errorf("next_check_at %q is in the past", waiting.NextCheckAt)
		}
	}
	for _, phase := range reporter.phases {
		if phase == "waiting_empty_side" {
			return
		}
	}
	t.Fatal("phase waiting_empty_side was never reported")
}

// syncTempDir is t.TempDir with a short path: bisync's lock file name embeds
// both side paths in full, so the long test-name directories do not fit under
// the 255-byte file name limit. os.MkdirTemp("") uses the OS temp dir, which
// stays short enough on macOS, Windows and Linux.
func syncTempDir(t *testing.T, prefix string) string {
	t.Helper()
	dir, err := os.MkdirTemp("", prefix)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = os.RemoveAll(dir) })
	return dir
}

// mirrorEmptySourceTrip sets up a mirror pair whose source became empty
// while the destination still holds the copied file: the delete-review case.
func mirrorEmptySourceTrip(t *testing.T, runID string) (req *syncStartRequest, root string) {
	t.Helper()
	root = t.TempDir()
	src := filepath.Join(root, "src")
	dst := filepath.Join(root, "dst")
	writeSyncFile(t, filepath.Join(src, "a.txt"), "a")
	req = syncRequestFor(syncModeMirror, src, dst, runID+"-prime", func(r *syncStartRequest) {
		r.StateDir = filepath.Join(root, "guard")
	})
	if err := (&rcloneSyncRunner{}).Run(context.Background(), req, syncTestReporter{}); err != nil {
		t.Fatalf("prime mirror: %v", err)
	}
	if err := os.Remove(filepath.Join(src, "a.txt")); err != nil {
		t.Fatal(err)
	}
	req.RunID = runID
	return req, root
}

func TestFolderSyncEmptySourceTriesStopWithDeleteReview(t *testing.T) {
	req, root := mirrorEmptySourceTrip(t, "empty-src-delete")
	var waits []time.Duration
	stubEmptySideWait(t, func(ctx context.Context, d time.Duration) error {
		waits = append(waits, d)
		return ctx.Err()
	})
	reporter := &syncReviewTestReporter{}
	err := (&rcloneSyncRunner{}).Run(context.Background(), req, reporter)
	if err == nil || syncErrorCode(err) != syncCodeSourceEmpty {
		t.Fatalf("error = %v (code %q), want %s", err, syncErrorCode(err), syncCodeSourceEmpty)
	}
	wantEmptySideWait(t, reporter, waits)

	review := reporter.gotReview()
	if review == nil {
		t.Fatal("no review reported")
	}
	if review.Kind != syncReviewKindDelete || review.Side != syncSideSource {
		t.Fatalf("review kind/side = %q/%q, want delete/source", review.Kind, review.Side)
	}
	if review.Name != "src" || review.Path != filepath.Join(root, "src") {
		t.Fatalf("review name/path = %q/%q", review.Name, review.Path)
	}
	if review.Count != 1 || len(review.Files) != 1 || review.Files[0].Path != "a.txt" {
		t.Fatalf("review files = %+v (count %d)", review.Files, review.Count)
	}
	// The full list is saved under the state dir for a later confirm.
	saved := loadSyncReviewFile(req.StateDir)
	if saved == nil || saved.ID != review.ID {
		t.Fatalf("saved review = %+v, want id %q", saved, review.ID)
	}
	if len(saved.Files) != 1 || saved.Files[0].Path != "a.txt" {
		t.Fatalf("saved files = %+v", saved.Files)
	}
	// The destination is untouched.
	if got := dirEntries(t, filepath.Join(root, "dst")); strings.Join(got, ",") != "a.txt" {
		t.Fatalf("destination = %v, want a.txt unchanged", got)
	}
}

func TestFolderSyncEmptyDestinationTriesStopWithCopyReview(t *testing.T) {
	root := t.TempDir()
	src := filepath.Join(root, "src")
	dst := filepath.Join(root, "dst")
	stateDir := filepath.Join(root, "guard")
	writeSyncFile(t, filepath.Join(src, "a.txt"), "a")
	req := syncRequestFor(syncModeMirror, src, dst, "empty-dst-copy-1", func(r *syncStartRequest) {
		r.StateDir = stateDir
	})
	if err := (&rcloneSyncRunner{}).Run(context.Background(), req, syncTestReporter{}); err != nil {
		t.Fatalf("prime mirror: %v", err)
	}
	if err := os.Remove(filepath.Join(dst, "a.txt")); err != nil {
		t.Fatal(err)
	}
	req.RunID = "empty-dst-copy-2"
	var waits []time.Duration
	stubEmptySideWait(t, func(ctx context.Context, d time.Duration) error {
		waits = append(waits, d)
		return ctx.Err()
	})
	reporter := &syncReviewTestReporter{}
	err := (&rcloneSyncRunner{}).Run(context.Background(), req, reporter)
	if err == nil || syncErrorCode(err) != syncCodeSourceEmpty {
		t.Fatalf("error = %v (code %q), want %s", err, syncErrorCode(err), syncCodeSourceEmpty)
	}
	wantEmptySideWait(t, reporter, waits)
	review := reporter.gotReview()
	if review == nil || review.Kind != syncReviewKindCopy || review.Side != syncSideDestination {
		t.Fatalf("review = %+v, want copy/destination", review)
	}
	if review.Name != "dst" || review.Count != 1 || review.Files[0].Path != "a.txt" {
		t.Fatalf("review = %+v", review)
	}
	// Nothing was copied while the run waited and stopped.
	if got := dirEntries(t, dst); len(got) != 0 {
		t.Fatalf("destination = %v, want still empty", got)
	}
}

func TestFolderSyncTwoWayEmptySourceStopsWithDeleteReview(t *testing.T) {
	root := syncTempDir(t, "syncter-empty-review-")
	left := filepath.Join(root, "left")
	right := filepath.Join(root, "right")
	writeSyncFile(t, filepath.Join(left, "left.txt"), "left")
	writeSyncFile(t, filepath.Join(right, "right.txt"), "right")
	req := syncRequestFor(syncModeTwoWay, left, right, "twoway-empty-review-1", func(r *syncStartRequest) {
		r.StateDir = filepath.Join(root, "guard")
	})
	if err := (&rcloneSyncRunner{}).Run(context.Background(), req, syncTestReporter{}); err != nil {
		t.Fatalf("first two-way: %v", err)
	}
	for _, name := range dirEntries(t, left) {
		if err := os.Remove(filepath.Join(left, filepath.FromSlash(name))); err != nil {
			t.Fatal(err)
		}
	}
	req.RunID = "twoway-empty-review-2"
	req.Resync = false
	req.ResyncMode = "none"
	var waits []time.Duration
	stubEmptySideWait(t, func(ctx context.Context, d time.Duration) error {
		waits = append(waits, d)
		return ctx.Err()
	})
	reporter := &syncReviewTestReporter{}
	err := (&rcloneSyncRunner{}).Run(context.Background(), req, reporter)
	if err == nil || syncErrorCode(err) != syncCodeSourceEmpty {
		t.Fatalf("error = %v (code %q), want %s", err, syncErrorCode(err), syncCodeSourceEmpty)
	}
	wantEmptySideWait(t, reporter, waits)
	review := reporter.gotReview()
	if review == nil || review.Kind != syncReviewKindDelete || review.Side != syncSideSource {
		t.Fatalf("review = %+v, want delete/source", review)
	}
	// Bisync would have propagated the delete: both right-side files are
	// listed, and neither side changed.
	if review.Count != 2 {
		t.Fatalf("review count = %d, want 2 (%+v)", review.Count, review.Files)
	}
	if got := dirEntries(t, right); len(got) != 2 {
		t.Fatalf("right files = %v, want 2 unchanged", got)
	}
}

func TestFolderSyncEmptySideDriveComesBackOnTryTwo(t *testing.T) {
	req, root := mirrorEmptySourceTrip(t, "empty-drive-back")
	src := filepath.Join(root, "src")
	var waits []time.Duration
	stubEmptySideWait(t, func(ctx context.Context, d time.Duration) error {
		waits = append(waits, d)
		// The drive is mounted again while the run waits.
		writeSyncFile(t, filepath.Join(src, "back.txt"), "back")
		return ctx.Err()
	})
	reporter := &syncReviewTestReporter{}
	if err := (&rcloneSyncRunner{}).Run(context.Background(), req, reporter); err != nil {
		t.Fatalf("run after drive came back: %v", err)
	}
	if len(waits) != 1 {
		t.Fatalf("waits = %d, want 1 (the re-check saw the drive)", len(waits))
	}
	if reporter.gotReview() != nil {
		t.Fatalf("review reported for a completed run: %+v", reporter.gotReview())
	}
	// The mirror runs normally: the file that came back is copied, the one
	// that stayed gone is deleted from the destination.
	if got := dirEntries(t, filepath.Join(root, "dst")); strings.Join(got, ",") != "back.txt" {
		t.Fatalf("destination = %v, want back.txt copied", got)
	}
}

func TestFolderSyncEmptySideDryRunDoesNotWait(t *testing.T) {
	req, root := mirrorEmptySourceTrip(t, "empty-dry-run")
	req.DryRun = true
	var waits []time.Duration
	stubEmptySideWait(t, func(ctx context.Context, d time.Duration) error {
		waits = append(waits, d)
		return ctx.Err()
	})
	reporter := &syncReviewTestReporter{}
	err := (&rcloneSyncRunner{}).Run(context.Background(), req, reporter)
	if err == nil || syncErrorCode(err) != syncCodeSourceEmpty {
		t.Fatalf("error = %v (code %q), want %s", err, syncErrorCode(err), syncCodeSourceEmpty)
	}
	if len(waits) != 0 {
		t.Fatalf("dry run waited %d times, want 0", len(waits))
	}
	if reporter.gotReview() == nil {
		t.Fatal("dry run did not report the review")
	}
	// A dry run changes nothing and saves nothing to confirm later.
	if _, err := os.Stat(filepath.Join(req.StateDir, "review.json")); !os.IsNotExist(err) {
		t.Fatalf("dry run saved a review file: %v", err)
	}
	if got := dirEntries(t, filepath.Join(root, "dst")); strings.Join(got, ",") != "a.txt" {
		t.Fatalf("destination = %v, want a.txt unchanged", got)
	}
}

func TestFolderSyncEmptySideCancelDuringWait(t *testing.T) {
	root := t.TempDir()
	src := filepath.Join(root, "src")
	dst := filepath.Join(root, "dst")
	stateDir := filepath.Join(root, "guard")
	if err := os.MkdirAll(src, 0o755); err != nil {
		t.Fatal(err)
	}
	writeSyncFile(t, filepath.Join(dst, "keep.txt"), "keep")
	entered := make(chan struct{}, syncEmptySideTries)
	stubEmptySideWait(t, func(ctx context.Context, d time.Duration) error {
		entered <- struct{}{}
		<-ctx.Done()
		return ctx.Err()
	})
	manager := newSyncRunManager(&rcloneSyncRunner{})
	raw := validSyncRequestJSON(t, func(req map[string]interface{}) {
		req["runId"] = "cancel-empty-wait"
		req["mode"] = syncModeMirror
		req["sources"] = []map[string]string{{"remote": "", "path": src}}
		req["destinations"] = []map[string]string{{"remote": "", "path": dst}}
		req["stateDir"] = stateDir
		req["includeSourceFolder"] = false
	})
	runID, err := manager.Start(raw)
	if err != nil {
		t.Fatalf("Start: %v", err)
	}
	select {
	case <-entered:
	case <-time.After(3 * time.Second):
		t.Fatal("run never reached the wait")
	}
	if _, err := manager.Cancel(runID); err != nil {
		t.Fatalf("Cancel: %v", err)
	}
	snapshot := waitForSyncStatus(t, manager, runID, syncStatusCancelled)
	if snapshot.Review != nil {
		t.Fatalf("cancelled run reported a review: %+v", snapshot.Review)
	}
	if snapshot.Waiting != nil {
		t.Fatalf("finished run still waits: %+v", snapshot.Waiting)
	}
}

// TestFolderSyncEmptySideWaitingPollData checks the poll shape the app reads
// while the run waits: status stays running, phase and
// waiting are set, and the review arrives with the stop.
func TestFolderSyncEmptySideWaitingPollData(t *testing.T) {
	req, _ := mirrorEmptySourceTrip(t, "empty-poll-wait")
	entered := make(chan struct{}, syncEmptySideTries)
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
		t.Fatal("run never reached the wait")
	}
	snapshot, err := manager.Poll(runID)
	if err != nil {
		t.Fatalf("Poll: %v", err)
	}
	if snapshot.Status != syncStatusRunning || snapshot.Phase != "waiting_empty_side" {
		t.Fatalf("poll status/phase = %q/%q, want running/waiting_empty_side",
			snapshot.Status, snapshot.Phase)
	}
	if snapshot.Waiting == nil || snapshot.Waiting.Try != 1 ||
		snapshot.Waiting.Tries != syncEmptySideTries ||
		snapshot.Waiting.Side != syncSideSource || snapshot.Waiting.Name != "src" {
		t.Fatalf("poll waiting = %+v", snapshot.Waiting)
	}
	close(release)
	finished := waitForSyncStatus(t, manager, runID, syncStatusFailed)
	if !strings.HasPrefix(finished.Error, syncCodeSourceEmpty+":") {
		t.Fatalf("poll error = %q, want %s prefix", finished.Error, syncCodeSourceEmpty)
	}
	if finished.Review == nil || finished.Review.Kind != syncReviewKindDelete {
		t.Fatalf("poll review = %+v, want delete review", finished.Review)
	}
	if finished.Waiting != nil {
		t.Fatalf("finished poll still waits: %+v", finished.Waiting)
	}
}

// TestFolderSyncConfirmDeletesOnlyListedFiles covers the confirm-once run: it deletes exactly the saved list, keeps a file
// that appeared later, passes the pair's maxDelete for that run only, and
// stops again with a new review of the kept file.
func TestFolderSyncConfirmDeletesOnlyListedFiles(t *testing.T) {
	root := t.TempDir()
	src := filepath.Join(root, "src")
	dst := filepath.Join(root, "dst")
	stateDir := filepath.Join(root, "guard")
	writeSyncFile(t, filepath.Join(src, "a.txt"), "a")
	writeSyncFile(t, filepath.Join(src, "b.txt"), "b")
	newReq := func(runID string) *syncStartRequest {
		return syncRequestFor(syncModeMirror, src, dst, runID, func(r *syncStartRequest) {
			r.StateDir = stateDir
		})
	}
	if err := (&rcloneSyncRunner{}).Run(context.Background(), newReq("confirm-1"), syncTestReporter{}); err != nil {
		t.Fatalf("prime mirror: %v", err)
	}
	for _, name := range []string{"a.txt", "b.txt"} {
		if err := os.Remove(filepath.Join(src, name)); err != nil {
			t.Fatal(err)
		}
	}
	reporter := &syncReviewTestReporter{}
	err := (&rcloneSyncRunner{}).Run(context.Background(), newReq("confirm-2"), reporter)
	if err == nil || syncErrorCode(err) != syncCodeSourceEmpty {
		t.Fatalf("stop error = %v (code %q)", err, syncErrorCode(err))
	}
	saved := loadSyncReviewFile(stateDir)
	if saved == nil || saved.Count != 2 {
		t.Fatalf("saved review = %+v, want 2 files", saved)
	}
	// A file the list does not name appears on the destination.
	writeSyncFile(t, filepath.Join(dst, "extra.txt"), "extra")

	confirmReq := newReq("confirm-3")
	confirmReq.ConfirmReviewID = saved.ID
	// maxDelete 1 would refuse two deletes; the confirmed run passes it for
	// this run only (two listed files are deleted).
	confirmReq.MaxDelete = 1
	secondReporter := &syncReviewTestReporter{}
	err = (&rcloneSyncRunner{}).Run(context.Background(), confirmReq, secondReporter)
	if err == nil || syncErrorCode(err) != syncCodeSourceEmpty {
		t.Fatalf("confirm error = %v (code %q), want a second SOURCE_EMPTY stop",
			err, syncErrorCode(err))
	}
	if len(secondReporter.waitingList()) != 0 {
		t.Fatalf("confirm run waited %d times, want 0", len(secondReporter.waitingList()))
	}
	// The listed files are gone, the unlisted one is kept untouched.
	if got := dirEntries(t, dst); strings.Join(got, ",") != "extra.txt" {
		t.Fatalf("destination = %v, want only extra.txt kept", got)
	}
	// The stop carries a new review of the kept file, and it replaced the
	// old saved review: the confirm ran once.
	kept := secondReporter.gotReview()
	if kept == nil || kept.Count != 1 || kept.Files[0].Path != "extra.txt" {
		t.Fatalf("kept review = %+v", kept)
	}
	reloaded := loadSyncReviewFile(stateDir)
	if reloaded == nil || reloaded.ID == saved.ID || reloaded.Count != 1 {
		t.Fatalf("saved review after confirm = %+v, want a new one-file review", reloaded)
	}
}

// TestFolderSyncConfirmStaleIDDeletesNothing: a wrong id fails with
// REVIEW_MISMATCH before anything runs (never delete when
// unsure).
func TestFolderSyncConfirmStaleIDDeletesNothing(t *testing.T) {
	req, root := mirrorEmptySourceTrip(t, "confirm-stale")
	dst := filepath.Join(root, "dst")
	before := strings.Join(dirEntries(t, dst), ",")
	var waits []time.Duration
	stubEmptySideWait(t, func(ctx context.Context, d time.Duration) error {
		waits = append(waits, d)
		return ctx.Err()
	})
	// No saved review: the confirm fails before anything runs.
	req.ConfirmReviewID = "not-a-saved-id"
	err := (&rcloneSyncRunner{}).Run(context.Background(), req, &syncReviewTestReporter{})
	if err == nil || syncErrorCode(err) != syncCodeReviewMismatch {
		t.Fatalf("error = %v (code %q), want %s", err, syncErrorCode(err), syncCodeReviewMismatch)
	}
	if len(waits) != 0 {
		t.Fatalf("mismatched confirm waited %d times, want 0", len(waits))
	}
	if got := strings.Join(dirEntries(t, dst), ","); got != before {
		t.Fatalf("destination = %q, want %q unchanged", got, before)
	}
	// A saved review with another id is stale for this confirm too: stop
	// once to save one, then confirm with a different id.
	req.ConfirmReviewID = ""
	if err := (&rcloneSyncRunner{}).Run(context.Background(), req, &syncReviewTestReporter{}); err == nil {
		t.Fatal("empty source did not stop")
	}
	saved := loadSyncReviewFile(req.StateDir)
	if saved == nil {
		t.Fatal("no saved review after the stop")
	}
	waits = waits[:0]
	req.ConfirmReviewID = "some-other-review"
	err = (&rcloneSyncRunner{}).Run(context.Background(), req, &syncReviewTestReporter{})
	if err == nil || syncErrorCode(err) != syncCodeReviewMismatch {
		t.Fatalf("error = %v (code %q), want %s", err, syncErrorCode(err), syncCodeReviewMismatch)
	}
	if len(waits) != 0 {
		t.Fatalf("stale confirm waited %d times, want 0", len(waits))
	}
	if got := strings.Join(dirEntries(t, dst), ","); got != before {
		t.Fatalf("destination = %q, want %q unchanged after stale confirm", got, before)
	}
	if loaded := loadSyncReviewFile(req.StateDir); loaded == nil || loaded.ID != saved.ID {
		t.Fatalf("saved review = %+v, want it kept after a failed confirm", loaded)
	}
}

// TestFolderSyncConfirmKindMismatchDeletesNothing: confirming a copy review
// on a run that would delete fails without deleting.
func TestFolderSyncConfirmKindMismatchDeletesNothing(t *testing.T) {
	root := t.TempDir()
	src := filepath.Join(root, "src")
	dst := filepath.Join(root, "dst")
	stateDir := filepath.Join(root, "guard")
	writeSyncFile(t, filepath.Join(src, "a.txt"), "a")
	newReq := func(runID string) *syncStartRequest {
		return syncRequestFor(syncModeMirror, src, dst, runID, func(r *syncStartRequest) {
			r.StateDir = stateDir
		})
	}
	if err := (&rcloneSyncRunner{}).Run(context.Background(), newReq("kind-1"), syncTestReporter{}); err != nil {
		t.Fatalf("prime mirror: %v", err)
	}
	// Destination becomes empty: a copy review is saved.
	if err := os.Remove(filepath.Join(dst, "a.txt")); err != nil {
		t.Fatal(err)
	}
	if err := (&rcloneSyncRunner{}).Run(context.Background(), newReq("kind-2"), &syncReviewTestReporter{}); err == nil {
		t.Fatal("empty destination did not stop")
	}
	copyReview := loadSyncReviewFile(stateDir)
	if copyReview == nil || copyReview.Kind != syncReviewKindCopy {
		t.Fatalf("saved review = %+v, want a copy review", copyReview)
	}
	// The situation flips: the source is empty now, the destination has a
	// file, so the run would delete (kind delete).
	if err := os.Remove(filepath.Join(src, "a.txt")); err != nil {
		t.Fatal(err)
	}
	writeSyncFile(t, filepath.Join(dst, "a.txt"), "a")
	confirmReq := newReq("kind-3")
	confirmReq.ConfirmReviewID = copyReview.ID
	var waits []time.Duration
	stubEmptySideWait(t, func(ctx context.Context, d time.Duration) error {
		waits = append(waits, d)
		return ctx.Err()
	})
	err := (&rcloneSyncRunner{}).Run(context.Background(), confirmReq, &syncReviewTestReporter{})
	if err == nil || syncErrorCode(err) != syncCodeReviewMismatch {
		t.Fatalf("error = %v (code %q), want %s", err, syncErrorCode(err), syncCodeReviewMismatch)
	}
	if len(waits) != 0 {
		t.Fatalf("mismatched confirm waited %d times, want 0", len(waits))
	}
	if got := dirEntries(t, dst); strings.Join(got, ",") != "a.txt" {
		t.Fatalf("destination = %v, want a.txt untouched", got)
	}
}

// TestFolderSyncConfirmCopyRunsNormalCopy: a copy review confirms the run
// past the guard; copying deletes nothing and the saved review is consumed.
func TestFolderSyncConfirmCopyRunsNormalCopy(t *testing.T) {
	root := t.TempDir()
	src := filepath.Join(root, "src")
	dst := filepath.Join(root, "dst")
	stateDir := filepath.Join(root, "guard")
	writeSyncFile(t, filepath.Join(src, "a.txt"), "a")
	newReq := func(runID string) *syncStartRequest {
		return syncRequestFor(syncModeMirror, src, dst, runID, func(r *syncStartRequest) {
			r.StateDir = stateDir
		})
	}
	if err := (&rcloneSyncRunner{}).Run(context.Background(), newReq("copy-confirm-1"), syncTestReporter{}); err != nil {
		t.Fatalf("prime mirror: %v", err)
	}
	if err := os.Remove(filepath.Join(dst, "a.txt")); err != nil {
		t.Fatal(err)
	}
	if err := (&rcloneSyncRunner{}).Run(context.Background(), newReq("copy-confirm-2"), &syncReviewTestReporter{}); err == nil {
		t.Fatal("empty destination did not stop")
	}
	saved := loadSyncReviewFile(stateDir)
	if saved == nil {
		t.Fatal("no saved copy review")
	}
	confirmReq := newReq("copy-confirm-3")
	confirmReq.ConfirmReviewID = saved.ID
	if err := (&rcloneSyncRunner{}).Run(context.Background(), confirmReq, &syncReviewTestReporter{}); err != nil {
		t.Fatalf("confirmed copy run: %v", err)
	}
	if got := dirEntries(t, dst); strings.Join(got, ",") != "a.txt" {
		t.Fatalf("destination = %v, want a.txt copied again", got)
	}
	// The confirm was used once: the saved review is gone.
	if loaded := loadSyncReviewFile(stateDir); loaded != nil {
		t.Fatalf("saved review still present after confirm: %+v", loaded)
	}
}

// TestFolderSyncTwoWayConfirmKeepsListings: a confirmed two-way delete
// removes only the listed files, keeps an unlisted one, and the next normal
// run needs no resync.
func TestFolderSyncTwoWayConfirmKeepsListings(t *testing.T) {
	root := syncTempDir(t, "syncter-tw-confirm-")
	left := filepath.Join(root, "left")
	right := filepath.Join(root, "right")
	workdir := filepath.Join(root, "bisync")
	stateDir := filepath.Join(root, "guard")
	writeSyncFile(t, filepath.Join(left, "left.txt"), "left")
	writeSyncFile(t, filepath.Join(right, "right.txt"), "right")
	newReq := func(runID string) *syncStartRequest {
		return syncRequestFor(syncModeTwoWay, left, right, runID, func(r *syncStartRequest) {
			r.Workdir = workdir
			r.StateDir = stateDir
		})
	}
	if err := (&rcloneSyncRunner{}).Run(context.Background(), newReq("tw-confirm-1"), syncTestReporter{}); err != nil {
		t.Fatalf("first two-way: %v", err)
	}
	// Remember the source files exactly, so the drive can "come back" with
	// identical content and modification times.
	original := map[string]time.Time{}
	for _, name := range dirEntries(t, left) {
		info, err := os.Stat(filepath.Join(left, name))
		if err != nil {
			t.Fatal(err)
		}
		original[name] = info.ModTime()
	}
	// Source side becomes empty: the guard stops with a delete review of
	// both right-side files.
	for _, name := range dirEntries(t, left) {
		if err := os.Remove(filepath.Join(left, filepath.FromSlash(name))); err != nil {
			t.Fatal(err)
		}
	}
	stopReq := newReq("tw-confirm-2")
	stopReq.Resync = false
	stopReq.ResyncMode = "none"
	if err := (&rcloneSyncRunner{}).Run(context.Background(), stopReq, &syncReviewTestReporter{}); err == nil {
		t.Fatal("empty source did not stop the two-way run")
	}
	saved := loadSyncReviewFile(stateDir)
	if saved == nil || saved.Count != 2 {
		t.Fatalf("saved review = %+v, want 2 files", saved)
	}
	// A new file appears on the right; it is not on the list.
	writeSyncFile(t, filepath.Join(right, "new.txt"), "new")

	confirmReq := newReq("tw-confirm-3")
	confirmReq.Resync = false
	confirmReq.ResyncMode = "none"
	confirmReq.ConfirmReviewID = saved.ID
	// The pair's percent guard would abort a full delete; the confirmed run
	// passes it for this run only (it deletes the listed files directly
	// instead of running bisync's delta engine).
	confirmReq.MaxDelete = 10
	err := (&rcloneSyncRunner{}).Run(context.Background(), confirmReq, &syncReviewTestReporter{})
	if err == nil || syncErrorCode(err) != syncCodeSourceEmpty {
		t.Fatalf("confirm error = %v (code %q), want a second SOURCE_EMPTY stop",
			err, syncErrorCode(err))
	}
	if got := dirEntries(t, right); strings.Join(got, ",") != "new.txt" {
		t.Fatalf("right = %v, want only the unlisted new.txt kept", got)
	}

	// The source comes back with the same files it had (the emptiness was
	// transient). The next normal run must not answer NEEDS_RESYNC: the
	// confirmed run left the listings usable.
	for name, modTime := range original {
		path := filepath.Join(left, name)
		writeSyncFile(t, path, strings.TrimSuffix(name, ".txt"))
		if err := os.Chtimes(path, modTime, modTime); err != nil {
			t.Fatalf("restore mtime %s: %v", name, err)
		}
	}
	nextReq := newReq("tw-confirm-4")
	nextReq.Resync = false
	nextReq.ResyncMode = "none"
	if err := (&rcloneSyncRunner{}).Run(context.Background(), nextReq, syncTestReporter{}); err != nil {
		t.Fatalf("next two-way run: %v", err)
	}
	// The kept file is not lost: it survives on the right and comes back to
	// the source on a later run, like any file only one side has.
	if _, err := os.Stat(filepath.Join(right, "new.txt")); err != nil {
		t.Fatalf("kept right-side file disappeared: %v", err)
	}
}

// TestFolderSyncMoveEmptySourceSucceeds: a move whose source
// is empty finishes as a normal run with nothing to move, no tries, no stop.
func TestFolderSyncMoveEmptySourceSucceeds(t *testing.T) {
	root := t.TempDir()
	src := filepath.Join(root, "src")
	dst := filepath.Join(root, "dst")
	stateDir := filepath.Join(root, "guard")
	writeSyncFile(t, filepath.Join(src, "a.txt"), "a")
	newReq := func(runID string) *syncStartRequest {
		return syncRequestFor(syncModeMove, src, dst, runID, func(r *syncStartRequest) {
			r.StateDir = stateDir
		})
	}
	if err := (&rcloneSyncRunner{}).Run(context.Background(), newReq("move-empty-ok-1"), syncTestReporter{}); err != nil {
		t.Fatalf("first move: %v", err)
	}
	var waits []time.Duration
	stubEmptySideWait(t, func(ctx context.Context, d time.Duration) error {
		waits = append(waits, d)
		return ctx.Err()
	})
	reporter := &syncReviewTestReporter{}
	if err := (&rcloneSyncRunner{}).Run(context.Background(), newReq("move-empty-ok-2"), reporter); err != nil {
		t.Fatalf("move with empty source: %v", err)
	}
	if len(waits) != 0 || reporter.gotReview() != nil {
		t.Fatalf("empty-source move waited %d times and reported %+v, want a plain success",
			len(waits), reporter.gotReview())
	}
	if got := dirEntries(t, dst); strings.Join(got, ",") != "a.txt" {
		t.Fatalf("destination = %v, want a.txt untouched", got)
	}
}

// TestFolderSyncAllowEmptySideRunsOncePastGuard: the request field behind
// the CLI flag runs once, waits for nothing and deletes
// whatever the sync would delete.
func TestFolderSyncAllowEmptySideRunsOncePastGuard(t *testing.T) {
	req, root := mirrorEmptySourceTrip(t, "allow-empty-side")
	dst := filepath.Join(root, "dst")
	req.AllowEmptySide = true
	var waits []time.Duration
	stubEmptySideWait(t, func(ctx context.Context, d time.Duration) error {
		waits = append(waits, d)
		return ctx.Err()
	})
	if err := (&rcloneSyncRunner{}).Run(context.Background(), req, &syncReviewTestReporter{}); err != nil {
		t.Fatalf("allow-empty-side run: %v", err)
	}
	if len(waits) != 0 {
		t.Fatalf("allow-empty-side waited %d times, want 0", len(waits))
	}
	if got := dirEntries(t, dst); len(got) != 0 {
		t.Fatalf("destination = %v, want the listed file deleted", got)
	}
	if loaded := loadSyncReviewFile(req.StateDir); loaded != nil {
		t.Fatalf("allow-empty-side saved a review: %+v", loaded)
	}
}

// TestSyncLoadReviewReadsSavedFile: the engine call the app uses to show
// REVIEW for a stop it did not run itself reads the file a previous run
// saved, whatever process reads it.
func TestSyncLoadReviewReadsSavedFile(t *testing.T) {
	req, _ := mirrorEmptySourceTrip(t, "load-review")
	reporter := &syncReviewTestReporter{}
	if err := (&rcloneSyncRunner{}).Run(context.Background(), req, reporter); err == nil {
		t.Fatal("empty source did not stop")
	}
	raw := SyncLoadReview(`{"stateDir":` + jsonString(req.StateDir) + `}`)
	var envelope struct {
		Success bool            `json:"success"`
		Code    string          `json:"code"`
		Data    json.RawMessage `json:"data"`
	}
	if err := json.Unmarshal([]byte(raw), &envelope); err != nil {
		t.Fatalf("envelope: %v (%s)", err, raw)
	}
	if !envelope.Success {
		t.Fatalf("SyncLoadReview failed: %s", raw)
	}
	var review syncReview
	if err := json.Unmarshal(envelope.Data, &review); err != nil {
		t.Fatalf("data: %v (%s)", err, envelope.Data)
	}
	want := reporter.gotReview()
	if review.ID != want.ID || review.Kind != want.Kind || review.Count != want.Count {
		t.Fatalf("loaded review = %+v, want %+v", review, want)
	}
	if len(review.Files) != 1 || review.Files[0].Path != "a.txt" {
		t.Fatalf("loaded files = %+v", review.Files)
	}
	// An unknown state dir answers a typed failure, not an empty success.
	missing := SyncLoadReview(`{"stateDir":"/definitely/not/here"}`)
	if err := json.Unmarshal([]byte(missing), &envelope); err != nil {
		t.Fatalf("envelope: %v", err)
	}
	if envelope.Success || envelope.Code != syncCodeReviewNotFound {
		t.Fatalf("missing review = %s, want failure code %s", missing, syncCodeReviewNotFound)
	}
}

func jsonString(value string) string {
	raw, _ := json.Marshal(value)
	return string(raw)
}

// TestEmptySideNamesTheEmptySideFolder: the waiting line and the review
// name the empty side's own folder in every guard case,
// including a destination combined with the source folder name
// (includeSourceFolder), which used to print the source folder's name while
// the destination was the empty side.
func TestEmptySideNamesTheEmptySideFolder(t *testing.T) {
	cases := []struct {
		name      string
		mode      string
		includeSF bool
		emptied   string // syncSideSource or syncSideDestination
		want      string
	}{
		{"mirror delete source", syncModeMirror, true, syncSideSource, "src"},
		{"mirror copy destination", syncModeMirror, false, syncSideDestination, "dst"},
		{"mirror copy destination with source folder", syncModeMirror, true, syncSideDestination, "dst"},
		{"move copy destination with source folder", syncModeMove, true, syncSideDestination, "dst"},
		{"two-way delete source", syncModeTwoWay, false, syncSideSource, "src"},
		{"two-way delete destination", syncModeTwoWay, false, syncSideDestination, "dst"},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			root := syncTempDir(t, "side-name-")
			src := filepath.Join(root, "src")
			dst := filepath.Join(root, "dst")
			stateDir := filepath.Join(root, "guard")
			writeSyncFile(t, filepath.Join(src, "a.txt"), "a")
			if err := os.MkdirAll(dst, 0o755); err != nil {
				t.Fatal(err)
			}
			req := syncRequestFor(c.mode, src, dst, "side-name-prime", func(r *syncStartRequest) {
				r.StateDir = stateDir
				r.IncludeSourceFolder = c.includeSF
			})
			if err := (&rcloneSyncRunner{}).Run(context.Background(), req, syncTestReporter{}); err != nil {
				t.Fatalf("prime: %v", err)
			}
			if c.emptied == syncSideSource {
				emptySyncDir(t, src)
			} else {
				emptySyncDir(t, dst)
				if c.mode == syncModeMove {
					// A move empties its own source; the copy guard needs a
					// source side with a file in it.
					writeSyncFile(t, filepath.Join(src, "a.txt"), "a")
				}
			}
			req.RunID = "side-name-stop"
			req.Resync = false
			req.ResyncMode = "none"
			reporter := &syncReviewTestReporter{}
			err := (&rcloneSyncRunner{}).Run(context.Background(), req, reporter)
			if err == nil || syncErrorCode(err) != syncCodeSourceEmpty {
				t.Fatalf("run = %v (code %q), want %s", err, syncErrorCode(err), syncCodeSourceEmpty)
			}
			waitings := reporter.waitingList()
			if len(waitings) != syncEmptySideTries {
				t.Fatalf("reported waits = %d, want %d", len(waitings), syncEmptySideTries)
			}
			for i, waiting := range waitings {
				if waiting.Name != c.want || waiting.Side != c.emptied {
					t.Errorf("waiting %d = %q/%q, want %q/%q",
						i+1, waiting.Side, waiting.Name, c.emptied, c.want)
				}
			}
			review := reporter.gotReview()
			if review == nil || review.Name != c.want || review.Side != c.emptied {
				t.Fatalf("review = %+v, want side %q named %q", review, c.emptied, c.want)
			}
		})
	}
}

// TestBothSidesEmptyFinishesAsUpToDate: when nothing would be deleted or
// copied the run finishes as a normal success with no tries and no stop,
// and the guard forgets the counts of the emptied run.
func TestBothSidesEmptyFinishesAsUpToDate(t *testing.T) {
	for _, mode := range []string{syncModeMirror, syncModeMove, syncModeTwoWay} {
		t.Run(mode, func(t *testing.T) {
			root := syncTempDir(t, "both-empty-")
			src := filepath.Join(root, "src")
			dst := filepath.Join(root, "dst")
			stateDir := filepath.Join(root, "guard")
			writeSyncFile(t, filepath.Join(src, "a.txt"), "a")
			if err := os.MkdirAll(dst, 0o755); err != nil {
				t.Fatal(err)
			}
			req := syncRequestFor(mode, src, dst, mode+"-both-empty-prime", func(r *syncStartRequest) {
				r.StateDir = stateDir
			})
			if err := (&rcloneSyncRunner{}).Run(context.Background(), req, syncTestReporter{}); err != nil {
				t.Fatalf("prime: %v", err)
			}
			dstKey := syncSideKey("", combineSyncDestinationPath(dst, src, false))
			if loadSyncGuard(req)[dstKey] == 0 {
				t.Fatal("prime did not record destination counts in the guard")
			}
			emptySyncDir(t, src)
			emptySyncDir(t, dst)
			req.RunID = mode + "-both-empty"
			req.Resync = false
			req.ResyncMode = "none"
			waits := 0
			stubEmptySideWait(t, func(ctx context.Context, d time.Duration) error {
				waits++
				return ctx.Err()
			})
			reporter := &syncReviewTestReporter{}
			if err := (&rcloneSyncRunner{}).Run(context.Background(), req, reporter); err != nil {
				t.Fatalf("both sides empty: %v", err)
			}
			if waits != 0 {
				t.Errorf("waited %d times, want none", waits)
			}
			if review := reporter.gotReview(); review != nil {
				t.Errorf("review reported for an empty run: %+v", review)
			}
			guard := loadSyncGuard(req)
			if guard[dstKey] != 0 || guard[syncSideKey("", src)] != 0 {
				t.Errorf("guard after both sides empty = %v, want both counts forgotten", guard)
			}
		})
	}
}

// TestSyncModTimeUnchangedUsesPrecision: the modified-time check of a
// confirmed review allows for the rclone precision of the side that holds
// the file, and falls back to the size check when no time is
// known or the backend has no modtimes.
func TestSyncModTimeUnchangedUsesPrecision(t *testing.T) {
	saved := int64(1_700_000_000_000_000_000)
	twoSeconds := saved + int64(2*time.Second)
	cases := []struct {
		name      string
		saved     int64
		actual    int64
		precision time.Duration
		want      bool
	}{
		{"unchanged, nanosecond precision", saved, saved, time.Nanosecond, true},
		{"touched, second precision", saved, twoSeconds, time.Second, false},
		{"touched, minute precision", saved, twoSeconds, time.Minute, true},
		{"touched, no precision known", saved, twoSeconds, 0, true},
		{"touched, backend without modtimes", saved, twoSeconds, fs.ModTimeNotSupported, true},
		{"old review without a time", 0, twoSeconds, time.Nanosecond, true},
		{"backend reported no time", saved, 0, time.Nanosecond, true},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			if got := syncModTimeUnchanged(c.saved, c.actual, c.precision); got != c.want {
				t.Errorf("syncModTimeUnchanged(%d, %d, %v) = %v, want %v",
					c.saved, c.actual, c.precision, got, c.want)
			}
		})
	}
}
