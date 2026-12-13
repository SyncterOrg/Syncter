// Package scheduler runs the app's scheduled backup queue without the
// Flutter app. It mirrors frontend/lib/src/features/sync/application/
// sync_job_queue.dart (evaluateAllPolicies, enqueue, claim, execute, mark
// done/failed) and sync_policy_service.dart over the shared SQLite database.
package scheduler

import (
	"context"
	"encoding/json"
	"errors"
	"sort"
	"strings"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/store"
)

// Policy is the part of the app's SyncPolicy JSON (app_preferences key
// "sync_policy::<repositoryId>") the daemon needs.
type Policy struct {
	Mode           string   `json:"mode"`
	Trigger        string   `json:"trigger"`
	CronExpression string   `json:"cronExpression"`
	SyncSources    []string `json:"syncSources"`
}

// ScheduleInterval mirrors the app: trimmed "@hourly" 1h, "@daily" 24h,
// "@weekly" 7*24h, anything else 15 minutes.
func ScheduleInterval(cron string) time.Duration {
	switch strings.TrimSpace(cron) {
	case "@hourly":
		return time.Hour
	case "@daily":
		return 24 * time.Hour
	case "@weekly":
		return 7 * 24 * time.Hour
	default:
		return 15 * time.Minute
	}
}

// BackupResult is what one backup run reported back to the queue.
type BackupResult struct {
	SnapshotID   string
	Skipped      bool
	FilesNew     int
	FilesChanged int
	DataAdded    int64
}

// BackupFunc runs one backup of sources into repo.
type BackupFunc func(ctx context.Context, repo store.Repository, sources []string) (BackupResult, error)

// Queue is the daemon's port of the app's sync job queue: it enqueues due
// scheduled backups and runs queued jobs one at a time.
type Queue struct {
	Store  *store.Store
	Backup BackupFunc
	Now    func() time.Time                 // nil: time.Now
	Logf   func(format string, args ...any) // nil: discard
}

func (q *Queue) now() time.Time {
	if q.Now != nil {
		return q.Now()
	}
	return time.Now()
}

func (q *Queue) logf(format string, args ...any) {
	if q.Logf != nil {
		q.Logf(format, args...)
	}
}

// Evaluate enqueues every due scheduled backup, then runs queued jobs.
func (q *Queue) Evaluate(ctx context.Context) error {
	policies, err := q.Store.SyncPolicies()
	if err != nil {
		return err
	}
	repos, err := q.Store.Repositories()
	if err != nil {
		return err
	}
	existing := make(map[string]bool, len(repos))
	for _, r := range repos {
		existing[r.ID] = true
	}

	ids := make([]string, 0, len(policies))
	for id := range policies {
		ids = append(ids, id)
	}
	sort.Strings(ids)

	now := q.now()
	for _, id := range ids {
		var p Policy
		if err := json.Unmarshal(policies[id], &p); err != nil {
			continue // an unreadable policy is skipped, as in the app
		}
		// Shortcut: only backup schedules run on their own. One-way and
		// two-way schedules stay manual until that path is reviewed, and a
		// blank trigger is the app's "manual".
		if normaliseTrigger(p.Trigger) != "scheduled" || normaliseMode(p.Mode) != "backup" {
			continue
		}
		if len(scheduledSources(p)) == 0 {
			continue
		}
		// A removed location's schedule would queue a failing job every
		// interval, forever.
		if !existing[id] {
			continue
		}
		active, err := q.Store.SyncJobActiveForRepository(id)
		if err != nil {
			return err
		}
		if active {
			continue
		}
		last, found, err := q.Store.LastSyncJob(id)
		if err != nil {
			return err
		}
		if found && now.Sub(time.UnixMilli(last.CreatedAt)) < ScheduleInterval(p.CronExpression) {
			continue
		}
		if _, err := q.Store.InsertSyncJob(id, "backup", "scheduled"); err != nil {
			return err
		}
		q.logf("queued scheduled backup for %s", id)
	}
	return q.RunQueued(ctx)
}

// RunQueued runs ready queued jobs one at a time until none is ready or ctx
// ends. Store errors from claiming, selecting and marking jobs are returned.
func (q *Queue) RunQueued(ctx context.Context) error {
	for {
		if err := ctx.Err(); err != nil {
			return err
		}
		job, ok, err := q.Store.NextQueuedSyncJob(q.now())
		if err != nil {
			return err
		}
		if !ok {
			return nil
		}
		// Claim atomically before running, so a second runner cannot start
		// the same job concurrently.
		claimed, err := q.Store.ClaimSyncJob(job.ID)
		if err != nil {
			return err
		}
		if !claimed {
			continue
		}
		if err := q.execute(ctx, job); err != nil {
			return err
		}
	}
}

func (q *Queue) execute(ctx context.Context, job store.SyncJob) error {
	if job.SyncMode != "backup" {
		return q.Store.MarkSyncJobFailed(job.ID,
			"Only scheduled backups run outside the Syncter app.", false)
	}
	repo, err := q.Store.Repository(job.RepositoryID)
	if errors.Is(err, store.ErrNotFound) {
		// Retrying cannot bring a removed location back.
		return q.Store.MarkSyncJobFailed(job.ID,
			"This backup location is no longer available.", false)
	}
	if err != nil {
		return err
	}
	sources := scheduledSources(q.policy(repo.ID))
	if len(sources) == 0 {
		return q.Store.MarkSyncJobFailed(job.ID,
			"Choose folders to back up first.", true)
	}
	if q.Backup == nil {
		return errors.New("scheduler: Queue.Backup is not configured")
	}

	res, err := q.Backup(ctx, repo, sources)
	if err != nil {
		markErr := q.Store.MarkSyncJobFailed(job.ID, err.Error(), true)
		if actErr := q.Store.RecordActivity(store.ActivityEntry{
			RepositoryID: repo.ID,
			Kind:         "backup",
			Status:       "error",
			Title:        "Backup failed",
			Detail:       err.Error(),
		}); actErr != nil {
			q.logf("record activity: %v", actErr)
		}
		q.logf("scheduled backup for %s failed: %v", repo.ID, err)
		return markErr
	}

	if err := q.Store.MarkSyncJobDone(job.ID,
		res.FilesNew+res.FilesChanged, res.DataAdded, res.SnapshotID); err != nil {
		return err
	}
	if !res.Skipped && res.SnapshotID != "" {
		// The app re-reads the version list instead of showing a stale cache.
		if err := q.Store.RemoveRepositorySnapshotData(repo.ID); err != nil {
			q.logf("drop snapshot cache for %s: %v", repo.ID, err)
		}
	}
	title, status, detail := "Backup completed", "success", "New version saved."
	if res.Skipped {
		title, status, detail = "Backup skipped", "info",
			"No changes detected. Version creation was skipped."
	}
	if err := q.Store.RecordActivity(store.ActivityEntry{
		RepositoryID: repo.ID,
		Kind:         "backup",
		Status:       status,
		Title:        title,
		Detail:       detail,
	}); err != nil {
		q.logf("record activity: %v", err)
	}
	return nil
}

// policy reads a repository's stored SyncPolicy. An unreadable or missing
// policy behaves like the app's default: no folders.
func (q *Queue) policy(repositoryID string) Policy {
	policies, err := q.Store.SyncPolicies()
	if err != nil {
		q.logf("read sync policies: %v", err)
		return Policy{}
	}
	raw, ok := policies[repositoryID]
	if !ok {
		return Policy{}
	}
	var p Policy
	if err := json.Unmarshal(raw, &p); err != nil {
		q.logf("decode sync policy for %s: %v", repositoryID, err)
	}
	return p
}

// normaliseMode mirrors SyncPolicy.fromJson: mode is "backup" unless it is
// "oneWay" or "twoWay".
func normaliseMode(v string) string {
	if v == "oneWay" || v == "twoWay" {
		return v
	}
	return "backup"
}

// normaliseTrigger mirrors SyncPolicy.fromJson: "scheduled", "onFileChange"
// and "onAppOpen" survive; anything else is "manual".
func normaliseTrigger(v string) string {
	switch v {
	case "scheduled", "onFileChange", "onAppOpen":
		return v
	default:
		return "manual"
	}
}

// scheduledSources returns the policy's folders with blank entries dropped.
func scheduledSources(p Policy) []string {
	out := make([]string, 0, len(p.SyncSources))
	for _, s := range p.SyncSources {
		if trimmed := strings.TrimSpace(s); trimmed != "" {
			out = append(out, trimmed)
		}
	}
	return out
}
