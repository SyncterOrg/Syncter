package main

import (
	"context"
	"path/filepath"
	"runtime"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/instance"
	"github.com/SyncterOrg/Syncter/go/internal/scheduler"
	"github.com/SyncterOrg/Syncter/go/internal/store"
)

// A panic inside headless maintenance must release backup.lock, not leave it
// held for the rest of the process.
func TestRunDaemonMaintenanceReleasesSlotOnPanic(t *testing.T) {
	if runtime.GOOS == "windows" {
		t.Skip("on some processors Windows needs more than the small stack of a new goroutine to report a nil pointer, and Go then ends the process")
	}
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

// A crash leaves a job 'active', and that holds back every later backup. The
// daemon must put it back also when the app is open, but never a job that runs.
func TestDaemonRecoversJobsWhileTheAppIsOpen(t *testing.T) {
	dir := t.TempDir()
	db := filepath.Join(dir, "syncter.sqlite")
	if err := store.Create(db, ""); err != nil {
		t.Fatal(err)
	}
	st, err := store.Open(db)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = st.Close() })
	id, err := st.InsertSyncJob("repo-1", "backup", "scheduled")
	if err != nil {
		t.Fatal(err)
	}
	claim := func() {
		t.Helper()
		if ok, err := st.ClaimSyncJob(id); err != nil || !ok {
			t.Fatalf("ClaimSyncJob = %v %v", ok, err)
		}
	}
	status := func() string {
		t.Helper()
		s, err := st.SyncJobStatus(id)
		if err != nil {
			t.Fatal(err)
		}
		return s
	}
	claim()
	closeApp, err := instance.AcquireFile(dir, instance.LockFile)
	if err != nil {
		t.Fatal(err)
	}
	endBackup, err := instance.AcquireFile(dir, instance.BackupLockFile)
	if err != nil {
		t.Fatal(err)
	}
	done := false
	recoverOrphans(dir, st, &done, t.Logf)
	if got := status(); got != "active" {
		t.Fatalf("a running backup became %q", got)
	}
	endBackup()
	recoverOrphans(dir, st, &done, t.Logf)
	if got := status(); got != "queued" {
		t.Fatalf("a job left by a crash is %q while the app is open, want queued", got)
	}
	claim()
	recoverOrphans(dir, st, &done, t.Logf)
	if got := status(); got != "active" {
		t.Fatalf("a later round took a job of the open app: %q", got)
	}
	closeApp()
	recoverOrphans(dir, st, &done, t.Logf)
	if got := status(); got != "queued" {
		t.Fatalf("a job the closed app left is %q, want queued", got)
	}
}
