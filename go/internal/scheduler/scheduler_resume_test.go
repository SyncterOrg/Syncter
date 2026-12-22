package scheduler

import (
	"context"
	"encoding/json"
	"errors"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/session"
	"github.com/SyncterOrg/Syncter/go/internal/store"
)

func TestShutdownInterruptsBackupWithoutCountingAFailure(t *testing.T) {
	st, _ := newQueueStore(t)
	addRepository(t, st, "repo-1")
	setPolicy(t, st, "repo-1", duePolicy)

	ctx, shutdown := context.WithCancel(context.Background())
	q := &Queue{Store: st, Backup: func(ctx context.Context, _ store.Repository, _ []string) (BackupResult, error) {
		shutdown()
		<-ctx.Done()
		return BackupResult{}, ctx.Err()
	}}
	if err := q.Evaluate(ctx); err != nil && !errors.Is(err, context.Canceled) {
		t.Fatalf("Evaluate: %v", err)
	}
	if job := onlyJob(t, st); job.Status != "queued" || job.RetryCount != 0 || job.ErrorMessage != "" {
		t.Fatalf("after shutdown job = %+v, want queued, no retry counted", job)
	}

	// The next start resumes that job instead of queueing another one.
	runs := 0
	q.Backup = func(context.Context, store.Repository, []string) (BackupResult, error) {
		runs++
		return BackupResult{SnapshotID: "snap"}, nil
	}
	if err := q.Evaluate(context.Background()); err != nil {
		t.Fatalf("Evaluate after restart: %v", err)
	}
	if job := onlyJob(t, st); runs != 1 || job.Status != "done" {
		t.Errorf("after restart runs = %d, job = %+v, want the same job done", runs, job)
	}
}

func TestPausedBackupStopsAndStaysPaused(t *testing.T) {
	old := PauseCheckInterval
	PauseCheckInterval = 5 * time.Millisecond
	t.Cleanup(func() { PauseCheckInterval = old })

	st, _ := newQueueStore(t)
	addRepository(t, st, "repo-1")
	setPolicy(t, st, "repo-1", duePolicy)
	q := &Queue{Store: st, Backup: func(ctx context.Context, _ store.Repository, _ []string) (BackupResult, error) {
		// Another process (`syncter jobs pause`) pauses the running job.
		if ok, err := st.PauseSyncJob(onlyJob(t, st).ID); err != nil || !ok {
			t.Errorf("PauseSyncJob = %v, %v", ok, err)
		}
		select {
		case <-ctx.Done():
			return BackupResult{}, ctx.Err()
		case <-time.After(5 * time.Second):
			return BackupResult{}, errors.New("the pause never cancelled the run")
		}
	}}
	if err := q.Evaluate(context.Background()); err != nil {
		t.Fatalf("Evaluate: %v", err)
	}
	if job := onlyJob(t, st); job.Status != "paused" || job.RetryCount != 0 {
		t.Errorf("job = %+v, want paused, no retry counted", job)
	}
	if entry := latestActivity(t, st); entry["title"] != "Backup paused" {
		t.Errorf("activity = %v, want Backup paused", entry)
	}
}

func TestPausedBackupResumesOnStart(t *testing.T) {
	old := PauseCheckInterval
	PauseCheckInterval = 5 * time.Millisecond
	t.Cleanup(func() { PauseCheckInterval = old })

	st, _ := newQueueStore(t)
	addRepository(t, st, "repo-1")
	setPolicy(t, st, "repo-1", duePolicy)
	q := &Queue{Store: st, Backup: func(ctx context.Context, _ store.Repository, _ []string) (BackupResult, error) {
		if ok, err := st.PauseSyncJob(onlyJob(t, st).ID); err != nil || !ok {
			t.Errorf("PauseSyncJob = %v, %v", ok, err)
		}
		<-ctx.Done()
		return BackupResult{}, ctx.Err()
	}}
	if err := q.Evaluate(context.Background()); err != nil {
		t.Fatalf("Evaluate: %v", err)
	}
	if job := onlyJob(t, st); job.Status != "paused" {
		t.Fatalf("job = %+v, want paused", job)
	}

	// A fresh queue (the next start) resumes the paused job.
	runs := 0
	q2 := &Queue{Store: st, Backup: func(context.Context, store.Repository, []string) (BackupResult, error) {
		runs++
		return BackupResult{SnapshotID: "snap"}, nil
	}}
	if err := q2.ResumePaused(); err != nil {
		t.Fatalf("ResumePaused: %v", err)
	}
	if err := q2.Evaluate(context.Background()); err != nil {
		t.Fatalf("Evaluate after start: %v", err)
	}
	if job := onlyJob(t, st); runs != 1 || job.Status != "done" {
		t.Errorf("runs = %d, job = %+v, want resumed job done", runs, job)
	}
}

func TestCancelledBackupIsDroppedAndNeverResumes(t *testing.T) {
	old := PauseCheckInterval
	PauseCheckInterval = 5 * time.Millisecond
	t.Cleanup(func() { PauseCheckInterval = old })

	st, _ := newQueueStore(t)
	addRepository(t, st, "repo-1")
	setPolicy(t, st, "repo-1", duePolicy)
	q := &Queue{Store: st, Backup: func(ctx context.Context, _ store.Repository, _ []string) (BackupResult, error) {
		if ok, err := st.CancelSyncJob(onlyJob(t, st).ID); err != nil || !ok {
			t.Errorf("CancelSyncJob = %v, %v", ok, err)
		}
		<-ctx.Done()
		return BackupResult{}, ctx.Err()
	}}
	if err := q.Evaluate(context.Background()); err != nil {
		t.Fatalf("Evaluate: %v", err)
	}
	if job := onlyJob(t, st); job.Status != "cancelled" || job.RetryCount != 0 {
		t.Fatalf("job = %+v, want cancelled, no retry", job)
	}
	if entry := latestActivity(t, st); entry["title"] != "Backup cancelled" {
		t.Errorf("activity = %v, want Backup cancelled", entry)
	}
	// Neither a start nor a later run queues the dropped job again.
	runs := 0
	q2 := &Queue{Store: st, Backup: func(context.Context, store.Repository, []string) (BackupResult, error) {
		runs++
		return BackupResult{}, nil
	}}
	if err := q2.ResumePaused(); err != nil {
		t.Fatalf("ResumePaused: %v", err)
	}
	if err := q2.RunQueued(context.Background()); err != nil {
		t.Fatalf("RunQueued: %v", err)
	}
	if runs != 0 || onlyJob(t, st).Status != "cancelled" {
		t.Errorf("cancelled job ran again (runs = %d, status = %q)", runs, onlyJob(t, st).Status)
	}
}

func TestDoneAfterPauseBecomesDoneAndDoneAfterCancelStaysCancelled(t *testing.T) {
	old := PauseCheckInterval
	PauseCheckInterval = 5 * time.Millisecond
	t.Cleanup(func() { PauseCheckInterval = old })

	t.Run("done after pause", func(t *testing.T) {
		st, _ := newQueueStore(t)
		addRepository(t, st, "repo-1")
		setPolicy(t, st, "repo-1", duePolicy)
		q := &Queue{Store: st, Backup: func(context.Context, store.Repository, []string) (BackupResult, error) {
			if ok, err := st.PauseSyncJob(onlyJob(t, st).ID); err != nil || !ok {
				t.Errorf("PauseSyncJob = %v, %v", ok, err)
			}
			// The run had already finished when the pause landed.
			return BackupResult{SnapshotID: "snap"}, nil
		}}
		if err := q.Evaluate(context.Background()); err != nil {
			t.Fatalf("Evaluate: %v", err)
		}
		if job := onlyJob(t, st); job.Status != "done" || job.SnapshotID != "snap" {
			t.Errorf("job = %+v, want done", job)
		}
		if entry := latestActivity(t, st); entry["title"] != "Backup completed" {
			t.Errorf("activity = %v, want Backup completed", entry)
		}
	})

	t.Run("done after cancel", func(t *testing.T) {
		st, _ := newQueueStore(t)
		addRepository(t, st, "repo-1")
		setPolicy(t, st, "repo-1", duePolicy)
		q := &Queue{Store: st, Backup: func(context.Context, store.Repository, []string) (BackupResult, error) {
			if ok, err := st.CancelSyncJob(onlyJob(t, st).ID); err != nil || !ok {
				t.Errorf("CancelSyncJob = %v, %v", ok, err)
			}
			return BackupResult{SnapshotID: "snap"}, nil
		}}
		if err := q.Evaluate(context.Background()); err != nil {
			t.Fatalf("Evaluate: %v", err)
		}
		if job := onlyJob(t, st); job.Status != "cancelled" || job.SnapshotID != "" {
			t.Errorf("job = %+v, want cancelled without stats", job)
		}
		if raw, err := st.Preference("activity_ledger_v1"); err == nil && raw != "" {
			var entries []map[string]any
			if err := json.Unmarshal([]byte(raw), &entries); err == nil {
				for _, entry := range entries {
					if entry["title"] == "Backup completed" {
						t.Errorf("cancelled job recorded a completion: %v", entry)
					}
				}
			}
		}
	})
}

func TestTransientFailuresKeepRetryingWithoutDuplicates(t *testing.T) {
	st, path := newQueueStore(t)
	addRepository(t, st, "repo-1")
	setPolicy(t, st, "repo-1", duePolicy)

	runs := 0
	current := time.Now()
	q := &Queue{
		Store: st,
		Now:   func() time.Time { return current },
		Backup: func(context.Context, store.Repository, []string) (BackupResult, error) {
			runs++
			return BackupResult{}, &session.EngineError{Code: "BACKUP_ERROR", Message: "dial tcp: lookup s3: no such host"}
		},
	}
	if err := q.Evaluate(context.Background()); err != nil {
		t.Fatalf("Evaluate: %v", err)
	}
	// Ten minutes on, the 1, 2, 4 and 8 minute backoffs have passed; a
	// permanent error would have been given up after 3 attempts.
	current = time.Now().Add(10 * time.Minute)
	if err := q.RunQueued(context.Background()); err != nil {
		t.Fatalf("RunQueued: %v", err)
	}
	if job := onlyJob(t, st); runs != 5 || job.Status != "queued" || job.RetryCount != 5 {
		t.Fatalf("runs = %d, job = %+v, want 5 runs and still queued", runs, job)
	}

	// The hourly schedule comes round while the retry waits: no duplicate.
	if _, err := openRaw(t, path).Exec(`UPDATE sync_jobs SET created_at = created_at - ?`,
		(2 * time.Hour).Milliseconds()); err != nil {
		t.Fatal(err)
	}
	current = time.Now()
	if err := q.Evaluate(context.Background()); err != nil {
		t.Fatalf("Evaluate after the interval: %v", err)
	}
	onlyJob(t, st)
}
