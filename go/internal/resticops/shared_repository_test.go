package resticops

import (
	"context"
	"io/fs"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
	"time"

	"github.com/restic/restic/pkg/client_adapter"
)

func openRepository(t *testing.T, root string) *client_adapter.Repository {
	t.Helper()
	repo, err := OpenRepository(context.Background(), newBackend(t, root), testPassword, OpenOptions{})
	if err != nil {
		t.Fatal(err)
	}
	return repo
}

// lockedBackup backs up the way the app does: with a fresh index, under a lock.
func lockedBackup(t *testing.T, repo *client_adapter.Repository, src string) client_adapter.ID {
	t.Helper()
	unlock, _, err := LockForBackup(context.Background(), repo)
	if err != nil {
		t.Fatal(err)
	}
	defer unlock()
	return backup(t, repo, src)
}

func shortLockWait(t *testing.T) {
	t.Helper()
	old := client_adapter.RepositoryLockRetry
	client_adapter.RepositoryLockRetry = 10 * time.Millisecond
	t.Cleanup(func() { client_adapter.RepositoryLockRetry = old })
}

// One device keeps the repository open while another one uploads data without
// a version (a cancelled backup). A clean-up on the first device must not
// delete data that the other's index still lists: its next backup builds on it.
func TestPruneSeesDataOfOtherDevices(t *testing.T) {
	ctx := context.Background()
	root := t.TempDir()
	if _, err := InitRepository(ctx, newBackend(t, root), testPassword); err != nil {
		t.Fatal(err)
	}
	keptOpen := openRepository(t, root)
	lockedBackup(t, keptOpen, writeSource(t))

	other := openRepository(t, root)
	src := t.TempDir()
	if err := os.WriteFile(filepath.Join(src, "photo.raw"), []byte(strings.Repeat("other device ", 9000)), 0o644); err != nil {
		t.Fatal(err)
	}
	id := lockedBackup(t, other, src)
	if _, err := ForgetSnapshots(ctx, other, []string{id.String()}); err != nil {
		t.Fatal(err)
	}

	if _, err := Prune(ctx, keptOpen, PruneRequest{UnusedPercent: "0"}); err != nil {
		t.Fatal(err)
	}
	lockedBackup(t, openRepository(t, root), src)
	openAndCheck(t, root)

	// The other way round: a finished backup of another device.
	lockedBackup(t, other, writeSource(t))
	if _, err := Prune(ctx, keptOpen, PruneRequest{UnusedPercent: "0"}); err != nil {
		t.Fatalf("clean-up after another device's backup: %v", err)
	}
	openAndCheck(t, root)
}

// The repository stays open after a clean-up, so its index must be usable.
func TestPruneLeavesAUsableIndex(t *testing.T) {
	ctx := context.Background()
	repo, ids := newRepoWithSnapshots(t, 2)
	if _, err := ForgetSnapshots(ctx, repo, []string{ids[0].String()}); err != nil {
		t.Fatal(err)
	}
	for range 2 {
		if _, err := Prune(ctx, repo, PruneRequest{UnusedPercent: "0"}); err != nil {
			t.Fatal(err)
		}
		if packs, err := client_adapter.PackSizes(ctx, repo); err != nil || len(packs) == 0 {
			t.Fatalf("index after a clean-up lists %d data files, %v", len(packs), err)
		}
	}
	sn, err := client_adapter.LoadSnapshot(ctx, repo, ids[1])
	if err != nil {
		t.Fatal(err)
	}
	if _, err := client_adapter.LoadTree(ctx, repo, *sn.Tree); err != nil {
		t.Fatalf("reading a version after a clean-up: %v", err)
	}
}

func TestPruneWithoutVersionsDeletesNothing(t *testing.T) {
	ctx := context.Background()
	root := t.TempDir()
	repo, err := InitRepository(ctx, newBackend(t, root), testPassword)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := Prune(ctx, repo, PruneRequest{}); err != nil {
		t.Fatalf("clean-up of a new backup: %v", err)
	}
	id := backup(t, repo, writeSource(t))
	if err := os.Rename(filepath.Join(root, "snapshots", id.String()), filepath.Join(t.TempDir(), "away")); err != nil {
		t.Fatal(err)
	}
	before := len(files(t, filepath.Join(root, "data")))
	for _, dryRun := range []bool{true, false} {
		if _, err := Prune(ctx, repo, PruneRequest{UnusedPercent: "0", DryRun: dryRun}); Code(err, "") != "PRUNE_NO_VERSIONS" {
			t.Fatalf("dry run %v: err = %v, want PRUNE_NO_VERSIONS", dryRun, err)
		}
	}
	if after := len(files(t, filepath.Join(root, "data"))); after != before || before == 0 {
		t.Fatalf("data files %d -> %d", before, after)
	}
}

// A disk that is unmounted while its mount folder stays looks like an empty
// folder. Nothing may be written there.
func TestLockRefusesAMissingRepository(t *testing.T) {
	ctx := context.Background()
	root := filepath.Join(t.TempDir(), "mount")
	if err := os.Mkdir(root, 0o755); err != nil {
		t.Fatal(err)
	}
	repo, err := InitRepository(ctx, newBackend(t, root), testPassword)
	if err != nil {
		t.Fatal(err)
	}
	backup(t, repo, writeSource(t))
	if err := os.Rename(root, root+".away"); err != nil {
		t.Fatal(err)
	}
	if err := os.Mkdir(root, 0o755); err != nil {
		t.Fatal(err)
	}

	_, _, err = LockForBackup(ctx, repo)
	if code, exit := ErrorMetadata(err, Code(err, "")); code != "REPOSITORY_DOES_NOT_EXIST" || exit != client_adapter.ResticExitRepositoryDoesNotExist {
		t.Fatalf("backup: %v (code %s, exit %d), want REPOSITORY_DOES_NOT_EXIST", err, code, exit)
	}
	if !Retryable(Code(err, ""), err.Error()) {
		t.Error("a missing drive must be retried")
	}
	if _, err := Prune(ctx, repo, PruneRequest{}); Code(err, "") != "REPOSITORY_DOES_NOT_EXIST" {
		t.Errorf("clean-up: %v", err)
	}
	if found := files(t, root); len(found) != 0 {
		t.Fatalf("written into the empty mount folder: %v", found)
	}

	if _, err := InitRepository(ctx, newBackend(t, root), testPassword); err != nil {
		t.Fatal(err)
	}
	if _, _, err := LockForBackup(ctx, repo); err == nil {
		t.Error("a different repository at the same place was accepted")
	}
}

func TestCleanUpWaitsForARestore(t *testing.T) {
	shortLockWait(t)
	ctx := context.Background()
	root := t.TempDir()
	repo, err := InitRepository(ctx, newBackend(t, root), testPassword)
	if err != nil {
		t.Fatal(err)
	}
	backup(t, repo, writeSource(t))

	unlock, _, err := LockForRead(ctx, repo)
	if err != nil {
		t.Fatal(err)
	}
	other := openRepository(t, root)
	_, err = Prune(ctx, other, PruneRequest{})
	if !client_adapter.IsAlreadyLocked(err) {
		t.Fatalf("clean-up during a restore: %v, want locked", err)
	}
	unlock()
	if _, err := Prune(ctx, other, PruneRequest{}); err != nil {
		t.Fatalf("clean-up after the restore: %v", err)
	}
}

func TestReadOnlyStorageIsReadWithoutALock(t *testing.T) {
	if runtime.GOOS == "windows" || os.Getuid() == 0 {
		t.Skip("needs a folder this user may not write")
	}
	ctx := context.Background()
	root := t.TempDir()
	repo, err := InitRepository(ctx, newBackend(t, root), testPassword)
	if err != nil {
		t.Fatal(err)
	}
	backup(t, repo, writeSource(t))
	setMode := func(mode fs.FileMode) {
		_ = filepath.WalkDir(root, func(p string, d fs.DirEntry, _ error) error {
			if d != nil && d.IsDir() {
				return os.Chmod(p, mode)
			}
			return nil
		})
	}
	setMode(0o555)
	t.Cleanup(func() { setMode(0o755) })

	started := time.Now()
	unlock, _, err := LockForRead(ctx, repo)
	if err != nil {
		t.Fatalf("read-only storage: %v", err)
	}
	unlock()
	if took := time.Since(started); took > 10*time.Second {
		t.Errorf("took %v: the refusal was retried", took)
	}
	if _, _, err := LockForBackup(ctx, repo); err == nil {
		t.Error("a backup on read-only storage must fail")
	}
}

func TestForgetByPolicyFilter(t *testing.T) {
	ctx := context.Background()
	repo, err := InitRepository(ctx, newBackend(t, t.TempDir()), testPassword)
	if err != nil {
		t.Fatal(err)
	}
	src, other := writeSource(t), writeSource(t)
	save := func(host string, paths ...string) string {
		arch := client_adapter.NewArchiver(repo, client_adapter.NewLocalFS(), client_adapter.ArchiverOptions{})
		_, id, _, err := arch.Snapshot(ctx, paths, client_adapter.SnapshotOptions{Time: time.Now(), Hostname: host})
		if err != nil {
			t.Fatal(err)
		}
		return id.String()
	}
	old := save("laptop", src, other)
	save("laptop", other, src)
	for range 2 {
		save("laptop", src)
		save("phone", src, other)
	}

	filter := &ForgetFilter{Host: "laptop", Paths: []string{other, src}}
	result, err := ForgetByPolicyFor(ctx, repo, client_adapter.ExpirePolicy{Last: 1}, client_adapter.SnapshotGroupByOptions{Host: true}, filter, false)
	if err != nil || len(result.Removed) != 1 || result.Removed[0] != old {
		t.Fatalf("removed %v, %v; want only the older version of that host and those paths", result.Removed, err)
	}
	result, err = ForgetByPolicyFor(ctx, repo, client_adapter.ExpirePolicy{Last: 1}, client_adapter.SnapshotGroupByOptions{Host: true}, &ForgetFilter{Host: "nobody"}, false)
	if err != nil || len(result.Removed) != 0 {
		t.Fatalf("a filter without a match removed %v, %v", result.Removed, err)
	}

	first, second := save("tablet", src), save("tablet", src)
	save("tablet", src)
	result, err = ForgetByPolicyFor(ctx, repo, client_adapter.ExpirePolicy{Last: 1}, client_adapter.SnapshotGroupByOptions{Host: true}, &ForgetFilter{IDs: []string{first, second}}, false)
	if err != nil || len(result.Removed) != 1 || result.Removed[0] != first {
		t.Fatalf("removed %v, %v; want only the older of the two named versions", result.Removed, err)
	}
}

func TestForgetByPolicyCountsUnreadableVersions(t *testing.T) {
	ctx := context.Background()
	root := t.TempDir()
	repo, err := InitRepository(ctx, newBackend(t, root), testPassword)
	if err != nil {
		t.Fatal(err)
	}
	src := writeSource(t)
	damaged := filepath.Join(root, "snapshots", backup(t, repo, src).String())
	backup(t, repo, src)
	if err := os.Truncate(damaged, 10); err != nil {
		t.Fatal(err)
	}
	result, err := ForgetByPolicy(ctx, repo, client_adapter.ExpirePolicy{Last: 1}, client_adapter.SnapshotGroupByOptions{Host: true}, false)
	if err != nil || result.UnreadableCount != 1 || len(result.Removed) != 0 {
		t.Fatalf("result = %+v, %v; want one unreadable version and none removed", result, err)
	}
}

// Index files that cannot be looked at for a moment are not gone. "Repair versions"
// would remove every version that needs them.
func TestRepairWithAnUnreadableIndexKeepsTheVersions(t *testing.T) {
	if runtime.GOOS == "windows" || os.Getuid() == 0 {
		t.Skip("needs a folder whose files this user may not look at")
	}
	ctx := context.Background()
	root := t.TempDir()
	if _, err := InitRepository(ctx, newBackend(t, root), testPassword); err != nil {
		t.Fatal(err)
	}
	id := lockedBackup(t, openRepository(t, root), writeSource(t))
	repo := openRepository(t, root)
	index := filepath.Join(root, "index")
	if err := os.Chmod(index, 0o400); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = os.Chmod(index, 0o700) })
	if results, err := client_adapter.RepairSnapshots(ctx, repo, []client_adapter.ID{id}, false, true); err == nil {
		t.Fatalf("repair = %+v without an error", results)
	}
	if err := os.Chmod(index, 0o700); err != nil {
		t.Fatal(err)
	}
	if _, err := client_adapter.LoadSnapshot(ctx, openRepository(t, root), id); err != nil {
		t.Fatalf("the version is gone: %v", err)
	}
	openAndCheck(t, root)
}
