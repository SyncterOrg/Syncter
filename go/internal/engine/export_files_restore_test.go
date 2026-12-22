//go:build !js

package engine

import (
	"encoding/json"
	"os"
	"path/filepath"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/locations"
	"github.com/SyncterOrg/Syncter/go/internal/transfers"
)

// queuedJob reads the answer {"job": {...}} of a call that queues one job.
func queuedJob(t *testing.T, raw string) map[string]any {
	t.Helper()
	env := decodeLocations(t, raw)
	if !env.Success {
		t.Fatalf("not queued: %s (%s)", env.Error, env.Code)
	}
	var data struct {
		Job map[string]any `json:"job"`
	}
	if err := json.Unmarshal(env.Data, &data); err != nil || data.Job["id"] == nil {
		t.Fatalf("no job in the answer: %s", env.Data)
	}
	return data.Job
}

// A restore with Replace that cannot run leaves the current file alone, and so
// does a check. One that runs takes its place.
func TestRestoreReplaceKeepsCurrentUntilItCanRun(t *testing.T) {
	filesEnv(t)
	trashed := withRecordedTrash(t)
	root := b7Repo(t)
	src := t.TempDir()
	os.WriteFile(filepath.Join(src, "a.txt"), []byte("backup"), 0o644)
	b7Backup(t, src)
	snap := b7Snapshots(t, root)[0].id.String()
	live := t.TempDir()
	current := filepath.Join(live, "a.txt")
	os.WriteFile(current, []byte("today"), 0o644)
	folder := addFolder(t, live)
	request := func(rel, dest string, check bool) string {
		return TransfersAddRestore(filesJSON(t, map[string]any{
			"id":   b7SnapLocation(root, snap, b7SnapPath(src, rel)),
			"dest": dest, "choice": "replace", "current": folder + "/" + rel, "check": check}))
	}
	untouched := func(when string) {
		t.Helper()
		if b, err := os.ReadFile(current); err != nil || string(b) != "today" || len(*trashed) != 0 {
			t.Fatalf("%s: the current file is %q (%v), %d in the Trash", when, b, err, len(*trashed))
		}
	}
	if env := decodeLocations(t, request("a.txt", folder+"/gone", false)); env.Success {
		t.Fatal("a restore into a folder that is not there was queued")
	}
	untouched("refused")
	if env := decodeLocations(t, request("missing.txt", folder, true)); env.Code != "NOT_FOUND" {
		t.Fatalf("check of an item that is not in the backup: %s", env.Code)
	}
	if env := decodeLocations(t, request("a.txt", folder, true)); !env.Success {
		t.Fatalf("check: %s (%s)", env.Error, env.Code)
	}
	untouched("checked")
	if jobs, err := transferManager().List(); err != nil || len(jobs) != 0 {
		t.Fatalf("a check left %d jobs (%v)", len(jobs), err)
	}

	job := queuedJob(t, request("a.txt", folder, false))
	untouched("queued")
	if env := decodeLocations(t, TransfersStart()); !env.Success {
		t.Fatal(env.Error)
	}
	defer TransfersStop()
	waitJob(t, job["id"].(string), transfers.StateDone)
	if b, _ := os.ReadFile(current); string(b) != "backup" || len(*trashed) != 1 {
		t.Fatalf("after the restore: %q, %d in the Trash", b, len(*trashed))
	}
}

func waitJob(t *testing.T, id, state string) {
	t.Helper()
	waitFor(t, "job "+state, func() bool {
		jobs, err := transferManager().List()
		if err != nil {
			t.Fatal(err)
		}
		for _, j := range jobs {
			if j.ID == id {
				if j.State == transfers.StateFailed && state != j.State {
					t.Fatalf("the job failed: %s %s", j.ErrorCode, j.ErrorMessage)
				}
				return j.State == state
			}
		}
		return false
	})
}

// The size of a restore is compared with the free space before it writes.
func TestRestoreNeedsRoom(t *testing.T) {
	dir := t.TempDir()
	if _, known := locations.FreeBytes(dir); !known {
		t.Skip("this system does not tell its free space")
	}
	big := &restoreCount{}
	big.AddFile(1 << 62)
	for remote, code := range map[string]string{"local": "DISK_FULL", "store": "NOT_ENOUGH_SPACE"} {
		err, _ := big.fits(dir, locations.Resolved{Remote: remote}).(*locations.Error)
		if err == nil || err.Code != code {
			t.Errorf("to %s: %v", remote, err)
		}
	}
	// A second start of the same restore counts from zero.
	big.AddFile(10)
	if err := big.fits(dir, locations.Resolved{Remote: "local"}); err != nil {
		t.Errorf("10 bytes: %v", err)
	}
}

// A connection whose login the locked vault holds may open later; its answer
// to the app stays the same.
func TestLockedVaultMakesAJobWait(t *testing.T) {
	filesEnv(t)
	open := currentKeyVault()
	setKeyVault(nil)
	t.Cleanup(func() { setKeyVault(open) })
	raw := "conn:" + locations.ConnectionToken("not-registered")
	if _, wait, err := resolveOrWait(raw); err == nil || !wait {
		t.Fatalf("wait %v, %v", wait, err)
	}
	if env := decodeLocations(t, TransfersAdd(filesJSON(t, map[string]any{"kind": "copy", "source": raw + "/x", "dest": "local:home"}))); env.Code != "UNKNOWN_LOCATION" {
		t.Fatalf("code %s", env.Code)
	}
}

// Only a sandboxed app waits for a folder to open.
func TestFolderClosed(t *testing.T) {
	dir := filepath.Join(t.TempDir(), "d")
	os.Mkdir(dir, 0)
	defer os.Chmod(dir, 0o700)
	prev := appSandboxed
	defer func() { appSandboxed = prev }()
	for _, sandboxed := range []bool{false, true} {
		appSandboxed = func() bool { return sandboxed }
		if folderClosed(dir) {
			t.Errorf("sandboxed %v: a folder the person has no right to counts as closed", sandboxed)
		}
	}
}

// waitFor polls until ok, or fails the test.
func waitFor(t *testing.T, what string, ok func() bool) {
	t.Helper()
	for deadline := time.Now().Add(20 * time.Second); !ok(); time.Sleep(10 * time.Millisecond) {
		if time.Now().After(deadline) {
			t.Fatalf("no %s in time", what)
		}
	}
}
