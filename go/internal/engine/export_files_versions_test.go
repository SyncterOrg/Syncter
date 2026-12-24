//go:build !js

package engine

import (
	"context"
	"encoding/json"
	"errors"
	"os"
	"path"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/appdirs"
	"github.com/SyncterOrg/Syncter/go/internal/backend"
	"github.com/SyncterOrg/Syncter/go/internal/crash"
	"github.com/SyncterOrg/Syncter/go/internal/drive"
	"github.com/SyncterOrg/Syncter/go/internal/locations"
	"github.com/SyncterOrg/Syncter/go/internal/resticops"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	"github.com/rclone/rclone/fs"
	"github.com/rclone/rclone/fs/operations"
	rsync "github.com/rclone/rclone/fs/sync"
	"github.com/restic/restic/pkg/client_adapter"
)

// b7Repo connects a restic repository on a temporary folder as the current
// repository, so the snapshot exports can open it. It returns the folder.
func b7Repo(t *testing.T) string {
	t.Helper()
	ctx := context.Background()
	root := t.TempDir()
	be, err := backend.NewRcloneBackend(ctx, "", root)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := resticops.InitRepository(ctx, be, "pw"); err != nil {
		t.Fatal(err)
	}
	repoStateMu.Lock()
	setCurrentLocked("local", root, parkedRepo{backend: be, pwd: "pw"})
	repoStateMu.Unlock()
	t.Cleanup(func() {
		repoStateMu.Lock()
		setCurrentLocked("", "", parkedRepo{})
		repoStateMu.Unlock()
	})
	return root
}

// b7Backup takes a snapshot of src into the connected repository.
func b7Backup(t *testing.T, src string) {
	t.Helper()
	env := decodeLocations(t, RcloneBackup(src, "pw"))
	if !env.Success {
		t.Fatalf("backup of %s: %s", src, env.Error)
	}
}

// b7Snapshots lists the snapshots of the repository at root, newest first.
func b7Snapshots(t *testing.T, root string) []snapshotInfo {
	t.Helper()
	ctx := repoTarget{Remote: "local", Path: root}.context(context.Background())
	repo, err := initRepo(ctx, "pw")
	if err != nil {
		t.Fatal(err)
	}
	snaps, _, err := repositorySnapshots(ctx, repo)
	if err != nil {
		t.Fatal(err)
	}
	return snaps
}

// b7DateName is the date part of a restored copy's name: "28 Nov", with the year
// when the version is not from this year.
func b7DateName(t time.Time) string {
	if t.Local().Year() != time.Now().Year() {
		return t.Local().Format("2 Jan 2006")
	}
	return t.Local().Format("2 Jan")
}

// b7SnapPath is the path of a source folder inside a snapshot: restic keeps
// the absolute path of what it backed up.
func b7SnapPath(src, rel string) string {
	src = strings.TrimPrefix(filepath.ToSlash(src), "/")
	if runtime.GOOS == "windows" {
		src = strings.Replace(src, ":", "", 1) // a snapshot has C/Users for C:\Users
	}
	return path.Join(src, rel)
}

// inSnapshot is the full path in a snapshot of a file on this computer.
func inSnapshot(file string) string { return "/" + b7SnapPath(file, "") }

// b7SnapLocation is the Location ID of rel in a snapshot of the repository at root.
func b7SnapLocation(root, snapID, rel string) string {
	return locations.ID{Kind: locations.KindSnap, Head: locations.RepositoryToken("local", root), Snapshot: snapID, Rel: rel}.Format()
}

// b7Items lists a folder Location to the end and returns its items.
func b7Items(t *testing.T, id string, refresh bool) []locations.Item {
	t.Helper()
	body, _ := json.Marshal(map[string]any{"id": id, "refresh": refresh})
	start := decodeLocations(t, LocationsListStart(string(body)))
	if !start.Success {
		t.Fatalf("list %s: %s (%s)", id, start.Error, start.Code)
	}
	var started struct {
		ListingID string `json:"listing_id"`
	}
	if err := json.Unmarshal(start.Data, &started); err != nil {
		t.Fatal(err)
	}
	var items []locations.Item
	deadline := time.Now().Add(20 * time.Second)
	for {
		env := decodeLocations(t, LocationsListNext(started.ListingID))
		if !env.Success {
			t.Fatalf("next %s: %s (%s)", id, env.Error, env.Code)
		}
		var batch struct {
			Items []locations.Item `json:"items"`
			Done  bool             `json:"done"`
		}
		if err := json.Unmarshal(env.Data, &batch); err != nil {
			t.Fatal(err)
		}
		items = append(items, batch.Items...)
		if batch.Done {
			return items
		}
		if time.Now().After(deadline) {
			t.Fatalf("listing %s did not finish", id)
		}
	}
}

func b7ItemByName(items []locations.Item, name string) (locations.Item, bool) {
	for _, it := range items {
		if it.Name == name {
			return it, true
		}
	}
	return locations.Item{}, false
}

// A backup view marks the items the newest snapshot no longer has.
func TestSnapshotViewMarksDeletedSince(t *testing.T) {
	t.Setenv("HOME", t.TempDir())
	t.Setenv("USERPROFILE", os.Getenv("HOME"))
	root := b7Repo(t)
	src := filepath.Join(t.TempDir(), "docs")
	if err := os.Mkdir(src, 0o755); err != nil {
		t.Fatal(err)
	}
	for _, name := range []string{"a.txt", "b.txt"} {
		if err := os.WriteFile(filepath.Join(src, name), []byte(name), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	b7Backup(t, src)
	if err := os.Remove(filepath.Join(src, "b.txt")); err != nil {
		t.Fatal(err)
	}
	b7Backup(t, src)

	snaps := b7Snapshots(t, root)
	if len(snaps) != 2 {
		t.Fatalf("snapshots = %d, want 2", len(snaps))
	}
	oldest, newest := snaps[1].id.String(), snaps[0].id.String()

	old := b7Items(t, b7SnapLocation(root, oldest, b7SnapPath(src, "")), false)
	if it, ok := b7ItemByName(old, "b.txt"); !ok || !it.DeletedSince {
		t.Errorf("old view b.txt = %+v (found %v), want deleted_since", it, ok)
	}
	if it, ok := b7ItemByName(old, "a.txt"); !ok || it.DeletedSince {
		t.Errorf("old view a.txt = %+v, want present", it)
	}
	for _, it := range old {
		if strings.Contains(it.ID, root) {
			t.Errorf("item ID names the repository folder: %s", it.ID)
		}
	}

	now := b7Items(t, b7SnapLocation(root, newest, b7SnapPath(src, "")), false)
	for _, it := range now {
		if it.DeletedSince {
			t.Errorf("newest view marks %s as deleted since", it.Name)
		}
	}
}

// A second listing of a backup folder reads its trees from the device cache,
// not from the repository.
func TestTreeCacheServesSecondListing(t *testing.T) {
	t.Setenv("HOME", t.TempDir())
	t.Setenv("USERPROFILE", os.Getenv("HOME"))
	root := b7Repo(t)
	src := filepath.Join(t.TempDir(), "photos")
	if err := os.MkdirAll(filepath.Join(src, "2026"), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(src, "2026", "x.jpg"), []byte("x"), 0o644); err != nil {
		t.Fatal(err)
	}
	b7Backup(t, src)
	snap := b7Snapshots(t, root)[0].id.String()
	id := b7SnapLocation(root, snap, b7SnapPath(src, "2026"))

	b7Items(t, id, true)
	first := treeRepositoryReads.Load()
	if first == 0 {
		t.Fatal("first listing read no tree from the repository")
	}

	treeCacheMu.Lock()
	treeCache = map[treeCacheKey]*client_adapter.Tree{}
	treeCacheMu.Unlock()
	items := b7Items(t, id, true)
	if got := treeRepositoryReads.Load(); got != first {
		t.Fatalf("second listing read %d trees from the repository, want 0", got-first)
	}
	if _, ok := b7ItemByName(items, "x.jpg"); !ok {
		t.Fatalf("second listing lost x.jpg: %+v", items)
	}
	if _, err := os.Stat(filepath.Join(appdirs.CacheDir(), "backup-trees")); err != nil {
		t.Fatalf("no tree cache folder: %v", err)
	}
}

// Find all versions lists a file and a folder in every snapshot they are in,
// newest first, and the cached index grows with a new snapshot.
func TestFindAllVersionsAcrossSnapshots(t *testing.T) {
	t.Setenv("HOME", t.TempDir())
	t.Setenv("USERPROFILE", os.Getenv("HOME"))
	root := b7Repo(t)
	src := filepath.Join(t.TempDir(), "docs")
	if err := os.MkdirAll(filepath.Join(src, "sub"), 0o755); err != nil {
		t.Fatal(err)
	}
	write := func(rel, body string) {
		if err := os.WriteFile(filepath.Join(src, filepath.FromSlash(rel)), []byte(body), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	write("f.txt", "first")
	write("sub/x.txt", "x")
	b7Backup(t, src)
	write("f.txt", "second version")
	b7Backup(t, src)
	if err := os.Remove(filepath.Join(src, "f.txt")); err != nil {
		t.Fatal(err)
	}
	b7Backup(t, src)

	newest := b7Snapshots(t, root)[0].id.String()
	versions := func(rel string) []locations.Version {
		t.Helper()
		body, _ := json.Marshal(map[string]string{"id": b7SnapLocation(root, newest, b7SnapPath(src, rel))})
		env := decodeLocations(t, FilesVersions(string(body)))
		if !env.Success {
			t.Fatalf("versions %s: %s (%s)", rel, env.Error, env.Code)
		}
		var out struct {
			Versions []locations.Version `json:"versions"`
		}
		if err := json.Unmarshal(env.Data, &out); err != nil {
			t.Fatal(err)
		}
		return out.Versions
	}

	file := versions("f.txt")
	if len(file) != 2 {
		t.Fatalf("f.txt versions = %d, want 2: %+v", len(file), file)
	}
	if file[0].Size != int64(len("second version")) || file[1].Size != int64(len("first")) {
		t.Errorf("f.txt sizes = %d, %d", file[0].Size, file[1].Size)
	}
	if file[0].Time < file[1].Time {
		t.Errorf("versions not newest first: %s then %s", file[0].Time, file[1].Time)
	}
	if file[0].IsFolder {
		t.Errorf("file version marked as folder")
	}

	folder := versions("sub")
	if len(folder) != 3 {
		t.Fatalf("sub versions = %d, want 3", len(folder))
	}
	for _, v := range folder {
		if !v.IsFolder {
			t.Errorf("folder version not marked as folder: %+v", v)
		}
	}

	fRel := b7SnapPath(src, "f.txt")
	indexFile := locations.VersionIndexPath(filepath.Join(appdirs.CacheDir(), "versions"), locations.RepositoryToken("local", root), fRel)
	if idx := locations.LoadVersionIndex(indexFile, fRel); len(idx.Read) != 3 {
		t.Fatalf("index reads = %d, want 3", len(idx.Read))
	}

	write("g.txt", "new")
	b7Backup(t, src)
	newest = b7Snapshots(t, root)[0].id.String()
	if again := versions("f.txt"); len(again) != 2 {
		t.Fatalf("f.txt versions after a new snapshot = %d, want 2", len(again))
	}
	if idx := locations.LoadVersionIndex(indexFile, fRel); len(idx.Read) != 4 {
		t.Fatalf("index reads after a new snapshot = %d, want 4", len(idx.Read))
	}
	if out := FilesVersionsProgress(); !strings.Contains(out, `"active":false`) {
		t.Errorf("progress still active after the scan: %s", out)
	}
}

// Restoring a backup item writes it next to the item of the same name, dated,
// and leaves the staging folder empty afterwards.
func TestRestoreLandsBesideExistingItem(t *testing.T) {
	home, _ := filesEnv(t)
	root := b7Repo(t)
	src := filepath.Join(t.TempDir(), "docs")
	if err := os.Mkdir(src, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(src, "a.txt"), []byte("one"), 0o644); err != nil {
		t.Fatal(err)
	}
	b7Backup(t, src)
	if err := os.WriteFile(filepath.Join(home, "a.txt"), []byte("mine"), 0o644); err != nil {
		t.Fatal(err)
	}
	snap := b7Snapshots(t, root)[0].id.String()

	if env := decodeLocations(t, TransfersStart()); !env.Success {
		t.Fatalf("start: %s", env.Error)
	}
	defer TransfersStop()
	env := decodeLocations(t, TransfersAddRestore(filesJSON(t, map[string]any{
		"id":   b7SnapLocation(root, snap, b7SnapPath(src, "a.txt")),
		"dest": "local:home",
	})))
	if !env.Success {
		t.Fatalf("restore: %s (%s)", env.Error, env.Code)
	}
	waitQueueDone(t, 1)

	if got, err := os.ReadFile(filepath.Join(home, "a.txt")); err != nil || string(got) != "mine" {
		t.Fatalf("existing a.txt changed: %q, %v", got, err)
	}
	matches, _ := filepath.Glob(filepath.Join(home, "a ("+b7DateName(b7Snapshots(t, root)[0].time)+")*.txt"))
	if len(matches) != 1 {
		t.Fatalf("dated restore copy: %v", matches)
	}
	if got, _ := os.ReadFile(matches[0]); string(got) != "one" {
		t.Fatalf("restored copy = %q", got)
	}
	if entries, _ := os.ReadDir(filepath.Join(appdirs.CacheDir(), "restore")); len(entries) != 0 {
		t.Fatalf("staging folder not emptied: %d entries", len(entries))
	}
}

// A file pin is copied once into the cache. Pinned and present are separate:
// removing the copy keeps the pin. Pins survive a restart, and unpin removes
// the copy and the pin.
func TestFilePinLifecycle(t *testing.T) {
	filesEnv(t)
	base := memoryConnection(t, "syncter-b7-pin", "keep/note.txt", "hello")
	if env := decodeLocations(t, TransfersStart()); !env.Success {
		t.Fatalf("start: %s", env.Error)
	}
	defer TransfersStop()

	pinEnv := decodeLocations(t, FilesPin(filesJSON(t, map[string]any{"id": base + "/keep/note.txt"})))
	if !pinEnv.Success {
		t.Fatalf("pin: %s (%s)", pinEnv.Error, pinEnv.Code)
	}
	pin := pinIn(t, pinEnv)
	waitPinState(t, "pinned")

	items := b7Items(t, base+"/keep", true)
	it, ok := b7ItemByName(items, "note.txt")
	if !ok || !it.Pinned || !it.Present {
		t.Fatalf("listed note.txt = %+v, want pinned and present", it)
	}
	cacheFile := filepath.Join(pinRoot(), pin.ID, "note.txt")
	if got, err := os.ReadFile(cacheFile); err != nil || string(got) != "hello" {
		t.Fatalf("cache copy = %q, %v", got, err)
	}

	if err := os.Remove(cacheFile); err != nil {
		t.Fatal(err)
	}
	it, _ = b7ItemByName(b7Items(t, base+"/keep", true), "note.txt")
	if !it.Pinned || it.Present {
		t.Fatalf("after the copy is removed: pinned=%v present=%v, want pinned without a copy", it.Pinned, it.Present)
	}
	if err := os.WriteFile(cacheFile, []byte("hello"), 0o600); err != nil {
		t.Fatal(err)
	}

	TransfersStop()
	if env := decodeLocations(t, TransfersStart()); !env.Success {
		t.Fatalf("restart: %s", env.Error)
	}
	waitPinState(t, "pinned")

	if out := FilesPins(); strings.Contains(out, appdirs.CacheDir()) {
		t.Errorf("pin output names the cache folder: %s", out)
	}
	unpin := decodeLocations(t, FilesUnpin(filesJSON(t, map[string]any{"id": base + "/keep/note.txt"})))
	if !unpin.Success {
		t.Fatalf("unpin: %s (%s)", unpin.Error, unpin.Code)
	}
	if _, err := os.Stat(filepath.Join(pinRoot(), pin.ID)); !os.IsNotExist(err) {
		t.Errorf("cache copy still there after unpin: %v", err)
	}
	var list struct {
		Pins []any `json:"pins"`
	}
	_ = json.Unmarshal(decodeLocations(t, FilesPins()).Data, &list)
	if len(list.Pins) != 0 {
		t.Errorf("pins after unpin = %d", len(list.Pins))
	}
	if env := decodeLocations(t, FilesUnpin(filesJSON(t, map[string]any{"id": base + "/keep/note.txt"}))); env.Code != "NOT_FOUND" {
		t.Errorf("second unpin code = %q, want NOT_FOUND", env.Code)
	}
}

// waitPinState polls until the one pin has the state.
func waitPinState(t *testing.T, state string) {
	t.Helper()
	deadline := time.Now().Add(20 * time.Second)
	for {
		var out struct {
			Pins []struct {
				State string `json:"state"`
			} `json:"pins"`
		}
		_ = json.Unmarshal(decodeLocations(t, FilesPins()).Data, &out)
		if len(out.Pins) == 1 && out.Pins[0].State == state {
			return
		}
		if time.Now().After(deadline) {
			t.Fatalf("pin did not reach %q: %+v", state, out.Pins)
		}
		time.Sleep(10 * time.Millisecond)
	}
}

// The pin limit makes a new pin wait; raising the limit starts it.
func TestPinLimitMakesNewPinWait(t *testing.T) {
	filesEnv(t)
	base := memoryConnection(t, "syncter-b7-limit", "keep/big.txt", "hello")
	if env := decodeLocations(t, TransfersStart()); !env.Success {
		t.Fatalf("start: %s", env.Error)
	}
	defer TransfersStop()

	if env := decodeLocations(t, FilesSetPinLimit(`{"limit_bytes":1}`)); !env.Success {
		t.Fatalf("limit: %s", env.Error)
	}
	if env := decodeLocations(t, FilesPin(filesJSON(t, map[string]any{"id": base + "/keep/big.txt"}))); !env.Success {
		t.Fatalf("pin: %s (%s)", env.Error, env.Code)
	}
	time.Sleep(300 * time.Millisecond)
	var out struct {
		Pins []struct {
			State string `json:"state"`
		} `json:"pins"`
	}
	_ = json.Unmarshal(decodeLocations(t, FilesPins()).Data, &out)
	if len(out.Pins) != 1 || out.Pins[0].State != "pending" {
		t.Fatalf("pin over the limit = %+v, want pending", out.Pins)
	}
	list := decodeLocations(t, TransfersList())
	if !strings.Contains(string(list.Data), `"state":"queued"`) {
		t.Fatalf("pin job not waiting: %s", list.Data)
	}

	if env := decodeLocations(t, FilesSetPinLimit(`{"limit_bytes":0}`)); !env.Success {
		t.Fatalf("clear limit: %s", env.Error)
	}
	waitPinState(t, "pinned")
}

// b7FakeSyncRunner stands in for the folder sync engine, which this package
// cannot import. A dry run copies nothing; a real run copies the source folder
// into the destination folder.
func b7FakeSyncRunner(t *testing.T) *[]bool {
	t.Helper()
	calls := &[]bool{}
	prev := folderSyncRun
	SetFolderSyncRunner(func(ctx context.Context, st *store.Store, pairID string, dryRun bool) (store.SyncRun, error) {
		*calls = append(*calls, dryRun)
		p, err := st.SyncPair(pairID)
		if err != nil {
			return store.SyncRun{}, err
		}
		run := store.SyncRun{ID: "run-" + pairID, PairID: pairID, DryRun: dryRun, Status: "done"}
		if dryRun {
			return run, nil
		}
		var srcEnds []drive.PairEndpoint
		var dstEnds []drive.PairEndpoint
		_ = json.Unmarshal(p.Sources, &srcEnds)
		_ = json.Unmarshal(p.Destinations, &dstEnds)
		src, dst := srcEnds[0], dstEnds[0]
		fromPath := src.LocalPath + src.Path
		if src.Kind != "local" {
			fromPath = src.RemoteName + ":" + src.Path
		}
		from, err := fs.NewFs(ctx, fromPath)
		if err != nil {
			return store.SyncRun{}, err
		}
		to, err := fs.NewFs(ctx, dst.LocalPath)
		if err != nil {
			return store.SyncRun{}, err
		}
		if err := rsync.CopyDir(ctx, to, from, false); err != nil {
			return store.SyncRun{}, err
		}
		return run, nil
	})
	t.Cleanup(func() { folderSyncRun = prev })
	return calls
}

// A folder pin is a hidden one-way copy pair: it fills the cache folder, and
// unpin removes the pair with the copy.
func TestFolderPinUsesSyncPair(t *testing.T) {
	filesEnv(t)
	b7FakeSyncRunner(t)
	base := memoryConnection(t, "syncter-b7-folder", "docs/one.txt", "one")
	memoryConnection(t, "syncter-b7-folder", "docs/two.txt", "two")
	if env := decodeLocations(t, TransfersStart()); !env.Success {
		t.Fatalf("start: %s", env.Error)
	}
	defer TransfersStop()

	pinEnv := decodeLocations(t, FilesPin(filesJSON(t, map[string]any{"id": base + "/docs"})))
	if !pinEnv.Success {
		t.Fatalf("pin folder: %s (%s)", pinEnv.Error, pinEnv.Code)
	}
	pin := pinIn(t, pinEnv)
	waitPinState(t, "pinned")

	for name, want := range map[string]string{"one.txt": "one", "two.txt": "two"} {
		if got, err := os.ReadFile(filepath.Join(pinRoot(), pin.ID, name)); err != nil || string(got) != want {
			t.Fatalf("cache %s = %q, %v", name, got, err)
		}
	}
	st, err := openDriveStore()
	if err != nil {
		t.Fatal(err)
	}
	if _, err := st.SyncPair("pin-" + pin.ID); err != nil {
		t.Fatalf("hidden pair missing: %v", err)
	}
	st.Close()

	if env := decodeLocations(t, FilesUnpin(filesJSON(t, map[string]any{"id": base + "/docs"}))); !env.Success {
		t.Fatalf("unpin folder: %s", env.Error)
	}
	if _, err := os.Stat(filepath.Join(pinRoot(), pin.ID)); !os.IsNotExist(err) {
		t.Errorf("folder copy still there: %v", err)
	}
	st, _ = openDriveStore()
	if p, err := st.SyncPair("pin-" + pin.ID); err == nil {
		t.Errorf("hidden pair still there after unpin: %+v", p.ID)
	}
	st.Close()
}

// A sync job runs its pair through the sync engine; a dry run is marked as one.
func TestSyncNowAndDryRunAreQueued(t *testing.T) {
	filesEnv(t)
	calls := b7FakeSyncRunner(t)
	if env := decodeLocations(t, TransfersStart()); !env.Success {
		t.Fatalf("start: %s", env.Error)
	}
	defer TransfersStop()
	src := t.TempDir()
	dst := t.TempDir()
	if err := os.WriteFile(filepath.Join(src, "a.txt"), []byte("a"), 0o644); err != nil {
		t.Fatal(err)
	}
	saveLocalPair(t, "pairsync1", src, dst)

	dry := decodeLocations(t, TransfersAddSync(`{"pair":"pairsync1","dry_run":true}`))
	if !dry.Success {
		t.Fatalf("dry run: %s (%s)", dry.Error, dry.Code)
	}
	waitQueueDone(t, 1)
	if _, err := os.Stat(filepath.Join(dst, "a.txt")); !os.IsNotExist(err) {
		t.Fatalf("dry run copied a file: %v", err)
	}
	now := decodeLocations(t, TransfersAddSync(`{"pair":"pairsync1"}`))
	if !now.Success {
		t.Fatalf("sync now: %s (%s)", now.Error, now.Code)
	}
	waitQueueDone(t, 2)
	if got, err := os.ReadFile(filepath.Join(dst, "a.txt")); err != nil || string(got) != "a" {
		t.Fatalf("sync now copy = %q, %v", got, err)
	}
	if len(*calls) != 2 || !(*calls)[0] || (*calls)[1] {
		t.Fatalf("runner calls = %v, want dry run then real run", *calls)
	}
}

// saveLocalPair stores a sync pair between two folders on this device.
func saveLocalPair(t *testing.T, id, a, b string) {
	t.Helper()
	src, _ := json.Marshal([]drive.PairEndpoint{{Kind: "local", LocalPath: a}})
	dst, _ := json.Marshal([]drive.PairEndpoint{{Kind: "local", LocalPath: b}})
	st, err := openDriveStore()
	if err != nil {
		t.Fatal(err)
	}
	defer st.Close()
	if err := st.SaveSyncPair(store.SyncPair{ID: id, Name: id, Mode: "copy", Enabled: true,
		ScheduleType: "manual", Sources: src, Destinations: dst, EncryptionMode: "none"}); err != nil {
		t.Fatal(err)
	}
}

// A pair lists one merged view: synced, pending on one side, and a conflict.
func TestPairListingShowsStatuses(t *testing.T) {
	filesEnv(t)
	a, b := t.TempDir(), t.TempDir()
	mtime := time.Date(2026, 1, 2, 3, 4, 5, 0, time.UTC)
	for dir, names := range map[string][]string{a: {"same.txt", "onlyA.txt", "clash.txt"}, b: {"same.txt", "onlyB.txt", "clash.txt"}} {
		for _, n := range names {
			p := filepath.Join(dir, n)
			body := "content"
			if n == "clash.txt" && dir == b {
				body = "other content"
			}
			if err := os.WriteFile(p, []byte(body), 0o644); err != nil {
				t.Fatal(err)
			}
			if err := os.Chtimes(p, mtime, mtime); err != nil {
				t.Fatal(err)
			}
		}
	}
	saveLocalPair(t, "pairstat1", a, b)
	st, err := openDriveStore()
	if err != nil {
		t.Fatal(err)
	}
	if err := st.SaveSyncConflict(store.SyncConflict{ID: "conf1", PairID: "pairstat1", RunID: "run-x",
		Path: "clash.txt", LocalMetaJSON: "{}"}); err != nil {
		t.Fatalf("conflict: %v", err)
	}
	st.Close()

	items := b7Items(t, "pair:pairstat1/a", true)
	want := map[string]string{
		"same.txt":  "synced",
		"onlyA.txt": "pending",
		"onlyB.txt": "pending",
		"clash.txt": "conflict",
	}
	if len(items) != len(want) {
		t.Fatalf("merged items = %+v", items)
	}
	for _, it := range items {
		if want[it.Name] != it.Status {
			t.Errorf("%s status = %q, want %q", it.Name, it.Status, want[it.Name])
		}
	}
	if it, _ := b7ItemByName(items, "onlyB.txt"); !strings.HasPrefix(it.ID, "pair:pairstat1/b/") {
		t.Errorf("b-only item ID = %s, want side b", it.ID)
	}
	if env := decodeLocations(t, LocationsListStart(`{"id":"pair:pairstat1/a","recursive":true}`)); env.Code != "INVALID_INPUT" {
		t.Errorf("recursive pair listing code = %q", env.Code)
	}
}

// A build that panics ends: the next call for the place does not wait for it.
func TestNameIndexGoesOnAfterAPanic(t *testing.T) {
	if runtime.GOOS == "windows" {
		t.Skip("see TestIndexReloadGoesOnAfterAPanic")
	}
	filesEnv(t)
	broken := locations.Resolved{ID: locations.ID{Kind: locations.KindSnap, Head: "gone", Snapshot: "0"}} // no repository
	if _, err := buildIndex(broken, ""); !errors.Is(err, crash.Err) {
		t.Fatalf("build = %v, want %v", err, crash.Err)
	}
	ended := make(chan struct{})
	go func() {
		defer close(ended)
		stopIndexRun(indexPlace(broken.ID))
	}()
	select {
	case <-ended:
	case <-time.After(5 * time.Second):
		t.Fatal("the broken build still blocks its place")
	}
}

// An index reload that panics does not stop the reloads of other backups.
func TestIndexReloadGoesOnAfterAPanic(t *testing.T) {
	if runtime.GOOS == "windows" {
		t.Skip("on some processors Windows needs more than the small stack of a new goroutine to report a nil pointer, and Go then ends the process")
	}
	ended := make(chan error, 2)
	for range 2 {
		go func() {
			var err error
			defer func() { ended <- err }()
			defer crash.Catch("index reload", &err)
			err = resticops.WithIndexReload(context.Background(), nil, func() error { return errors.New("blob not found in repository") })
		}()
	}
	for range 2 {
		select {
		case err := <-ended:
			if !errors.Is(err, crash.Err) {
				t.Fatalf("reload = %v, want %v", err, crash.Err)
			}
		case <-time.After(5 * time.Second):
			t.Fatal("the second reload still waits for the first")
		}
	}
}

// The name index finds a name, sees a rename after a refresh, and removes its
// names when it is turned off. Local folders are refused.
func TestNameIndexOnSearchRefreshOff(t *testing.T) {
	filesEnv(t)
	base := memoryConnection(t, "syncter-b7-index", "docs/report.txt", "body")
	on := decodeLocations(t, FilesIndexOn(filesJSON(t, map[string]any{"id": base})))
	if !on.Success {
		t.Fatalf("index on: %s (%s)", on.Error, on.Code)
	}
	if hits := searchNames(t, "report"); len(hits) != 1 || hits[0].ID != base+"/docs/report.txt" {
		t.Fatalf("search report = %+v", hits)
	}

	f, err := fs.NewFs(context.Background(), "syncter-b7-index:")
	if err != nil {
		t.Fatal(err)
	}
	if err := operations.MoveFile(context.Background(), f, f, "docs/final.txt", "docs/report.txt"); err != nil {
		t.Fatal(err)
	}
	b7Items(t, base+"/docs", true)
	if hits := searchNames(t, "report"); len(hits) != 0 {
		t.Fatalf("old name still indexed: %+v", hits)
	}
	if hits := searchNames(t, "final"); len(hits) != 1 {
		t.Fatalf("renamed file not indexed: %+v", hits)
	}
	if hits := searchNames(t, "%"); len(hits) != 0 {
		t.Fatalf("wildcard matched names: %+v", hits)
	}

	off := decodeLocations(t, FilesIndexOff(filesJSON(t, map[string]any{"id": base})))
	if !off.Success {
		t.Fatalf("index off: %s", off.Error)
	}
	if env := decodeLocations(t, FilesSearch(`{"query":"final"}`)); env.Code != "INDEX_OFF" {
		t.Fatalf("search with no index = %s (%s), want INDEX_OFF", env.Data, env.Code)
	}

	local := decodeLocations(t, FilesIndexOn(`{"id":"local:home"}`))
	if local.Code != "INVALID_INPUT" {
		t.Fatalf("local folder index code = %q, want INVALID_INPUT", local.Code)
	}
}

func searchNames(t *testing.T, query string) []indexOutput {
	t.Helper()
	env := decodeLocations(t, FilesSearch(filesJSON(t, map[string]any{"query": query})))
	if !env.Success {
		t.Fatalf("search %q: %s (%s)", query, env.Error, env.Code)
	}
	var out struct {
		Results []indexOutput `json:"results"`
	}
	if err := json.Unmarshal(env.Data, &out); err != nil {
		t.Fatal(err)
	}
	return out.Results
}
