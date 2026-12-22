//go:build !js

package engine

import (
	"context"
	"encoding/json"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/ignore"
	"github.com/SyncterOrg/Syncter/go/internal/resticops"
)

// TestFolderSyncSkipsUnreadableSourceFileAndFinishes covers the skip rule for
// copy mode: one unreadable source file is listed and the run still succeeds.
func TestFolderSyncSkipsUnreadableSourceFileAndFinishes(t *testing.T) {
	skipPermissionTest(t)
	ctx := syncTestContext(t)
	root := t.TempDir()
	src := filepath.Join(root, "src")
	dst := filepath.Join(root, "dst")
	writeSyncFile(t, filepath.Join(src, "keep.txt"), "keep")
	writeSyncFile(t, filepath.Join(src, "locked.txt"), "locked")
	chmodCleanup(t, filepath.Join(src, "locked.txt"), 0)

	req := syncRequestFor(syncModeCopy, src, dst, "copy-skipped", nil)
	reporter := &syncWarnReporter{}
	if err := (&rcloneSyncRunner{}).Run(ctx, req, reporter); err != nil {
		t.Fatalf("copy: %v", err)
	}
	if reporter.skippedCount != 1 || len(reporter.skipped) != 1 {
		t.Fatalf("skipped = %+v (count %d), want exactly one", reporter.skipped, reporter.skippedCount)
	}
	got := reporter.skipped[0]
	if got.Path != filepath.Join(src, "locked.txt") || got.Reason != resticops.SourceReasonPermission {
		t.Fatalf("skipped entry = %+v, want path and permission reason", got)
	}
	if entries := strings.Join(dirEntries(t, dst), ","); entries != "keep.txt" {
		t.Fatalf("destination = %q, want keep.txt only", entries)
	}
	if _, err := os.Stat(filepath.Join(src, "locked.txt")); err != nil {
		t.Fatalf("source file changed: %v", err)
	}
}

// TestFolderSyncMirrorSkipsUnreadableFileAndStillDeletesOthers proves the
// skipped file is never overwritten or deleted on the other side while the
// deletions of the other files still happen: rclone's "not deleting files as
// there were IO errors" never applies, because the run carries no IO error.
func TestFolderSyncMirrorSkipsUnreadableFileAndStillDeletesOthers(t *testing.T) {
	skipPermissionTest(t)
	ctx := syncTestContext(t)
	root := t.TempDir()
	src := filepath.Join(root, "src")
	dst := filepath.Join(root, "dst")
	writeSyncFile(t, filepath.Join(src, "keep.txt"), "new")
	writeSyncFile(t, filepath.Join(src, "locked.txt"), "locked source")
	chmodCleanup(t, filepath.Join(src, "locked.txt"), 0)
	writeSyncFile(t, filepath.Join(dst, "keep.txt"), "old")
	writeSyncFile(t, filepath.Join(dst, "locked.txt"), "old copy")
	writeSyncFile(t, filepath.Join(dst, "extra.txt"), "delete me")

	req := syncRequestFor(syncModeMirror, src, dst, "mirror-skipped", nil)
	reporter := &syncWarnReporter{}
	if err := (&rcloneSyncRunner{}).Run(ctx, req, reporter); err != nil {
		t.Fatalf("mirror: %v", err)
	}
	if reporter.skippedCount != 1 || reporter.skipped[0].Reason != resticops.SourceReasonPermission {
		t.Fatalf("skipped = %+v (count %d), want one permission", reporter.skipped, reporter.skippedCount)
	}
	if entries := strings.Join(dirEntries(t, dst), ","); entries != "keep.txt,locked.txt" {
		t.Fatalf("destination = %q, want keep.txt and locked.txt (extra deleted)", entries)
	}
	if content, err := os.ReadFile(filepath.Join(dst, "locked.txt")); err != nil || string(content) != "old copy" {
		t.Fatalf("destination locked.txt = %q (%v), want untouched", content, err)
	}
	if content, err := os.ReadFile(filepath.Join(dst, "keep.txt")); err != nil || string(content) != "new" {
		t.Fatalf("destination keep.txt = %q (%v), want new", content, err)
	}
	if _, err := os.Stat(filepath.Join(src, "locked.txt")); err != nil {
		t.Fatalf("source locked.txt disappeared: %v", err)
	}
}

// TestFolderSyncMoveKeepsUnreadableSourceFile: a skipped source file stays
// where it is.
func TestFolderSyncMoveKeepsUnreadableSourceFile(t *testing.T) {
	skipPermissionTest(t)
	ctx := syncTestContext(t)
	root := t.TempDir()
	src := filepath.Join(root, "src")
	dst := filepath.Join(root, "dst")
	writeSyncFile(t, filepath.Join(src, "keep.txt"), "keep")
	writeSyncFile(t, filepath.Join(src, "locked.txt"), "locked")
	chmodCleanup(t, filepath.Join(src, "locked.txt"), 0)

	req := syncRequestFor(syncModeMove, src, dst, "move-skipped", nil)
	reporter := &syncWarnReporter{}
	if err := (&rcloneSyncRunner{}).Run(ctx, req, reporter); err != nil {
		t.Fatalf("move: %v", err)
	}
	if reporter.skippedCount != 1 {
		t.Fatalf("skipped count = %d, want 1", reporter.skippedCount)
	}
	if entries := strings.Join(dirEntries(t, dst), ","); entries != "keep.txt" {
		t.Fatalf("destination = %q, want keep.txt only", entries)
	}
	if entries := strings.Join(dirEntries(t, src), ","); entries != "locked.txt" {
		t.Fatalf("source = %q, want locked.txt kept", entries)
	}
}

// TestFolderSyncTwoWaySkippedFileNeedsNoResync: two-way must not let one
// unreadable file destroy its listings. rclone renames the listings of an
// aborted bisync, which would force the next run through a full resync; the
// file is excluded before bisync runs, so the listings stay and the next run
// works without a resync.
func TestFolderSyncTwoWaySkippedFileNeedsNoResync(t *testing.T) {
	skipPermissionTest(t)
	ctx := syncTestContext(t)
	root := syncTempDir(t, "syncter-skip-")
	left := filepath.Join(root, "left")
	right := filepath.Join(root, "right")
	workdir := filepath.Join(root, "bisync")
	writeSyncFile(t, filepath.Join(left, "left.txt"), "left")
	writeSyncFile(t, filepath.Join(left, "locked.txt"), "locked on left")
	writeSyncFile(t, filepath.Join(right, "right.txt"), "right")
	writeSyncFile(t, filepath.Join(right, "locked.txt"), "locked on right")
	chmodCleanup(t, filepath.Join(left, "locked.txt"), 0)

	req := syncRequestFor(syncModeTwoWay, left, right, "twoway-skipped-1", func(r *syncStartRequest) {
		r.Workdir = workdir
		r.Resync = true
	})
	reporter := &syncWarnReporter{}
	if err := (&rcloneSyncRunner{}).Run(ctx, req, reporter); err != nil {
		t.Fatalf("first two-way: %v", err)
	}
	if reporter.skippedCount != 1 || reporter.skipped[0].Reason != resticops.SourceReasonPermission {
		t.Fatalf("skipped = %+v (count %d), want one permission", reporter.skipped, reporter.skippedCount)
	}
	assertNoFailedBisyncListings(t, workdir)
	if content, err := os.ReadFile(filepath.Join(right, "locked.txt")); err != nil || string(content) != "locked on right" {
		t.Fatalf("right locked.txt = %q (%v), want untouched", content, err)
	}

	// The next run compares against the stored listings: if the failed or
	// skipped file had touched them, this run would ask for a resync.
	req.RunID = "twoway-skipped-2"
	req.Resync = false
	req.ResyncMode = "none"
	if err := (&rcloneSyncRunner{}).Run(ctx, req, syncTestReporter{}); err != nil {
		t.Fatalf("second two-way without resync: %v", err)
	}
	assertNoFailedBisyncListings(t, workdir)
	for _, check := range []struct{ side, name string }{
		{right, "left.txt"},
		{left, "right.txt"},
	} {
		if _, err := os.Stat(filepath.Join(check.side, check.name)); err != nil {
			t.Fatalf("%s not synced: %v", check.name, err)
		}
	}
}

// TestFolderSyncTwoWaySkipsFileUnreadableDuringTheRun drives the retry path
// of bisync: the file becomes unreadable after preflight, bisync aborts and
// renames its listings, and the run must put them back, skip the file and
// finish without needing a resync later.
func TestFolderSyncTwoWaySkipsFileUnreadableDuringTheRun(t *testing.T) {
	skipPermissionTest(t)
	ctx := syncTestContext(t)
	root := syncTempDir(t, "syncter-skip-")
	left := filepath.Join(root, "left")
	right := filepath.Join(root, "right")
	workdir := filepath.Join(root, "bisync")
	writeSyncFile(t, filepath.Join(left, "left.txt"), "left")
	writeSyncFile(t, filepath.Join(left, "becomes.txt"), "becomes")
	writeSyncFile(t, filepath.Join(right, "right.txt"), "right")

	req := syncRequestFor(syncModeTwoWay, left, right, "twoway-midrun-1", func(r *syncStartRequest) {
		r.Workdir = workdir
		r.Resync = true
	})
	if err := (&rcloneSyncRunner{}).Run(ctx, req, syncTestReporter{}); err != nil {
		t.Fatalf("first two-way: %v", err)
	}

	// After preflight of the next run the file changes and becomes
	// unreadable, so bisync has to copy it and fails.
	req.RunID = "twoway-midrun-2"
	req.Resync = false
	req.ResyncMode = "none"
	syncAfterPreflightTest = func() {
		target := filepath.Join(left, "becomes.txt")
		if err := os.WriteFile(target, []byte("changed while syncing"), 0o600); err != nil {
			return
		}
		_ = os.Chmod(target, 0)
	}
	t.Cleanup(func() {
		syncAfterPreflightTest = nil
		_ = os.Chmod(filepath.Join(left, "becomes.txt"), 0o644)
	})
	reporter := &syncWarnReporter{}
	if err := (&rcloneSyncRunner{}).Run(ctx, req, reporter); err != nil {
		t.Fatalf("second two-way: %v", err)
	}
	if reporter.skippedCount != 1 || reporter.skipped[0].Reason != resticops.SourceReasonPermission {
		t.Fatalf("skipped = %+v (count %d), want one permission", reporter.skipped, reporter.skippedCount)
	}
	assertNoFailedBisyncListings(t, workdir)
	if content, err := os.ReadFile(filepath.Join(right, "becomes.txt")); err != nil || string(content) != "becomes" {
		t.Fatalf("right becomes.txt = %q (%v), want untouched", content, err)
	}

	// A third run without a resync proves the listings are still valid.
	syncAfterPreflightTest = nil
	req.RunID = "twoway-midrun-3"
	if err := (&rcloneSyncRunner{}).Run(ctx, req, syncTestReporter{}); err != nil {
		t.Fatalf("third two-way without resync: %v", err)
	}
	assertNoFailedBisyncListings(t, workdir)
}

// TestFolderSyncSkipsFileUnreadableDuringTheRun covers the copy path of the
// retry: the file is readable during preflight and unreadable when rclone
// copies it.
func TestFolderSyncSkipsFileUnreadableDuringTheRun(t *testing.T) {
	skipPermissionTest(t)
	ctx := syncTestContext(t)
	root := t.TempDir()
	src := filepath.Join(root, "src")
	dst := filepath.Join(root, "dst")
	writeSyncFile(t, filepath.Join(src, "keep.txt"), "keep")
	writeSyncFile(t, filepath.Join(src, "becomes.txt"), "becomes")

	syncAfterPreflightTest = func() {
		_ = os.Chmod(filepath.Join(src, "becomes.txt"), 0)
	}
	t.Cleanup(func() {
		syncAfterPreflightTest = nil
		_ = os.Chmod(filepath.Join(src, "becomes.txt"), 0o644)
	})

	req := syncRequestFor(syncModeCopy, src, dst, "copy-midrun", nil)
	reporter := &syncWarnReporter{}
	if err := (&rcloneSyncRunner{}).Run(ctx, req, reporter); err != nil {
		t.Fatalf("copy: %v", err)
	}
	if reporter.skippedCount != 1 || reporter.skipped[0].Reason != resticops.SourceReasonPermission {
		t.Fatalf("skipped = %+v (count %d), want one permission", reporter.skipped, reporter.skippedCount)
	}
	if reporter.skipped[0].Path != filepath.Join(src, "becomes.txt") {
		t.Fatalf("skipped path = %q", reporter.skipped[0].Path)
	}
	if entries := strings.Join(dirEntries(t, dst), ","); entries != "keep.txt" {
		t.Fatalf("destination = %q, want keep.txt only", entries)
	}
}

// TestFolderSyncSkipsFileCreatedDuringTheRun: a file that appears after
// preflight and cannot be read is one unreadable file like any other, so the run finishes and lists it instead of failing.
func TestFolderSyncSkipsFileCreatedDuringTheRun(t *testing.T) {
	skipPermissionTest(t)
	ctx := syncTestContext(t)
	root := t.TempDir()
	src := filepath.Join(root, "src")
	dst := filepath.Join(root, "dst")
	writeSyncFile(t, filepath.Join(src, "keep.txt"), "keep")

	syncAfterPreflightTest = func() {
		created := filepath.Join(src, "created.txt")
		if err := os.WriteFile(created, []byte("created"), 0o600); err != nil {
			return
		}
		_ = os.Chmod(created, 0)
	}
	t.Cleanup(func() { syncAfterPreflightTest = nil })

	req := syncRequestFor(syncModeCopy, src, dst, "copy-created", nil)
	reporter := &syncWarnReporter{}
	if err := (&rcloneSyncRunner{}).Run(ctx, req, reporter); err != nil {
		t.Fatalf("copy: %v", err)
	}
	if reporter.skippedCount != 1 || reporter.skipped[0].Reason != resticops.SourceReasonPermission {
		t.Fatalf("skipped = %+v (count %d), want the file created during the run", reporter.skipped, reporter.skippedCount)
	}
	if entries := strings.Join(dirEntries(t, dst), ","); entries != "keep.txt" {
		t.Fatalf("destination = %q, want keep.txt only", entries)
	}
}

// TestFolderSyncMirrorRetriedAfterSkippedFileStillDeletes: the first attempt
// fails on a file that became unreadable, which leaves rclone's "not deleting
// files as there were IO errors" state behind. The retry skips the file and
// must still perform the deletions of the run.
func TestFolderSyncMirrorRetriedAfterSkippedFileStillDeletes(t *testing.T) {
	skipPermissionTest(t)
	ctx := syncTestContext(t)
	root := t.TempDir()
	src := filepath.Join(root, "src")
	dst := filepath.Join(root, "dst")
	writeSyncFile(t, filepath.Join(src, "keep.txt"), "new")
	writeSyncFile(t, filepath.Join(src, "becomes.txt"), "becomes")
	writeSyncFile(t, filepath.Join(dst, "extra.txt"), "delete me")

	syncAfterPreflightTest = func() {
		_ = os.Chmod(filepath.Join(src, "becomes.txt"), 0)
	}
	t.Cleanup(func() {
		syncAfterPreflightTest = nil
		_ = os.Chmod(filepath.Join(src, "becomes.txt"), 0o644)
	})

	req := syncRequestFor(syncModeMirror, src, dst, "mirror-midrun", nil)
	reporter := &syncWarnReporter{}
	if err := (&rcloneSyncRunner{}).Run(ctx, req, reporter); err != nil {
		t.Fatalf("mirror: %v", err)
	}
	if reporter.skippedCount != 1 || reporter.skipped[0].Reason != resticops.SourceReasonPermission {
		t.Fatalf("skipped = %+v (count %d), want one permission", reporter.skipped, reporter.skippedCount)
	}
	if entries := strings.Join(dirEntries(t, dst), ","); entries != "keep.txt" {
		t.Fatalf("destination = %q, want keep.txt only (extra deleted, skipped not copied)", entries)
	}
	if _, err := os.Stat(filepath.Join(src, "becomes.txt")); err != nil {
		t.Fatalf("source file changed: %v", err)
	}
}

// TestFolderSyncDestinationFailureIsNotSkipped: a destination that cannot be
// written keeps failing the run and never becomes a skip.
func TestFolderSyncDestinationFailureIsNotSkipped(t *testing.T) {
	skipPermissionTest(t)
	ctx := syncTestContext(t)
	root := t.TempDir()
	src := filepath.Join(root, "src")
	dst := filepath.Join(root, "dst")
	writeSyncFile(t, filepath.Join(src, "keep.txt"), "keep")
	if err := os.MkdirAll(dst, 0o755); err != nil {
		t.Fatal(err)
	}

	syncAfterPreflightTest = func() {
		_ = os.Chmod(dst, 0o555)
	}
	t.Cleanup(func() {
		syncAfterPreflightTest = nil
		_ = os.Chmod(dst, 0o755)
	})

	req := syncRequestFor(syncModeCopy, src, dst, "dst-midrun", nil)
	reporter := &syncWarnReporter{}
	err := (&rcloneSyncRunner{}).Run(ctx, req, reporter)
	if err == nil {
		t.Fatal("run succeeded although the destination could not be written")
	}
	if reporter.skippedCount != 0 || len(reporter.skipped) != 0 {
		t.Fatalf("skipped = %+v, want none for a destination failure", reporter.skipped)
	}
	if code := syncErrorCode(err); code != syncCodeDestPermissionDenied && code != syncCodeSyncError {
		t.Fatalf("error = %v (code %q), want %s or %s",
			err, code, syncCodeDestPermissionDenied, syncCodeSyncError)
	}
}

// TestFolderSyncSkippedListCappedWithExactCount: the list is capped at 200
// and skipped_count stays exact, like the backup response.
func TestFolderSyncSkippedListCappedWithExactCount(t *testing.T) {
	skipPermissionTest(t)
	ctx := syncTestContext(t)
	root := t.TempDir()
	src := filepath.Join(root, "src")
	dst := filepath.Join(root, "dst")
	writeSyncFile(t, filepath.Join(src, "keep.txt"), "keep")
	for i := 0; i < 205; i++ {
		path := filepath.Join(src, "locked-"+strconv.Itoa(i)+".txt")
		writeSyncFile(t, path, "locked")
		chmodCleanup(t, path, 0)
	}

	req := syncRequestFor(syncModeCopy, src, dst, "copy-skipped-cap", nil)
	reporter := &syncWarnReporter{}
	if err := (&rcloneSyncRunner{}).Run(ctx, req, reporter); err != nil {
		t.Fatalf("copy: %v", err)
	}
	if len(reporter.skipped) != syncSkippedCap {
		t.Fatalf("skipped list = %d entries, want %d", len(reporter.skipped), syncSkippedCap)
	}
	if reporter.skippedCount != 205 {
		t.Fatalf("skipped_count = %d, want 205", reporter.skippedCount)
	}
}

// TestSyncPollCarriesSkippedFiles: the poll data of a finished run carries
// the skipped list and its exact count with a success status.
func TestSyncPollCarriesSkippedFiles(t *testing.T) {
	skipPermissionTest(t)
	root := t.TempDir()
	src := filepath.Join(root, "src")
	dst := filepath.Join(root, "dst")
	writeSyncFile(t, filepath.Join(src, "keep.txt"), "keep")
	writeSyncFile(t, filepath.Join(src, "locked.txt"), "locked")
	chmodCleanup(t, filepath.Join(src, "locked.txt"), 0)

	manager := newSyncRunManager(&rcloneSyncRunner{})
	raw := validSyncRequestJSON(t, func(req map[string]interface{}) {
		req["runId"] = "poll-skipped"
		req["mode"] = "copy"
		req["sources"] = []map[string]string{{"remote": "", "path": src}}
		req["destinations"] = []map[string]string{{"remote": "", "path": dst}}
	})
	runID, err := manager.Start(raw)
	if err != nil {
		t.Fatalf("Start: %v", err)
	}
	snapshot := waitForSyncStatus(t, manager, runID, syncStatusSuccess)
	if snapshot.SkippedCount != 1 || len(snapshot.Skipped) != 1 {
		t.Fatalf("poll skipped = %+v (count %d), want one", snapshot.Skipped, snapshot.SkippedCount)
	}
	if snapshot.Skipped[0].Path != filepath.Join(src, "locked.txt") ||
		snapshot.Skipped[0].Reason != resticops.SourceReasonPermission {
		t.Fatalf("poll skipped entry = %+v", snapshot.Skipped[0])
	}
}

// TestSyncPollCarriesIgnoreProblemsCountWhenCapped: item 12, the folder-sync
// ignore-problem list is capped at 200 and the poll data carries the exact
// count beside it.
func TestSyncPollCarriesIgnoreProblemsCountWhenCapped(t *testing.T) {
	root := t.TempDir()
	src := filepath.Join(root, "src")
	dst := filepath.Join(root, "dst")
	lines := make([]string, 0, 205)
	for i := 0; i < 205; i++ {
		lines = append(lines, "[bad")
	}
	writeSyncFile(t, filepath.Join(src, ".stignore"), strings.Join(lines, "\n")+"\n")
	writeSyncFile(t, filepath.Join(src, "keep.txt"), "keep")

	manager := newSyncRunManager(&rcloneSyncRunner{})
	raw := validSyncRequestJSON(t, func(req map[string]interface{}) {
		req["runId"] = "poll-problems-cap"
		req["mode"] = "copy"
		req["sources"] = []map[string]string{{"remote": "", "path": src}}
		req["destinations"] = []map[string]string{{"remote": "", "path": dst}}
		rules, err := json.Marshal(ignore.Rules{
			Entries:        []ignore.Entry{},
			FollowStignore: ignore.BoolPtr(true),
		})
		if err != nil {
			t.Fatal(err)
		}
		req["exclude_rules"] = json.RawMessage(rules)
	})
	runID, err := manager.Start(raw)
	if err != nil {
		t.Fatalf("Start: %v", err)
	}
	snapshot := waitForSyncStatus(t, manager, runID, syncStatusSuccess)
	if len(snapshot.IgnoreProblems) != syncIgnoreProblemsCap {
		t.Fatalf("ignore_problems = %d, want %d", len(snapshot.IgnoreProblems), syncIgnoreProblemsCap)
	}
	if snapshot.IgnoreProblemsCount != 205 {
		t.Fatalf("ignore_problems_count = %d, want 205", snapshot.IgnoreProblemsCount)
	}
}

// TestReprobeLocalSyncSourceFindsVanishedAndUnreadableFiles: the re-probe
// after a failed attempt finds a file deleted during the run and one that
// became unreadable, and leaves rule-hidden files alone.
func TestReprobeLocalSyncSourceFindsVanishedAndUnreadableFiles(t *testing.T) {
	skipPermissionTest(t)
	src := t.TempDir()
	writeSyncFile(t, filepath.Join(src, "gone.txt"), "gone")
	writeSyncFile(t, filepath.Join(src, "locked.txt"), "locked")
	writeSyncFile(t, filepath.Join(src, "hidden.txt"), "hidden")
	chmodCleanup(t, filepath.Join(src, "locked.txt"), 0)
	if err := os.Remove(filepath.Join(src, "gone.txt")); err != nil {
		t.Fatal(err)
	}
	plan := &syncPairPlan{
		srcAbs:   src,
		srcRels:  []string{"gone.txt", "hidden.txt", "locked.txt"},
		excluded: newExcludedSet(),
	}
	plan.excluded.addFile("hidden.txt")

	found := reprobeLocalSyncSource(context.Background(), plan)
	if len(found) != 2 {
		t.Fatalf("found = %+v, want gone.txt and locked.txt", found)
	}
	byRel := map[string]string{}
	for _, file := range found {
		byRel[file.Rel] = file.Reason
	}
	if byRel["gone.txt"] != resticops.SourceReasonMissing {
		t.Fatalf("gone.txt reason = %q, want missing", byRel["gone.txt"])
	}
	if byRel["locked.txt"] != resticops.SourceReasonPermission {
		t.Fatalf("locked.txt reason = %q, want permission", byRel["locked.txt"])
	}
}

// TestFolderSyncTwoWayRetryAfterFailedAttemptAppliedChanges proves the retry
// never undoes what the failed attempt already applied: a file it copied one
// way stays copied, a deletion it propagated stays deleted (never
// resurrected), and a conflict it resolved gets no second conflict copy. The
// attempt aborts after its first copy batch: bisync copies Path2 to Path1
// before Path1 to Path2 (cmd/bisync/deltas.go:486), and the unreadable file
// is queued for the second batch.
func TestFolderSyncTwoWayRetryAfterFailedAttemptAppliedChanges(t *testing.T) {
	skipPermissionTest(t)
	ctx := syncTestContext(t)
	root := syncTempDir(t, "syncter-skip-")
	left := filepath.Join(root, "left")
	right := filepath.Join(root, "right")
	workdir := filepath.Join(root, "bisync")

	writeSyncFile(t, filepath.Join(left, "left.txt"), "left")
	writeSyncFile(t, filepath.Join(left, "both.txt"), "base")
	writeSyncFile(t, filepath.Join(left, "gone.txt"), "gone")
	writeSyncFile(t, filepath.Join(right, "right.txt"), "right")
	writeSyncFile(t, filepath.Join(right, "both.txt"), "base")
	writeSyncFile(t, filepath.Join(right, "gone.txt"), "gone")

	req := syncRequestFor(syncModeTwoWay, left, right, "twoway-applied-1", func(r *syncStartRequest) {
		r.Workdir = workdir
		r.Resync = true
	})
	if err := (&rcloneSyncRunner{}).Run(ctx, req, syncTestReporter{}); err != nil {
		t.Fatalf("first two-way: %v", err)
	}

	// Three changes for the failed attempt to apply: a copy right -> left, a
	// deletion on the right, and a conflict (the right side is newer, so it
	// wins when ConflictLoser is "delete").
	writeSyncFile(t, filepath.Join(right, "new2.txt"), "new2")
	if err := os.Remove(filepath.Join(right, "gone.txt")); err != nil {
		t.Fatal(err)
	}
	past := time.Now().Add(-time.Hour)
	writeSyncFile(t, filepath.Join(left, "both.txt"), "left version")
	if err := os.Chtimes(filepath.Join(left, "both.txt"), past, past); err != nil {
		t.Fatal(err)
	}
	writeSyncFile(t, filepath.Join(right, "both.txt"), "right version")
	writeSyncFile(t, filepath.Join(left, "fail.txt"), "unreadable")

	syncAfterPreflightTest = func() {
		_ = os.Chmod(filepath.Join(left, "fail.txt"), 0)
	}
	t.Cleanup(func() {
		syncAfterPreflightTest = nil
		_ = os.Chmod(filepath.Join(left, "fail.txt"), 0o644)
	})

	req.RunID = "twoway-applied-2"
	req.Resync = false
	req.ResyncMode = "none"
	req.ConflictResolve = "newer"
	req.ConflictLoser = "delete"
	reporter := &syncWarnReporter{}
	if err := (&rcloneSyncRunner{}).Run(ctx, req, reporter); err != nil {
		t.Fatalf("second two-way: %v", err)
	}
	if reporter.skippedCount != 2 {
		t.Fatalf("skipped = %+v (count %d), want fail.txt and the file the failed attempt deleted", reporter.skipped, reporter.skippedCount)
	}
	byPath := map[string]string{}
	for _, item := range reporter.skipped {
		byPath[item.Path] = item.Reason
	}
	if got := byPath[filepath.Join(left, "fail.txt")]; got != resticops.SourceReasonPermission {
		t.Fatalf("fail.txt reason = %q, want permission", got)
	}
	// A file the failed attempt deleted is reported as deleted during the
	// run (contract section 5), not as a file that failed to sync.
	if got := byPath[filepath.Join(left, "gone.txt")]; got != resticops.SourceReasonMissing {
		t.Fatalf("gone.txt reason = %q, want missing", got)
	}
	assertNoFailedBisyncListings(t, workdir)

	// The copy the failed attempt made is still there.
	if content, err := os.ReadFile(filepath.Join(left, "new2.txt")); err != nil || string(content) != "new2" {
		t.Fatalf("left new2.txt = %q (%v), want the copy the failed attempt made", content, err)
	}
	// The deletion the failed attempt applied is not resurrected by the retry.
	for _, side := range []string{left, right} {
		if _, err := os.Stat(filepath.Join(side, "gone.txt")); !os.IsNotExist(err) {
			t.Fatalf("%s/gone.txt still exists (%v), want the deletion kept", side, err)
		}
	}
	// The conflict the failed attempt resolved is not resolved a second time.
	for _, side := range []string{left, right} {
		if content, err := os.ReadFile(filepath.Join(side, "both.txt")); err != nil || string(content) != "right version" {
			t.Fatalf("%s/both.txt = %q (%v), want the winner the failed attempt kept", side, content, err)
		}
		for _, name := range dirEntries(t, side) {
			if strings.Contains(name, "conflict") {
				t.Fatalf("%s holds the conflict copy %q after the retry", side, name)
			}
		}
	}
	if _, err := os.Stat(filepath.Join(right, "fail.txt")); !os.IsNotExist(err) {
		t.Fatalf("skipped fail.txt reached the destination (%v)", err)
	}

	// A third run proves the listings survived without a resync.
	req.RunID = "twoway-applied-3"
	reporter = &syncWarnReporter{}
	if err := (&rcloneSyncRunner{}).Run(ctx, req, reporter); err != nil {
		t.Fatalf("third two-way: %v", err)
	}
	if reporter.skippedCount != 1 {
		t.Fatalf("third run skipped = %d, want the still-locked fail.txt", reporter.skippedCount)
	}
	assertNoFailedBisyncListings(t, workdir)
	if _, err := os.Stat(filepath.Join(right, "gone.txt")); !os.IsNotExist(err) {
		t.Fatalf("third run resurrected gone.txt (%v)", err)
	}
}

// TestFolderSyncTwoWayRestoreRefusesListingsTheRunChanged: rclone rewrites
// the listings while a run records its result, so a failed run can leave a
// "-err" file that is not the baseline the attempt started from. The restore
// must refuse it, keep rclone's lock and answer NEEDS_RESYNC instead of
// letting the next run delete against a listing nobody can vouch for.
func TestFolderSyncTwoWayRestoreRefusesListingsTheRunChanged(t *testing.T) {
	ctx := syncTestContext(t)
	root := syncTempDir(t, "syncter-skip-")
	left := filepath.Join(root, "left")
	right := filepath.Join(root, "right")
	workdir := filepath.Join(root, "bisync")
	writeSyncFile(t, filepath.Join(left, "left.txt"), "left")
	writeSyncFile(t, filepath.Join(right, "right.txt"), "right")

	req := syncRequestFor(syncModeTwoWay, left, right, "twoway-lock-1", func(r *syncStartRequest) {
		r.Workdir = workdir
		r.Resync = true
	})
	if err := (&rcloneSyncRunner{}).Run(ctx, req, syncTestReporter{}); err != nil {
		t.Fatalf("first two-way: %v", err)
	}

	// Simulate the failure that happens while rclone updates the listings:
	// path1's listing is already rewritten and then renamed to "-err".
	entries, err := os.ReadDir(workdir)
	if err != nil {
		t.Fatal(err)
	}
	var listing1 string
	for _, entry := range entries {
		if strings.HasSuffix(entry.Name(), ".path1.lst") {
			listing1 = filepath.Join(workdir, entry.Name())
		}
	}
	if listing1 == "" {
		t.Fatal("no path1 listing after the first run")
	}
	failed := listing1 + "-err"
	if err := os.Rename(listing1, failed); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(failed, []byte("rewritten by a run that failed\n"), 0o600); err != nil {
		t.Fatal(err)
	}

	req.RunID = "twoway-lock-2"
	req.Resync = false
	req.ResyncMode = "none"
	err = (&rcloneSyncRunner{}).Run(ctx, req, syncTestReporter{})
	if err == nil || syncErrorCode(err) != "NEEDS_RESYNC" {
		t.Fatalf("error = %v (code %q), want NEEDS_RESYNC", err, syncErrorCode(err))
	}
	if _, err := os.Stat(failed); err != nil {
		t.Fatalf("changed listing was put back or removed: %v", err)
	}
	if _, err := os.Stat(listing1); !os.IsNotExist(err) {
		t.Fatalf("listing restored although it changed (%v)", err)
	}
}

// TestFolderSyncMirrorKeepsDestinationWhenSourceListingFails: ResetErrors
// before the retry must never let mirror delete when the source listing was
// incomplete. A subfolder that cannot be listed is not a single-file read
// problem, so the run fails, and the destination keeps its files even though
// the retry runs with cleared error counters.
func TestFolderSyncMirrorKeepsDestinationWhenSourceListingFails(t *testing.T) {
	skipPermissionTest(t)
	ctx := syncTestContext(t)
	root := t.TempDir()
	src := filepath.Join(root, "src")
	dst := filepath.Join(root, "dst")
	writeSyncFile(t, filepath.Join(src, "keep.txt"), "new")
	writeSyncFile(t, filepath.Join(src, "sub", "inner.txt"), "inner")
	writeSyncFile(t, filepath.Join(src, "locked.txt"), "locked")
	writeSyncFile(t, filepath.Join(dst, "keep.txt"), "old")
	writeSyncFile(t, filepath.Join(dst, "sub", "inner.txt"), "inner")
	writeSyncFile(t, filepath.Join(dst, "extra.txt"), "delete me")

	syncAfterPreflightTest = func() {
		// One file that the re-probe can skip, so the run retries at all,
		// and one subfolder the re-probe cannot look into.
		chmodCleanup(t, filepath.Join(src, "sub"), 0)
		_ = os.Chmod(filepath.Join(src, "locked.txt"), 0)
	}
	t.Cleanup(func() {
		syncAfterPreflightTest = nil
		_ = os.Chmod(filepath.Join(src, "sub"), 0o755)
		_ = os.Chmod(filepath.Join(src, "locked.txt"), 0o644)
	})

	req := syncRequestFor(syncModeMirror, src, dst, "mirror-listing", nil)
	reporter := &syncWarnReporter{}
	if err := (&rcloneSyncRunner{}).Run(ctx, req, reporter); err == nil {
		t.Fatal("run succeeded although a source subfolder could not be listed")
	}
	if reporter.skippedCount != 1 {
		t.Fatalf("skipped = %d (%+v), want the one locked file", reporter.skippedCount, reporter.skipped)
	}
	for _, name := range []string{"extra.txt", "sub/inner.txt"} {
		if _, err := os.Stat(filepath.Join(dst, filepath.FromSlash(name))); err != nil {
			t.Fatalf("destination %s was deleted although the source listing was incomplete: %v", name, err)
		}
	}
}

// TestFolderSyncSkippedFileStaysHiddenWithPairRules: the run's exclusion of a
// skipped file is added before the pair's own filters and Never sync rules,
// so no rule of the pair can put the file back in scope and mirror cannot
// delete its counterpart on the other side.
func TestFolderSyncSkippedFileStaysHiddenWithPairRules(t *testing.T) {
	skipPermissionTest(t)
	ctx := syncTestContext(t)
	root := t.TempDir()
	src := filepath.Join(root, "src")
	dst := filepath.Join(root, "dst")
	writeSyncFile(t, filepath.Join(src, "keep.txt"), "new")
	writeSyncFile(t, filepath.Join(src, "locked.txt"), "locked source")
	writeSyncFile(t, filepath.Join(src, "note.tmp"), "tmp")
	writeSyncFile(t, filepath.Join(src, "secret.txt"), "secret")
	writeSyncFile(t, filepath.Join(dst, "keep.txt"), "old")
	writeSyncFile(t, filepath.Join(dst, "locked.txt"), "dest copy")
	writeSyncFile(t, filepath.Join(dst, "note.tmp"), "dest tmp")
	writeSyncFile(t, filepath.Join(dst, "secret.txt"), "dest secret")
	writeSyncFile(t, filepath.Join(dst, "extra.txt"), "delete me")
	chmodCleanup(t, filepath.Join(src, "locked.txt"), 0)

	req := syncRequestFor(syncModeMirror, src, dst, "mirror-rules", func(r *syncStartRequest) {
		// The pair's own filter would put the skipped file back in scope.
		r.Filters = []string{"- *.tmp", "+ /locked.txt"}
		r.ExcludeRules = rulesJSONFor(t, ignore.Rules{
			Entries: []ignore.Entry{{Kind: ignore.KindPath, Value: "secret.txt"}},
		})
	})
	reporter := &syncWarnReporter{}
	if err := (&rcloneSyncRunner{}).Run(ctx, req, reporter); err != nil {
		t.Fatalf("mirror: %v", err)
	}
	if reporter.skippedCount != 1 || reporter.skipped[0].Reason != resticops.SourceReasonPermission {
		t.Fatalf("skipped = %+v (count %d), want one permission", reporter.skipped, reporter.skippedCount)
	}
	assertFileContent(t, filepath.Join(dst, "locked.txt"), "dest copy")
	assertFileContent(t, filepath.Join(dst, "note.tmp"), "dest tmp")
	assertFileContent(t, filepath.Join(dst, "secret.txt"), "dest secret")
	assertFileContent(t, filepath.Join(dst, "keep.txt"), "new")
	if entries := strings.Join(dirEntries(t, dst), ","); entries != "keep.txt,locked.txt,note.tmp,secret.txt" {
		t.Fatalf("destination = %q, want the excluded files kept and only extra.txt deleted", entries)
	}
	if _, err := os.Stat(filepath.Join(src, "locked.txt")); err != nil {
		t.Fatalf("source locked.txt changed: %v", err)
	}
}

// TestFolderSyncStopsAfterMaxSkipRetries: files that keep turning unreadable
// cannot make the run loop forever. The run stops after syncMaxSkipRetries
// retries with a typed error and reports the files it did skip.
func TestFolderSyncStopsAfterMaxSkipRetries(t *testing.T) {
	skipPermissionTest(t)
	ctx := syncTestContext(t)
	root := t.TempDir()
	src := filepath.Join(root, "src")
	dst := filepath.Join(root, "dst")
	writeSyncFile(t, filepath.Join(src, "keep.txt"), "keep")
	if err := os.MkdirAll(dst, 0o755); err != nil {
		t.Fatal(err)
	}
	total := syncMaxSkipRetries + 2
	for i := 0; i < total; i++ {
		writeSyncFile(t, filepath.Join(src, "locked-"+strconv.Itoa(i)+".txt"), "locked")
	}

	attempts := 0
	syncAfterPreflightTest = func() {
		// The destination never accepts a write, so every attempt fails, and
		// the first source file becomes unreadable, so every re-probe finds
		// something new to hide.
		chmodCleanup(t, dst, 0o555)
		_ = os.Chmod(filepath.Join(src, "locked-0.txt"), 0)
	}
	syncAfterAttemptTest = func(attempt int) {
		attempts = attempt
		if next := attempt + 1; next < total {
			_ = os.Chmod(filepath.Join(src, "locked-"+strconv.Itoa(next)+".txt"), 0)
		}
	}
	t.Cleanup(func() {
		syncAfterPreflightTest = nil
		syncAfterAttemptTest = nil
		_ = os.Chmod(dst, 0o755)
		for i := 0; i < total; i++ {
			_ = os.Chmod(filepath.Join(src, "locked-"+strconv.Itoa(i)+".txt"), 0o644)
		}
	})

	req := syncRequestFor(syncModeCopy, src, dst, "copy-retry-bound", nil)
	reporter := &syncWarnReporter{}
	err := (&rcloneSyncRunner{}).Run(ctx, req, reporter)
	if err == nil {
		t.Fatal("run succeeded although the destination never became writable")
	}
	if code := syncErrorCode(err); code != syncCodeDestPermissionDenied && code != syncCodeSyncError {
		t.Fatalf("error = %v (code %q), want a typed failure the app can show", err, code)
	}
	if attempts != syncMaxSkipRetries {
		t.Fatalf("last attempt = %d, want the run to give up after %d retries", attempts, syncMaxSkipRetries)
	}
	// Every retry hid one more path, and the failure still names the file it
	// found on the last attempt.
	if reporter.skippedCount != total {
		t.Fatalf("skipped = %d (%+v), want all %d locked files", reporter.skippedCount, reporter.skipped, total)
	}
}

// TestSyncSkipListCountsEachPathOnce: one entry per path, the first reason
// wins, the count stays exact.
func TestSyncSkipListCountsEachPathOnce(t *testing.T) {
	skips := newSyncSkipList()
	if !skips.add("/a", resticops.SourceReasonPermission) {
		t.Fatal("first add of a path must be new")
	}
	if skips.add("/a", resticops.SourceReasonMissing) {
		t.Fatal("a second add of the same path must not count again")
	}
	if !skips.add("/b", resticops.SourceReasonInUse) {
		t.Fatal("second path must be new")
	}
	if got := skips.count(); got != 2 {
		t.Fatalf("count = %d, want 2", got)
	}
	if got := skips.reasonFor("/a"); got != resticops.SourceReasonPermission {
		t.Fatalf("reason = %q, want the first reason kept", got)
	}
	if got := len(skips.list()); got != 2 {
		t.Fatalf("list = %d entries, want 2", got)
	}
}

// assertFileContent fails when the file does not hold exactly want.
func assertFileContent(t *testing.T, path, want string) {
	t.Helper()
	content, err := os.ReadFile(path)
	if err != nil {
		t.Fatalf("read %s: %v", path, err)
	}
	if string(content) != want {
		t.Fatalf("%s = %q, want %q", path, content, want)
	}
}

// assertNoFailedBisyncListings fails when a bisync listing was renamed to
// ".lst-err" (rclone does that when it aborts) or went missing: the next run
// would then have to start over with a full resync.
func assertNoFailedBisyncListings(t *testing.T, workdir string) {
	t.Helper()
	entries, err := os.ReadDir(workdir)
	if err != nil {
		t.Fatalf("read bisync workdir: %v", err)
	}
	listings := 0
	for _, entry := range entries {
		name := entry.Name()
		if strings.HasSuffix(name, ".lst-err") {
			t.Fatalf("bisync listing %s was marked failed; the next run needs a resync", name)
		}
		if strings.HasSuffix(name, ".path1.lst") || strings.HasSuffix(name, ".path2.lst") {
			listings++
		}
	}
	if listings != 2 {
		names := make([]string, 0, len(entries))
		for _, entry := range entries {
			names = append(names, entry.Name())
		}
		t.Fatalf("bisync listings = %d, want 2 (workdir holds %v)", listings, names)
	}
}
