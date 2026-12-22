//go:build !js

package engine

// Empty-side review.
//
// When a mirror/move/two-way run finds one side empty, it does not fail at
// once: it re-plans the pair up to syncEmptySideTries times, waiting
// syncEmptySideWaitInterval before each re-check, so a drive that comes back
// is seen. Only then does the run stop with SOURCE_EMPTY and a review of the
// files it would delete or copy. The full list is saved under the pair's
// StateDir so a later confirm (request field confirmReviewId) runs once past
// the guard and deletes only files that were on the list and are still there.

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path"
	"path/filepath"
	"sort"
	"strings"
	stdsync "sync"
	"time"
)

const (
	syncReviewKindDelete = "delete"
	syncReviewKindCopy   = "copy"

	syncSideSource      = "source"
	syncSideDestination = "destination"
)

const (
	// syncEmptySideTries is how often the pair is re-planned after the first
	// check found an empty side, one wait apart.
	syncEmptySideTries = 3
	// syncEmptySideWaitInterval is the wait before each re-check: "1 minute apart".
	syncEmptySideWaitInterval = time.Minute
	// syncReviewFilesCap bounds the reported review list; Count and Bytes
	// stay exact, like the skipped and ignore-problem lists.
	syncReviewFilesCap = 200
)

// syncEmptySideWait is the wait between empty-side re-checks. It is a
// package-level seam so tests run in milliseconds, and it returns as soon as
// the run's context is cancelled (keeps Cancel available while
// waiting).
var syncEmptySideWait = func(ctx context.Context, d time.Duration) error {
	timer := time.NewTimer(d)
	defer timer.Stop()
	select {
	case <-ctx.Done():
		return ctx.Err()
	case <-timer.C:
		return nil
	}
}

// syncWaitingInfo is the poll data while the run waits before re-check k.
type syncWaitingInfo struct {
	Side        string `json:"side"`
	Path        string `json:"path"`
	Name        string `json:"name"`
	Try         int    `json:"try"`
	Tries       int    `json:"tries"`
	NextCheckAt string `json:"next_check_at"`
}

// syncReviewFile is one file of a review: its path relative to the root of
// the side the review is about, its size and the modified time the review
// recorded (ModTime is 0 when the side reported none).
type syncReviewFile struct {
	Path    string `json:"path"`
	Size    int64  `json:"size"`
	ModTime int64  `json:"mod_time"`
}

// syncReview is the preview: the files a run would delete or copy when a side
// is empty or changed as a whole. Files is the full list as saved; the poll caps
// it at syncReviewFilesCap through capped, Count and Bytes stay exact.
type syncReview struct {
	ID   string `json:"id"`
	Kind string `json:"kind"`
	Side string `json:"side"`
	// Reason is empty for an empty side, "many_deleted" when a large share of
	// Side's files is gone, "all_changed" when every file of it changed.
	Reason string           `json:"reason,omitempty"`
	Path   string           `json:"path"`
	Name   string           `json:"name"`
	Files  []syncReviewFile `json:"files"`
	Count  int              `json:"count"`
	Bytes  int64            `json:"bytes"`
}

// capped is the reported view: the first syncReviewFilesCap paths of the
// sorted list, with the exact count and bytes.
func (r *syncReview) capped() *syncReview {
	if r == nil {
		return nil
	}
	copied := *r
	if len(copied.Files) > syncReviewFilesCap {
		copied.Files = append([]syncReviewFile(nil), copied.Files[:syncReviewFilesCap]...)
	}
	return &copied
}

// syncEmptySideTrip describes one guard stop: which side is empty, what kind
// of review it makes, and the files on the side that still has them.
type syncEmptySideTrip struct {
	side    string
	path    string
	kind    string
	reason  string // "" for an empty side; see syncReview.Reason
	message string
	files   map[string]int64
	// mtimes carries each file's modified time in Unix nanoseconds from the
	// listing that produced files.
	mtimes map[string]int64
}

// name is the empty side's folder base name (the amber line
// names the folder).
func (t syncEmptySideTrip) name() string {
	return syncSideName(t.path)
}

func syncSideName(p string) string {
	cleaned := path.Clean(filepath.ToSlash(strings.TrimSpace(p)))
	base := path.Base(cleaned)
	if base == "." || base == "/" || base == "" {
		return ""
	}
	return base
}

// syncDestinationSidePath is the path a destination-side trip names: the
// destination endpoint, not the combined target. With includeSourceFolder the
// combined target ends in the source folder's base name, and the waiting line
// and review must name the empty side's own folder ("dst M",
// not "src A"). An empty endpoint keeps the combined path so the line still
// names something.
func syncDestinationSidePath(endpoint, combined string) string {
	cleaned := path.Clean(filepath.ToSlash(strings.TrimSpace(endpoint)))
	if cleaned == "." || cleaned == "/" {
		return combined
	}
	return cleaned
}

// syncEmptySideError is a SOURCE_EMPTY stop carrying the trip, so the run
// loop can wait, re-check and build the review from the same data.
type syncEmptySideError struct {
	*syncManagerError
	trip syncEmptySideTrip
}

func (e *syncEmptySideError) Unwrap() error { return e.syncManagerError }

// newSyncEmptySideError builds the stop error with the message the app
// already maps ("source folder is empty; nothing was changed").
func newSyncEmptySideError(trip syncEmptySideTrip) *syncEmptySideError {
	return &syncEmptySideError{
		syncManagerError: newSyncError(syncCodeSourceEmpty, "%s", trip.message),
		trip:             trip,
	}
}

func newSyncReview(trip syncEmptySideTrip) *syncReview {
	review := &syncReview{
		ID:     newSyncReviewID(),
		Kind:   trip.kind,
		Side:   trip.side,
		Reason: trip.reason,
		Path:   trip.path,
		Name:   syncSideName(trip.path),
		Files:  make([]syncReviewFile, 0, len(trip.files)),
	}
	for rel, size := range trip.files {
		review.Files = append(review.Files, syncReviewFile{Path: rel, Size: size, ModTime: trip.mtimes[rel]})
		review.Count++
		review.Bytes += size
	}
	sort.Slice(review.Files, func(i, j int) bool {
		return review.Files[i].Path < review.Files[j].Path
	})
	return review
}

func newSyncReviewID() string {
	buf := make([]byte, 8)
	if _, err := rand.Read(buf); err != nil {
		return time.Now().UTC().Format("20060102T150405.000000000")
	}
	return hex.EncodeToString(buf)
}

func syncReviewPath(stateDir string) string {
	return filepath.Join(stateDir, "review.json")
}

// loadSyncReviewFile reads the review a previous stop saved for this pair's
// state dir; nil when there is none (never saved, other pair, unreadable).
func loadSyncReviewFile(stateDir string) *syncReview {
	dir := strings.TrimSpace(stateDir)
	if dir == "" {
		return nil
	}
	raw, err := os.ReadFile(syncReviewPath(dir))
	if err != nil {
		return nil
	}
	var review syncReview
	if err := json.Unmarshal(raw, &review); err != nil || review.ID == "" {
		return nil
	}
	return &review
}

// saveSyncReviewFile writes the full list atomically at 0600, so a confirm
// after an app restart finds a whole file or none.
func saveSyncReviewFile(stateDir string, review *syncReview) error {
	dir := strings.TrimSpace(stateDir)
	if dir == "" || review == nil {
		return nil
	}
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return err
	}
	raw, err := json.Marshal(review)
	if err != nil {
		return err
	}
	tmp := syncReviewPath(dir) + ".tmp"
	if err := os.WriteFile(tmp, raw, 0o600); err != nil {
		return err
	}
	return os.Rename(tmp, syncReviewPath(dir))
}

// syncReviewClaims serialises claiming a saved review inside this process,
// so one confirm cannot read the file while another confirm of the same pair
// replaces it.
var syncReviewClaims stdsync.Map // state dir -> *stdsync.Mutex

// claimSyncReviewFile removes the saved review its confirm is about to use.
// A confirm runs once: when the file is gone, or holds another review than
// the one this run validated, a second confirm of the same review claimed it
// first (the app and the CLI can confirm at the same time), so this fails
// and the caller deletes nothing.
func claimSyncReviewFile(stateDir, wantID string) error {
	dir := strings.TrimSpace(stateDir)
	if dir == "" {
		return errors.New("no saved review to confirm")
	}
	value, _ := syncReviewClaims.LoadOrStore(dir, &stdsync.Mutex{})
	mu := value.(*stdsync.Mutex)
	mu.Lock()
	defer mu.Unlock()
	path := syncReviewPath(dir)
	raw, err := os.ReadFile(path)
	if err != nil {
		if errors.Is(err, os.ErrNotExist) {
			return errors.New("the saved review was already used")
		}
		return fmt.Errorf("read saved review: %w", err)
	}
	var review syncReview
	if err := json.Unmarshal(raw, &review); err != nil || review.ID != wantID {
		return errors.New("the saved review was already used")
	}
	if err := os.Remove(path); err != nil {
		if errors.Is(err, os.ErrNotExist) {
			return errors.New("the saved review was already used")
		}
		return fmt.Errorf("remove saved review: %w", err)
	}
	return nil
}

// syncConfirmState carries a confirmed guard pass into the run: trip is the
// guard stop that was confirmed, kept the files the confirm did not list and
// that this run therefore leaves untouched.
type syncConfirmState struct {
	trip syncEmptySideTrip
	kept map[string]int64
	// keptMtimes carries the modified times of the kept files for the new
	// review the run stops with.
	keptMtimes map[string]int64
	// confirmedDelete marks a delete confirm: it passes the pair's maxDelete
	// guard for this run only (the check is skipped in preflight and rclone's
	// per-delete guard is off for this run).
	confirmedDelete bool
}

// syncModTimeUnchanged reports whether a listed file still has the modified
// time the review recorded. The comparison allows for the time precision of
// the side that holds the file (rclone Precision()), so an
// unchanged file on a coarse-time remote is not seen as changed. A missing
// time on either side, or a backend without modtimes, leaves the decision to
// the size check alone.
func syncModTimeUnchanged(saved, actual int64, precision time.Duration) bool {
	if saved <= 0 || actual <= 0 || precision <= 0 {
		return true
	}
	diff := saved - actual
	if diff < 0 {
		diff = -diff
	}
	return time.Duration(diff) <= precision
}

// applySyncConfirm validates confirmReviewId against the saved review and,
// for a delete review, hides every file the list does not carry: the run then
// deletes only listed files that are still there. A wrong or
// stale id fails before anything runs, so it deletes nothing. precision is
// the time precision of the side that holds the listed files.
func applySyncConfirm(req *syncStartRequest, trip syncEmptySideTrip, excluded *excludedSet, precision time.Duration) (*syncConfirmState, error) {
	saved := loadSyncReviewFile(req.StateDir)
	if saved == nil {
		return nil, newSyncError(syncCodeReviewMismatch,
			"review confirm %q: no saved review to confirm", req.ConfirmReviewID)
	}
	if saved.ID != strings.TrimSpace(req.ConfirmReviewID) {
		return nil, newSyncError(syncCodeReviewMismatch,
			"review confirm %q: saved review is %q", req.ConfirmReviewID, saved.ID)
	}
	if saved.Kind != trip.kind {
		return nil, newSyncError(syncCodeReviewMismatch,
			"review confirm %q: saved review is kind %q, this run is %q",
			req.ConfirmReviewID, saved.Kind, trip.kind)
	}
	state := &syncConfirmState{trip: trip}
	if trip.kind == syncReviewKindDelete {
		listed := make(map[string]syncReviewFile, len(saved.Files))
		for _, file := range saved.Files {
			listed[file.Path] = file
		}
		state.confirmedDelete = true
		state.kept = map[string]int64{}
		state.keptMtimes = map[string]int64{}
		for rel, size := range trip.files {
			if savedFile, ok := listed[rel]; ok && savedFile.Size == size &&
				syncModTimeUnchanged(savedFile.ModTime, trip.mtimes[rel], precision) {
				continue
			}
			// A file the list does not name, or one whose size or modified
			// time changed since the list was shown, is kept untouched on
			// both sides for this run, the way a skipped file is (never delete when unsure; the confirm-once and modified-time rules keep what
			// the user did not review). Deleting it would drop work two-way
			// would have copied to the other side instead. Mirror hides it
			// behind the run's filter; two-way deletes the listed files
			// itself and its bisync listings must keep seeing the kept
			// files, so it only records them here.
			state.kept[rel] = size
			state.keptMtimes[rel] = trip.mtimes[rel]
			if req.Mode != syncModeTwoWay {
				excluded.addFile(rel)
			}
		}
	}
	// The confirm runs once: claim the saved review before
	// anything is changed, so a second confirm of the same review finds it
	// gone and deletes nothing. A dry run changes nothing, so it keeps the
	// saved review for the real run.
	if !req.DryRun {
		if err := claimSyncReviewFile(req.StateDir, saved.ID); err != nil {
			return nil, newSyncError(syncCodeReviewMismatch,
				"review confirm %q: %v", req.ConfirmReviewID, err)
		}
	}
	return state, nil
}

// SyncLoadReview loads the saved empty-side review of a pair's state dir, so
// the app can show REVIEW for a stop it did not run itself. Input:
// {"stateDir": "..."}; data is the review with the file list capped at
// syncReviewFilesCap and the exact count and bytes.
func SyncLoadReview(inputJSON string) string {
	return syncFFIGuard(func() string {
		var req struct {
			StateDir string `json:"stateDir"`
		}
		if err := json.Unmarshal([]byte(inputJSON), &req); err != nil {
			return encodeResponse(false, nil, "invalid review request: "+err.Error(), syncCodeInvalidInput)
		}
		review := loadSyncReviewFile(req.StateDir)
		if review == nil {
			return encodeResponse(false, nil, "no saved review for this state dir", syncCodeReviewNotFound)
		}
		return encodeResponse(true, review.capped(), "", "")
	})
}
