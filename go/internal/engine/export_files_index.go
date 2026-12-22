//go:build !js

package engine

import (
	"context"
	"encoding/json"
	"slices"
	"strings"
	"sync"

	"github.com/SyncterOrg/Syncter/go/internal/crash"
	"github.com/SyncterOrg/Syncter/go/internal/debuglog"
	"github.com/SyncterOrg/Syncter/go/internal/locations"
	"github.com/SyncterOrg/Syncter/go/internal/opcancel"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	"github.com/restic/restic/pkg/client_adapter"
)

// indexKind is the opcancel kind of a name-index rebuild.
const indexKind = "files-index"

// indexPlaceID reads the place a name-index request names: a connection or a
// backup repository, as a whole. A backup is named without a snapshot. A local
// folder is refused; the OS search covers it.
func indexPlaceID(raw string) (locations.ID, error) {
	if strings.HasPrefix(raw, "snap:") && !strings.Contains(raw, "/") {
		raw += "/0" // Parse wants a snapshot; the index reads the newest one
	}
	id, err := locations.Parse(raw)
	if err != nil {
		return id, err
	}
	switch {
	case id.Kind == locations.KindLocal:
		return id, &locations.Error{Code: "INVALID_INPUT", Message: "local folders are left to the OS search"}
	case id.Kind == locations.KindPair:
		return id, &locations.Error{Code: "INVALID_INPUT", Message: "sync pairs are not indexed"}
	case id.Rel != "":
		return id, &locations.Error{Code: "INVALID_INPUT", Message: "the name index covers a whole connection or backup repository"}
	}
	return id, nil
}

// indexRequest is the input of the calls that build an index. RequestID names
// the build for FilesIndexCancel.
type indexRequest struct {
	ID        string `json:"id"`
	RequestID string `json:"request_id"`
}

// FilesIndexOn builds the name index of a connection or backup repository and
// turns it on. A build that fails or is cancelled leaves the index as it was.
func FilesIndexOn(inputJSON string) string {
	id, n, err := indexBuild(inputJSON, false)
	if err != nil {
		return locationsFailure(err)
	}
	return encodeResponse(true, map[string]any{"place": indexPlace(id), "indexed": true, "names": n}, "", "")
}

// FilesIndexRebuild builds the name index of a place again.
func FilesIndexRebuild(inputJSON string) string {
	_, n, err := indexBuild(inputJSON, true)
	if err != nil {
		return locationsFailure(err)
	}
	return encodeResponse(true, map[string]any{"indexed": n}, "", "")
}

// indexBuild reads a request and builds the index of its place. mustBeOn
// refuses a place whose index is off.
func indexBuild(inputJSON string, mustBeOn bool) (locations.ID, int, error) {
	var req indexRequest
	if err := json.Unmarshal([]byte(inputJSON), &req); err != nil {
		return locations.ID{}, 0, &locations.Error{Code: "INVALID_INPUT", Message: "invalid JSON"}
	}
	id, err := indexPlaceID(req.ID)
	if err != nil {
		return id, 0, err
	}
	if mustBeOn {
		on, err := placeIndexed(indexPlace(id))
		if err != nil {
			return id, 0, &locations.Error{Code: "STORE_ERROR", Message: "the database could not be read"}
		}
		if !on {
			return id, 0, &locations.Error{Code: "INDEX_OFF", Message: "turn the name index on first"}
		}
	}
	r, err := resolveLocation(id.Format())
	if err != nil {
		return id, 0, err
	}
	n, err := buildIndex(r, req.RequestID)
	return id, n, err
}

// FilesIndexOff turns the name index off and removes the place's names. It
// also works for a connection that is gone.
func FilesIndexOff(inputJSON string) string {
	var req indexRequest
	if err := json.Unmarshal([]byte(inputJSON), &req); err != nil {
		return encodeResponse(false, nil, "invalid JSON: "+err.Error(), "INVALID_INPUT")
	}
	id, err := indexPlaceID(req.ID)
	if err != nil {
		return locationsFailure(err)
	}
	st, err := openDriveStore()
	if err != nil {
		return encodeResponse(false, nil, "the database could not be opened", "STORE_ERROR")
	}
	defer st.Close()
	place := indexPlace(id)
	stopIndexRun(place)
	if err := st.SetIndexPlace(place, false, ""); err != nil {
		return encodeResponse(false, nil, "the index setting could not be saved", "STORE_ERROR")
	}
	return encodeResponse(true, map[string]any{"place": place, "indexed": false}, "", "")
}

// FilesIndexCancel stops the index build started with that request_id.
func FilesIndexCancel(requestID string) string {
	n := 0
	if requestID != "" {
		n = opcancel.CancelOwner(indexKind, requestID)
	}
	return encodeResponse(true, map[string]any{"cancelled": n}, "", "")
}

// FilesIndexPlaces lists the places with the name index on.
func FilesIndexPlaces() string {
	st, err := openDriveStore()
	if err != nil {
		return encodeResponse(false, nil, "the database could not be opened", "STORE_ERROR")
	}
	defer st.Close()
	places, err := st.IndexPlaces()
	if err != nil {
		return encodeResponse(false, nil, "the index settings could not be read", "STORE_ERROR")
	}
	out := make([]map[string]any, 0, len(places))
	for _, p := range places {
		out = append(out, map[string]any{"place": p, "indexed": true})
	}
	return encodeResponse(true, map[string]any{"places": out}, "", "")
}

// indexRun is one build that is going on. A second request for the same place
// waits for it instead of reading everything once more.
type indexRun struct {
	stop  context.CancelFunc
	done  chan struct{}
	names int
	err   error
}

var (
	indexRunsMu sync.Mutex
	indexRuns   = map[string]*indexRun{} // by place
)

// buildIndex reads every name of a place, replaces the place's rows and turns
// its index on. It returns the number of names stored.
func buildIndex(r locations.Resolved, requestID string) (int, error) {
	ctx, done := opcancel.StartOwned(context.Background(), indexKind, requestID)
	defer done()
	place := indexPlace(r.ID)
	indexRunsMu.Lock()
	if run := indexRuns[place]; run != nil {
		indexRunsMu.Unlock()
		select {
		case <-run.done:
			return run.names, run.err
		case <-ctx.Done():
			return 0, errIndexCancelled
		}
	}
	ctx, stop := context.WithCancel(ctx)
	defer stop()
	run := &indexRun{stop: stop, done: make(chan struct{})}
	indexRuns[place] = run
	indexRunsMu.Unlock()

	run.names, run.err = guardedIndex(ctx, r, place)
	indexRunsMu.Lock()
	delete(indexRuns, place)
	indexRunsMu.Unlock()
	close(run.done)
	return run.names, run.err
}

// stopIndexRun ends the build of a place that is going on, which would turn the
// index on again.
func stopIndexRun(place string) {
	indexRunsMu.Lock()
	run := indexRuns[place]
	indexRunsMu.Unlock()
	if run != nil {
		run.stop()
		<-run.done
	}
}

// guardedIndex is readIndex whose panic is a failure of this build: the next one
// would wait for it without end.
func guardedIndex(ctx context.Context, r locations.Resolved, place string) (n int, err error) {
	defer crash.Catch("name index", &err)
	return readIndex(ctx, r, place)
}

var errIndexCancelled = &locations.Error{Code: "CANCELLED", Message: "the index build was cancelled"}

// indexedSnapshots is the setting that holds the IDs of the snapshots a backup's
// index was read from.
func indexedSnapshots(place string) string { return "index_snapshots:" + place }

// readIndex is one build. A connection is listed recursively; a backup
// repository is read from its newest snapshots.
func readIndex(ctx context.Context, r locations.Resolved, place string) (int, error) {
	var rows []store.NameRow
	snapshots := ""
	var err error
	if r.ID.Kind == locations.KindSnap {
		rows, snapshots, err = backupNames(ctx, r)
	} else {
		err = locations.ListFolder(r, true)(ctx, func(it locations.Item) {
			rows = append(rows, store.NameRow{Path: it.Path, Location: it.ID, Name: it.Name, IsFolder: it.IsFolder})
		})
	}
	if ctx.Err() != nil {
		return 0, errIndexCancelled
	}
	if err != nil {
		return 0, err
	}
	// The index key is (place, path); a listing that repeats a path keeps its last entry.
	rows = dedupeNameRows(rows)
	st, err := openDriveStore()
	if err != nil {
		return 0, &locations.Error{Code: "STORE_ERROR", Message: "the database could not be opened"}
	}
	defer st.Close()
	err = st.ReplaceIndexPlace(place, rows)
	if err == nil && r.ID.Kind == locations.KindSnap {
		err = st.SetSetting(indexedSnapshots(place), snapshots)
	}
	if err == nil {
		err = st.SetIndexPlace(place, true, nowText())
	}
	if err != nil {
		debuglog.Printf("[Files] name index not saved: %v", err)
		return 0, &locations.Error{Code: "STORE_ERROR", Message: "the index could not be saved"}
	}
	return len(rows), nil
}

// indexNewerSnapshot builds a backup's index again when the snapshot r is the
// newest one of its folders and is not in the index yet. It runs in the
// background: the person only opened a folder.
func indexNewerSnapshot(r locations.Resolved) {
	place := indexPlace(r.ID)
	st, err := openDriveStore()
	if err != nil {
		return
	}
	defer st.Close()
	if on, err := st.IndexPlaceOn(place); err != nil || !on {
		return
	}
	if had, _, err := st.Setting(indexedSnapshots(place)); err != nil || strings.Contains(had, r.ID.Snapshot) {
		return
	}
	pwd, ok := backupPassword(r)
	if !ok {
		return
	}
	go func() {
		defer crash.Guard("name index")
		ctx := repoTarget{Remote: r.Repo.Remote, Path: r.Repo.Path}.context(context.Background())
		repo, err := initRepo(ctx, pwd)
		if err != nil {
			return
		}
		snaps, _, err := repositorySnapshots(ctx, repo)
		if err != nil || !slices.ContainsFunc(newestOfSeries(snaps), func(s snapshotInfo) bool { return s.id.String() == r.ID.Snapshot }) {
			return
		}
		if _, err := buildIndex(r, ""); err != nil {
			debuglog.Printf("[Files] name index not refreshed: %v", err)
		}
	}()
}

// dedupeNameRows keeps one row per path, the last one listed.
// shortcut: a listing that repeats a path is seen only in one test run; cause not found.
func dedupeNameRows(rows []store.NameRow) []store.NameRow {
	last := make(map[string]int, len(rows))
	for i, r := range rows {
		last[r.Path] = i
	}
	out := rows[:0]
	for i, r := range rows {
		if last[r.Path] == i {
			out = append(out, r)
		}
	}
	return out
}

// backupNames reads the names of a repository's newest backups, one for each
// set of folders that a device backs up. It returns the IDs of the snapshots.
func backupNames(ctx context.Context, r locations.Resolved) ([]store.NameRow, string, error) {
	pwd, ok := backupPassword(r)
	if !ok {
		return nil, "", &locations.Error{Code: "REPOSITORY_NOT_CONNECTED", Message: "connect the repository first"}
	}
	ctx = repoTarget{Remote: r.Repo.Remote, Path: r.Repo.Path}.context(ctx)
	repo, err := initRepo(ctx, pwd)
	if err != nil {
		return nil, "", repoError("open", err)
	}
	snaps, _, err := repositorySnapshots(ctx, repo)
	if err != nil {
		return nil, "", repoError("list snapshots", err)
	}
	var rows []store.NameRow
	var walk func(snapshot string, treeID client_adapter.ID, rel string) error
	walk = func(snapshot string, treeID client_adapter.ID, rel string) error {
		if err := ctx.Err(); err != nil {
			return err
		}
		tree, err := cachedLoadTree(ctx, repo, treeID)
		if err != nil {
			return err
		}
		for _, n := range tree.Nodes {
			child := locations.JoinRel(rel, n.Name)
			isDir := n.Type == client_adapter.NodeTypeDir
			id := locations.ID{Kind: locations.KindSnap, Head: r.ID.Head, Snapshot: snapshot, Rel: child}
			rows = append(rows, store.NameRow{Path: child, Location: id.Format(), Name: n.Name, IsFolder: isDir})
			if isDir && n.Subtree != nil {
				if err := walk(snapshot, *n.Subtree, child); err != nil {
					return err
				}
			}
		}
		return nil
	}
	newest := newestOfSeries(snaps)
	slices.Reverse(newest) // of a path in two of them, the newer row stays
	ids := make([]string, 0, len(newest))
	for _, s := range newest {
		if err := walk(s.id.String(), *s.sn.Tree, ""); err != nil {
			return nil, "", repoError("read names", err)
		}
		ids = append(ids, s.id.String())
	}
	return rows, strings.Join(ids, " "), nil
}

// FilesSearch finds names that contain the query in the place indexes. Each
// hit names its Location ID and its path in the place. It stops at limit hits
// (default 100, at most 500). INDEX_OFF says that no place has an index.
func FilesSearch(inputJSON string) string {
	var req struct {
		Query string `json:"query"`
		Limit int    `json:"limit"`
	}
	if err := json.Unmarshal([]byte(inputJSON), &req); err != nil {
		return encodeResponse(false, nil, "invalid JSON: "+err.Error(), "INVALID_INPUT")
	}
	q := strings.TrimSpace(req.Query)
	if q == "" {
		return encodeResponse(false, nil, "type a name to search for", "INVALID_INPUT")
	}
	limit := req.Limit
	if limit <= 0 {
		limit = 100
	}
	if limit > 500 {
		limit = 500
	}
	st, err := openDriveStore()
	if err != nil {
		return encodeResponse(false, nil, "the database could not be opened", "STORE_ERROR")
	}
	defer st.Close()
	places, err := st.IndexPlaces()
	if err != nil {
		return encodeResponse(false, nil, "the index settings could not be read", "STORE_ERROR")
	}
	if len(places) == 0 {
		return encodeResponse(false, nil, "turn the name index on for a connection or a backup first", "INDEX_OFF")
	}
	rows, err := st.SearchNameIndex(q, limit)
	if err != nil {
		return encodeResponse(false, nil, "the index could not be searched", "STORE_ERROR")
	}
	out := make([]indexOutput, 0, len(rows))
	for _, r := range rows {
		out = append(out, indexOutput{ID: r.Location, Name: r.Name, Path: r.Path, IsFolder: r.IsFolder, Place: r.Place})
	}
	return encodeResponse(true, map[string]any{"results": out}, "", "")
}
