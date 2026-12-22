package store

import (
	"errors"
	"testing"
	"time"
)

func newJobDB(t *testing.T) *Store {
	t.Helper()
	_, s := newCreatedDB(t, "")
	return s
}

func TestInsertClaimSyncJob(t *testing.T) {
	s := newJobDB(t)

	id, err := s.InsertSyncJob("repo-1", "backup", "manual")
	if err != nil {
		t.Fatalf("InsertSyncJob: %v", err)
	}
	if id == "" {
		t.Fatal("InsertSyncJob returned an empty id")
	}

	job, ok, err := s.LastSyncJob("repo-1")
	if err != nil || !ok {
		t.Fatalf("LastSyncJob = ok %v, err %v", ok, err)
	}
	if job.ID != id || job.Status != "queued" || job.SyncMode != "backup" ||
		job.TriggerType != "manual" || job.RetryCount != 0 || job.CreatedAt == 0 {
		t.Errorf("job = %+v, want fresh queued job", job)
	}

	active, err := s.SyncJobActiveForRepository("repo-1")
	if err != nil {
		t.Fatalf("SyncJobActiveForRepository: %v", err)
	}
	if active {
		t.Error("active before claim = true, want false")
	}

	ok, err = s.ClaimSyncJob(id)
	if err != nil {
		t.Fatalf("ClaimSyncJob: %v", err)
	}
	if !ok {
		t.Fatal("ClaimSyncJob = false, want true")
	}
	ok, err = s.ClaimSyncJob(id)
	if err != nil {
		t.Fatalf("ClaimSyncJob (second): %v", err)
	}
	if ok {
		t.Error("second ClaimSyncJob = true, want false")
	}

	active, err = s.SyncJobActiveForRepository("repo-1")
	if err != nil {
		t.Fatalf("SyncJobActiveForRepository: %v", err)
	}
	if !active {
		t.Error("active after claim = false, want true")
	}

	if err := s.MarkSyncJobDone(id, 7, 1024, "snap-1"); err != nil {
		t.Fatalf("MarkSyncJobDone: %v", err)
	}
	job, ok, err = s.LastSyncJob("repo-1")
	if err != nil || !ok {
		t.Fatalf("LastSyncJob after done = ok %v, err %v", ok, err)
	}
	if job.Status != "done" || job.Progress != 1.0 || job.FilesChanged != 7 ||
		job.BytesTransferred != 1024 || job.SnapshotID != "snap-1" || job.FinishedAt == 0 {
		t.Errorf("job = %+v, want done with progress 1 and stats", job)
	}
	active, err = s.SyncJobActiveForRepository("repo-1")
	if err != nil || active {
		t.Errorf("active after done = %v, err %v, want false/nil", active, err)
	}
	if _, ok, err := s.LastSyncJob("missing-repo"); err != nil || ok {
		t.Errorf("LastSyncJob(missing) = ok %v, err %v, want false/nil", ok, err)
	}
}

func TestMarkSyncJobFailedRetries(t *testing.T) {
	s := newJobDB(t)

	id, err := s.InsertSyncJob("repo-1", "backup", "manual")
	if err != nil {
		t.Fatalf("InsertSyncJob: %v", err)
	}

	if err := s.MarkSyncJobFailed(id, "boom", true); err != nil {
		t.Fatalf("MarkSyncJobFailed #1: %v", err)
	}
	job, _, err := s.LastSyncJob("repo-1")
	if err != nil {
		t.Fatalf("LastSyncJob: %v", err)
	}
	if job.Status != "queued" || job.RetryCount != 1 || job.ErrorMessage != "boom" {
		t.Errorf("job = %+v, want queued/retry 1/boom", job)
	}

	if err := s.MarkSyncJobFailed(id, "boom2", true); err != nil {
		t.Fatalf("MarkSyncJobFailed #2: %v", err)
	}
	job, _, err = s.LastSyncJob("repo-1")
	if err != nil {
		t.Fatalf("LastSyncJob: %v", err)
	}
	if job.Status != "queued" || job.RetryCount != 2 {
		t.Errorf("job = %+v, want queued/retry 2", job)
	}

	// Third failure exhausts the retries.
	if err := s.MarkSyncJobFailed(id, "boom3", true); err != nil {
		t.Fatalf("MarkSyncJobFailed #3: %v", err)
	}
	job, _, err = s.LastSyncJob("repo-1")
	if err != nil {
		t.Fatalf("LastSyncJob: %v", err)
	}
	if job.Status != "dead" || job.RetryCount != 3 {
		t.Errorf("job = %+v, want dead/retry 3", job)
	}

	// retry=false dies immediately.
	id2, err := s.InsertSyncJob("repo-1", "backup", "manual")
	if err != nil {
		t.Fatalf("InsertSyncJob #2: %v", err)
	}
	if err := s.MarkSyncJobFailed(id2, "fatal", false); err != nil {
		t.Fatalf("MarkSyncJobFailed (no retry): %v", err)
	}
	job, _, err = s.LastSyncJob("repo-1")
	if err != nil {
		t.Fatalf("LastSyncJob: %v", err)
	}
	if job.ID != id2 || job.Status != "dead" || job.RetryCount != 1 {
		t.Errorf("job = %+v, want dead/retry 1", job)
	}

	if err := s.MarkSyncJobFailed("missing", "x", true); !errors.Is(err, ErrNotFound) {
		t.Errorf("MarkSyncJobFailed(missing) err = %v, want ErrNotFound", err)
	}
}

func TestNextQueuedSyncJobBackoff(t *testing.T) {
	s := newJobDB(t)

	id, err := s.InsertSyncJob("repo-1", "backup", "manual")
	if err != nil {
		t.Fatalf("InsertSyncJob: %v", err)
	}
	ok, err := s.ClaimSyncJob(id)
	if err != nil || !ok {
		t.Fatalf("ClaimSyncJob = %v, %v", ok, err)
	}
	if err := s.MarkSyncJobFailed(id, "boom", true); err != nil {
		t.Fatalf("MarkSyncJobFailed: %v", err)
	}

	// Inside the 1-minute backoff: nothing to run.
	if _, ok, err := s.NextQueuedSyncJob(time.Now()); err != nil || ok {
		t.Fatalf("NextQueuedSyncJob(in backoff) = ok %v, err %v, want false/nil", ok, err)
	}
	// After the backoff: the job is eligible again.
	job, ok, err := s.NextQueuedSyncJob(time.Now().Add(2 * time.Minute))
	if err != nil || !ok {
		t.Fatalf("NextQueuedSyncJob(after backoff) = ok %v, err %v, want true/nil", ok, err)
	}
	if job.ID != id {
		t.Errorf("job.ID = %q, want %q", job.ID, id)
	}
	// At wall-clock now the job is still inside its backoff window.
	if _, ok, err := s.NextQueuedSyncJob(time.Now()); err != nil || ok {
		t.Errorf("NextQueuedSyncJob(now) = ok %v, err %v, want false", ok, err)
	}
	// The clock was turned back a year since the failure.
	if _, ok, err := s.NextQueuedSyncJob(time.Now().AddDate(-1, 0, 0)); err != nil || !ok {
		t.Errorf("NextQueuedSyncJob(a year earlier) = ok %v, err %v, want true", ok, err)
	}
}

func TestRecoverOrphanedSyncJobs(t *testing.T) {
	s := newJobDB(t)

	id, err := s.InsertSyncJob("repo-1", "backup", "manual")
	if err != nil {
		t.Fatalf("InsertSyncJob: %v", err)
	}
	if ok, err := s.ClaimSyncJob(id); err != nil || !ok {
		t.Fatalf("ClaimSyncJob = %v, %v", ok, err)
	}

	n, err := s.RecoverOrphanedSyncJobs()
	if err != nil {
		t.Fatalf("RecoverOrphanedSyncJobs: %v", err)
	}
	if n != 1 {
		t.Errorf("recovered = %d, want 1", n)
	}
	job, _, err := s.LastSyncJob("repo-1")
	if err != nil {
		t.Fatalf("LastSyncJob: %v", err)
	}
	if job.Status != "queued" {
		t.Errorf("status = %q, want queued", job.Status)
	}
	n, err = s.RecoverOrphanedSyncJobs()
	if err != nil || n != 0 {
		t.Errorf("second recover = %d, %v, want 0/nil", n, err)
	}
}

func TestSyncJobsOrder(t *testing.T) {
	s := newJobDB(t)

	for _, j := range []struct {
		id        string
		createdAt int64
	}{
		{"job-old", 1000},
		{"job-mid", 2000},
		{"job-new", 3000},
	} {
		if _, err := s.db.Exec(
			`INSERT INTO sync_jobs (id, repository_id, created_at) VALUES (?, ?, ?)`,
			j.id, "repo-1", j.createdAt); err != nil {
			t.Fatalf("raw insert %q: %v", j.id, err)
		}
	}

	all, err := s.SyncJobs(10)
	if err != nil {
		t.Fatalf("SyncJobs: %v", err)
	}
	if len(all) != 3 {
		t.Fatalf("len(SyncJobs(10)) = %d, want 3", len(all))
	}
	if all[0].ID != "job-new" || all[1].ID != "job-mid" || all[2].ID != "job-old" {
		t.Errorf("order = %s, %s, %s, want newest first",
			all[0].ID, all[1].ID, all[2].ID)
	}

	limited, err := s.SyncJobs(1)
	if err != nil {
		t.Fatalf("SyncJobs(1): %v", err)
	}
	if len(limited) != 1 || limited[0].ID != "job-new" {
		t.Errorf("SyncJobs(1) = %+v, want newest only", limited)
	}
}

func TestSyncJobRetryDelay(t *testing.T) {
	cases := []struct {
		retryCount int
		want       time.Duration
	}{
		{0, 0},
		{-1, 0},
		{1, time.Minute},
		{2, 2 * time.Minute},
		{3, 4 * time.Minute},
		{5, 16 * time.Minute},
		{6, 30 * time.Minute},
		{10, 30 * time.Minute},
	}
	for _, c := range cases {
		if got := SyncJobRetryDelay(c.retryCount); got != c.want {
			t.Errorf("SyncJobRetryDelay(%d) = %v, want %v", c.retryCount, got, c.want)
		}
	}
}

func TestSyncJobPauseResumeInterrupt(t *testing.T) {
	s := newJobDB(t)
	status := func(id string) string {
		t.Helper()
		st, err := s.SyncJobStatus(id)
		if err != nil {
			t.Fatalf("SyncJobStatus: %v", err)
		}
		return st
	}

	id, err := s.InsertSyncJob("repo-1", "backup", "scheduled")
	if err != nil {
		t.Fatalf("InsertSyncJob: %v", err)
	}
	if ok, err := s.ClaimSyncJob(id); err != nil || !ok {
		t.Fatalf("ClaimSyncJob = %v, %v", ok, err)
	}
	// An interruption is not a failure: no retry is counted.
	if err := s.MarkSyncJobInterrupted(id); err != nil {
		t.Fatalf("MarkSyncJobInterrupted: %v", err)
	}
	if job, _, _ := s.LastSyncJob("repo-1"); job.Status != "queued" || job.RetryCount != 0 {
		t.Errorf("after interrupt = %+v, want queued with retry 0", job)
	}

	if ok, err := s.PauseSyncJob(id); err != nil || !ok {
		t.Fatalf("PauseSyncJob = %v, %v", ok, err)
	}
	if got := status(id); got != "paused" {
		t.Errorf("status = %q, want paused", got)
	}
	if ok, _ := s.PauseSyncJob(id); ok {
		t.Error("pausing a paused job = true, want false")
	}
	// A paused job is never interrupted back into the queue.
	if err := s.MarkSyncJobInterrupted(id); err != nil || status(id) != "paused" {
		t.Errorf("interrupt of paused job: status %q, err %v", status(id), err)
	}

	// A failure reported after the cancel does not undo it.
	if err := s.MarkSyncJobFailed(id, "boom", true); err != nil || status(id) != "paused" {
		t.Errorf("late failure: status %q, err %v, want paused", status(id), err)
	}
	if err := s.MarkSyncJobRetrying(id, "network"); err != nil || status(id) != "paused" {
		t.Errorf("late transient failure: status %q, err %v, want paused", status(id), err)
	}
	// Pausing all and resuming all moves paused jobs back to queued.
	if _, err := s.PauseAllSyncJobs(); err != nil {
		t.Fatalf("PauseAllSyncJobs: %v", err)
	}
	if n, err := s.ResumeAllPausedSyncJobs(); err != nil || n != 1 || status(id) != "queued" {
		t.Errorf("ResumeAllPausedSyncJobs = %d, %v, status %q", n, err, status(id))
	}
	if ok, err := s.CancelSyncJob(id); err != nil || !ok || status(id) != "cancelled" {
		t.Errorf("CancelSyncJob = %v, %v, status %q", ok, err, status(id))
	}
	if err := s.MarkSyncJobRetrying(id, "network"); err != nil || status(id) != "cancelled" {
		t.Errorf("late failure after cancel: status %q, err %v, want cancelled", status(id), err)
	}
	if ok, _ := s.ResumeSyncJob(id); ok || status(id) != "cancelled" {
		t.Errorf("resuming a cancelled job = %v, status %q, want false/cancelled", ok, status(id))
	}
	if err := s.MarkSyncJobInterrupted(id); err != nil || status(id) != "cancelled" {
		t.Errorf("interrupting cancelled job: status %q, err %v", status(id), err)
	}
	id, err = s.InsertSyncJob("repo-1", "backup", "scheduled")
	if err != nil {
		t.Fatalf("InsertSyncJob #2: %v", err)
	}
	if ok, err := s.PauseSyncJob(id); err != nil || !ok {
		t.Fatalf("PauseSyncJob #2 = %v, %v", ok, err)
	}
	if ok, err := s.ResumeSyncJob(id); err != nil || !ok {
		t.Fatalf("ResumeSyncJob = %v, %v", ok, err)
	}
	job, _, _ := s.LastSyncJob("repo-1")
	if job.Status != "queued" || job.RetryCount != 0 || job.ErrorMessage != "" || job.FinishedAt != 0 {
		t.Errorf("after resume = %+v, want fresh queued job", job)
	}
	if ok, _ := s.ResumeSyncJob(id); ok {
		t.Error("resuming a queued job = true, want false")
	}
	if err := s.MarkSyncJobFailed(id, "fatal", false); err != nil {
		t.Fatalf("MarkSyncJobFailed: %v", err)
	}
	if ok, err := s.ResumeSyncJob(id); err != nil || !ok || status(id) != "queued" {
		t.Errorf("resume of dead job = %v, %v, status %q", ok, err, status(id))
	}
	if _, err := s.SyncJobStatus("missing"); !errors.Is(err, ErrNotFound) {
		t.Errorf("SyncJobStatus(missing) err = %v, want ErrNotFound", err)
	}
}

func TestMarkSyncJobDoneAfterPauseAndCancel(t *testing.T) {
	s := newJobDB(t)

	paused, err := s.InsertSyncJob("repo-1", "backup", "scheduled")
	if err != nil {
		t.Fatalf("InsertSyncJob: %v", err)
	}
	if ok, err := s.ClaimSyncJob(paused); err != nil || !ok {
		t.Fatalf("ClaimSyncJob = %v, %v", ok, err)
	}
	if ok, err := s.PauseSyncJob(paused); err != nil || !ok {
		t.Fatalf("PauseSyncJob = %v, %v", ok, err)
	}
	// Work that finished before the pause took effect is done, not paused.
	if err := s.MarkSyncJobDone(paused, 3, 99, "snap-1"); err != nil {
		t.Fatalf("MarkSyncJobDone after pause: %v", err)
	}
	job, ok, err := s.LastSyncJob("repo-1")
	if err != nil || !ok {
		t.Fatalf("LastSyncJob: ok %v err %v", ok, err)
	}
	if job.ID != paused || job.Status != "done" || job.SnapshotID != "snap-1" || job.Progress != 1.0 {
		t.Errorf("job after done from paused = %+v, want done with stats", job)
	}

	cancelled, err := s.InsertSyncJob("repo-1", "backup", "scheduled")
	if err != nil {
		t.Fatalf("InsertSyncJob #2: %v", err)
	}
	if ok, err := s.ClaimSyncJob(cancelled); err != nil || !ok {
		t.Fatalf("ClaimSyncJob #2 = %v, %v", ok, err)
	}
	if ok, err := s.CancelSyncJob(cancelled); err != nil || !ok {
		t.Fatalf("CancelSyncJob = %v, %v", ok, err)
	}
	// Nothing turns a cancelled job back into done, and that is not an error.
	if err := s.MarkSyncJobDone(cancelled, 4, 100, "snap-2"); err != nil {
		t.Fatalf("MarkSyncJobDone after cancel: %v", err)
	}
	got, err := s.SyncJobStatus(cancelled)
	if err != nil || got != "cancelled" {
		t.Errorf("status after done from cancelled = %q, %v; want cancelled", got, err)
	}
	if err := s.MarkSyncJobDone("missing", 0, 0, ""); !errors.Is(err, ErrNotFound) {
		t.Errorf("MarkSyncJobDone(missing) err = %v, want ErrNotFound", err)
	}
}

func TestMarkSyncJobRetryingKeepsTransientFailuresQueued(t *testing.T) {
	s := newJobDB(t)
	id, err := s.InsertSyncJob("repo-1", "backup", "scheduled")
	if err != nil {
		t.Fatalf("InsertSyncJob: %v", err)
	}
	for i := 1; i < SyncJobTransientAttempts; i++ {
		if err := s.MarkSyncJobRetrying(id, "network is unreachable"); err != nil {
			t.Fatalf("MarkSyncJobRetrying #%d: %v", i, err)
		}
		if st, _ := s.SyncJobStatus(id); st != "queued" {
			t.Fatalf("after %d transient failures status = %q, want queued", i, st)
		}
	}
	if err := s.MarkSyncJobRetrying(id, "network is unreachable"); err != nil {
		t.Fatalf("MarkSyncJobRetrying (last): %v", err)
	}
	if st, _ := s.SyncJobStatus(id); st != "dead" {
		t.Errorf("after %d transient failures status = %q, want dead", SyncJobTransientAttempts, st)
	}
}

// A late failure must not touch a job the user has just resumed: it stays
// queued with no retry counted, no error message and no backoff window.
func TestMarkSyncJobFailedSkipsResumedJob(t *testing.T) {
	s := newJobDB(t)
	id, err := s.InsertSyncJob("repo-1", "backup", "scheduled")
	if err != nil {
		t.Fatalf("InsertSyncJob: %v", err)
	}
	if ok, err := s.ClaimSyncJob(id); err != nil || !ok {
		t.Fatalf("ClaimSyncJob = %v, %v", ok, err)
	}
	if ok, err := s.PauseSyncJob(id); err != nil || !ok {
		t.Fatalf("PauseSyncJob = %v, %v", ok, err)
	}
	if ok, err := s.ResumeSyncJob(id); err != nil || !ok {
		t.Fatalf("ResumeSyncJob = %v, %v", ok, err)
	}

	if err := s.MarkSyncJobRetrying(id, "context canceled"); err != nil {
		t.Fatalf("MarkSyncJobRetrying after resume: %v", err)
	}
	if err := s.MarkSyncJobFailed(id, "context canceled", true); err != nil {
		t.Fatalf("MarkSyncJobFailed after resume: %v", err)
	}
	job, ok, err := s.LastSyncJob("repo-1")
	if err != nil || !ok {
		t.Fatalf("LastSyncJob: ok %v err %v", ok, err)
	}
	if job.Status != "queued" || job.RetryCount != 0 || job.ErrorMessage != "" {
		t.Errorf("resumed job = %+v, want a fresh queued job with no retry", job)
	}
	if _, ok, err := s.NextQueuedSyncJob(time.Now()); err != nil || !ok {
		t.Errorf("resumed job is not runnable at once: ok %v, err %v", ok, err)
	}
}
