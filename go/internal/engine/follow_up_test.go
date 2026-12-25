//go:build !js

package engine

import (
	"os"
	"path/filepath"
	"sync"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/resticops"
)

func (b *sharedBackup) versionFile(id string) string {
	b.t.Helper()
	return filepath.Join(b.dir, "snapshots", id)
}

// A backup by another device is not in the index that this device read at the start.
func TestVersionsFromAnotherDeviceCanBeCompared(t *testing.T) {
	b := newSharedBackup(t, "local")
	b.write("a.txt", "a")
	first := b.backup()
	b.write("folder/b.txt", "b")
	second := b.saveFrom(b.otherDevice())

	res := b.mustCall(RcloneDiffSnapshots, map[string]any{"snapshot_id_1": first, "snapshot_id_2": second})
	if changes, _ := res.Data["changes"].([]any); len(changes) == 0 {
		t.Fatalf("changes = %v, want the new file", res.Data["changes"])
	}
}

func TestStorageStatisticsIncludeTheNewestBackup(t *testing.T) {
	b := newSharedBackup(t, "local")
	size := func() float64 {
		t.Helper()
		return b.mustCall(RcloneGetRepoStats, nil).Data["total_size_bytes"].(float64)
	}
	b.write("a.bin", string(randomBytes(1, 300000)))
	b.backup()
	before := size()
	b.write("b.bin", string(randomBytes(2, 300000)))
	b.saveFrom(b.otherDevice())
	if after := size(); after < before+300000 {
		t.Fatalf("size = %v after %v, want at least 300000 more", after, before)
	}
}

// A damaged version is counted. One that cannot be read right now is an error: the
// list would look as if a version were gone.
func TestVersionListTellsDamageFromAReadError(t *testing.T) {
	skipPermissionTest(t)
	b := newSharedBackup(t, "local")
	b.write("a.txt", "a")
	b.backup()
	b.write("b.txt", "b")
	newest := b.versionFile(b.backup())
	ctx := repoTarget{Remote: b.remote, Path: b.dir}.context(t.Context())
	repo, err := initRepo(ctx, sharedPassword)
	if err != nil {
		t.Fatal(err)
	}

	if err := os.Chmod(newest, 0); err != nil {
		t.Fatal(err)
	}
	if snaps, unreadable, err := repositorySnapshots(ctx, repo); err == nil {
		t.Fatalf("versions = %d, damaged = %d without an error", len(snaps), unreadable)
	}
	if stats, err := resticops.Stats(ctx, repo); err == nil {
		t.Fatalf("statistics = %+v without an error", stats)
	}

	if err := os.Chmod(newest, 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(newest, []byte("damaged"), 0o600); err != nil {
		t.Fatal(err)
	}
	snaps, unreadable, err := repositorySnapshots(ctx, repo)
	if err != nil || len(snaps) != 1 || unreadable != 1 {
		t.Fatalf("versions = %d, damaged = %d, err = %v, want 1 and 1", len(snaps), unreadable, err)
	}
}

func TestCancelAfterTheVersionWasSavedIsASuccess(t *testing.T) {
	_, open := setupSafetyRepo(t)
	src := sourceDir(t)
	writeTestFile(t, filepath.Join(src, "a.txt"), "a")
	var once sync.Once
	testBackupAfterSnapshot = func() { once.Do(func() { RcloneCancelBackup() }) }
	t.Cleanup(func() { testBackupAfterSnapshot = nil })

	res := runSafetyBackup(t, backupRequest{Sources: []string{src}, Password: "pw"})
	if !res.Success || res.Data["snapshot_id"] == "" {
		t.Fatalf("result = %+v, want success with the saved version", res)
	}
	if n := len(snapshotIDs(t, open())); n != 1 {
		t.Fatalf("versions = %d, want 1", n)
	}
}

// Runs under -race.
func TestListingVersionsWhileTheConnectionChanges(t *testing.T) {
	setupSafetyRepo(t)
	be := connectedBackend()
	var wg sync.WaitGroup
	wg.Go(func() {
		for range 200 {
			RcloneListSnapshots()
		}
	})
	for i := range 200 {
		repoStateMu.Lock()
		if currentRcloneBackend = be; i%2 == 0 {
			currentRcloneBackend = nil
		}
		repoStateMu.Unlock()
	}
	wg.Wait()
}
