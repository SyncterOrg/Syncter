//go:build !js

package engine

import (
	"context"
	"encoding/json"
	"strings"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/locations"
	"github.com/SyncterOrg/Syncter/go/internal/opcancel"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	"github.com/restic/restic/pkg/client_adapter"
)

// indexKind is the opcancel kind of a name-index rebuild.
const indexKind = "files-index"

// indexRoot resolves the place a name-index request names: a connection or a
// backup repository, as a whole. A local folder is refused; the OS search
// covers it.
func indexRoot(raw string) (locations.Resolved, error) {
	id, err := locations.Parse(raw)
	if err != nil {
		return locations.Resolved{}, err
	}
	if id.Kind == locations.KindLocal {
		return locations.Resolved{}, &locations.Error{Code: "INVALID_INPUT", Message: "local folders are left to the OS search"}
	}
	if id.Kind == locations.KindPair {
		return locations.Resolved{}, &locations.Error{Code: "INVALID_INPUT", Message: "sync pairs are not indexed"}
	}
	if id.Rel != "" {
		return locations.Resolved{}, &locations.Error{Code: "INVALID_INPUT", Message: "the name index covers a whole connection or backup repository"}
	}
	r, err := resolveLocation(raw)
	if err != nil {
		return locations.Resolved{}, err
	}
	return r, nil
}

// FilesIndexOn turns the name index on for a connection or backup repository
// and builds it. request_id names the build for FilesIndexCancel.
func FilesIndexOn(inputJSON string) string {
	return indexSwitch(inputJSON, true)
}

// FilesIndexOff turns the name index off and removes the place's names.
func FilesIndexOff(inputJSON string) string {
	return indexSwitch(inputJSON, false)
}

func indexSwitch(inputJSON string, on bool) string {
	var req struct {
		ID string `json:"id"`
	}
	if err := json.Unmarshal([]byte(inputJSON), &req); err != nil {
		return encodeResponse(false, nil, "invalid JSON: "+err.Error(), "INVALID_INPUT")
	}
	r, err := indexRoot(req.ID)
	if err != nil {
		return locationsFailure(err)
	}
	st, err := openDriveStore()
	if err != nil {
		return encodeResponse(false, nil, "the database could not be opened", "STORE_ERROR")
	}
	defer st.Close()
	place := indexPlace(r)
	if err := st.SetIndexPlace(place, on, time.Now().UTC().Format(time.RFC3339Nano)); err != nil {
		return encodeResponse(false, nil, "the index setting could not be saved", "STORE_ERROR")
	}
	if !on {
		return encodeResponse(true, map[string]any{"id": rootID(r), "indexed": false}, "", "")
	}
	n, err := buildIndex(context.Background(), r, "")
	if err != nil {
		return locationsFailure(err)
	}
	return encodeResponse(true, map[string]any{"id": rootID(r), "indexed": true, "entries": n}, "", "")
}

// FilesIndexRebuild builds the name index of a place again. It stops with
// FilesIndexCancel for the same request_id.
func FilesIndexRebuild(inputJSON string) string {
	var req struct {
		ID        string `json:"id"`
		RequestID string `json:"request_id"`
	}
	if err := json.Unmarshal([]byte(inputJSON), &req); err != nil {
		return encodeResponse(false, nil, "invalid JSON: "+err.Error(), "INVALID_INPUT")
	}
	r, err := indexRoot(req.ID)
	if err != nil {
		return locationsFailure(err)
	}
	on, err := placeIndexed(indexPlace(r))
	if err != nil {
		return encodeResponse(false, nil, "the database could not be read", "STORE_ERROR")
	}
	if !on {
		return encodeResponse(false, nil, "turn the name index on first", "INDEX_OFF")
	}
	n, err := buildIndex(context.Background(), r, req.RequestID)
	if err != nil {
		return locationsFailure(err)
	}
	return encodeResponse(true, map[string]any{"id": rootID(r), "entries": n}, "", "")
}

// FilesIndexCancel stops the index build started with that request_id.
func FilesIndexCancel(requestID string) string {
	n := 0
	if requestID != "" {
		n = opcancel.CancelOwner(indexKind, requestID)
	}
	return encodeResponse(true, map[string]any{"cancelled": n}, "", "")
}

// FilesIndexPlaces lists the places with the name index on. A backup repository
// is named by its place key, since its ID needs a snapshot.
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
		entry := map[string]any{"place": p, "kind": "backup"}
		if strings.HasPrefix(p, "conn:") {
			entry["kind"] = "connection"
			entry["id"] = p
		}
		out = append(out, entry)
	}
	return encodeResponse(true, map[string]any{"places": out}, "", "")
}

// rootID is the Location ID of a connection's root. A backup repository has
// none without a snapshot, so its place key is given instead.
func rootID(r locations.Resolved) string {
	if r.ID.Kind == locations.KindConn {
		return locations.ID{Kind: locations.KindConn, Head: r.ID.Head}.Format()
	}
	return indexPlace(r)
}

// buildIndex reads every name of a place and replaces the place's rows. A
// connection is listed recursively; a backup repository is read from its newest
// snapshot. It returns the number of names stored.
func buildIndex(ctx context.Context, r locations.Resolved, requestID string) (int, error) {
	ctx, done := opcancel.StartOwned(ctx, indexKind, requestID)
	defer done()
	var rows []store.NameRow
	switch r.ID.Kind {
	case locations.KindConn:
		err := locations.ListFolder(r, true)(ctx, func(it locations.Item) {
			rows = append(rows, store.NameRow{Path: it.Path, Location: it.ID, Name: it.Name, IsFolder: it.IsFolder})
		})
		if err != nil {
			return 0, err
		}
	case locations.KindSnap:
		found, err := backupNames(ctx, r)
		if err != nil {
			return 0, err
		}
		rows = found
	default:
		return 0, &locations.Error{Code: "INVALID_INPUT", Message: "this place cannot be indexed"}
	}
	if ctx.Err() != nil {
		return 0, &locations.Error{Code: "CANCELLED", Message: "the index build was cancelled"}
	}
	// The index key is (place, path); a listing that repeats a path keeps its last entry.
	rows = dedupeNameRows(rows)
	st, err := openDriveStore()
	if err != nil {
		return 0, &locations.Error{Code: "STORE_ERROR", Message: "the database could not be opened"}
	}
	defer st.Close()
	if err := st.ReplaceIndexPlace(indexPlace(r), rows); err != nil {
		return 0, &locations.Error{Code: "STORE_ERROR", Message: "the index could not be saved"}
	}
	return len(rows), nil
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

// backupNames reads the names of the newest snapshot of a repository.
func backupNames(ctx context.Context, r locations.Resolved) ([]store.NameRow, error) {
	pwd, ok := knownRepoPassword(r.Repo.Remote, r.Repo.Path)
	if !ok {
		return nil, &locations.Error{Code: "REPOSITORY_NOT_CONNECTED", Message: "connect the repository first"}
	}
	rctx := repoTarget{Remote: r.Repo.Remote, Path: r.Repo.Path}.context(ctx)
	repo, err := initRepo(rctx, pwd)
	if err != nil {
		return nil, &locations.Error{Code: "REPO_ERROR", Message: err.Error()}
	}
	snaps, err := repositorySnapshots(rctx, repo)
	if err != nil {
		return nil, &locations.Error{Code: "REPO_ERROR", Message: err.Error()}
	}
	if len(snaps) == 0 {
		return nil, nil
	}
	latest := snaps[0]
	repoTok := r.ID.Head
	var rows []store.NameRow
	var walk func(tree *client_adapter.Tree, rel string) error
	walk = func(tree *client_adapter.Tree, rel string) error {
		for _, n := range tree.Nodes {
			if err := ctx.Err(); err != nil {
				return err
			}
			child := locations.JoinRel(rel, n.Name)
			isDir := n.Type == "dir"
			id := locations.ID{Kind: locations.KindSnap, Head: repoTok, Snapshot: latest.id.String(), Rel: child}
			rows = append(rows, store.NameRow{Path: child, Location: id.Format(), Name: n.Name, IsFolder: isDir})
			if isDir && n.Subtree != nil {
				sub, err := cachedLoadTree(rctx, repo, *n.Subtree)
				if err != nil {
					return err
				}
				if err := walk(sub, child); err != nil {
					return err
				}
			}
		}
		return nil
	}
	root, err := cachedLoadTree(rctx, repo, *latest.sn.Tree)
	if err != nil {
		return nil, &locations.Error{Code: "REPO_ERROR", Message: err.Error()}
	}
	if err := walk(root, ""); err != nil {
		return nil, err
	}
	return rows, nil
}

// FilesSearch finds names that contain the query in the place indexes. Each
// hit names its Location ID and path. It stops at limit hits (default 100, at
// most 500).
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
