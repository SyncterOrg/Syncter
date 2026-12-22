package scheduler

import (
	"bufio"
	"context"
	"errors"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/engine"
	"github.com/SyncterOrg/Syncter/go/internal/instance"
	"github.com/SyncterOrg/Syncter/go/internal/store"
)

// TestSlotLockHelperProcess is not a real test: the main test re-runs this
// binary with SYNCTER_BACKUP_LOCK_HELPER_DIR set so a second process holds
// backup.lock, proving the cross-process slot behavior.
func TestSlotLockHelperProcess(t *testing.T) {
	dir := os.Getenv("SYNCTER_BACKUP_LOCK_HELPER_DIR")
	if dir == "" {
		t.Skip("helper process mode")
	}
	mode := os.Getenv("SYNCTER_BACKUP_LOCK_HELPER_MODE")
	release, err := instance.AcquireFile(dir, instance.BackupLockFile)
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(2)
	}
	fmt.Println("locked")
	if mode == "crash" {
		os.Exit(0) // no release: process exit drops the OS lock, file remains
	}
	_, _ = io.Copy(io.Discard, os.Stdin)
	release()
	os.Exit(0)
}

type lockHelper struct {
	cmd    *exec.Cmd
	stdin  io.WriteCloser
	waited bool
}

func startLockHelper(t *testing.T, dir, mode string) *lockHelper {
	t.Helper()
	cmd := exec.Command(os.Args[0], "-test.run=^TestSlotLockHelperProcess$")
	cmd.Env = append(os.Environ(),
		"SYNCTER_BACKUP_LOCK_HELPER_DIR="+dir,
		"SYNCTER_BACKUP_LOCK_HELPER_MODE="+mode)
	stdin, err := cmd.StdinPipe()
	if err != nil {
		t.Fatalf("StdinPipe: %v", err)
	}
	stdout, err := cmd.StdoutPipe()
	if err != nil {
		t.Fatalf("StdoutPipe: %v", err)
	}
	cmd.Stderr = os.Stderr
	if err := cmd.Start(); err != nil {
		t.Fatalf("start helper: %v", err)
	}
	h := &lockHelper{cmd: cmd, stdin: stdin}
	t.Cleanup(func() {
		if !h.waited {
			_ = cmd.Process.Kill()
			_ = cmd.Wait()
		}
	})
	line, err := bufio.NewReader(stdout).ReadString('\n')
	if err != nil || strings.TrimSpace(line) != "locked" {
		t.Fatalf("helper lock output = %q, %v; want locked", strings.TrimSpace(line), err)
	}
	return h
}

func (h *lockHelper) stop(t *testing.T) {
	t.Helper()
	if h.waited {
		return
	}
	_ = h.stdin.Close()
	done := make(chan error, 1)
	go func() { done <- h.cmd.Wait() }()
	select {
	case err := <-done:
		h.waited = true
		if err != nil {
			t.Fatalf("helper exit: %v", err)
		}
	case <-time.After(3 * time.Second):
		_ = h.cmd.Process.Kill()
		<-done
		h.waited = true
		t.Fatal("helper did not exit")
	}
}

func (h *lockHelper) kill(t *testing.T) {
	t.Helper()
	if h.waited {
		return
	}
	_ = h.cmd.Process.Kill()
	_ = h.cmd.Wait()
	h.waited = true
}

func TestBackupLockBlocksAcrossProcessesAndWaits(t *testing.T) {
	dir := t.TempDir()
	helper := startLockHelper(t, dir, "hold")
	slot := &Slot{LockDir: dir}

	if _, _, err := slot.Acquire(context.Background(), "manual", "manual-1", 0, false); !errors.Is(err, ErrSlotBusy) {
		t.Fatalf("no-wait Acquire while child holds backup.lock err = %v, want ErrSlotBusy", err)
	}
	if owner := slot.Owner(); owner != nil {
		t.Fatalf("Owner() while another process holds lock = %+v, want nil", owner)
	}
	if _, _, err := slot.Acquire(context.Background(), "manual", "manual-2", 120*time.Millisecond, true); !errors.Is(err, ErrSlotBusy) {
		t.Fatalf("timed-out Acquire while child holds lock err = %v, want ErrSlotBusy", err)
	}

	type acquired struct {
		owner   *SlotOwner
		release func()
		err     error
	}
	got := make(chan acquired, 1)
	go func() {
		owner, release, err := slot.AcquireWait(context.Background(), "scheduled", "sched-1")
		got <- acquired{owner: owner, release: release, err: err}
	}()
	waitFor(t, time.Second, "waiter queued for child backup.lock", func() bool {
		slot.mu.Lock()
		defer slot.mu.Unlock()
		return len(slot.waiters) == 1
	})
	select {
	case res := <-got:
		t.Fatalf("waiter acquired slot while child still held lock: %+v", res)
	case <-time.After(120 * time.Millisecond):
	}

	helper.stop(t)
	var res acquired
	select {
	case res = <-got:
	case <-time.After(2 * time.Second):
		t.Fatal("waiter did not acquire slot after child released backup.lock")
	}
	if res.err != nil {
		t.Fatalf("AcquireWait after child exit: %v", res.err)
	}
	if res.owner == nil || res.owner.JobID != "sched-1" {
		t.Fatalf("owner = %+v, want sched-1", res.owner)
	}
	res.release()
	if instance.HeldFile(dir, instance.BackupLockFile) {
		t.Fatal("backup.lock still held after releasing slot")
	}
}

func TestBackupLockStaleFileAfterCrashDoesNotBlock(t *testing.T) {
	dir := t.TempDir()
	helper := startLockHelper(t, dir, "hold")
	helper.kill(t)
	if _, err := os.Stat(filepath.Join(dir, instance.BackupLockFile)); err != nil {
		t.Fatalf("stale backup.lock missing after crash: %v", err)
	}

	slot := &Slot{LockDir: dir}
	owner, release, err := slot.Acquire(context.Background(), "manual", "manual-1", 0, false)
	if err != nil {
		t.Fatalf("stale backup.lock blocked Acquire: %v", err)
	}
	if owner == nil || owner.JobID != "manual-1" {
		t.Fatalf("owner = %+v, want manual-1", owner)
	}
	release()
	if instance.HeldFile(dir, instance.BackupLockFile) {
		t.Fatal("backup.lock still held after release")
	}
}

func TestServiceBackupSlotUsesCrossProcessLock(t *testing.T) {
	svc, _, _, _ := newServiceForTest(t, nil, false)
	helper := startLockHelper(t, svc.opts.DataDir, "hold")
	if _, err := svc.AcquireBackupSlot("manual-1", 0); err == nil {
		t.Fatal("AcquireBackupSlot succeeded while another process held backup.lock")
	} else {
		var se *Error
		if !errors.As(err, &se) || se.Code != "BACKUP_BUSY" || se.Owner != nil {
			t.Fatalf("busy error = %#v, want BACKUP_BUSY owner nil", err)
		}
	}
	type acquired struct {
		err error
	}
	got := make(chan acquired, 1)
	go func() {
		_, err := svc.AcquireBackupSlot("manual-1", 2000)
		got <- acquired{err: err}
	}()
	waitFor(t, time.Second, "manual waiter for child backup.lock", func() bool {
		svc.slot.mu.Lock()
		defer svc.slot.mu.Unlock()
		return len(svc.slot.waiters) == 1
	})
	helper.stop(t)
	select {
	case res := <-got:
		if res.err != nil {
			t.Fatalf("AcquireBackupSlot after child exit: %v", res.err)
		}
	case <-time.After(2 * time.Second):
		t.Fatal("AcquireBackupSlot did not acquire after child released backup.lock")
	}
	if err := svc.ReleaseBackupSlot("manual-1"); err != nil {
		t.Fatalf("ReleaseBackupSlot: %v", err)
	}
}

// App maintenance waits for another process's backup.lock before running
// check/forget/prune on a repository.
func TestMaintenanceWaitsForOtherProcessBackupLock(t *testing.T) {
	dir := t.TempDir()
	st, dbPath := openStoreInDir(t, dir)
	vaultPath, key := makeTestVault(t)
	ops := &gateMaintOps{started: make(chan struct{}, 1), release: make(chan struct{})}
	svc := NewService(Options{
		DataDir: dir, DatabasePath: dbPath, Store: st,
		VaultPath: vaultPath, MaintenanceOps: ops,
		DisableFolderSync: true, EvalInterval: time.Hour, LeaseRetry: time.Hour,
		ProgressInterval: time.Hour,
	})
	t.Cleanup(func() { _ = svc.Close() })
	if err := svc.SetVault(vaultPath, key); err != nil {
		t.Fatal(err)
	}
	addRepository(t, st, "repo-1")
	setPolicy(t, st, "repo-1", `{"mode":"backup","trigger":"onFileChange","syncSources":["/data"],"retention":{"autoCheck":true,"autoCleanup":false}}`)

	helper := startLockHelper(t, dir, "hold")
	done := make(chan error, 1)
	go func() {
		_, err := svc.RunOnce(RunOnceRequest{Trigger: "scheduled", DeadlineMs: 5000})
		done <- err
	}()
	select {
	case <-ops.started:
		t.Fatal("maintenance ran while another process held backup.lock")
	case <-time.After(150 * time.Millisecond):
	}
	helper.stop(t)
	select {
	case <-ops.started:
	case <-time.After(2 * time.Second):
		t.Fatal("maintenance did not start after child released backup.lock")
	}
	close(ops.release)
	select {
	case err := <-done:
		if err != nil {
			t.Fatalf("RunOnce: %v", err)
		}
	case <-time.After(2 * time.Second):
		t.Fatal("RunOnce did not finish")
	}
}

func openStoreInDir(t *testing.T, dir string) (*store.Store, string) {
	t.Helper()
	path := filepath.Join(dir, "syncter.sqlite")
	if err := store.Create(path, ""); err != nil {
		t.Fatalf("store.Create: %v", err)
	}
	st, err := store.Open(path)
	if err != nil {
		t.Fatalf("store.Open: %v", err)
	}
	t.Cleanup(func() { st.Close() })
	return st, path
}

func TestProgressBackupJobWritesLiveProgress(t *testing.T) {
	st, _ := newQueueStore(t)
	addRepository(t, st, "repo-1")
	id, err := st.InsertSyncJob("repo-1", "backup", "scheduled")
	if err != nil {
		t.Fatal(err)
	}
	if claimed, err := st.ClaimSyncJob(id); err != nil || !claimed {
		t.Fatalf("ClaimSyncJob = %v, %v, want true", claimed, err)
	}
	progress := func() engine.BackupProgress {
		return engine.BackupProgress{
			JobID:       id,
			PercentDone: 0.4,
			FilesDone:   3,
			BytesDone:   1024,
		}
	}
	backup := func(ctx context.Context, job store.SyncJob, _ store.Repository, _ []string) (BackupResult, error) {
		if job.ID != id {
			return BackupResult{}, fmt.Errorf("job id = %q, want %q", job.ID, id)
		}
		waitFor(t, 2*time.Second, "live progress write", func() bool {
			jobs, _ := st.SyncJobs(1)
			return len(jobs) == 1 && jobs[0].Progress == 0.4
		})
		return BackupResult{SnapshotID: "snap"}, nil
	}
	wrapped := ProgressBackupJob(st, 10*time.Millisecond, progress, backup)
	if _, err := wrapped(context.Background(), store.SyncJob{ID: id}, store.Repository{ID: "repo-1"}, nil); err != nil {
		t.Fatalf("wrapped backup: %v", err)
	}
	jobs, err := st.SyncJobs(1)
	if err != nil || len(jobs) != 1 {
		t.Fatalf("SyncJobs = %+v, %v", jobs, err)
	}
	job := jobs[0]
	if job.Progress != 0.4 || job.FilesChecked != 3 || job.FilesChanged != 0 || job.BytesTransferred != 1024 {
		t.Fatalf("live progress = %+v, want 0.4 / 3 files / 0 changed / 1024 bytes", job)
	}
}
