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
	"slices"
	"sort"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/adapter"
	"github.com/SyncterOrg/Syncter/go/internal/appdirs"
	"github.com/SyncterOrg/Syncter/go/internal/crash"
	"github.com/SyncterOrg/Syncter/go/internal/debuglog"
	"github.com/SyncterOrg/Syncter/go/internal/drive"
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

// treeDiskCache is the device copy of backup trees.
func treeDiskCache() locations.TreeCache {
	return locations.TreeCache{Dir: filepath.Join(appdirs.CacheDir(), "backup-trees")}
}

// versionsDir is the folder of the version indexes.
func versionsDir() string {
	return filepath.Join(appdirs.CacheDir(), "versions")
}

// repositoryTokenOf is the token of the repository a request with ctx reads.
func repositoryTokenOf(ctx context.Context) string {
	if t, ok := otherTarget(ctx); ok {
		return locations.RepositoryToken(t.Remote, t.Path)
	}
	repoStateMu.RLock()
	defer repoStateMu.RUnlock()
	return locations.RepositoryToken(currentBackendRemote, currentBackendPath)
}

// FilesForget removes what this device remembers of the names in backups and
// connections: folders of backups it has read, the version lists, the name
// index, and copies of files that were opened. With place it covers one backup
// ("snap:<token>") or connection ("conn:<token>"), for when that is removed;
// with all it covers everything, for sign-out. Items kept on this device stay.
func FilesForget(inputJSON string) string {
	var req struct {
		Place string `json:"place"`
		All   bool   `json:"all"`
	}
	if err := json.Unmarshal([]byte(inputJSON), &req); err != nil {
		return encodeResponse(false, nil, "invalid JSON: "+err.Error(), "INVALID_INPUT")
	}
	if req.All == (req.Place != "") {
		return encodeResponse(false, nil, "name a place, or all", "INVALID_INPUT")
	}
	st, err := openDriveStore()
	if err != nil {
		return encodeResponse(false, nil, "the database could not be opened", "STORE_ERROR")
	}
	defer st.Close()

	places := []string{req.Place}
	backups := []string{}
	if req.All {
		if places, err = st.IndexPlaces(); err != nil {
			return encodeResponse(false, nil, "the index settings could not be read", "STORE_ERROR")
		}
		backups = append(backups, "") // every repository
	} else {
		id, err := indexPlaceID(req.Place)
		if err != nil {
			return locationsFailure(err)
		}
		places[0] = indexPlace(id)
		if id.Kind == locations.KindSnap {
			backups = append(backups, id.Head)
		}
	}
	var failed error
	for _, place := range places {
		stopIndexRun(place)
		failed = errors.Join(failed, st.SetIndexPlace(place, false, ""))
	}
	for _, token := range backups {
		failed = errors.Join(failed, treeDiskCache().Forget(token), locations.ForgetVersionIndexes(versionsDir(), token))
	}
	if req.All {
		locations.Default.ForgetAll()
		for _, dir := range []string{filepath.Join(appdirs.CacheDir(), "files"), decryptedRoot(), decryptedFallback()} {
			failed = errors.Join(failed, os.RemoveAll(dir))
		}
	}
	if failed != nil {
		debuglog.Printf("[Files] forget: %v", failed)
		return encodeResponse(false, nil, "some remembered names could not be removed from this device", "IO_ERROR")
	}
	return encodeResponse(true, nil, "", "")
}

// repoError reports a backup repository that could not be read. The raw text
// can name hosts and paths, so it goes only to the debug log.
func repoError(step string, err error) error {
	debuglog.Printf("[files] backup: %s: %v", step, err)
	return &locations.Error{Code: "REPO_ERROR", Message: "the backup could not be read"}
}

// versionLoadError tells a version that was removed from storage that cannot be
// read now.
func versionLoadError(err error) error {
	if adapter.IsNotFound(err) {
		return &locations.Error{Code: "NOT_FOUND", Message: "the backup version is not there any more"}
	}
	return repoError("load snapshot", err)
}

// diskTree returns the tree with ID id from the device cache. A tree that
// cannot be read again is a miss, and the repository is asked.
func diskTree(ctx context.Context, id client_adapter.ID) (*client_adapter.Tree, bool) {
	b, ok := treeDiskCache().Load(repositoryTokenOf(ctx), id.String())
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
func keepDiskTree(ctx context.Context, id client_adapter.ID, t *client_adapter.Tree) {
	b, err := json.Marshal(t)
	if err != nil {
		return
	}
	_ = treeDiskCache().Store(repositoryTokenOf(ctx), id.String(), b)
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
// first, and counts those that are damaged. shortcut: reads each snapshot file on every call; upgrade: keep the
// newest snapshot per repository generation.
func repositorySnapshots(ctx context.Context, repo *client_adapter.Repository) (out []snapshotInfo, unreadable int, err error) {
	unreadable, err = forReadableSnapshots(ctx, repo, func(sn *client_adapter.Snapshot) error {
		out = append(out, snapshotInfo{id: *sn.ID(), sn: sn, time: sn.Time})
		return nil
	})
	if err != nil {
		return nil, 0, err
	}
	sortSnapshotsNewestFirst(out)
	return out, unreadable, nil
}

func sortSnapshotsNewestFirst(s []snapshotInfo) {
	sort.SliceStable(s, func(i, j int) bool {
		if !s[i].time.Equal(s[j].time) {
			return s[i].time.After(s[j].time)
		}
		return s[i].id.String() > s[j].id.String()
	})
}

// series names the backups that belong together: the same folders of the same
// device. Another device or other folders in the repository say nothing about
// what this one still has.
func (s snapshotInfo) series() string {
	paths := slices.Clone(s.sn.Paths)
	slices.Sort(paths)
	return s.sn.Hostname + "\x00" + strings.Join(paths, "\x00")
}

// newestOfSeries keeps the newest snapshot of each series. snaps is newest first.
func newestOfSeries(snaps []snapshotInfo) []snapshotInfo {
	var out []snapshotInfo
	seen := map[string]bool{}
	for _, s := range snaps {
		if key := s.series(); !seen[key] {
			seen[key] = true
			out = append(out, s)
		}
	}
	return out
}

// snapshotGone returns a test for the names in folder absDir of a snapshot that
// the newest backup of the same folders does not have any more. It returns nil
// when snapID is that newest one: nothing has been deleted since it. An error
// means that nothing can be said.
func snapshotGone(ctx context.Context, repo *client_adapter.Repository, snapID, absDir string) (func(name string) bool, error) {
	snaps, _, err := repositorySnapshots(ctx, repo)
	if err != nil {
		return nil, err
	}
	at := slices.IndexFunc(snaps, func(s snapshotInfo) bool { return s.id.String() == snapID })
	if at < 0 {
		return nil, nil
	}
	latest := snaps[slices.IndexFunc(snaps, func(s snapshotInfo) bool { return s.series() == snaps[at].series() })]
	if latest.id == snaps[at].id {
		return nil, nil
	}
	names := map[string]bool{}
	tree, err := snapshotTree(ctx, repo, latest.sn, absDir)
	if errors.Is(err, errNotInSnapshot) {
		return func(string) bool { return true }, nil // the whole folder is gone
	}
	if err != nil {
		return nil, err
	}
	for _, n := range tree.Nodes {
		names[n.Name] = true
	}
	return func(name string) bool { return !names[name] }, nil
}

// versionScan is one find-all-versions search that is going on.
type versionScan struct {
	request       string
	scanned, want int
}

// versionScans holds the searches that run, the newest last.
var versionScans struct {
	sync.Mutex
	running []*versionScan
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
	pwd, ok := backupPassword(r)
	if !ok {
		return encodeResponse(false, nil, "connect the repository first", "REPOSITORY_NOT_CONNECTED")
	}
	ctx, done := opcancel.StartOwned(context.Background(), versionsKind, req.RequestID)
	defer done()
	versions, unreadable, err := findVersions(ctx, r, pwd, req.RequestID)
	if err != nil {
		if ctx.Err() != nil {
			return encodeResponse(false, nil, "the version search was cancelled", "CANCELLED")
		}
		return locationsFailure(err)
	}
	return encodeResponse(true, map[string]any{"versions": versions, "unreadable_count": unreadable}, "", "")
}

// findVersions returns every snapshot version of r's path, newest first. Only
// snapshots the cached index has not read are opened. unreadable counts the
// snapshots that cannot be read at all. request names the search in
// FilesVersionsProgress.
func findVersions(ctx context.Context, r locations.Resolved, pwd, request string) (versions []locations.Version, unreadable int, err error) {
	ctx = repoTarget{Remote: r.Repo.Remote, Path: r.Repo.Path}.context(ctx)
	repo, err := initRepo(ctx, pwd)
	if err != nil {
		return nil, 0, repoError("open", err)
	}
	snaps, unreadable, err := repositorySnapshots(ctx, repo)
	if err != nil {
		return nil, 0, repoError("list snapshots", err)
	}
	repoTok := locations.RepositoryToken(r.Repo.Remote, r.Repo.Path)
	file := locations.VersionIndexPath(versionsDir(), repoTok, r.ID.Rel)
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

	scan := &versionScan{request: request, want: len(missing)}
	versionScans.Lock()
	versionScans.running = append(versionScans.running, scan)
	versionScans.Unlock()
	defer func() {
		versionScans.Lock()
		versionScans.running = slices.DeleteFunc(versionScans.running, func(s *versionScan) bool { return s == scan })
		versionScans.Unlock()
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
			return nil, 0, err
		}
		v, found, err := versionAt(ctx, repo, s, r, repoTok)
		if err != nil {
			return nil, 0, err
		}
		if found {
			idx.Versions = append(idx.Versions, v)
		}
		idx.Read = append(idx.Read, s.id.String())
		versionScans.Lock()
		scan.scanned++
		versionScans.Unlock()
	}
	versions = append([]locations.Version(nil), idx.Versions...)
	// Version times are whole seconds; the snapshot list keeps the full time,
	// so two backups in the same second still come out newest first.
	rank := make(map[string]int, len(snaps))
	for i, s := range snaps {
		rank[s.id.String()] = i
	}
	sort.SliceStable(versions, func(i, j int) bool {
		return rank[versions[i].Snapshot] < rank[versions[j].Snapshot]
	})
	return versions, unreadable, nil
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

// FilesVersionsProgress reports the version search that started last: whether one
// runs, its request_id, and how many of the snapshots it must read are read.
func FilesVersionsProgress() string {
	versionScans.Lock()
	defer versionScans.Unlock()
	var last versionScan
	if n := len(versionScans.running); n > 0 {
		last = *versionScans.running[n-1]
	}
	return encodeResponse(true, map[string]any{
		"active":     len(versionScans.running) > 0,
		"request_id": last.request,
		"scanned":    last.scanned,
		"total":      last.want,
	}, "", "")
}

// stageRestore copies the backup item of a restore job into the staging folder
// of s, named for the destination, and returns that item's path. A name that is
// taken there gets the snapshot date, unless the item replaces what is there.
func stageRestore(ctx context.Context, j store.TransferJob, dst locations.Resolved, s transfers.Staging) (string, error) {
	src, wait, err := resolveOrWait(j.Source)
	if err != nil {
		return "", jobError(err, wait)
	}
	staged := s.Dir
	count := &restoreCount{}
	var noRoom error
	fail := func(err error) (string, error) {
		if noRoom != nil {
			err = noRoom
		}
		return "", err
	}
	if src.ID.Kind != locations.KindSnap || src.Repo == nil {
		return fail(&locations.Error{Code: "INVALID_INPUT", Message: "only a backup item can be restored"})
	}
	pwd, ok := backupPassword(src)
	if !ok {
		return fail(&locations.Error{Code: "REPOSITORY_NOT_CONNECTED", Message: "connect the repository first"})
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
		return fail(versionLoadError(err))
	}
	restorer := client_adapter.NewRestorer(repo, sn, client_adapter.RestoreOptions{
		Overwrite: 1,
		Progress:  count,
		// The size of the item is known here, and nothing is written yet.
		Planned: func([]string) error {
			noRoom = count.fits(staged, dst)
			return noRoom
		},
	})
	stop := count.report(s.Progress)
	defer stop()
	restorer.SelectFilter = resticops.SelectionFilter([]string{"/" + src.ID.Rel})
	outcome, err := runRestorer(rctx, repo, restorer, staged)
	if err != nil {
		return fail(&locations.Error{Code: "IO_ERROR", Message: "the restore could not read the backup"})
	}
	// The item then comes with the error, so that what could be read is placed.
	var incomplete error
	if _, message := outcome.AddTo(map[string]any{}); message != "" {
		incomplete = &locations.Error{Code: "INCOMPLETE_RESTORE", Message: message}
	}

	picked := filepath.Join(staged, filepath.FromSlash(src.ID.Rel))
	if _, err := os.Lstat(picked); err != nil {
		if incomplete != nil {
			return fail(incomplete)
		}
		return fail(&locations.Error{Code: "NOT_FOUND", Message: "the item is not in the backup"})
	}
	name, target := path.Base(src.ID.Rel), s.Name
	if target == "" {
		target = name
		_, taken, err := locations.Stat(ctx, inFolder(dst, name))
		if err != nil {
			return fail(err)
		}
		if taken && !s.Replace {
			if target, err = datedName(ctx, dst, name, sn.Time); err != nil {
				return fail(err)
			}
		}
	}
	if target != name {
		renamed := filepath.Join(filepath.Dir(picked), target)
		if err := os.Rename(picked, renamed); err != nil {
			return fail(&locations.Error{Code: "IO_ERROR", Message: "the restore could not name the item"})
		}
		picked = renamed
	}
	return picked, incomplete
}

// restoreCount counts a restore as it runs.
type restoreCount struct {
	mu                      sync.Mutex
	left                    map[string]uint64 // bytes to come, per file that is not done
	bytes, total, items, of int64
	planned                 bool
}

func (c *restoreCount) AddFile(size uint64) {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.planned { // the restore began again with a fresh index
		c.left, c.bytes, c.total, c.items, c.of, c.planned = nil, 0, 0, 0, 0, false
	}
	c.of++
	c.total += int64(size)
}

func (c *restoreCount) AddProgress(name string, _ client_adapter.RestoreItemAction, written, size uint64) {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.bytes += int64(written)
	left, begun := c.left[name]
	if !begun {
		left = size
	}
	if left <= written {
		delete(c.left, name)
		c.items++
		return
	}
	if c.left == nil {
		c.left = map[string]uint64{}
	}
	c.left[name] = left - written
}

func (c *restoreCount) AddSkippedFile(string, uint64) {}
func (c *restoreCount) ReportDeletion(string)         {}

// report passes the counts to progress about once a second, until stop.
func (c *restoreCount) report(progress func(bytesDone, bytesTotal, itemsDone, itemsTotal int64)) (stop func()) {
	send := func() {
		c.mu.Lock()
		bytes, total, items, of := c.bytes, c.total, c.items, c.of
		c.mu.Unlock()
		progress(bytes, total, items, of)
	}
	tick := time.NewTicker(time.Second)
	done, ended := make(chan struct{}), make(chan struct{})
	go func() {
		defer close(ended)
		defer crash.Guard("restore progress")
		for {
			select {
			case <-tick.C:
				send()
			case <-done:
				return
			}
		}
	}()
	return func() {
		tick.Stop()
		close(done)
		<-ended
		send()
	}
}

// fits reports, once the size of a restore is known, whether the disk of dir
// has room for it.
func (c *restoreCount) fits(dir string, dst locations.Resolved) error {
	c.mu.Lock()
	need := c.total
	c.planned = true
	c.mu.Unlock()
	free, known := locations.FreeBytes(dir)
	switch {
	case !known || need <= free:
		return nil
	case dst.Remote == "local":
		return &locations.Error{Code: "DISK_FULL", Message: "there is not enough space on the destination"}
	}
	return &locations.Error{Code: "NOT_ENOUGH_SPACE", Message: "this device has no room for the temporary copy of the restore"}
}

// restoreCheckTime limits how long a check reads the size of a large folder.
// The restore itself finds out before it writes anything.
const restoreCheckTime = 10 * time.Second

// checkRestore reports whether the backup item src can be read now, and whether
// there is room for it on its way to dst.
func checkRestore(ctx context.Context, src, dst locations.Resolved) error {
	pwd, ok := backupPassword(src)
	if !ok {
		return &locations.Error{Code: "REPOSITORY_NOT_CONNECTED", Message: "connect the repository first"}
	}
	ctx = repoTarget{Remote: src.Repo.Remote, Path: src.Repo.Path}.context(ctx)
	repo, err := initRepo(ctx, pwd)
	if err != nil {
		return repoError("open for restore", err)
	}
	parsed, err := client_adapter.ParseID(src.ID.Snapshot)
	if err != nil {
		return &locations.Error{Code: "INVALID_LOCATION", Message: "invalid snapshot ID"}
	}
	sn, err := getOrLoadSnapshot(ctx, repo, src.ID.Snapshot, parsed)
	if err != nil {
		return versionLoadError(err)
	}
	tree, err := snapshotTree(ctx, repo, sn, path.Dir("/"+src.ID.Rel))
	if err != nil && !errors.Is(err, errNotInSnapshot) {
		return repoError("check a restore", err)
	}
	if tree == nil || !slices.ContainsFunc(tree.Nodes, func(n *client_adapter.Node) bool { return n.Name == path.Base(src.ID.Rel) }) {
		return &locations.Error{Code: "NOT_FOUND", Message: "the item is not in the backup"}
	}
	dir := dst.Path()
	if dst.Remote != "local" {
		dir = appdirs.CacheDir()
	}
	count := &restoreCount{}
	sized := client_adapter.NewRestorer(repo, sn, client_adapter.RestoreOptions{DryRun: true, Progress: count})
	sized.SelectFilter = resticops.SelectionFilter([]string{"/" + src.ID.Rel})
	// The restore itself goes on after such an item and names it.
	sized.Error = func(_ string, err error) error {
		if adapter.IsUnreachable(err) {
			return err
		}
		return nil
	}
	sizeCtx, cancel := context.WithTimeout(ctx, restoreCheckTime)
	defer cancel()
	if _, err := sized.RestoreTo(sizeCtx, filepath.Join(dir, "none")); err != nil && sizeCtx.Err() == nil {
		return repoError("check a restore", err)
	}
	return count.fits(dir, dst)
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

// pairSideResolved resolves a pair side ID from the database.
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
	r, err := resolvePairSide(side, true)
	var de *drive.Error
	if errors.As(err, &de) {
		return locations.Resolved{}, &locations.Error{Code: de.Code, Message: de.Message}
	}
	if err != nil {
		return locations.Resolved{}, err
	}
	r.ID.Side = id.Side
	return r, nil
}
