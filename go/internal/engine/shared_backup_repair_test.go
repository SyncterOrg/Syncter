//go:build !js

package engine

import (
	"archive/zip"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"
	"time"

	syncterrclone "github.com/SyncterOrg/Syncter/go/internal/rclone"
	"github.com/SyncterOrg/Syncter/go/internal/resticops"
	"github.com/restic/restic/pkg/client_adapter"
	"golang.org/x/sync/singleflight"
)

// healthy fails the test when a full check of the backup finds a fault.
func (b *sharedBackup) healthy() {
	b.t.Helper()
	res, err := resticops.Check(context.Background(), b.otherDevice(), true)
	if err != nil || !res.Healthy {
		b.t.Fatalf("check = %+v, %v; want a healthy backup", res, err)
	}
}

func TestCleanUpStopsWhenVersionsCannotBeListed(t *testing.T) {
	b := newFlakyBackup(t)
	b.write("a.txt", strings.Repeat("first ", 5000))
	b.backup()
	data := len(b.files("data"))
	failed := failListingOnce("snapshots")
	res := b.prune()
	flakyListing.Store(nil)
	if !failed.Load() {
		t.Fatal("the listing did not fail")
	}
	if got := len(b.files("data")); got != data {
		t.Fatalf("%d of %d data files are left; clean-up = %+v", got, data, res)
	}
	b.healthy()
}

func TestRepairKeepsVersionsWhenTheNetworkFails(t *testing.T) {
	b := newFlakyBackup(t)
	b.write("a.txt", strings.Repeat("first ", 5000))
	b.backup()
	for _, kind := range []string{"index", "snapshots"} {
		failListingOnce(kind)
		b.call(ResticRepairSnapshots, map[string]any{"forget": true, "confirm": true})
		flakyListing.Store(nil)
		if n := len(b.files("snapshots")); n != 1 {
			t.Fatalf("%d versions left after a failed listing of %s, want 1", n, kind)
		}
	}
	b.healthy()
}

// The mount folder of an unplugged drive is still there, but empty.
func TestBackupIntoAnEmptyMountFolder(t *testing.T) {
	b := newSharedBackup(t, "local")
	b.write("a.txt", "first")
	b.backup()
	entries, err := os.ReadDir(b.dir)
	if err != nil {
		t.Fatal(err)
	}
	away := t.TempDir()
	for _, entry := range entries {
		if err := os.Rename(filepath.Join(b.dir, entry.Name()), filepath.Join(away, entry.Name())); err != nil {
			t.Fatal(err)
		}
	}
	b.write("new.txt", "new")
	res := b.call(backupExport, map[string]any{"sources": []string{b.src}})
	if res.Success || res.Code != "REPOSITORY_DOES_NOT_EXIST" {
		t.Fatalf("backup = %+v, want REPOSITORY_DOES_NOT_EXIST", res)
	}
	if left := filesBelow(t, b.dir); len(left) != 0 {
		t.Fatalf("%d files were written into the mount folder", len(left))
	}
}

// halfWritten leaves a cut-off file as a power cut or a pulled drive does.
func (b *sharedBackup) halfWritten(kind string) {
	b.t.Helper()
	sum := sha256.Sum256([]byte("whole file " + kind))
	writeTestFile(b.t, filepath.Join(b.dir, kind, hex.EncodeToString(sum[:])), "half of an encrypted file")
}

func TestRepairIndexWithADamagedIndexFile(t *testing.T) {
	b := newSharedBackup(t, "local")
	b.write("a.txt", "a")
	b.backup()
	forgetConnections(t)
	b.halfWritten("index")
	b.mustCall(ResticRepairIndex, map[string]any{"confirm": true})
	b.write("b.txt", "b")
	b.backup()
	b.healthy()
}

func TestRepairVersionsWithADamagedVersionFile(t *testing.T) {
	b := newSharedBackup(t, "local")
	b.write("a.txt", "a")
	b.backup()
	forgetConnections(t)
	b.halfWritten("snapshots")
	b.write("b.txt", "b")
	b.backup() // goes on without the damaged one

	list := RcloneGetSnapshotSummariesBatch(mustJSON(map[string]any{
		"remote": b.remote, "path": b.dir, "password": sharedPassword, "snapshotIDs": b.names("snapshots"),
	}))
	var env struct {
		Success         bool             `json:"success"`
		Data            []map[string]any `json:"data"`
		UnreadableCount int              `json:"unreadable_count"`
	}
	if err := json.Unmarshal([]byte(list), &env); err != nil || !env.Success || len(env.Data) != 2 || env.UnreadableCount != 1 {
		t.Fatalf("version list = %s, want 2 versions and 1 unreadable", list)
	}

	dry := b.mustCall(ResticRepairSnapshots, map[string]any{"dry_run": true, "forget": true, "confirm": true})
	if dry.Data["unreadable_count"] != float64(1) || dry.Data["changed_count"] != float64(0) || len(b.files("snapshots")) != 3 {
		t.Fatalf("dry run = %v with %d versions left", dry.Data, len(b.files("snapshots")))
	}
	b.mustCall(ResticRepairSnapshots, map[string]any{"confirm": true})
	if n := len(b.files("snapshots")); n != 3 {
		t.Fatalf("%d version files, want 3: nobody asked to remove the damaged one", n)
	}
	b.mustCall(ResticRepairSnapshots, map[string]any{"forget": true, "confirm": true})
	if n := len(b.files("snapshots")); n != 2 {
		t.Fatalf("%d version files, want the 2 good ones", n)
	}
	b.healthy()
}

func (b *sharedBackup) names(kind string) []string {
	var out []string
	for _, path := range b.files(kind) {
		out = append(out, filepath.Base(path))
	}
	return out
}

func TestDamagedLockFileIsExplained(t *testing.T) {
	b := newSharedBackup(t, "local")
	b.write("a.txt", "a")
	b.halfWritten("locks")
	started := time.Now()
	res := b.call(backupExport, map[string]any{"sources": []string{b.src}})
	if res.Success || res.Code != "LOCK_DAMAGED" || strings.Contains(res.Error, "restic") {
		t.Fatalf("backup = %+v, want LOCK_DAMAGED without a command to run", res)
	}
	if took := time.Since(started); took > 30*time.Second {
		t.Fatalf("the answer took %s", took)
	}
	b.mustCall(ResticUnlock, map[string]any{"remove_all": true, "confirm": true})
	b.backup()
}

func TestRewriteKeepsEmptyFolders(t *testing.T) {
	b := newSharedBackup(t, "local")
	b.write("a.txt", "x")
	b.write("secret.txt", "y")
	if err := os.Mkdir(filepath.Join(b.src, "empty"), 0o755); err != nil {
		t.Fatal(err)
	}
	edited := b.exclude(b.backup(), "secret.txt")
	dst := t.TempDir()
	b.mustCall(RcloneRestoreAdvanced, map[string]any{"snapshot_id": edited, "destination": dst})
	root := filepath.Join(dst, inSnapshot(b.src))
	if _, err := os.Stat(filepath.Join(root, "secret.txt")); !os.IsNotExist(err) {
		t.Fatalf("secret.txt: %v, want it left out", err)
	}
	for _, name := range []string{"a.txt", "empty"} {
		if _, err := os.Stat(filepath.Join(root, name)); err != nil {
			t.Fatal(err)
		}
	}
}

// exclude leaves one file out of a version and returns the new version.
func (b *sharedBackup) exclude(id, name string) string {
	b.t.Helper()
	before := b.names("snapshots")
	b.mustCall(RcloneRewriteSnapshot, map[string]any{"snapshot_id": id, "exclude_paths": []string{inSnapshot(filepath.Join(b.src, name))}})
	for _, other := range b.names("snapshots") {
		if !slices.Contains(before, other) {
			return other
		}
	}
	b.t.Fatal("no new version")
	return ""
}

func TestCopyTakesEveryVersionOnce(t *testing.T) {
	from := newSharedBackup(t, "local")
	from.write("a.txt", "x")
	from.write("secret.txt", "y")
	id := from.backup()
	edited := from.exclude(id, "secret.txt")
	from.halfWritten("snapshots")
	to := newSharedBackup(t, "local")
	copyAll := func(ids ...string) restoreTestResult {
		t.Helper()
		res := decodeRestoreResult(t, ResticCopy(mustJSON(map[string]any{
			"source_remote": "local", "source_path": from.dir, "source_password": sharedPassword,
			"destination_remote": "local", "destination_path": to.dir, "destination_password": sharedPassword,
			"snapshot_ids": ids,
		})))
		if !res.Success {
			t.Fatalf("copy = %+v", res)
		}
		return res
	}
	for range 2 {
		copyAll(edited)
	}
	if n := len(to.files("snapshots")); n != 1 {
		t.Fatalf("%d copies of the edited version, want 1", n)
	}
	// The untouched original is another version than the edited one.
	copyAll(id)
	res := copyAll()
	if n := len(to.files("snapshots")); n != 2 {
		t.Fatalf("%d versions at the destination, want 2", n)
	}
	if res.Data["unreadable_count"] != float64(1) {
		t.Fatalf("copy = %v, want the damaged version counted", res.Data)
	}
	to.healthy()
}

func (b *sharedBackup) extract(id, name string) (path string, res restoreTestResult) {
	b.t.Helper()
	res = b.call(RcloneExtractFileWithProgress, map[string]any{"snapshot_id": id, "file_path": inSnapshot(filepath.Join(b.src, name))})
	path, _ = res.Data["local_path"].(string)
	return path, res
}

func TestEditedCopyIsNotTheBackupsFile(t *testing.T) {
	b := newSharedBackup(t, "local")
	b.write("a.txt", "from the backup")
	id := b.backup()
	first, _ := b.extract(id, "a.txt")
	if again, _ := b.extract(id, "a.txt"); again != first {
		t.Fatal("an untouched copy was taken out again")
	}
	if err := os.WriteFile(first, []byte("edited in an app"), 0o600); err != nil {
		t.Fatal(err)
	}
	second, res := b.extract(id, "a.txt")
	if got, _ := os.ReadFile(second); string(got) != "from the backup" {
		t.Fatalf("content = %q (%+v), want the backup's", got, res)
	}
	if got, _ := os.ReadFile(first); string(got) != "edited in an app" {
		t.Fatalf("the edited copy is now %q", got)
	}
}

func TestFailedExtractionLeavesNothing(t *testing.T) {
	b := newSharedBackup(t, "local")
	b.write("big.bin", string(randomBytes(9, 300000)))
	id := b.backup()
	removeFile(t, b.bigPacks(200000)[0])
	before, _ := os.ReadDir(decryptedRoot())
	if _, res := b.extract(id, "big.bin"); res.Success {
		t.Fatalf("extraction = %+v, want an error", res)
	}
	after, _ := os.ReadDir(decryptedRoot())
	if len(after) != len(before) {
		t.Fatalf("%d folders before, %d after", len(before), len(after))
	}
}

func TestOldDecryptedFilesAreRemoved(t *testing.T) {
	old, fresh := filepath.Join(decryptedRoot(), "old"), filepath.Join(decryptedRoot(), "fresh")
	writeTestFile(t, filepath.Join(old, "a.txt"), "a")
	writeTestFile(t, filepath.Join(fresh, "a.txt"), "a")
	t.Cleanup(func() { _ = os.RemoveAll(old); _ = os.RemoveAll(fresh) })
	yesterday := time.Now().Add(-25 * time.Hour)
	if err := os.Chtimes(old, yesterday, yesterday); err != nil {
		t.Fatal(err)
	}
	removeOldDecrypted(time.Now())
	if _, err := os.Stat(old); !os.IsNotExist(err) {
		t.Fatalf("old folder: %v, want it gone", err)
	}
	if _, err := os.Stat(fresh); err != nil {
		t.Fatal(err)
	}
}

// A folder was looked at before the clean-up, so its listing is still known
// while the index of the open backup is not.
func TestOpenAFileAfterACleanUp(t *testing.T) {
	b := newSharedBackup(t, "local")
	b.write("a.txt", strings.Repeat("first ", 5000))
	first := b.backup()
	b.write("a.txt", strings.Repeat("second ", 5000))
	id := b.backup()
	b.mustCall(RcloneExportSnapshotArchive, map[string]any{"snapshot_id": id, "output_path": filepath.Join(t.TempDir(), "all.zip")})
	b.mustCall(RcloneForgetSnapshots, map[string]any{"snapshot_ids": []string{first}})
	if res := b.prune(); !res.Success {
		t.Fatalf("clean-up = %+v", res)
	}
	if path, res := b.extract(id, "a.txt"); path == "" {
		t.Fatalf("open = %+v", res)
	}
	if res := b.prune(); !res.Success {
		t.Fatalf("second clean-up = %+v", res)
	}
}

// Another device saved a file and this device already knows its folder.
func TestOpenAFileOfAnotherDevice(t *testing.T) {
	b := newSharedBackup(t, "local")
	b.write("a.txt", "first")
	b.backup()
	b.write("b.txt", "second content")
	other := b.otherDevice()
	id := b.saveFrom(other)
	ctx := repoTarget{Remote: b.remote, Path: b.dir}.context(context.Background())
	parsed, _ := client_adapter.ParseID(id)
	sn, err := client_adapter.LoadSnapshot(ctx, other, parsed)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := loadTreeAtPath(ctx, other, id, sn.Tree, inSnapshot(b.src)); err != nil {
		t.Fatal(err)
	}
	path, res := b.extract(id, "b.txt")
	if got, _ := os.ReadFile(path); string(got) != "second content" {
		t.Fatalf("open = %+v, content %q", res, got)
	}
}

func TestZipKeepsLinksAndTheFileThatWasThere(t *testing.T) {
	b := newSharedBackup(t, "local")
	b.write("a.txt", string(randomBytes(5, 300000)))
	if err := os.Symlink("a.txt", filepath.Join(b.src, "link")); err != nil {
		t.Skip(err)
	}
	id := b.backup()
	target := filepath.Join(t.TempDir(), "backup.zip")
	export := func() restoreTestResult {
		return b.call(RcloneExportSnapshotArchive, map[string]any{"snapshot_id": id, "output_path": target})
	}
	if res := export(); !res.Success || res.Data["skipped_count"] != float64(0) || res.Data["file_count"] != float64(1) {
		t.Fatalf("export = %+v", res)
	}
	archive, err := zip.OpenReader(target)
	if err != nil {
		t.Fatal(err)
	}
	links := 0
	for _, entry := range archive.File {
		if entry.Mode()&os.ModeSymlink == 0 {
			continue
		}
		links++
		r, err := entry.Open()
		if err != nil {
			t.Fatal(err)
		}
		if to, _ := io.ReadAll(r); string(to) != "a.txt" {
			t.Fatalf("link to %q", to)
		}
		_ = r.Close()
	}
	_ = archive.Close()
	if links != 1 {
		t.Fatalf("%d links in the ZIP, want 1", links)
	}

	good, _ := os.ReadFile(target)
	removeFile(t, b.bigPacks(200000)[0])
	if res := export(); res.Success {
		t.Fatalf("export = %+v, want an error", res)
	}
	if now, _ := os.ReadFile(target); string(now) != string(good) {
		t.Fatal("a failed export changed the ZIP that was there")
	}
	if entries, _ := os.ReadDir(filepath.Dir(target)); len(entries) != 1 {
		t.Fatalf("%d files beside the ZIP, want none", len(entries)-1)
	}
}

func TestKeyErrorsSayWhy(t *testing.T) {
	b := newSharedBackup(t, "local")
	if res := b.call(ResticListKeys, map[string]any{"password": "wrong"}); res.Code != "WRONG_PASSWORD" {
		t.Fatalf("wrong password = %+v", res)
	}
	err := readLocked(context.Background(), b.otherDevice(), func(context.Context) error {
		if res := b.call(ResticAddKey, map[string]any{"new_password": "another"}); res.Code != "REPO_LOCK_ERROR" {
			t.Errorf("add a key while the backup is read = %+v, want REPO_LOCK_ERROR", res)
		}
		return nil
	})
	if err != nil {
		t.Fatal(err)
	}
	b.mustCall(ResticAddKey, map[string]any{"new_password": "another"})
}

func TestSharedWorkOutlivesTheCallerThatStartedIt(t *testing.T) {
	var group singleflight.Group
	started, finish := make(chan struct{}), make(chan struct{})
	work := func(ctx context.Context) (string, error) {
		close(started)
		<-finish
		return "opened", ctx.Err()
	}
	ctx, cancel := context.WithCancel(context.Background())
	firstErr := make(chan error, 1)
	go func() {
		_, _, err := doShared(ctx, &group, "k", work)
		firstErr <- err
	}()
	<-started
	second := make(chan string, 1)
	go func() {
		value, _, err := doShared(context.Background(), &group, "k", work)
		second <- fmt.Sprint(value, err)
	}()
	time.Sleep(50 * time.Millisecond) // the second one waits
	cancel()
	if err := <-firstErr; err != context.Canceled {
		t.Fatalf("cancelled caller got %v", err)
	}
	close(finish)
	if got := <-second; got != "opened<nil>" {
		t.Fatalf("waiting caller got %s", got)
	}
}

func TestTreeCacheHasALimit(t *testing.T) {
	clearBrowseCaches()
	t.Cleanup(clearBrowseCaches)
	treeCacheMu.Lock()
	defer treeCacheMu.Unlock()
	for i := range 5 {
		var id client_adapter.ID
		id[0] = byte(i)
		storeTreeLocked(treeCacheKey{treeID: id}, &client_adapter.Tree{Nodes: make([]*client_adapter.Node, maxTreeCacheNodes/2)})
	}
	if len(treeCache) != 2 || treeCacheNodes != maxTreeCacheNodes {
		t.Fatalf("%d trees with %d nodes are kept", len(treeCache), treeCacheNodes)
	}
}

func TestSharingAFileReplacesNothing(t *testing.T) {
	dstDir, srcDir := t.TempDir(), t.TempDir()
	writeTestFile(t, filepath.Join(srcDir, "report.pdf"), "new report")
	name := func() string {
		t.Helper()
		ctx := context.Background()
		dst, err := syncterrclone.NewRcloneFS(ctx, "local", dstDir)
		if err != nil {
			t.Fatal(err)
		}
		src, err := syncterrclone.NewRcloneFS(ctx, "local", srcDir)
		if err != nil {
			t.Fatal(err)
		}
		got, err := freeRemoteName(ctx, dst, src, "report.pdf", "report.pdf")
		if err != nil {
			t.Fatal(err)
		}
		return got
	}
	if got := name(); got != "report.pdf" {
		t.Fatalf("name = %q", got)
	}
	writeTestFile(t, filepath.Join(dstDir, "report.pdf"), "another report")
	if got := name(); got != "report (2).pdf" {
		t.Fatalf("name = %q, want a free one", got)
	}
	writeTestFile(t, filepath.Join(dstDir, "report (2).pdf"), "new report")
	info, _ := os.Stat(filepath.Join(srcDir, "report.pdf"))
	if err := os.Chtimes(filepath.Join(dstDir, "report (2).pdf"), info.ModTime(), info.ModTime()); err != nil {
		t.Fatal(err)
	}
	if got := name(); got != "report (2).pdf" {
		t.Fatalf("name = %q, want the one this file already has", got)
	}
}
