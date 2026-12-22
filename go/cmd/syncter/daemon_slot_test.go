package main

import (
	"context"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/instance"
	"github.com/SyncterOrg/Syncter/go/internal/scheduler"
)

// A panic inside headless maintenance must release backup.lock, not leave it
// held for the rest of the process.
func TestRunDaemonMaintenanceReleasesSlotOnPanic(t *testing.T) {
	dir := t.TempDir()
	slot := &scheduler.Slot{LockDir: dir}
	func() {
		defer func() {
			if recovered := recover(); recovered == nil {
				t.Fatal("expected panic from nil maintenance runner")
			}
		}()
		_ = runDaemonMaintenance(context.Background(), slot, nil)
	}()
	if owner := slot.Owner(); owner != nil {
		t.Fatalf("slot owner after panic = %+v, want nil", owner)
	}
	if instance.HeldFile(dir, instance.BackupLockFile) {
		t.Fatal("backup.lock still held after panic")
	}
}
