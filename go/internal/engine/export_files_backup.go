//go:build !js

package engine

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path"
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/appdirs"
	"github.com/SyncterOrg/Syncter/go/internal/debuglog"
	"github.com/SyncterOrg/Syncter/go/internal/locations"
	"github.com/SyncterOrg/Syncter/go/internal/opcancel"
	"github.com/SyncterOrg/Syncter/go/internal/resticops"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	"github.com/SyncterOrg/Syncter/go/internal/transfers"
	"github.com/restic/restic/pkg/client_adapter"
)

// treeRepositoryReads counts trees read from a repository, not from the
// device cache. Tests read it to show that a second listing reads none.
var treeRepositoryReads atomic.Int64

// treeDiskCache is the device copy of backup trees, keyed by tree ID.
func treeDiskCache() locations.TreeCache {
	return locations.TreeCache{Dir: filepath.Join(appdirs.CacheDir(), "backup-trees")}
}

// repoError reports a backup repository that could not be read. The raw text
// can name hosts and paths, so it goes only to the debug log.
func repoError(step string, err error) error {
	debuglog.Printf("[files] backup: %s: %v", step, err)
	return &locations.Error{Code: "REPO_ERROR", Message: "the backup could not be read"}
}

// diskTree returns the tree with ID id from the device cache. A tree that
// cannot be read again is a miss, and the repository is asked.
func diskTree(id client_adapter.ID) (*client_adapter.Tree, bool) {
	b, ok := treeDiskCache().Load(id.String())
	if !ok {
		return nil, false
	}
	var t client_adapter.Tree
	if err := json.Unmarshal(b, &t); err != nil {
		return nil, false
	}
	return &t, true
}

// keepDiskTree stores a tree on the device. A failure only costs a later read
// from the repository, so it is not reported.
func keepDiskTree(id client_adapter.ID, t *client_adapter.Tree) {
	b, err := json.Marshal(t)
	if err != nil {
		return
	}
	_ = treeDiskCache().Store(id.String(), b)
}

// errNotInSnapshot says a snapshot does not hold the folder asked for. Any other
// error of snapshotTree means the repository could not be read.
var errNotInSnapshot = errors.New("not in this snapshot")

// snapshotTree loads the folder absDir ("/" for the top) of a snapshot.
func snapshotTree(ctx context.Context, repo *client_adapter.Repository, sn *client_adapter.Snapshot, absDir string) (*client_adapter.Tree, error) {
	tree, err := cachedLoadTree(ctx, repo, *sn.Tree)
	for _, part := range strings.Split(absDir, "/") {
		if err != nil {
			return nil, err
		}
		if part == "" {
			continue
		}
		var next *client_adapter.ID
		for _, n := range tree.Nodes {
			if n.Name == part && n.Type == client_adapter.NodeTypeDir {
				next = n.Subtree
				break
			}
		}
		if next == nil {
			return nil, errNotInSnapshot
		}
		tree, err = cachedLoadTree(ctx, repo, *next)
	}
	return tree, err
}

// snapshotInfo is a snapshot of a repository with the time it was taken.
type snapshotInfo struct {
	id   client_adapter.ID
	sn   *client_adapter.Snapshot
	time time.Time
}

// repositorySnapshots lists every snapshot of the open repository, newest
// first. shortcut: reads each snapshot file on every call; upgrade: keep the
// newest snapshot per repository generation.
func repositorySnapshots(ctx context.Context, repo *client_adapter.Repository) ([]snapshotInfo, error) {
	var out []snapshotInfo
	err := client_adapter.ForAllSnapshots(ctx, repo, nil, func(id client_adapter.ID, sn *client_adapter.Snapshot, err error) error {
		if err != nil || sn == nil {
			return nil
		}
		out = append(out, snapshotInfo{id: id, sn: sn, time: sn.Time})
		return nil
	})
	if err != nil {
		return nil, err
	}
	sortSnapshotsNewestFirst(out)
	return out, nil
}

func sortSnapshotsNewestFirst(s []snapshotInfo) {
	sort.SliceStable(s, func(i, j int) bool {
		if !s[i].time.Equal(s[j].time) {
			return s[i].time.After(s[j].time)
		}
		return s[i].id.String() > s[j].id.String()
	})
}

// snapshotGone returns a test for the names in folder absDir that are not in
// the newest snapshot of repo. It returns nil when snapID is the newest
// snapshot: nothing has been deleted since it.
func snapshotGone(ctx context.Context, repo *client_adapter.Repository, snapID, absDir string) (func(name string) bool, error) {
	snaps, err := repositorySnapshots(ctx, repo)
	if err != nil {
		return nil, err
	}
	if len(snaps) == 0 || snaps[0].id.String() == snapID {
		return nil, nil
	}
	latest := snaps[0]
	names := map[string]bool{}
	tree, err := loadTreeAtPath(ctx, repo, latest.id.String(), latest.sn.Tree, absDir)
	if err == nil {
		for _, n := range tree.Nodes {
			names[n.Name] = true
		}
	}
	return func(name string) bool { return !names[name] }, nil
}

// versionsProgress is the state of the running find-all-versions scan.
var versionsProgress struct {
	sync.Mutex
	active        bool
	scanned, want int
}

// versionsKind is the opcancel kind of a find-all-versions scan.
const versionsKind = "files-versions"

// FilesVersions lists every backup snapshot in which the path of a backup item
// exists, newest first. The scan reads each snapshot once; the result is kept on
// the device and extended by snapshots that come later.
func FilesVersions(inputJSON string) string {
	var req struct {
		ID        string `json:"id"`
		RequestID string `json:"request_id"`
	}
	if err := json.Unmarshal([]byte(inputJSON), &req); err != nil {
		return encodeResponse(false, nil, "invalid JSON: "+err.Error(), "INVALID_INPUT")
	}
	r, err := resolveLocation(req.ID)
	if err != nil {
		return locationsFailure(err)
	}
	if r.ID.Kind != locations.KindSnap {
		return encodeResponse(false, nil, "versions are listed for a backup item", "INVALID_INPUT")
	}
	if r.ID.Rel == "" {
		return encodeResponse(false, nil, "pick an item inside the backup, not the backup itself", "INVALID_INPUT")
	}
	pwd, ok := knownRepoPassword(r.Repo.Remote, r.Repo.Path)
	if !ok {
		return encodeResponse(false, nil, "connect the repository first", "REPOSITORY_NOT_CONNECTED")
	}
	ctx, done := opcancel.StartOwned(context.Background(), versionsKind, req.RequestID)
	defer done()
	versions, err := findVersions(ctx, r, pwd)
	if err != nil {
		if ctx.Err() != nil {
			return encodeResponse(false, nil, "the version search was cancelled", "CANCELLED")
		}
		return locationsFailure(err)
	}
	return encodeResponse(true, map[string]any{"versions": versions}, "", "")
}

// findVersions returns every snapshot version of r's path, newest first. Only
// snapshots the cached index has not read are opened.
func findVersions(ctx context.Context, r locations.Resolved, pwd string) ([]locations.Version, error) {
	ctx = repoTarget{Remote: r.Repo.Remote, Path: r.Repo.Path}.context(ctx)
	repo, err := initRepo(ctx, pwd)
	if err != nil {
		return nil, repoError("open", err)
	}
	snaps, err := repositorySnapshots(ctx, repo)
	if err != nil {
		return nil, repoError("list snapshots", err)
	}
	repoTok := locations.RepositoryToken(r.Repo.Remote, r.Repo.Path)
	file := locations.VersionIndexPath(filepath.Join(appdirs.CacheDir(), "versions"), repoTok, r.ID.Rel)
	idx := locations.LoadVersionIndex(file, r.ID.Rel)

	all := make([]string, 0, len(snaps))
	for _, s := range snaps {
		all = append(all, s.id.String())
	}
	idx = pruneVersionIndex(idx, all)
	missing := idx.Missing(all)
	want := map[string]bool{}
	for _, id := range missing {
		want[id] = true
	}

	versionsProgress.Lock()
	versionsProgress.active, versionsProgress.scanned, versionsProgress.want = true, 0, len(missing)
	versionsProgress.Unlock()
	defer func() {
		versionsProgress.Lock()
		versionsProgress.active = false
		versionsProgress.Unlock()
	}()

	// The index is saved even when the scan stops: only snapshots that were
	// read are marked as read.
	defer func() {
		if len(missing) > 0 {
			_ = locations.SaveVersionIndex(file, idx)
		}
	}()
	for _, s := range snaps {
		if !want[s.id.String()] {
			continue
		}
		if err := ctx.Err(); err != nil {
			return nil, err
		}
		v, found, err := versionAt(ctx, repo, s, r, repoTok)
		if err != nil {
			return nil, err
		}
		if found {
			idx.Versions = append(idx.Versions, v)
		}
		idx.Read = append(idx.Read, s.id.String())
		versionsProgress.Lock()
		versionsProgress.scanned++
		versionsProgress.Unlock()
	}
	versions := append([]locations.Version(nil), idx.Versions...)
	// Version times are whole seconds; the snapshot list keeps the full time,
	// so two backups in the same second still come out newest first.
	rank := make(map[string]int, len(snaps))
	for i, s := range snaps {
		rank[s.id.String()] = i
	}
	sort.SliceStable(versions, func(i, j int) bool {
		return rank[versions[i].Snapshot] < rank[versions[j].Snapshot]
	})
	return versions, nil
}

// pruneVersionIndex drops the versions and reads of snapshots that the
// repository no longer has.
func pruneVersionIndex(idx locations.VersionIndex, all []string) locations.VersionIndex {
	keep := map[string]bool{}
	for _, id := range all {
		keep[id] = true
	}
	var read []string
	for _, id := range idx.Read {
		if keep[id] {
			read = append(read, id)
		}
	}
	var vs []locations.Version
	for _, v := range idx.Versions {
		if keep[v.Snapshot] {
			vs = append(vs, v)
		}
	}
	idx.Read, idx.Versions = read, vs
	return idx
}

// versionAt looks for r's path in one snapshot. A missing folder on the way is
// not an error: the path is simply not in that snapshot.
func versionAt(ctx context.Context, repo *client_adapter.Repository, s snapshotInfo, r locations.Resolved, repoTok string) (locations.Version, bool, error) {
	parent, base := path.Split(r.ID.Rel)
	absDir := "/" + strings.TrimSuffix(parent, "/")
	tree, err := snapshotTree(ctx, repo, s.sn, absDir)
	if errors.Is(err, errNotInSnapshot) {
		return locations.Version{}, false, nil
	}
	if err != nil {
		return locations.Version{}, false, repoError("find versions", err)
	}
	for _, n := range tree.Nodes {
		if n.Name != base {
			continue
		}
		id := locations.ID{Kind: locations.KindSnap, Head: repoTok, Snapshot: s.id.String(), Rel: r.ID.Rel}
		return locations.Version{
			Snapshot: s.id.String(),
			Time:     locations.FormatVersionTime(s.time),
			ID:       id.Format(),
			IsFolder: n.Type == "dir",
			Size:     int64(n.Size),
			Modified: locations.FormatVersionTime(n.ModTime),
		}, true, nil
	}
	return locations.Version{}, false, nil
}

// FilesVersionsCancel stops the version search started with that request_id.
// An empty or unknown ID cancels nothing.
func FilesVersionsCancel(requestID string) string {
	n := 0
	if requestID != "" {
		n = opcancel.CancelOwner(versionsKind, requestID)
	}
	return encodeResponse(true, map[string]any{"cancelled": n}, "", "")
}

// FilesVersionsProgress reports the running version search: whether one runs,
// and how many of the snapshots it must read are read so far.
func FilesVersionsProgress() string {
	versionsProgress.Lock()
	defer versionsProgress.Unlock()
	return encodeResponse(true, map[string]any{
		"active":  versionsProgress.active,
		"scanned": versionsProgress.scanned,
		"total":   versionsProgress.want,
	}, "", "")
}

// stageRestore copies the backup item of a restore job into a new staging
// folder, named for the destination, and returns that item's path. A name that
// is taken there gets the snapshot date: "name (2026-12-22).ext".
func stageRestore(ctx context.Context, j store.TransferJob, dst locations.Resolved) (string, string, error) {
	src, err := resolveLocation(j.Source)
	if err != nil {
		return "", "", err
	}
	if src.ID.Kind != locations.KindSnap || src.Repo == nil {
		return "", "", &locations.Error{Code: "INVALID_INPUT", Message: "only a backup item can be restored"}
	}
	pwd, ok := knownRepoPassword(src.Repo.Remote, src.Repo.Path)
	if !ok {
		return "", "", &locations.Error{Code: "REPOSITORY_NOT_CONNECTED", Message: "connect the repository first"}
	}
	root := filepath.Join(appdirs.CacheDir(), "restore")
	if err := os.MkdirAll(root, 0o700); err != nil {
		return "", "", &locations.Error{Code: "IO_ERROR", Message: "the restore could not start"}
	}
	staged, err := os.MkdirTemp(root, "job-")
	if err != nil {
		return "", "", &locations.Error{Code: "IO_ERROR", Message: "the restore could not start"}
	}
	fail := func(err error) (string, string, error) {
		_ = os.RemoveAll(staged)
		return "", "", err
	}

	rctx := repoTarget{Remote: src.Repo.Remote, Path: src.Repo.Path}.context(ctx)
	repo, err := initRepo(rctx, pwd)
	if err != nil {
		return fail(repoError("open for restore", err))
	}
	parsed, err := client_adapter.ParseID(src.ID.Snapshot)
	if err != nil {
		return fail(&locations.Error{Code: "INVALID_LOCATION", Message: "invalid snapshot ID"})
	}
	sn, err := getOrLoadSnapshot(rctx, repo, src.ID.Snapshot, parsed)
	if err != nil {
		return fail(&locations.Error{Code: "NOT_FOUND", Message: "load snapshot"})
	}
	restorer := client_adapter.NewRestorer(repo, sn, client_adapter.RestoreOptions{Overwrite: 1})
	restorer.SelectFilter = resticops.SelectionFilter([]string{"/" + src.ID.Rel})
	restorer.Error = func(_ string, err error) error { return err }
	err = withIndexReload(rctx, repo, func() error {
		_, e := restorer.RestoreTo(rctx, staged)
		return e
	})
	if err != nil {
		return fail(&locations.Error{Code: "IO_ERROR", Message: "the restore could not read the backup"})
	}

	picked := filepath.Join(staged, filepath.FromSlash(src.ID.Rel))
	if _, err := os.Lstat(picked); err != nil {
		return fail(&locations.Error{Code: "NOT_FOUND", Message: "the item is not in the backup"})
	}
	name := path.Base(src.ID.Rel)
	target := name
	if _, exists, _ := locations.Stat(ctx, inFolder(dst, name)); exists {
		target, err = datedName(ctx, dst, name, sn.Time)
		if err != nil {
			return fail(err)
		}
		renamed := filepath.Join(filepath.Dir(picked), target)
		if err := os.Rename(picked, renamed); err != nil {
			return fail(&locations.Error{Code: "IO_ERROR", Message: "the restore could not name the item"})
		}
		picked = renamed
	}
	return picked, staged, nil
}

// inFolder is the entry named name inside the folder dst. dst.At takes a path
// relative to the Location root, so the folder's own path comes first.
func inFolder(dst locations.Resolved, name string) locations.Resolved {
	return dst.At(path.Join(dst.ID.Rel, name))
}

// datedName gives a restored item the name "stem (28 Nov).ext", or "stem (28 Nov 2025).ext"
// when the version is not from the current year, then "(28 Nov 2)" and so on,
// for the first name the destination folder does not have.
func datedName(ctx context.Context, dst locations.Resolved, name string, when time.Time) (string, error) {
	ext := path.Ext(name)
	stem := strings.TrimSuffix(name, ext)
	if stem == "" {
		stem, ext = name, ""
	}
	local := when.Local()
	date := local.Format("2 Jan")
	if local.Year() != time.Now().Year() {
		date = local.Format("2 Jan 2006")
	}
	for i := 0; i < 1000; i++ {
		candidate := fmt.Sprintf("%s (%s)%s", stem, date, ext)
		if i > 0 {
			candidate = fmt.Sprintf("%s (%s %d)%s", stem, date, i+1, ext)
		}
		if _, exists, _ := locations.Stat(ctx, inFolder(dst, candidate)); !exists {
			return candidate, nil
		}
	}
	return "", &locations.Error{Code: "NAME_EXISTS", Message: "no free name for the restored item"}
}

// jobRemotes lists the rclone remotes a sync, pin or restore job uses, for the
// queue's slot limits.
func jobRemotes(j store.TransferJob) ([]string, error) {
	var ends []locations.Resolved
	switch j.Kind {
	case transfers.KindSync:
		a, err := pairSideResolved(j.Source)
		if err != nil {
			return nil, err
		}
		b, err := pairSideResolved(j.Dest)
		if err != nil {
			return nil, err
		}
		ends = append(ends, a, b)
	case transfers.KindPin:
		a, err := resolveLocation(j.Source)
		if err != nil {
			return nil, err
		}
		ends = append(ends, a, locations.Resolved{Remote: "local"})
	case transfers.KindRestore:
		a, err := resolveLocation(j.Source)
		if err != nil {
			return nil, err
		}
		b, err := resolveLocation(j.Dest)
		if err != nil {
			return nil, err
		}
		ends = append(ends, a, b)
	}
	var out []string
	for _, e := range ends {
		if !hasString(out, e.Remote) {
			out = append(out, e.Remote)
		}
	}
	return out, nil
}

// pairSideResolved resolves a pair side ID, which the generic resolver cannot
// do for a local side.
func pairSideResolved(raw string) (locations.Resolved, error) {
	id, err := locations.Parse(raw)
	if err != nil {
		return locations.Resolved{}, err
	}
	if id.Kind != locations.KindPair {
		return locations.Resolved{}, &locations.Error{Code: "INVALID_LOCATION", Message: "not a sync pair side"}
	}
	// The sync pair stores its sides as "a0" and "b0"; the ID keeps "a" or "b".
	side := id
	side.Side = id.Side + "0"
	r, err := pairResolved(side)
	if err != nil {
		return locations.Resolved{}, err
	}
	r.ID.Side = id.Side
	return r, nil
}

func hasString(list []string, s string) bool {
	for _, v := range list {
		if v == s {
			return true
		}
	}
	return false
}
