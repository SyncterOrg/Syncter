//go:build !js

package engine

import (
	"context"
	"encoding/json"
	"fmt"
	"maps"
	"os"
	"slices"
	"sync"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/debuglog"
	"github.com/SyncterOrg/Syncter/go/internal/locations"
	"github.com/SyncterOrg/Syncter/go/internal/rclone"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	"github.com/rclone/rclone/fs"
	"golang.org/x/sync/errgroup"
)

// listStartPair starts the merged listing of a sync pair: both sides at one
// folder, one entry per name, with each entry's status.
func listStartPair(id locations.ID, recursive, refresh bool) string {
	if recursive {
		return encodeResponse(false, nil, "recursive listing is not offered for sync pairs", "INVALID_INPUT")
	}
	if _, err := pairSideResolved(sideRaw(id, "a")); err != nil {
		return locationsFailure(err)
	}
	if _, err := pairSideResolved(sideRaw(id, "b")); err != nil {
		return locationsFailure(err)
	}
	res, err := locations.Default.Start(locations.StartOptions{
		Key:     id.Format(),
		Cache:   true,
		Refresh: refresh,
	}, pairListing(id))
	if err != nil {
		return locationsFailure(err)
	}
	return encodeResponse(true, map[string]any{
		"listing_id": res.ListingID,
		"listed_at":  res.ListedAt.UTC().Format(time.RFC3339),
		"cached":     res.Cached,
	}, "", "")
}

// sideRaw is the Location ID of one side of a pair at the same folder as id.
func sideRaw(id locations.ID, side string) string {
	s := id
	s.Side = side
	return s.Format()
}

// pairListing merges the two sides of a pair at the folder id names. A side
// whose folder is not there yet is empty.
func pairListing(id locations.ID) locations.Producer {
	return func(ctx context.Context, emit func(locations.Item)) error {
		a, err := pairSideResolved(sideRaw(id, "a"))
		if err != nil {
			return err
		}
		b, err := pairSideResolved(sideRaw(id, "b"))
		if err != nil {
			return err
		}
		sideA, err := collectSide(ctx, a, id.Rel)
		if err != nil {
			return err
		}
		sideB, err := collectSide(ctx, b, id.Rel)
		if err != nil {
			return err
		}
		var paths []string
		for _, side := range []pairSide{sideA, sideB} {
			for _, it := range side.items {
				paths = append(paths, it.Path)
			}
		}
		conflicts, refused, running, err := pairRunState(id.Head, paths)
		if err != nil {
			return &locations.Error{Code: "STORE_ERROR", Message: "the database could not be read"}
		}
		window := slices.Max([]time.Duration{sideA.precision, sideB.precision, time.Second}) // the listings have whole seconds
		if window == fs.ModTimeNotSupported {
			window = locations.SizeOnly
		}
		// In parts, so that the first files of a large folder show at once.
		for names := range slices.Chunk(namesOf(sideA.items, sideB.items), exactTimesPart) {
			partA, partB := sideA.part(names), sideB.part(names)
			if window != locations.SizeOnly {
				sideA.exactTimes(ctx, partA, partB)
				sideB.exactTimes(ctx, partB, partA)
			}
			if err := ctx.Err(); err != nil {
				return err
			}
			for _, it := range locations.MergePairWithin(partA, partB, conflicts, refused, running, window) {
				emit(it)
			}
		}
		return nil
	}
}

// pairSide is one side of a pair at one folder. slowTimes is set for a storage
// that lists the time it stored a file; the file's own change time then costs
// one request for each file.
type pairSide struct {
	at        locations.Resolved
	items     map[string]locations.Item // by name
	precision time.Duration
	slowTimes bool
}

const (
	exactTimesPart     = 200 // the files whose status is worked out in one go
	exactTimesParallel = 16
	exactTimesKept     = 50_000
)

// collectSide lists one folder of a side without caching it.
func collectSide(ctx context.Context, at locations.Resolved, rel string) (pairSide, error) {
	at.ID = at.ID.WithRel(rel)
	side := pairSide{at: at, items: map[string]locations.Item{}}
	err := locations.ListFolder(at, false)(ctx, func(it locations.Item) { side.items[it.Name] = it })
	if locations.IsNotFound(err) {
		return side, nil
	}
	if err != nil {
		return side, err
	}
	f, err := rclone.NewRcloneFS(ctx, at.Remote, at.Path())
	if err != nil {
		return side, err
	}
	// The encrypted side does not say how its storage keeps the times.
	side.precision, side.slowTimes = f.Fs.Precision(), fs.UnWrapFs(f.Fs).Features().SlowModTime
	return side, nil
}

// namesOf returns the names on either side, sorted.
func namesOf(a, b map[string]locations.Item) []string {
	names := slices.Collect(maps.Keys(a))
	for name := range b {
		if _, both := a[name]; !both {
			names = append(names, name)
		}
	}
	slices.Sort(names)
	return names
}

// part returns the side's items with one of the names.
func (s pairSide) part(names []string) []locations.Item {
	var out []locations.Item
	for _, name := range names {
		if it, ok := s.items[name]; ok {
			out = append(out, it)
		}
	}
	return out
}

// fileTimes remembers the change times that cost a request. The key has the
// size and the time the storage gives in its listing, so a file that is
// written again is asked for again.
var (
	fileTimesMu sync.Mutex
	fileTimes   = map[string]string{}
)

// exactTimes gives the items of a side with slow times the change times that
// the files themselves have. Only a file with the same size on the other side
// can be in sync, so only those are asked for. A file whose time cannot be read
// gets none, and is then not shown as synced.
func (s pairSide) exactTimes(ctx context.Context, items, other []locations.Item) {
	if !s.slowTimes {
		return
	}
	sizes := map[string]int64{}
	for _, it := range other {
		if !it.IsFolder {
			sizes[it.Name] = it.Size
		}
	}
	var asked errgroup.Group
	asked.SetLimit(exactTimesParallel)
	for i := range items {
		it := &items[i]
		if size, ok := sizes[it.Name]; !ok || it.IsFolder || size != it.Size {
			continue
		}
		asked.Go(func() error {
			key := fmt.Sprintf("%s:%s\x00%d\x00%s", s.at.Remote, s.at.At(it.Path).Path(), it.Size, it.Modified)
			fileTimesMu.Lock()
			exact, ok := fileTimes[key]
			fileTimesMu.Unlock()
			if !ok {
				info, exists, err := locations.Stat(ctx, s.at.At(it.Path))
				if err == nil && exists {
					exact = info.Modified.UTC().Format(time.RFC3339)
					fileTimesMu.Lock()
					if len(fileTimes) >= exactTimesKept {
						clear(fileTimes)
					}
					fileTimes[key] = exact
					fileTimesMu.Unlock()
				}
			}
			it.Modified = exact
			return nil
		})
	}
	_ = asked.Wait() // no call returns an error
}

// pairRunState returns which of paths have an unresolved conflict, the files the
// storage refused in its newest finished run (path to error class), and whether
// a run of it is going on now.
func pairRunState(pairID string, paths []string) (map[string]bool, map[string]string, bool, error) {
	st, err := openDriveStore()
	if err != nil {
		return nil, nil, false, err
	}
	defer st.Close()
	conflicts, err := st.SyncConflicts(pairID)
	if err != nil {
		return nil, nil, false, err
	}
	pair, err := st.SyncPair(pairID)
	if err != nil {
		return nil, nil, false, err
	}
	// A conflict is stored once, with its newest copy; the file and its other
	// copies belong to it too.
	files := map[string]bool{}
	for _, c := range conflicts {
		if c.Resolution == "" || c.Resolution == "unresolved" {
			original, _ := SplitConflictCopy(c.Path, pair.ConflictSuffix)
			files[original] = true
		}
	}
	open := map[string]bool{}
	for _, path := range paths {
		if original, _ := SplitConflictCopy(path, pair.ConflictSuffix); files[original] {
			open[path] = true
		}
	}
	runs, err := st.SyncRuns(pairID, 5)
	if err != nil {
		return nil, nil, false, err
	}
	running := false
	for _, r := range runs {
		if r.Status == "running" {
			running = true
		}
	}
	return open, refusedFromRuns(runs), running, nil
}

// refusedFromRuns reads the refused files of the newest finished run that
// copied something. A dry run copies nothing, so it cannot clear a refusal; a
// later run that copies the file drops it from the list.
func refusedFromRuns(runs []store.SyncRun) map[string]string {
	for _, r := range runs {
		if r.Status == "running" || r.Status == "queued" || r.DryRun {
			continue
		}
		// The folder sync stores these fields per run; see foldersync.RefusedFile.
		var doc struct {
			Refused []struct {
				Path   string `json:"path"`
				Reason string `json:"reason"`
			} `json:"refused"`
		}
		_ = json.Unmarshal(r.Stats, &doc)
		out := map[string]string{}
		for _, f := range doc.Refused {
			out[f.Path] = f.Reason
		}
		return out
	}
	return nil
}

// pinView is a pin with the path of its item on the connection.
type pinView struct {
	store.Pin
	rel string
}

// pinsOfConnection lists the pins whose path is on the connection token.
func pinsOfConnection(token string) []pinView {
	st, err := openDriveStore()
	if err != nil {
		debuglog.Printf("[Files] kept items not read: %v", err)
		return nil
	}
	defer st.Close()
	pins, err := st.Pins()
	if err != nil {
		debuglog.Printf("[Files] kept items not read: %v", err)
		return nil
	}
	var out []pinView
	for _, p := range pins {
		id, err := locations.Parse(p.Location)
		if err != nil || id.Head != token {
			continue
		}
		out = append(out, pinView{Pin: p, rel: id.Rel})
	}
	return out
}

// withPinState marks the entries of a connection folder that are pinned, and
// whether their copy is on this device.
func withPinState(r locations.Resolved, produce locations.Producer) locations.Producer {
	return func(ctx context.Context, emit func(locations.Item)) error {
		pins := pinsOfConnection(r.ID.Head)
		if len(pins) == 0 {
			return produce(ctx, emit)
		}
		return produce(ctx, func(it locations.Item) {
			for _, p := range pins {
				local, ok := locations.PinLocalPath(p.CachePath, p.rel, p.Kind == pinKindFolder, it.Path)
				if !ok {
					continue
				}
				it.Pinned = true
				if _, err := os.Stat(local); err == nil {
					it.Present = true
				}
				break
			}
			emit(it)
		})
	}
}

// indexPlace is the name-index key of a connection or backup repository. Local
// folders have none: the OS search covers them.
func indexPlace(id locations.ID) string {
	switch id.Kind {
	case locations.KindConn, locations.KindSnap:
		return string(id.Kind) + ":" + id.Head
	}
	return ""
}

// withNameIndex stores the names a non-recursive listing of a connection
// returns, when the connection has the name index on. The folder's direct
// entries are replaced; a listing that fails leaves the index as it was. The
// index of a backup holds its newest snapshot, so opening another one changes
// nothing in it.
func withNameIndex(r locations.Resolved, recursive bool, produce locations.Producer) locations.Producer {
	place := indexPlace(r.ID)
	if recursive || place == "" {
		return produce
	}
	return func(ctx context.Context, emit func(locations.Item)) error {
		if r.ID.Kind == locations.KindSnap {
			indexNewerSnapshot(r)
			return produce(ctx, emit)
		}
		on, err := placeIndexed(place)
		if err != nil || !on {
			return produce(ctx, emit)
		}
		var items []locations.Item
		err = produce(ctx, func(it locations.Item) {
			items = append(items, it)
			emit(it)
		})
		if err != nil {
			return err
		}
		rows := make([]store.NameRow, 0, len(items))
		for _, it := range items {
			rows = append(rows, store.NameRow{Path: it.Path, Location: it.ID, Name: it.Name, IsFolder: it.IsFolder})
		}
		if err := replaceFolderIndex(place, r.ID.Rel, rows); err != nil {
			debuglog.Printf("[Files] name index not refreshed: %v", err)
		}
		return nil
	}
}

// placeIndexed reports whether a place has the name index on.
func placeIndexed(place string) (bool, error) {
	st, err := openDriveStore()
	if err != nil {
		return false, err
	}
	defer st.Close()
	return st.IndexPlaceOn(place)
}

// replaceFolderIndex swaps the direct entries of one folder in the index.
func replaceFolderIndex(place, folder string, rows []store.NameRow) error {
	st, err := openDriveStore()
	if err != nil {
		return err
	}
	defer st.Close()
	for i := range rows {
		rows[i].Place = place
	}
	return st.ReplaceIndexFolder(place, folder, rows)
}

// indexOutput is the JSON a search hit carries.
type indexOutput struct {
	ID       string `json:"id"`
	Name     string `json:"name"`
	Path     string `json:"path"`
	IsFolder bool   `json:"is_folder"`
	Place    string `json:"place"`
}
