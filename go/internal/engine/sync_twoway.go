//go:build !js

package engine

// What a two-way run may start from.
//
// bisync compares both sides with the listings the last run left. Those
// listings only hold for the folders and the mode they were made with, so the
// state folder of a pair also records its setup. A run without usable listings
// stops with NEEDS_RESYNC, and the person picks which side wins; a first run
// that was cut off goes on with the side they already picked.

import (
	"bufio"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"time"

	"github.com/rclone/rclone/cmd/bisync/bilib"
	"github.com/rclone/rclone/fs"
	fsconfig "github.com/rclone/rclone/fs/config"
)

const syncCodeNeedsResync = "NEEDS_RESYNC"

// syncSetup is the setup the state folder of a pair belongs to.
type syncSetup struct {
	ID string `json:"id"` // mode and folders of the last run
	// Resync is the side picked for a first two-way run that has not finished.
	Resync string `json:"resync,omitempty"`
}

func syncSetupFile(stateDir string) string { return filepath.Join(stateDir, "setup.json") }

// loadSyncSetup returns nil for a pair whose state folder names no setup: one
// that never ran, or that last ran before the setup was recorded.
func loadSyncSetup(stateDir string) *syncSetup {
	if strings.TrimSpace(stateDir) == "" {
		return nil
	}
	raw, err := os.ReadFile(syncSetupFile(stateDir))
	if err != nil {
		return nil
	}
	var setup syncSetup
	if json.Unmarshal(raw, &setup) != nil || setup.ID == "" {
		return nil
	}
	return &setup
}

func saveSyncSetup(stateDir string, setup syncSetup) error {
	if strings.TrimSpace(stateDir) == "" {
		return nil
	}
	return writeSyncStateFile(syncSetupFile(stateDir), setup)
}

// writeSyncStateFile replaces a state file as a whole, so a crash leaves the
// old one or the new one, never half of it.
func writeSyncStateFile(path string, value any) error {
	raw, err := json.Marshal(value)
	if err != nil {
		return err
	}
	if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
		return err
	}
	tmp := path + ".tmp-" + newSyncReviewID()
	if err := os.WriteFile(tmp, raw, 0o600); err != nil {
		return err
	}
	if err := os.Rename(tmp, path); err != nil {
		_ = os.Remove(tmp)
		return err
	}
	return nil
}

// beginSyncSetup records the setup before the run changes anything. Listings of
// another setup are dropped, and a first two-way run is marked as unfinished
// until it succeeds.
func beginSyncSetup(ctx context.Context, req *syncStartRequest, plans []syncPairPlan) error {
	old, setup := loadSyncSetup(req.StateDir), syncSetup{ID: syncSetupID(req)}
	if req.Mode == syncModeTwoWay {
		setup.Resync = plans[0].firstRun
		if old != nil && old.ID != setup.ID {
			dropBisyncListings(bisyncListingBase(ctx, &plans[0], req.Workdir))
		}
	}
	return saveSyncSetup(req.StateDir, setup)
}

// syncSetupID names the mode and the folders of a request. An encrypted
// destination keeps its remote name when the folder behind it changes, so the
// folder it wraps is part of the name.
func syncSetupID(req *syncStartRequest) string {
	parts := []string{req.Mode, strconv.FormatBool(req.IncludeSourceFolder)}
	add := func(endpoint syncEndpoint) {
		behind, _ := fsconfig.FileGetValue(endpoint.Remote, "remote")
		name, folder, found := strings.Cut(behind, ":")
		if found {
			behind = name + ":" + strings.Trim(normalizeSyncPath(folder), "/")
		}
		parts = append(parts, syncSideKey(endpoint.Remote, endpoint.Path), behind)
	}
	for _, endpoint := range req.Sources {
		add(endpoint)
	}
	parts = append(parts, "->")
	for _, endpoint := range req.Destinations {
		add(endpoint)
	}
	sum := sha256.Sum256([]byte(strings.Join(parts, "\n")))
	return hex.EncodeToString(sum[:])
}

// twoWayStart decides how a two-way run starts: "" compares with the listings
// of the last run, any other value is a first run that only copies, with that
// side winning where both have a file. empty is true when both sides are.
func twoWayStart(req *syncStartRequest, setup *syncSetup, setupID string, guard map[string]int64, plan *syncPairPlan, base string, empty bool) (string, error) {
	if req.Resync {
		mode := strings.ToLower(strings.TrimSpace(req.ResyncMode))
		if mode == "" || mode == "none" {
			mode = "newer"
		}
		return mode, nil
	}
	changed := setup != nil && setup.ID != setupID
	if setup != nil && !changed && setup.Resync != "" {
		return setup.Resync, nil
	}
	if empty {
		return "", nil
	}
	if changed {
		return "", newSyncError(syncCodeNeedsResync,
			"the folders or the mode of this pair have changed; choose which side wins")
	}
	// Two sides that were both empty after the last run have nothing to
	// compare with and nothing to lose: whatever is there now is new.
	srcCount, known := guard[syncSideKey(plan.source.Remote, plan.source.Path)]
	if known && srcCount == 0 && guard[syncSideKey(plan.destRemote, plan.destPath)] == 0 {
		return "newer", nil
	}
	if bisyncListingsExist(base, "") || (req.Recover && bisyncListingsExist(base, "-old")) {
		return "", nil
	}
	return "", newSyncError(syncCodeNeedsResync,
		"this pair has not finished a first two-way run; choose which side wins")
}

func bisyncListingsExist(base, version string) bool {
	if base == "" {
		return false
	}
	for _, suffix := range bisyncListingSuffixes {
		if _, err := os.Stat(base + suffix + version); err != nil {
			return false
		}
	}
	return true
}

// dropBisyncListings removes every listing of a pair, rclone's older copies
// included, once they describe nothing that is still there.
func dropBisyncListings(base string) {
	if base == "" {
		return
	}
	for _, suffix := range bisyncListingSuffixes {
		for _, version := range []string{"", "-old", "-err", "-new"} {
			_ = os.Remove(base + suffix + version)
		}
	}
}

// waitForBisyncLock waits for the end of a lock that a killed run left behind;
// rclone would fail the run instead. A lock that is renewed meanwhile belongs
// to a run that is still going.
func waitForBisyncLock(ctx context.Context, base string, maxLock time.Duration) error {
	if base == "" {
		return nil
	}
	path := base + ".lck"
	giveUp := time.Now().Add(maxLock + 5*time.Second)
	for {
		info, err := os.Stat(path)
		if err != nil {
			return nil
		}
		var lock struct{ TimeExpires time.Time }
		if raw, err := os.ReadFile(path); err == nil {
			_ = json.Unmarshal(raw, &lock)
		}
		// A run killed while it wrote the lock leaves no end in it, and rclone
		// would keep such a lock for ever.
		expires, broken := lock.TimeExpires, lock.TimeExpires.IsZero()
		if broken {
			expires = info.ModTime().Add(maxLock)
		}
		wait := time.Until(expires)
		if wait <= 0 {
			// rclone takes an ended lock as a sign of half-written listings and
			// goes back to the ones before. Without older ones no run has
			// started to rewrite them yet, so they still hold.
			if !bisyncListingsExist(base, "-old") {
				return os.Remove(path)
			}
			if broken {
				return os.WriteFile(path, []byte(`{"TimeExpires":"2000-01-01T00:00:00Z"}`), 0o600)
			}
			return nil
		}
		if time.Now().Add(wait).After(giveUp) {
			return newSyncError(syncCodeRunExists, "another sync of these folders is still running")
		}
		select {
		case <-ctx.Done():
			return ctx.Err()
		case <-time.After(wait + 10*time.Millisecond):
		}
	}
}

// bisyncNameMax is the longest listing name used as it is. rclone joins both
// paths into one file name and adds suffixes of up to 40 bytes; file systems
// stop at 255.
const bisyncNameMax = 200

// shortenBisyncNames gives both sides short stand-in roots when their real
// ones make a listing name no file system takes. Shorter names stay as they
// are, so a pair keeps the listings it has.
func shortenBisyncNames(source, destination *syncPlanFs) {
	name := bilib.SessionName(source, destination)
	if len(name) <= bisyncNameMax {
		return
	}
	sum := sha256.Sum256([]byte(name))
	short := hex.EncodeToString(sum[:16])
	source.root, destination.root = short+"/1", short+"/2"
}

// errSyncBulkChange is rclone's own stop before a run that deletes many files
// or finds every file changed. Nothing has been changed at that point.
var errSyncBulkChange = errors.New("too many files changed at once")

func isBisyncBulkStop(err error) bool {
	return err != nil && (err.Error() == "too many deletes" || err.Error() == "all files were changed")
}

// syncSmallFolder is the file count from which a share of the files can stop a
// two-way run. Below it one ordinary edit or delete is already a large share.
const syncSmallFolder = 10

// What a review that is not about an empty side is about.
const (
	syncReviewReasonDeleted = "many_deleted"
	syncReviewReasonChanged = "all_changed"
)

type bisyncListingEntry struct {
	size    int64
	modTime int64
}

var bisyncListingLine = regexp.MustCompile(`^- +(-?\d+) \S+ \S+ (\S+) (".+")$`)

// readBisyncListing reads the files of one rclone listing.
func readBisyncListing(path string) (map[string]bisyncListingEntry, error) {
	file, err := os.Open(path)
	if err != nil {
		return nil, err
	}
	defer file.Close()
	entries := map[string]bisyncListingEntry{}
	reader := bufio.NewReader(file)
	for {
		line, err := reader.ReadString('\n')
		if match := bisyncListingLine.FindStringSubmatch(strings.TrimSuffix(line, "\n")); match != nil {
			name, nameErr := strconv.Unquote(match[3])
			at, timeErr := time.Parse(syncBisyncTimeFormat, match[2])
			size, sizeErr := strconv.ParseInt(match[1], 10, 64)
			if nameErr == nil && timeErr == nil && sizeErr == nil {
				entries[name] = bisyncListingEntry{size: size, modTime: at.UnixNano()}
			}
		}
		if err != nil {
			break // a listing ends with its last full line
		}
	}
	return entries, nil
}

// bulkChangeTrip judges a stopped bulk change by the listings of the stopped
// attempt, so the review shows what rclone saw. It returns the files the run
// would delete or, when every file of a side changed, the ones it would copy;
// nil lets the run through, because the folder is small or because rclone
// counted folders and files that are gone on both sides.
func bulkChangeTrip(ctx context.Context, req *syncStartRequest, plan *syncPairPlan, base string) (*syncEmptySideTrip, error) {
	dry := ""
	if req.DryRun {
		dry = "-dry"
	}
	var before, now [2]map[string]bisyncListingEntry
	var err error
	for i, suffix := range bisyncListingSuffixes {
		if before[i], err = readBisyncListing(base + suffix + dry); err != nil {
			return nil, err
		}
		if now[i], err = readBisyncListing(base + suffix + dry + "-new"); err != nil {
			return nil, err
		}
	}
	if max(len(before[0]), len(before[1])) < syncSmallFolder {
		return nil, nil
	}

	window := fs.GetModifyWindow(ctx, plan.srcFs, plan.dstFs)
	same := func(side int, rel string) bool {
		was, had := before[side][rel]
		is, has := now[side][rel]
		return had && has && was.size == is.size && syncModTimeUnchanged(was.modTime, is.modTime, window)
	}
	names := [2]string{syncSideName(plan.source.Path), syncSideName(plan.destPath)}
	paths := [2]string{plan.source.Path, plan.destPath}
	deletes := map[string]bisyncListingEntry{}
	changes := map[string]bisyncListingEntry{}
	var deleteTrip, changeTrip *syncEmptySideTrip
	for i, side := range []string{syncSideSource, syncSideDestination} {
		other, gone, unchanged := 1-i, 0, 0
		for rel := range before[i] {
			if _, still := now[i][rel]; !still {
				gone++
				// A file the other side has changed since is copied back.
				if same(other, rel) {
					deletes[rel] = now[other][rel]
				}
			} else if same(i, rel) {
				unchanged++
			}
		}
		if int64(gone)*100 > req.MaxDelete*int64(len(before[i])) && deleteTrip == nil {
			deleteTrip = &syncEmptySideTrip{
				side: side, path: paths[i], kind: syncReviewKindDelete, reason: syncReviewReasonDeleted,
				message: fmt.Sprintf("%d of %d files were deleted from %q; nothing was changed", gone, len(before[i]), names[i]),
			}
		}
		if unchanged == 0 && gone < len(before[i]) {
			for rel, entry := range now[i] {
				if _, had := before[i][rel]; had {
					changes[rel] = entry
				}
			}
			if changeTrip == nil {
				changeTrip = &syncEmptySideTrip{
					side: side, path: paths[i], kind: syncReviewKindCopy, reason: syncReviewReasonChanged,
					message: fmt.Sprintf("every file in %q has changed; nothing was copied", names[i]),
				}
			}
		}
	}
	trip, files := deleteTrip, deletes
	if trip == nil || len(files) == 0 {
		trip, files = changeTrip, changes
	}
	if trip == nil {
		return nil, nil
	}
	trip.files, trip.mtimes = map[string]int64{}, map[string]int64{}
	for rel, entry := range files {
		trip.files[rel], trip.mtimes[rel] = entry.size, entry.modTime
	}
	return trip, nil
}

// passBulkChange lets one run through rclone's bulk-change stop: nothing to
// review, --allow-empty-side, or a confirmed review that names every file the
// run would delete. Everything else stops with a new review.
func passBulkChange(ctx context.Context, req *syncStartRequest, reporter syncReporter, plan *syncPairPlan, base string) error {
	trip, err := bulkChangeTrip(ctx, req, plan, base)
	if err != nil {
		return newSyncError(syncCodeSyncError, "read what changed: %v", err)
	}
	if trip == nil || req.AllowEmptySide {
		return nil
	}
	if strings.TrimSpace(req.ConfirmReviewID) != "" {
		state, err := applySyncConfirm(req, *trip, plan.excluded, fs.GetModifyWindow(ctx, plan.srcFs, plan.dstFs))
		if err != nil {
			return err
		}
		if len(state.kept) == 0 {
			return nil
		}
		// More was deleted since the person looked: show the longer list.
	}
	return stopEmptySideReview(req, reporter, *trip)
}
