//go:build !js

package engine

import (
	"context"
	"encoding/json"
	"os"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/debuglog"
	"github.com/SyncterOrg/Syncter/go/internal/drive"
	"github.com/SyncterOrg/Syncter/go/internal/locations"
	"github.com/SyncterOrg/Syncter/go/internal/store"
)

// listStartPair starts the merged listing of a sync pair: both sides at one
// folder, one entry per name, with each entry's status.
func listStartPair(id locations.ID, recursive, refresh bool) string {
	if recursive {
		return encodeResponse(false, nil, "recursive listing is not offered for sync pairs", "INVALID_INPUT")
	}
	if _, err := pairSideResolved(sideRaw(id, "a")); err != nil {
		return pairFailure(err)
	}
	if _, err := pairSideResolved(sideRaw(id, "b")); err != nil {
		return pairFailure(err)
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

// pairFailure reports a pair error with its code. Errors from the drive
// lookup carry their own codes.
func pairFailure(err error) string {
	if de, ok := err.(*drive.Error); ok {
		return encodeResponse(false, nil, de.Message, de.Code)
	}
	return locationsFailure(err)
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
		listA, err := collectFolder(ctx, a, id.Rel)
		if err != nil {
			return err
		}
		listB, err := collectFolder(ctx, b, id.Rel)
		if err != nil {
			return err
		}
		conflicts, refused, running, err := pairRunState(id.Head)
		if err != nil {
			return &locations.Error{Code: "STORE_ERROR", Message: "the database could not be read"}
		}
		for _, it := range locations.MergePair(listA, listB, conflicts, refused, running) {
			emit(it)
		}
		return nil
	}
}

// collectFolder lists one folder of a side without caching it.
func collectFolder(ctx context.Context, side locations.Resolved, rel string) ([]locations.Item, error) {
	side.ID = side.ID.WithRel(rel)
	var items []locations.Item
	err := locations.ListFolder(side, false)(ctx, func(it locations.Item) { items = append(items, it) })
	if locations.IsNotFound(err) {
		return nil, nil
	}
	return items, err
}

// pairRunState returns the unresolved conflict paths of a pair, the files the
// storage refused in its newest finished run (path to error class), and whether
// a run of it is going on now.
func pairRunState(pairID string) (map[string]bool, map[string]string, bool, error) {
	st, err := openDriveStore()
	if err != nil {
		return nil, nil, false, err
	}
	defer st.Close()
	conflicts, err := st.SyncConflicts(pairID)
	if err != nil {
		return nil, nil, false, err
	}
	open := map[string]bool{}
	for _, c := range conflicts {
		if c.Resolution == "" || c.Resolution == "unresolved" {
			open[c.Path] = true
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

// pinView is what a listing needs to know about one pin.
type pinView struct {
	rel    string
	folder bool
	cache  string
}

// pinsOfConnection lists the pins whose path is on the connection token.
func pinsOfConnection(token string) []pinView {
	st, err := openDriveStore()
	if err != nil {
		return nil
	}
	defer st.Close()
	pins, err := st.Pins()
	if err != nil {
		return nil
	}
	var out []pinView
	for _, p := range pins {
		id, err := locations.Parse(p.Location)
		if err != nil || id.Head != token {
			continue
		}
		out = append(out, pinView{rel: id.Rel, folder: p.Kind == pinKindFolder, cache: p.CachePath})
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
				local, ok := locations.PinLocalPath(p.cache, p.rel, p.folder, it.Path)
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
func indexPlace(r locations.Resolved) string {
	switch r.ID.Kind {
	case locations.KindConn:
		return "conn:" + r.ID.Head
	case locations.KindSnap:
		return "snap:" + r.ID.Head
	}
	return ""
}

// withNameIndex stores the names a non-recursive listing returns, when the
// folder's place has the name index on. The folder's direct entries are
// replaced; a listing that fails leaves the index as it was.
func withNameIndex(r locations.Resolved, recursive bool, produce locations.Producer) locations.Producer {
	place := indexPlace(r)
	if recursive || place == "" {
		return produce
	}
	return func(ctx context.Context, emit func(locations.Item)) error {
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
