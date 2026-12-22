// Package scheduler runs the app's scheduled backup queue without the
// Flutter app. It mirrors frontend/lib/src/features/sync/application/
// sync_job_queue.dart (evaluateAllPolicies, enqueue, claim, execute, mark
// done/failed) and sync_policy_service.dart over the shared SQLite database.
package scheduler

import (
	"context"
	"encoding/json"
	"errors"
	"net"
	"sort"
	"strings"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/constraints"
	"github.com/SyncterOrg/Syncter/go/internal/crash"
	"github.com/SyncterOrg/Syncter/go/internal/ignore"
	"github.com/SyncterOrg/Syncter/go/internal/resticops"
	"github.com/SyncterOrg/Syncter/go/internal/session"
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

// ScheduleInterval reads a schedule's text: "@hourly", "@daily" or "@weekly".
// Anything else means daily.
func ScheduleInterval(cron string) time.Duration {
	switch strings.TrimSpace(cron) {
	case "@hourly":
		return time.Hour
	case "@weekly":
		return 7 * 24 * time.Hour
	default:
		return 24 * time.Hour
	}
}

// BackupResult is what one backup run reported back to the queue.
type BackupResult struct {
	SnapshotID     string
	Skipped        bool
	FilesNew       int
	FilesChanged   int
	DataAdded      int64
	SkippedCount   int
	SkippedFiles   []resticops.SourceIssue
	EmptySources   []string
	IgnoreProblems []ignore.Problem
	// IgnoreProblemsCount is the exact total when the engine capped the
	// ignore-problems list; zero when the list it returned is complete.
	IgnoreProblemsCount int
}

// BackupFunc runs one backup of sources into repo.
type BackupFunc func(ctx context.Context, repo store.Repository, sources []string) (BackupResult, error)

// BackupJobFunc runs one backup job, carrying its sync_jobs id.
type BackupJobFunc func(ctx context.Context, job store.SyncJob, repo store.Repository, sources []string) (BackupResult, error)

// ErrDeferred tells RunQueued to stop this round without failing the job. The
// job row is already returned to queued (for example BACKUP_BUSY or vault
// key-off pending).
var ErrDeferred = errors.New("scheduler: job deferred")

// Queue is the daemon's port of the app's sync job queue: it enqueues due
// scheduled backups and runs queued jobs one at a time.
type Queue struct {
	Store     *store.Store
	Backup    BackupFunc
	BackupJob BackupJobFunc
	Now       func() time.Time                 // nil: time.Now
	Logf      func(format string, args ...any) // nil: discard

	// AcquireSlot, when set, waits for the shared backup slot before a backup
	// job is claimed. Returning ErrDeferred stops the round.
	AcquireSlot func(ctx context.Context, job store.SyncJob) (release func(), err error)
	OnJobStart  func(job store.SyncJob, repo store.Repository, cancel context.CancelFunc)
	OnJobEnd    func(job store.SyncJob)

	// BeforeNext, when set, runs before each queued job is taken, so a due
	// cleanup goes before a backup that has not started. Only
	// a ctx error is returned; other failures are the hook's to log.
	BeforeNext func(ctx context.Context) error

	// blockedLog is the last blocked reason logged per repository, so a
	// persistent block is not repeated on every evaluation.
	blockedLog  map[string]string
	appOpenDone map[string]bool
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

// ResumePaused queues every paused job again. Call it once when the daemon
// starts: a job the user paused resumes on the next launch.
func (q *Queue) ResumePaused() error {
	n, err := q.Store.ResumeAllPausedSyncJobs()
	if err != nil {
		return err
	}
	if n > 0 {
		q.logf("resumed %d paused job(s)", n)
	}
	return nil
}

// Evaluate enqueues every due scheduled backup and once-per-session app-open
// backup, then runs queued jobs.
func (q *Queue) Evaluate(ctx context.Context) error {
	return q.EvaluateTriggers(ctx, "scheduled", "onAppOpen")
}

// EvaluateTriggers enqueues due backups whose normalised policy trigger is in
// triggers, then runs queued jobs. "onAppOpen" runs once per repository for
// this Queue instance; "scheduled" keeps its interval rule.
func (q *Queue) EvaluateTriggers(ctx context.Context, triggers ...string) error {
	allowed := make(map[string]bool, len(triggers))
	for _, t := range triggers {
		allowed[t] = true
	}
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
		trigger := normaliseTrigger(p.Trigger)
		// Shortcut: only backup schedules run on their own. One-way and
		// two-way schedules stay manual until that path is reviewed, and a
		// blank trigger is the app's "manual".
		if !allowed[trigger] || normaliseMode(p.Mode) != "backup" {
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
		// A job still queued or paused (waiting out a backoff or resume)
		// already covers this schedule; a second one would only run the same
		// backup twice.
		if found && (last.Status == "queued" || last.Status == "paused") {
			continue
		}
		if trigger == "onAppOpen" {
			if q.appOpenDone != nil && q.appOpenDone[id] {
				continue
			}
		} else if found && now.Sub(time.UnixMilli(last.CreatedAt)).Abs() < ScheduleInterval(p.CronExpression) {
			// The distance counts in both directions: a job far in the future was
			// made before the clock was turned back.
			continue
		}
		// Only automatic runs are gated, and only once due (reading the power
		// state forks pmset on macOS). A blocked schedule waits without
		// enqueuing; the reason is logged only when it changes.
		if reason, blocked := constraints.FromPolicy(policies[id]).Blocked(); blocked {
			if q.blockedLog == nil {
				q.blockedLog = map[string]string{}
			}
			if q.blockedLog[id] != reason {
				q.logf("skipping scheduled backup for %s: %s", id, reason)
				q.blockedLog[id] = reason
			}
			continue
		}
		delete(q.blockedLog, id)
		if _, err := q.Store.InsertSyncJob(id, "backup", trigger); err != nil {
			return err
		}
		if trigger == "onAppOpen" {
			if q.appOpenDone == nil {
				q.appOpenDone = map[string]bool{}
			}
			q.appOpenDone[id] = true
		}
		q.logf("queued %s backup for %s", trigger, id)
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
		if q.BeforeNext != nil {
			if err := q.BeforeNext(ctx); err != nil {
				return err
			}
		}
		job, ok, err := q.Store.NextQueuedSyncJob(q.now())
		if err != nil {
			return err
		}
		if !ok {
			return nil
		}
		stop, err := q.runQueuedJob(ctx, job)
		if err != nil {
			return err
		}
		if stop {
			return nil
		}
	}
}

// runQueuedJob takes the backup slot for one job, claims it and executes it.
// The slot is released on every path, including panics and deferred runs.
func (q *Queue) runQueuedJob(ctx context.Context, job store.SyncJob) (deferred bool, err error) {
	if job.SyncMode == "backup" && q.AcquireSlot != nil {
		release, err := q.AcquireSlot(ctx, job)
		if err != nil {
			if errors.Is(err, ErrDeferred) {
				return true, nil
			}
			return false, err
		}
		defer release()
	}
	// Claim atomically before running, so a second runner cannot start
	// the same job concurrently.
	claimed, err := q.Store.ClaimSyncJob(job.ID)
	if err != nil {
		return false, err
	}
	if !claimed {
		return false, nil
	}
	if err := q.execute(ctx, job); err != nil {
		if errors.Is(err, ErrDeferred) {
			return true, nil
		}
		return false, err
	}
	return false, nil
}

// backUp runs the configured backup. A panic in it fails this job only.
func (q *Queue) backUp(ctx context.Context, job store.SyncJob, repo store.Repository, sources []string) (res BackupResult, err error) {
	defer crash.Catch("scheduled backup", &err)
	if q.BackupJob != nil {
		return q.BackupJob(ctx, job, repo, sources)
	}
	return q.Backup(ctx, repo, sources)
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
	if q.BackupJob == nil && q.Backup == nil {
		return errors.New("scheduler: Queue.Backup is not configured")
	}

	runCtx, cancel := context.WithCancel(ctx)
	if q.OnJobStart != nil {
		q.OnJobStart(job, repo, cancel)
	}
	watchDone := make(chan struct{})
	go func() {
		defer close(watchDone)
		defer crash.Guard("pause check")
		q.watchPause(runCtx, job.ID, cancel)
	}()
	defer func() {
		cancel()
		<-watchDone
		if q.OnJobEnd != nil {
			q.OnJobEnd(job)
		}
	}()
	res, err := q.backUp(runCtx, job, repo, sources)
	if err != nil {
		status := q.jobStatus(job.ID)
		switch {
		case status == "paused":
			// Paused by the app or `syncter jobs pause`: it stays paused
			// until Resume or the next launch.
			q.logf("scheduled backup for %s paused", repo.ID)
			q.record(repo.ID, "info", "Backup paused", "Paused before it finished. Resume it to continue.")
			return nil
		case status == "cancelled":
			// Cancelled drops the job; it never resumes.
			q.logf("scheduled backup for %s cancelled", repo.ID)
			q.record(repo.ID, "info", "Backup cancelled", "Cancelled. The next backup reuses what was already uploaded.")
			return nil
		case runCtx.Err() != nil:
			// This run's own context is gone: the runner is shutting down or
			// the user paused and resumed the job while the cancelled run was
			// still unwinding. Not a failure, and a resumed job must start at
			// once with no retry counted and no error. The job resumes on the
			// next start, reusing the data already uploaded.
			q.logf("scheduled backup for %s interrupted; it resumes on the next start", repo.ID)
			if err := q.Store.MarkSyncJobInterrupted(job.ID); err != nil {
				return err
			}
			q.record(repo.ID, "info", "Backup interrupted", "Backup didn't finish. It will continue next time.")
			return nil
		case errors.Is(err, ErrDeferred) || backupBusy(err):
			// The slot was busy or the vault key was turned off: leave the
			// job queued without counting a failure or retry.
			q.logf("scheduled backup for %s deferred", repo.ID)
			if markErr := q.Store.MarkSyncJobInterrupted(job.ID); markErr != nil {
				return markErr
			}
			return ErrDeferred
		}
		var markErr error
		if permanentSourceFailure(err) {
			markErr = q.Store.MarkSyncJobFailed(job.ID, err.Error(), false)
		} else if retryable(err) {
			markErr = q.Store.MarkSyncJobRetrying(job.ID, err.Error())
		} else {
			markErr = q.Store.MarkSyncJobFailed(job.ID, err.Error(), true)
		}
		q.recordBackupRun(repo.ID, "error", "Backup failed", err.Error(), BackupResult{})
		q.logf("scheduled backup for %s failed: %v", repo.ID, err)
		return markErr
	}

	// MarkSyncJobDone turns a paused job into done (the work completed) and
	// leaves a cancelled job cancelled as a quiet no-op.
	skippedJSON := ""
	report := map[string]any{}
	if res.SkippedCount > 0 || len(res.SkippedFiles) > 0 || len(res.EmptySources) > 0 || len(res.IgnoreProblems) > 0 {
		report["skipped_count"] = res.SkippedCount
		report["skipped"] = res.SkippedFiles
		report["empty_sources"] = res.EmptySources
	}
	if len(res.IgnoreProblems) > 0 {
		report["ignore_problems"] = res.IgnoreProblems
		if res.IgnoreProblemsCount > 0 {
			report["ignore_problems_count"] = res.IgnoreProblemsCount
		}
	}
	if len(report) > 0 {
		if raw, err := json.Marshal(report); err == nil {
			skippedJSON = string(raw)
		}
	}
	if err := q.Store.MarkSyncJobDoneWithSkipped(job.ID,
		res.FilesNew+res.FilesChanged, res.DataAdded, res.SnapshotID, skippedJSON); err != nil {
		return err
	}
	if q.jobStatus(job.ID) == "cancelled" {
		// The user cancelled while the run was already finishing; the job
		// stays dropped and no completion is recorded.
		return nil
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
	q.recordBackupRun(repo.ID, status, title, detail, res)
	return nil
}

func (q *Queue) record(repositoryID, status, title, detail string) {
	q.recordEntry(store.ActivityEntry{
		RepositoryID: repositoryID,
		Kind:         "backup",
		Status:       status,
		Title:        title,
		Detail:       detail,
	})
}

// recordBackupRun records a completed backup run with the skipped report and
// ignore-file problems the app reads for its latest-run card and amber line.
func (q *Queue) recordBackupRun(repositoryID, status, title, detail string, res BackupResult) {
	skipped := make([]store.ActivitySkippedFile, 0, len(res.SkippedFiles))
	for _, issue := range res.SkippedFiles {
		skipped = append(skipped, store.ActivitySkippedFile{Path: issue.Path, Reason: issue.Reason})
	}
	q.recordEntry(store.ActivityEntry{
		RepositoryID:   repositoryID,
		Kind:           "backup",
		Status:         status,
		Title:          title,
		Detail:         detail,
		RunComplete:    true,
		IgnoreProblems: res.IgnoreProblems,
		// The ledger stores the exact total beside a capped list, like every
		// other place that stores ignore_problems (contract section 5).
		IgnoreProblemsCount: res.IgnoreProblemsCount,
		SkippedCount:        res.SkippedCount,
		Skipped:             skipped,
		EmptySources:        res.EmptySources,
	})
}

func (q *Queue) recordEntry(entry store.ActivityEntry) {
	if err := q.Store.RecordActivity(entry); err != nil {
		q.logf("record activity: %v", err)
	}
}

// PauseCheckInterval is how often a running job checks whether another
// process paused it: one primary-key lookup, so it costs nothing measurable.
var PauseCheckInterval = 3 * time.Second

// watchPause cancels the run once the job is paused or cancelled from
// another process.
func (q *Queue) watchPause(ctx context.Context, id string, cancel context.CancelFunc) {
	t := time.NewTicker(PauseCheckInterval)
	defer t.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-t.C:
			status := q.jobStatus(id)
			if status == "paused" || status == "cancelled" {
				cancel()
				return
			}
		}
	}
}

func (q *Queue) jobStatus(id string) string {
	status, err := q.Store.SyncJobStatus(id)
	if err != nil {
		return ""
	}
	return status
}

// backupBusy reports the engine's one-backup-at-a-time refusal.
func backupBusy(err error) bool {
	var ee *session.EngineError
	if errors.As(err, &ee) && ee.Code == "BACKUP_BUSY" {
		return true
	}
	return strings.Contains(err.Error(), "BACKUP_BUSY")
}

// permanentSourceFailure reports failures that must not retry in a loop: a
// chosen source that cannot be read or has no files. The next scheduled run
// tries again at its normal time.
func permanentSourceFailure(err error) bool {
	var ee *session.EngineError
	if errors.As(err, &ee) {
		return ee.Code == "SOURCE_UNREADABLE" || ee.Code == "SOURCE_EMPTY"
	}
	text := err.Error()
	return strings.Contains(text, "SOURCE_UNREADABLE") || strings.Contains(text, "SOURCE_EMPTY")
}

// retryable reports failures worth retrying with backoff: the engine's
// classification, or a network error from reaching the sign-in server.
func retryable(err error) bool {
	var ee *session.EngineError
	if errors.As(err, &ee) {
		return resticops.Retryable(ee.Code, ee.Message)
	}
	var ne net.Error
	return errors.As(err, &ne) || resticops.Retryable("", err.Error())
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

// scheduledSources returns the policy's folders with blank entries dropped. The
// others stay as they are: a folder name may start or end with a space.
func scheduledSources(p Policy) []string {
	return withoutBlanks(p.SyncSources)
}

func withoutBlanks(paths []string) []string {
	out := make([]string, 0, len(paths))
	for _, path := range paths {
		if strings.TrimSpace(path) != "" {
			out = append(out, path)
		}
	}
	return out
}
