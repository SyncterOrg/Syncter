//go:build !js

package engine

import (
	"context"
	"encoding/json"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/drive"
	"github.com/SyncterOrg/Syncter/go/internal/locations"
)

// deviceHostname is the host name restic records in the snapshots this device
// makes. Tests replace it to make a snapshot from another host.
var deviceHostname = os.Hostname

// LocationsBackupToken returns the repository token of a backup. The app builds
// snap:<token>/<snapshot>/<rel> IDs from it. An unknown backup answers NOT_FOUND.
func LocationsBackupToken(inputJSON string) string {
	var req struct {
		Backup string `json:"backup"`
	}
	if err := json.Unmarshal([]byte(inputJSON), &req); err != nil {
		return encodeResponse(false, nil, "invalid JSON: "+err.Error(), "INVALID_INPUT")
	}
	if req.Backup == "" {
		return encodeResponse(false, nil, "backup ID is required", "INVALID_INPUT")
	}
	st, err := openDriveStore()
	if err != nil {
		return encodeResponse(false, nil, "the database could not be opened", "STORE_ERROR")
	}
	defer st.Close()
	repo, err := st.Repository(req.Backup)
	if err != nil {
		return encodeResponse(false, nil, "no backup with that ID", "NOT_FOUND")
	}
	return encodeResponse(true, map[string]any{"token": drive.RepositoryKey(repo)}, "", "")
}

// snapshotLocalPath maps the path restic records for an item (its rel, without
// the leading slash) to this device's path. restic keeps Windows paths as
// /C/Users/..., which become C:\Users\...; other paths are "/" plus rel.
func snapshotLocalPath(rel, goos string) string {
	vol, tail, _ := strings.Cut(rel, "/")
	if goos == "windows" && len(vol) == 1 && (vol[0] >= 'A' && vol[0] <= 'Z' || vol[0] >= 'a' && vol[0] <= 'z') {
		return vol + ":\\" + strings.ReplaceAll(tail, "/", "\\")
	}
	return filepath.FromSlash("/" + rel)
}

// LocationsLiveItem maps a backup item to the file it came from on this device.
// It answers {"id", "exists": true} with the local Location ID when the snapshot
// was made on this device, the file still exists, and it lies in a place this
// device may open. Otherwise it answers {"exists": false} with no ID.
func LocationsLiveItem(inputJSON string) string {
	var req struct {
		ID string `json:"id"`
	}
	if err := json.Unmarshal([]byte(inputJSON), &req); err != nil {
		return encodeResponse(false, nil, "invalid JSON: "+err.Error(), "INVALID_INPUT")
	}
	none := encodeResponse(true, map[string]any{"exists": false}, "", "")
	id, err := locations.Parse(req.ID)
	if err != nil || id.Kind != locations.KindSnap || id.Rel == "" {
		return none
	}
	r, err := locations.Resolve(req.ID, engineSources{})
	if err != nil || r.Repo == nil {
		return none
	}
	pwd, ok := knownRepoPassword(r.Repo.Remote, r.Repo.Path)
	if !ok {
		return none
	}
	host, err := deviceHostname()
	if err != nil {
		return none
	}
	ctx := repoTarget{Remote: r.Repo.Remote, Path: r.Repo.Path}.context(context.Background())
	repo, err := initRepo(ctx, pwd)
	if err != nil {
		return none
	}
	snaps, _, err := repositorySnapshots(ctx, repo)
	if err != nil {
		return none
	}
	var made bool
	for _, s := range snaps {
		if s.id.String() == id.Snapshot {
			made = s.sn.Hostname == host
			break
		}
	}
	if !made {
		return none
	}
	local := snapshotLocalPath(id.Rel, runtime.GOOS)
	info, err := os.Stat(local)
	if err != nil {
		return none
	}
	// The longest matching place wins when places are nested.
	var best locations.ID
	bestLen := -1
	for key, place := range localPlaces() {
		rel, err := filepath.Rel(place, local)
		if err != nil || rel == ".." || strings.HasPrefix(rel, ".."+string(filepath.Separator)) {
			continue
		}
		if len(place) > bestLen {
			if rel == "." {
				rel = ""
			}
			best = locations.ID{Kind: locations.KindLocal, Head: key, Rel: filepath.ToSlash(rel)}
			bestLen = len(place)
		}
	}
	if bestLen < 0 {
		return none
	}
	// Size and time feed Find all versions' "Today · Current" row.
	out := map[string]any{
		"id":        best.Format(),
		"exists":    true,
		"is_folder": info.IsDir(),
		"modified":  info.ModTime().UTC().Format(time.RFC3339),
	}
	if !info.IsDir() {
		out["size"] = info.Size()
	}
	return encodeResponse(true, out, "", "")
}
