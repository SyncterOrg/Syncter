package store

import (
	"database/sql"
	"errors"
	"fmt"
	"time"

	"github.com/google/uuid"
)

// SyncJob is one queued/active/done sync job row, the Go port of the Dart
// SyncJobQueue database entries.
type SyncJob struct {
	ID               string  `json:"id"`
	RepositoryID     string  `json:"repositoryId"`
	SyncMode         string  `json:"syncMode"`
	TriggerType      string  `json:"triggerType"`
	Status           string  `json:"status"`
	Progress         float64 `json:"progress"`
	FilesChecked     int     `json:"filesChecked"`
	FilesChanged     int     `json:"filesChanged"`
	BytesTransferred int64   `json:"bytesTransferred"`
	SnapshotID       string  `json:"snapshotId,omitempty"`
	ErrorMessage     string  `json:"errorMessage,omitempty"`
	RetryCount       int     `json:"retryCount"`
	StartedAt        int64   `json:"startedAt,omitempty"`
	FinishedAt       int64   `json:"finishedAt,omitempty"`
	CreatedAt        int64   `json:"createdAt"`
	SkippedJSON      string  `json:"skippedJson,omitempty"`
}

const syncJobColumns = `id, repository_id, sync_mode, trigger_type, status,
	progress, files_checked, files_changed, bytes_transferred,
	COALESCE(snapshot_id, ''), COALESCE(error_message, ''), retry_count,
	COALESCE(started_at, 0), COALESCE(finished_at, 0), created_at,
	COALESCE(skipped_json, '')`

func scanSyncJob(row scanner) (SyncJob, error) {
	var j SyncJob
	err := row.Scan(&j.ID, &j.RepositoryID, &j.SyncMode, &j.TriggerType,
		&j.Status, &j.Progress, &j.FilesChecked, &j.FilesChanged,
		&j.BytesTransferred, &j.SnapshotID, &j.ErrorMessage, &j.RetryCount,
		&j.StartedAt, &j.FinishedAt, &j.CreatedAt, &j.SkippedJSON)
	return j, err
}

// SyncJobRetryDelay returns how long a failed job waits before it may be
// retried: 0 for retryCount <= 0, otherwise 1<<(retryCount-1) minutes capped
// at 30 minutes.
func SyncJobRetryDelay(retryCount int) time.Duration {
	if retryCount <= 0 {
		return 0
	}
	shift := retryCount - 1
	if shift > 5 {
		shift = 5
	}
	delay := time.Duration(1<<shift) * time.Minute
	if delay > 30*time.Minute {
		delay = 30 * time.Minute
	}
	return delay
}

// InsertSyncJob queues a new sync job and returns its id.
func (s *Store) InsertSyncJob(repositoryID, mode, trigger string) (string, error) {
	if err := s.checkWritable(); err != nil {
		return "", err
	}
	id := uuid.NewString()
	_, err := s.db.Exec(
		`INSERT INTO sync_jobs
			(id, repository_id, sync_mode, trigger_type, status, created_at)
		 VALUES (?, ?, ?, ?, 'queued', ?)`,
		id, repositoryID, mode, trigger, time.Now().UnixMilli())
	if err != nil {
		return "", err
	}
	return id, nil
}

// ClaimSyncJob atomically moves a queued job to active. It reports false when
// the job does not exist or is not queued.
func (s *Store) ClaimSyncJob(id string) (bool, error) {
	if err := s.checkWritable(); err != nil {
		return false, err
	}
	res, err := s.db.Exec(
		`UPDATE sync_jobs SET status = 'active', started_at = ?
		 WHERE id = ? AND status = 'queued'`,
		time.Now().UnixMilli(), id)
	if err != nil {
		return false, err
	}
	n, err := res.RowsAffected()
	if err != nil {
		return false, err
	}
	return n == 1, nil
}

// NextQueuedSyncJob returns the oldest queued job that is not inside its
// retry backoff window, looking at at most the 50 oldest queued jobs.
func (s *Store) NextQueuedSyncJob(now time.Time) (SyncJob, bool, error) {
	rows, err := s.db.Query(
		`SELECT ` + syncJobColumns + ` FROM sync_jobs WHERE status = 'queued'
		 ORDER BY created_at ASC LIMIT 50`)
	if err != nil {
		return SyncJob{}, false, err
	}
	defer rows.Close()
	nowMs := now.UnixMilli()
	for rows.Next() {
		j, err := scanSyncJob(rows)
		if err != nil {
			return SyncJob{}, false, err
		}
		// The distance counts in both directions: a failure far in the future
		// was before the clock was turned back.
		if j.RetryCount > 0 && j.FinishedAt != 0 &&
			max(nowMs-j.FinishedAt, j.FinishedAt-nowMs) < SyncJobRetryDelay(j.RetryCount).Milliseconds() {
			continue
		}
		return j, true, nil
	}
	if err := rows.Err(); err != nil {
		return SyncJob{}, false, err
	}
	return SyncJob{}, false, nil
}

// LastSyncJob returns the newest job of a repository, the one recorded last:
// created_at lies in the future after the clock was turned back. ok is false
// when the repository has no jobs.
func (s *Store) LastSyncJob(repositoryID string) (SyncJob, bool, error) {
	j, err := scanSyncJob(s.db.QueryRow(
		`SELECT `+syncJobColumns+` FROM sync_jobs WHERE repository_id = ?
		 ORDER BY rowid DESC LIMIT 1`, repositoryID))
	if errors.Is(err, sql.ErrNoRows) {
		return SyncJob{}, false, nil
	}
	if err != nil {
		return SyncJob{}, false, err
	}
	return j, true, nil
}

// SyncJobActiveForRepository reports whether any job of a repository is
// currently active.
func (s *Store) SyncJobActiveForRepository(repositoryID string) (bool, error) {
	var n int
	err := s.db.QueryRow(
		`SELECT COUNT(*) FROM sync_jobs
		 WHERE repository_id = ? AND status = 'active'`,
		repositoryID).Scan(&n)
	if err != nil {
		return false, err
	}
	return n > 0, nil
}

// MarkSyncJobDone marks a job finished successfully with full progress. An
// empty snapshotID is stored as NULL. A paused job becomes done: the work
// finished, so it must not run again. A cancelled job is a quiet no-op and
// never becomes done. It returns ErrNotFound (wrapped) only when the job
// does not exist.
func (s *Store) MarkSyncJobDone(id string, filesChanged int, bytesTransferred int64, snapshotID string) error {
	return s.MarkSyncJobDoneWithSkipped(id, filesChanged, bytesTransferred, snapshotID, "")
}

// MarkSyncJobDoneWithSkipped marks a job done and stores the backup's skipped
// files report JSON (empty clears the column).
func (s *Store) MarkSyncJobDoneWithSkipped(id string, filesChanged int, bytesTransferred int64, snapshotID, skippedJSON string) error {
	if err := s.checkWritable(); err != nil {
		return err
	}
	res, err := s.db.Exec(
		`UPDATE sync_jobs
		 SET status = 'done', finished_at = ?, progress = 1.0,
		     files_changed = ?, bytes_transferred = ?,
		     snapshot_id = NULLIF(?, ''), skipped_json = NULLIF(?, '')
		 WHERE id = ? AND status != 'cancelled'`,
		time.Now().UnixMilli(), filesChanged, bytesTransferred, snapshotID, skippedJSON, id)
	if err != nil {
		return err
	}
	n, err := res.RowsAffected()
	if err != nil {
		return err
	}
	if n == 0 {
		// A cancelled job stays cancelled and is not an error. Anything else
		// means the row does not exist.
		var status string
		err := s.db.QueryRow(`SELECT status FROM sync_jobs WHERE id = ?`, id).Scan(&status)
		if err == nil && status == "cancelled" {
			return nil
		}
		return fmt.Errorf("sync job %q: %w", id, ErrNotFound)
	}
	return nil
}

// Attempts before a failed job is given up ('dead'). A transient failure (the
// network, a busy or unplugged repository) gets more attempts: the backoff
// caps at 30 minutes, so 12 attempts keep retrying for about four hours.
const (
	SyncJobAttempts          = 3
	SyncJobTransientAttempts = 12
)

// MarkSyncJobFailed records a failure: retry_count increments, and the job
// goes back to 'queued' while retries remain (retry true and retry_count below
// SyncJobAttempts), otherwise to 'dead'.
func (s *Store) MarkSyncJobFailed(id, message string, retry bool) error {
	attempts := 0
	if retry {
		attempts = SyncJobAttempts
	}
	return s.markSyncJobFailed(id, message, attempts)
}

// MarkSyncJobRetrying records a transient failure: like MarkSyncJobFailed,
// but the job stays queued for up to SyncJobTransientAttempts attempts.
func (s *Store) MarkSyncJobRetrying(id, message string) error {
	return s.markSyncJobFailed(id, message, SyncJobTransientAttempts)
}

func (s *Store) markSyncJobFailed(id, message string, attempts int) error {
	if err := s.checkWritable(); err != nil {
		return err
	}
	var old int
	err := s.db.QueryRow(
		`SELECT retry_count FROM sync_jobs WHERE id = ?`, id).Scan(&old)
	if errors.Is(err, sql.ErrNoRows) {
		return fmt.Errorf("sync job %q: %w", id, ErrNotFound)
	}
	if err != nil {
		return err
	}
	n := old + 1
	status := "queued"
	if n >= attempts {
		status = "dead"
	}
	_, err = s.db.Exec(
		`UPDATE sync_jobs
		 SET status = ?, finished_at = ?, error_message = ?, retry_count = ?,
		     skipped_json = NULL
		 WHERE id = ? AND status != 'paused' AND status != 'cancelled'
		   AND NOT (status = 'queued' AND started_at IS NOT NULL)`,
		// A pause or cancel wins over a late failure, and so does a job the
		// user resumed: a row that is queued again already carries a
		// started_at from its claim, and a late failure must not put a
		// backoff and an error message on it.
		status, time.Now().UnixMilli(), message, n, id)
	return err
}

// MarkSyncJobInterrupted re-queues an active job whose run was cut short (the
// daemon or app shut down). It is not a failure: retry_count and the backoff
// stay as they were, so the job resumes as soon as a runner starts.
func (s *Store) MarkSyncJobInterrupted(id string) error {
	if err := s.checkWritable(); err != nil {
		return err
	}
	_, err := s.db.Exec(
		`UPDATE sync_jobs SET status = 'queued' WHERE id = ? AND status = 'active'`, id)
	return err
}

// PauseSyncJob stops a queued or active job without dropping it. A runner of
// an active job sees the change, stops the run gracefully and leaves it
// paused; ResumeSyncJob or the next app launch queues it again. It reports
// false when the job is not queued or active.
func (s *Store) PauseSyncJob(id string) (bool, error) {
	return s.updateSyncJobStatus(id,
		`UPDATE sync_jobs SET status = 'paused', finished_at = ?
		 WHERE id = ? AND status IN ('queued', 'active')`,
		time.Now().UnixMilli(), id)
}

// PauseAllSyncJobs pauses every queued or active job and returns how many
// rows changed.
func (s *Store) PauseAllSyncJobs() (int64, error) {
	if err := s.checkWritable(); err != nil {
		return 0, err
	}
	res, err := s.db.Exec(
		`UPDATE sync_jobs SET status = 'paused', finished_at = ?
		 WHERE status IN ('queued', 'active')`,
		time.Now().UnixMilli())
	if err != nil {
		return 0, err
	}
	return res.RowsAffected()
}

// CancelSyncJob drops a queued, active or paused job. It stops gracefully and
// becomes a terminal 'cancelled' row that never resumes; data already uploaded
// is still reused by the next backup. It reports false when the job is in any
// other state.
func (s *Store) CancelSyncJob(id string) (bool, error) {
	return s.updateSyncJobStatus(id,
		`UPDATE sync_jobs SET status = 'cancelled', finished_at = ?
		 WHERE id = ? AND status IN ('queued', 'active', 'paused')`,
		time.Now().UnixMilli(), id)
}

// ResumeSyncJob queues a paused, failed or dead job again with a fresh retry
// budget. Cancelled jobs never return. It reports false when the job is in
// any other state.
func (s *Store) ResumeSyncJob(id string) (bool, error) {
	return s.updateSyncJobStatus(id,
		`UPDATE sync_jobs
		 SET status = 'queued', retry_count = 0, error_message = NULL, finished_at = NULL,
		     skipped_json = NULL
		 WHERE id = ? AND status IN ('paused', 'failed', 'dead')`, id)
}

// ResumeAllPausedSyncJobs queues every paused job again. The app and daemon
// call it once on start so a job the user paused resumes on the next launch.
func (s *Store) ResumeAllPausedSyncJobs() (int64, error) {
	if err := s.checkWritable(); err != nil {
		return 0, err
	}
	res, err := s.db.Exec(
		`UPDATE sync_jobs
		 SET status = 'queued', retry_count = 0, error_message = NULL, finished_at = NULL,
		     skipped_json = NULL
		 WHERE status = 'paused'`)
	if err != nil {
		return 0, err
	}
	return res.RowsAffected()
}

func (s *Store) updateSyncJobStatus(id, query string, args ...any) (bool, error) {
	if err := s.checkWritable(); err != nil {
		return false, err
	}
	res, err := s.db.Exec(query, args...)
	if err != nil {
		return false, err
	}
	n, err := res.RowsAffected()
	return n == 1, err
}

// SyncJobStatus returns a job's status, or ErrNotFound (wrapped).
func (s *Store) SyncJobStatus(id string) (string, error) {
	var status string
	err := s.db.QueryRow(`SELECT status FROM sync_jobs WHERE id = ?`, id).Scan(&status)
	if errors.Is(err, sql.ErrNoRows) {
		return "", fmt.Errorf("sync job %q: %w", id, ErrNotFound)
	}
	return status, err
}

// RecoverOrphanedSyncJobs requeues jobs left 'active' by a crash and returns
// how many rows were changed.
func (s *Store) RecoverOrphanedSyncJobs() (int64, error) {
	if err := s.checkWritable(); err != nil {
		return 0, err
	}
	res, err := s.db.Exec(
		`UPDATE sync_jobs SET status = 'queued' WHERE status = 'active'`)
	if err != nil {
		return 0, err
	}
	return res.RowsAffected()
}

// UpdateSyncJobProgress writes live progress for an active backup job. It
// affects only rows still active, so a pause or cancel is never overwritten.
func (s *Store) UpdateSyncJobProgress(id string, progress float64, filesChecked, filesChanged int, bytesTransferred int64) error {
	if err := s.checkWritable(); err != nil {
		return err
	}
	_, err := s.db.Exec(
		`UPDATE sync_jobs
		 SET progress = ?, files_checked = ?, files_changed = ?, bytes_transferred = ?
		 WHERE id = ? AND status = 'active'`,
		progress, filesChecked, filesChanged, bytesTransferred, id)
	return err
}

// SyncJobsByStatus lists jobs with the given status, oldest first.
func (s *Store) SyncJobsByStatus(status string) ([]SyncJob, error) {
	rows, err := s.db.Query(
		`SELECT `+syncJobColumns+` FROM sync_jobs
		 WHERE status = ? ORDER BY created_at ASC, rowid ASC`, status)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []SyncJob{}
	for rows.Next() {
		j, err := scanSyncJob(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, j)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	return out, nil
}

// SyncJobs lists jobs newest first, at most limit rows.
func (s *Store) SyncJobs(limit int) ([]SyncJob, error) {
	rows, err := s.db.Query(
		`SELECT `+syncJobColumns+` FROM sync_jobs
		 ORDER BY created_at DESC, rowid DESC LIMIT ?`, limit)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []SyncJob{}
	for rows.Next() {
		j, err := scanSyncJob(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, j)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	return out, nil
}
