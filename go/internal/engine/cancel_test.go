//go:build !js

package engine

import (
	"context"
	"crypto/rand"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"sync"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/opcancel"
	"github.com/SyncterOrg/Syncter/go/internal/resticops"
)

func decodeCode(t *testing.T, raw string) (bool, string) {
	t.Helper()
	var r struct {
		Success bool
		Code    string
	}
	if err := json.Unmarshal([]byte(raw), &r); err != nil {
		t.Fatal(err)
	}
	return r.Success, r.Code
}

func TestOperationReportsUserCancel(t *testing.T) {
	if _, code := decodeCode(t, CancelOperation(opcancel.Check)); code != "NOT_RUNNING" {
		t.Fatalf("cancel with nothing running = %q, want NOT_RUNNING", code)
	}
	_, finishCheck := operation(opcancel.Check)
	_, finishPrune := operation(opcancel.Prune)
	if ok, _ := decodeCode(t, CancelOperation(opcancel.Check)); !ok {
		t.Fatal("cancelling a running check failed")
	}
	failed := encodeResponse(false, nil, "context canceled", "INTERRUPTED")
	if ok, code := decodeCode(t, finishCheck(failed)); ok || code != "CANCELLED" {
		t.Fatalf("cancelled check reported %v %q, want CANCELLED", ok, code)
	}
	if got := finishPrune(failed); got != failed {
		t.Fatalf("uncancelled prune response changed to %s", got)
	}
	// An operation that finished before the cancel landed keeps its success.
	_, finish := operation(opcancel.Restore)
	CancelOperation("")
	if ok, _ := decodeCode(t, finish(encodeResponse(true, nil, "", ""))); !ok {
		t.Fatal("a restore that succeeded was reported as cancelled")
	}
}

// A cancel mid-backup writes what was uploaded and saves the index: the
// repository has no orphaned packs, and the next run reuses the data.
func TestBackupCancelKeepsUploadedData(t *testing.T) {
	ctx := context.Background()
	be, root, source := useTestRepository(t)
	for i := 0; i < 64; i++ {
		buf := make([]byte, 1<<20)
		_, _ = rand.Read(buf)
		if err := os.WriteFile(filepath.Join(source, fmt.Sprintf("f%02d", i)), buf, 0600); err != nil {
			t.Fatal(err)
		}
	}
	req := backupRequest{Sources: []string{source}, Password: "pw"}

	var once sync.Once
	testBackupFileDone = func() { once.Do(func() { RcloneCancelBackup() }) }
	t.Cleanup(func() { testBackupFileDone = nil })
	if ok, code := decodeCode(t, runBackup(ctx, req)); ok || code != "CANCELLED" {
		t.Fatalf("cancelled backup code = %q, want CANCELLED", code)
	}

	repo, err := resticops.OpenRepository(ctx, be, "pw", resticops.OpenOptions{})
	if err != nil {
		t.Fatal(err)
	}
	check, err := resticops.Check(ctx, repo, false)
	if err != nil {
		t.Fatal(err)
	}
	if !check.Healthy || len(check.Hints) != 0 {
		t.Fatalf("check after a cancel = %+v, want healthy with no orphaned packs", check)
	}
	if entries, _ := os.ReadDir(filepath.Join(root, "locks")); len(entries) != 0 {
		t.Errorf("cancel left %d locks", len(entries))
	}

	var rerun struct {
		Success bool
		Data    struct {
			DataAdded uint64 `json:"data_added"`
		}
	}
	if err := json.Unmarshal([]byte(runBackup(ctx, req)), &rerun); err != nil || !rerun.Success {
		t.Fatalf("rerun = %+v, %v", rerun, err)
	}
	if rerun.Data.DataAdded >= 64<<20 {
		t.Errorf("rerun uploaded %d bytes, want less than the full 64 MiB", rerun.Data.DataAdded)
	}
}
