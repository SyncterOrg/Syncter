//go:build !js

package engine

// Unreadable single files are skipped and listed instead of failing a folder
// sync. Two mechanisms cover the two moments a source file can
// be unreadable:
//
//  1. preflight: the source walk opens every file that passes the rules, so a
//     file with no permission or open in another app never reaches rclone. The
//     file is hidden by this run's filter on both sides, which is what keeps
//     mirror/move/two-way from deleting or marking it on the other side, and
//     what keeps bisync from touching its listings (a bisync that errors
//     renames the listings and forces the next run through a full resync).
//  2. after a failed attempt: the source is walked and probed again, so the
//     files that became unreadable, vanished or appeared while rclone was
//     running are skipped the same way, then the plan runs once more. rclone
//     only fails a run on such a file, so a retry that finds nothing new is a
//     real failure (network, quota, destination write) and keeps today's
//     behaviour. The retry bound (syncMaxSkipRetries) caps how often a plan
//     may be re-run.
//
// Remote sources are not probed: reading every object of a remote to test it
// would cost a request per file on every run. Their per-file errors keep
// failing the run, as today.

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"io"
	"os"
	"path/filepath"
	"strings"
	stdsync "sync"

	"github.com/SyncterOrg/Syncter/go/internal/resticops"
	"github.com/rclone/rclone/cmd/bisync/bilib"
)

// syncSkippedCap bounds the reported skipped list of one run; skipped_count
// stays exact. Backups cap at resticops.MaxReportedSkippedFiles (500); folder
// sync reports at most 200 paths, like its ignore-problem list.
const syncSkippedCap = 200

// syncMaxSkipRetries bounds how often one plan is re-run after a source file
// could not be read. Every retry hides at least one more path of that attempt,
// and files keep appearing during a long run, so the bound is what stops a
// tree that never stops producing unreadable files.
const syncMaxSkipRetries = 5

// syncSkippedFile is one source file the run could not read. Abs is reported
// the way a backup reports a skipped path; Rel is the path relative to the
// source root, which is what the rclone filter needs.
type syncSkippedFile struct {
	Abs    string
	Rel    string
	Reason string
}

// syncSkipList collects the skipped files of one run: one entry per path, an
// exact count and a capped report. Safe for concurrent use.
type syncSkipList struct {
	mu    stdsync.Mutex
	seen  map[string]string
	order []resticops.SourceIssue
}

func newSyncSkipList() *syncSkipList {
	return &syncSkipList{seen: map[string]string{}}
}

// add records path with reason and reports whether it was new. The first
// reason for a path wins.
func (s *syncSkipList) add(path, reason string) bool {
	path = strings.TrimSpace(path)
	if s == nil || path == "" || reason == "" {
		return false
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	if _, ok := s.seen[path]; ok {
		return false
	}
	s.seen[path] = reason
	if len(s.order) < syncSkippedCap {
		s.order = append(s.order, resticops.SourceIssue{Path: path, Reason: reason})
	}
	return true
}

// reasonFor returns the reason path was skipped with, or "" when it was not.
func (s *syncSkipList) reasonFor(path string) string {
	if s == nil {
		return ""
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.seen[path]
}

// count is the exact number of skipped paths, including the ones past the
// reported-list cap.
func (s *syncSkipList) count() int {
	if s == nil {
		return 0
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	return len(s.seen)
}

// list is the reported entries, capped at syncSkippedCap.
func (s *syncSkipList) list() []resticops.SourceIssue {
	if s == nil {
		return nil
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	return append([]resticops.SourceIssue(nil), s.order...)
}

// probeLocalSyncFile opens a local source file once. It returns the reason
// backups use for a file that cannot be read, or "" when the file is readable
// or the failure is not a per-file read problem: disk, quota and network
// errors keep failing the run, as they do today.
func probeLocalSyncFile(abs string) string {
	file, err := os.Open(abs)
	if err == nil {
		_ = file.Close()
		return ""
	}
	return syncSkipReason(err)
}

// syncSkipReason maps a source read error to the reason words backups use
// (permission, in_use, missing). Anything else is not a per-file skip.
func syncSkipReason(err error) string {
	if err == nil {
		return ""
	}
	switch reason := resticops.ClassifySourceError(err); reason {
	case resticops.SourceReasonPermission, resticops.SourceReasonInUse,
		resticops.SourceReasonMissing:
		return reason
	default:
		return ""
	}
}

// reprobeLocalSyncSource probes the local source again after a failed attempt
// and returns the files that became unreadable or vanished while rclone was
// running. It walks the tree afresh, so a file created after preflight (one
// the plan never listed) is probed too: a single unreadable file is skipped
// whenever it appeared. The preflight list decides what
// vanished, because a walk can only see what is still there. Files the plan
// already hides are left out: they are skipped already.
func reprobeLocalSyncSource(ctx context.Context, plan *syncPairPlan) []syncSkippedFile {
	if plan == nil || plan.srcAbs == "" {
		return nil
	}
	var found []syncSkippedFile
	foundSet := map[string]bool{}
	add := func(abs, rel, reason string) {
		if foundSet[rel] {
			return
		}
		foundSet[rel] = true
		found = append(found, syncSkippedFile{Abs: abs, Rel: rel, Reason: reason})
	}
	hidden := func(rel string) bool {
		return plan.excluded != nil && plan.excluded.matches(rel)
	}

	probed := make(map[string]bool, len(plan.srcRels))
	for _, rel := range plan.srcRels {
		if ctx.Err() != nil {
			break
		}
		probed[rel] = true
		if hidden(rel) {
			continue
		}
		abs := filepath.Join(plan.srcAbs, filepath.FromSlash(rel))
		info, err := os.Lstat(abs)
		if err != nil {
			// Only a vanished file becomes a skip. Any other stat failure
			// means the run cannot read that part of the source at all, which
			// stops the sync instead of skipping files one by one (a source that cannot be read changes nothing).
			if os.IsNotExist(err) {
				add(abs, rel, resticops.SourceReasonMissing)
			}
			continue
		}
		if !info.Mode().IsRegular() {
			continue
		}
		if reason := probeLocalSyncFile(abs); reason != "" {
			add(abs, rel, reason)
		}
	}

	// The fresh walk covers the files that appeared after preflight. It uses
	// the pair's rules and filters, so it probes exactly the files the run
	// would transfer, and it stops at nothing: a directory it cannot list is
	// not a single-file read problem and leaves the run failing as it does
	// today.
	res, walkErr := prewalkLocalSyncTree(ctx, plan.srcAbs, plan.matchers, plan.baseFilter, false, false,
		func(abs, rel string) string {
			if probed[rel] || hidden(rel) {
				return ""
			}
			return probeLocalSyncFile(abs)
		})
	if walkErr == nil {
		for _, file := range res.skipped {
			add(file.Abs, file.Rel, file.Reason)
		}
	}
	return found
}

// bisyncListingSuffixes are the two listing files of one pair, in the order
// restoreBisyncListings checks them.
var bisyncListingSuffixes = []string{".path1.lst", ".path2.lst"}

// bisyncListingBase is the listing file prefix rclone itself computes for a
// pair; "" when this plan cannot have listings (no workdir, no filesystems).
func bisyncListingBase(ctx context.Context, plan *syncPairPlan, workdir string) string {
	if plan == nil || strings.TrimSpace(workdir) == "" || plan.srcFs == nil || plan.dstFs == nil {
		return ""
	}
	return bilib.BasePath(ctx, workdir, plan.srcFs, plan.dstFs)
}

// bisyncListingSnapshot holds the sha256 of every listing file before an
// attempt, "" when the file did not exist. restoreBisyncListings only puts a
// listing back when it still hashes to this value.
type bisyncListingSnapshot map[string]string

// snapshotBisyncListings records the listings a two-way attempt starts from.
// It is what lets the restore after a failure prove that rclone's "-err" file
// is the pre-attempt baseline and not a listing the attempt had already
// rewritten while it was updating them.
func snapshotBisyncListings(ctx context.Context, plan *syncPairPlan, workdir string) bisyncListingSnapshot {
	snap := bisyncListingSnapshot{}
	base := bisyncListingBase(ctx, plan, workdir)
	if base == "" {
		return snap
	}
	for _, suffix := range bisyncListingSuffixes {
		snap[suffix] = hashSyncListingFile(base + suffix)
	}
	return snap
}

// hashSyncListingFile is the sha256 of a listing file, or "" when it cannot
// be read. A listing that cannot be read never matches a snapshot, so the
// restore refuses it.
func hashSyncListingFile(path string) string {
	file, err := os.Open(path)
	if err != nil {
		return ""
	}
	defer file.Close()
	sum := sha256.New()
	if _, err := io.Copy(sum, file); err != nil {
		return ""
	}
	return hex.EncodeToString(sum.Sum(nil))
}

// restoreBisyncListings puts back the listings a failed bisync renamed to
// "<listing>-err". rclone renames them to lock the pair out of further runs,
// which would force the user into a full resync because one file could not be
// read (rclone v1.72.1 cmd/bisync/operations.go:203).
//
// The rename only proves the files were renamed, not what they hold. rclone
// rewrites the listings in place while a run records its result
// (cmd/bisync/listing.go:718), so a failure in that phase leaves a rewritten
// or half-written listing behind, and a listing that failed to write is
// removed entirely (cmd/bisync/listing.go:292). The restore therefore puts a
// file back only when it still hashes to the snapshot taken before the
// attempt: that byte-identical file is the listing the attempt started from.
// A retry that compares against the pre-attempt baseline re-derives every
// change from the files on disk, so a file the failed attempt already copied
// is equal or gets copied again, a deletion it applied stays deleted on both
// sides, and a conflict it resolved stays resolved.
//
// Anything else keeps rclone's lock and answers NEEDS_RESYNC: the run stops
// instead of the next one deleting against a listing nobody can vouch for,
// and the user confirms the resync. cause is the failure that led here, so
// the message still says why the run stopped.
func restoreBisyncListings(ctx context.Context, plan *syncPairPlan, workdir string, snap bisyncListingSnapshot, cause error) error {
	base := bisyncListingBase(ctx, plan, workdir)
	if base == "" {
		return nil
	}
	for _, suffix := range bisyncListingSuffixes {
		current, failed := base+suffix, base+suffix+"-err"
		if _, err := os.Stat(current); err == nil {
			continue
		}
		if _, err := os.Stat(failed); err != nil {
			continue
		}
		if snap == nil || hashSyncListingFile(failed) != snap[suffix] {
			return newSyncError("NEEDS_RESYNC",
				"bisync needs a resync: the listings changed while the run was failing (%s): %v",
				filepath.Base(failed), cause)
		}
		_ = os.Rename(failed, current)
	}
	return nil
}

// syncAfterPreflightTest, when set by a test, runs after preflight and before
// the transfers start, so a test can make a source file unreadable in between.
var syncAfterPreflightTest func()

// syncAfterAttemptTest, when set by a test, runs after a failed attempt and
// before the re-probe, so a test can make another source file unreadable and
// drive the retry loop up to syncMaxSkipRetries.
var syncAfterAttemptTest func(attempt int)
