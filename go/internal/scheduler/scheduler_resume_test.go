package scheduler

import (
	"context"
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
		// Another process (`syncter jobs cancel`) pauses the running job.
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
	if entry := latestActivity(t, st); entry["title"] != "Backup cancelled" {
		t.Errorf("activity = %v, want Backup cancelled", entry)
	}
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
