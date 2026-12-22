// Package maintenance runs the app's repository maintenance — the "Auto-check
// weekly" and "Clean up old versions" switches of the retention policy — for
// the headless daemon. It mirrors frontend/lib/src/features/sync/application/
// maintenance_runner.dart (evaluateMaintenance) over the shared SQLite
// database.
package maintenance

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/crash"
	"github.com/SyncterOrg/Syncter/go/internal/session"
	"github.com/SyncterOrg/Syncter/go/internal/store"
)

// WaitingCleanup is a repository whose due cleanup waits behind a backup or
// sync of its storage, or behind the shared backup slot. The desktop Backup
// queue shows it as "Cleanup · <name>".
type WaitingCleanup struct {
	RepositoryID string `json:"repositoryId"`
	Name         string `json:"name"`
}

// Retention is the policy's retention object (app_preferences key
// "sync_policy::<repositoryId>", JSON field "retention").
type Retention struct {
	Hourly, Daily, Weekly, Monthly, Yearly int
	AutoCleanup, AutoCheck                 bool
	CheckIntervalHours                     int
}

// ParseRetention decodes a retention object with the app's defaults
// (sync_types.dart RetentionPolicy): hourly 24, daily 7, weekly 4, monthly 6,
// yearly 2, autoCheck true, checkIntervalHours 168, autoCleanup false.
func ParseRetention(policy json.RawMessage) Retention {
	r := Retention{
		Hourly:             24,
		Daily:              7,
		Weekly:             4,
		Monthly:            6,
		Yearly:             2,
		AutoCheck:          true,
		CheckIntervalHours: 168,
	}
	var m map[string]any
	if len(policy) == 0 || json.Unmarshal(policy, &m) != nil || m == nil {
		return r
	}
	for key, keep := range map[string]*int{
		"hourly": &r.Hourly, "daily": &r.Daily, "weekly": &r.Weekly, "monthly": &r.Monthly,
		"yearly": &r.Yearly, "checkIntervalHours": &r.CheckIntervalHours,
	} {
		if v, ok := m[key].(float64); ok {
			*keep = int(v)
		}
	}
	if v, ok := m["autoCheck"].(bool); ok {
		r.AutoCheck = v
	}
	if v, ok := m["autoCleanup"].(bool); ok {
		r.AutoCleanup = v
	}
	return r
}

// policy is the part of the app's SyncPolicy JSON the daemon needs.
type policy struct {
	Mode      string          `json:"mode"`
	Trigger   string          `json:"trigger"`
	Retention json.RawMessage `json:"retention"`
}

// Ops performs maintenance on one repository. EngineOps is the real one.
type Ops interface {
	Check(ctx context.Context, repo store.Repository) (healthy bool, summary string, err error)
	Forget(ctx context.Context, repo store.Repository, r Retention) (removed int, err error)
	Prune(ctx context.Context, repo store.Repository) error
}

// Runner runs due maintenance for every repository that opted in.
type Runner struct {
	Store   *store.Store
	Ops     Ops
	Allowed func(policy json.RawMessage) bool // nil: always allowed; the daemon will pass a battery/network check here
	Now     func() time.Time                  // nil: time.Now
	Logf    func(format string, args ...any)  // nil: discard

	// Optional UI/service hooks. OnStart receives a per-repository cancel
	// function so one maintenance run can be cancelled job-scoped.
	OnStart func(repo store.Repository, cancel context.CancelCauseFunc)
	OnStep  func(repo store.Repository, step string)
	OnEnd   func(repo store.Repository)

	// scanMu serialises scan, SkipCleanup and noteBlocked. A scan reads due
	// times under it, so a Cancel cannot be undone by a read that came before
	// it. It is held across store reads, so State never waits on it.
	scanMu sync.Mutex
	// waitMu guards waiting and stopCleanup. It is held for memory swaps, so
	// State and the UI read the list without waiting for SQLite.
	waitMu  sync.Mutex
	waiting map[string]WaitingCleanup
	// stopCleanup holds, per repository, the cancel of its cleanup step while
	// that step runs. SkipCleanup calls it.
	stopCleanup map[string]context.CancelCauseFunc
}

// cleanupOutcome is what one cleanup step did.
type cleanupOutcome struct {
	started bool  // forget ran (it may have failed)
	skipped bool  // a SkipCleanup moved or stopped the step: its last-run time is not written here
	locked  bool  // a restore, backup or other device holds the lock: the step runs again soon
	removed int   // versions forget removed
	err     error // forget or prune failure
}

// lockedRetry is how soon a step runs again when the backup was in use, for
// example by a restore on this or another device. The step already waited for
// the lock, and that is no failure to show.
const lockedRetry = 15 * time.Minute

// inUse reports whether a step failed because the backup is locked.
func inUse(err error) bool {
	var failed *session.EngineError
	return errors.As(err, &failed) && (failed.Code == "REPO_LOCK_ERROR" || failed.Code == "REPOSITORY_LOCKED")
}

// retrySoon makes a step due again after lockedRetry.
func (r *Runner) retrySoon(key string, ret Retention, now time.Time) error {
	last := now.Add(lockedRetry - interval(ret))
	return r.Store.SetPreference(key, strconv.FormatInt(last.UnixMilli(), 10))
}

// candidate is a repository whose due step may run now.
type candidate struct {
	repo       store.Repository
	policy     json.RawMessage
	ret        Retention
	checkDue   bool
	cleanupDue bool
}

func (r *Runner) now() time.Time {
	if r.Now != nil {
		return r.Now()
	}
	return time.Now()
}

func (r *Runner) logf(format string, args ...any) {
	if r.Logf != nil {
		r.Logf(format, args...)
	}
}

// Evaluate runs every due maintenance once. Repositories run one at a time,
// sorted by id. A step failure is recorded and does not stop the next
// repository; a cancelled ctx stops everything with nothing written, so the
// run happens again on the next evaluation.
func (r *Runner) Evaluate(ctx context.Context) error {
	now := r.now()
	ready, err := r.scan(now, false)
	if err != nil {
		return err
	}
	for _, c := range ready {
		// A backup may have started for this storage since the scan.
		busy, err := r.repositoryBusy(c.repo.ID)
		if err != nil {
			return err
		}
		if busy {
			if err := r.noteBlocked(c.repo, c.ret, now); err != nil {
				return err
			}
			continue
		}
		if r.Allowed != nil && !r.Allowed(c.policy) {
			continue
		}
		repoCtx, cancel := context.WithCancelCause(ctx)
		if r.OnStart != nil {
			r.OnStart(c.repo, cancel)
		}
		err = r.run(repoCtx, c.repo, c.ret, c.checkDue, c.cleanupDue, now)
		cancel(nil)
		if r.OnEnd != nil {
			r.OnEnd(c.repo)
		}
		if err != nil {
			return err
		}
	}
	return nil
}

// NoteSlotBusy records the due cleanups that wait while the shared backup slot
// is owned by a backup. Maintenance runs nothing in that round.
func (r *Runner) NoteSlotBusy() error {
	_, err := r.scan(r.now(), true)
	return err
}

// scan lists the repositories whose due step may run now, and replaces the
// waiting list with the due cleanups that wait: behind a backup or sync of the
// storage, or behind the shared backup slot when slotBusy is true. A cleanup
// the backup rules hold back (battery, charging, Wi-Fi) is not waiting, so it
// shows no row. A failed read returns its error and keeps the previous waiting
// list.
func (r *Runner) scan(now time.Time, slotBusy bool) ([]candidate, error) {
	r.scanMu.Lock()
	defer r.scanMu.Unlock()

	policies, err := r.Store.SyncPolicies()
	if err != nil {
		return nil, err
	}
	repos, err := r.Store.Repositories()
	if err != nil {
		return nil, err
	}
	byID := make(map[string]store.Repository, len(repos))
	for _, repo := range repos {
		byID[repo.ID] = repo
	}

	ids := make([]string, 0, len(policies))
	for id := range policies {
		ids = append(ids, id)
	}
	sort.Strings(ids)

	waiting := make(map[string]WaitingCleanup)
	var ready []candidate
	for _, id := range ids {
		var p policy
		if err := json.Unmarshal(policies[id], &p); err != nil {
			continue // an unreadable policy is skipped, as in the app
		}
		if normaliseMode(p.Mode) != "backup" || normaliseTrigger(p.Trigger) == "manual" {
			continue
		}
		repo, ok := byID[id]
		if !ok {
			continue // a removed location keeps no maintenance
		}
		ret := ParseRetention(p.Retention)
		if !ret.AutoCheck && !ret.AutoCleanup {
			continue
		}
		// Allowed reads the scheduler state: it must not run under waitMu.
		if r.Allowed != nil && !r.Allowed(policies[id]) {
			continue
		}
		// Each step has its own last run: a cancelled cleanup leaves the
		// health check on its schedule.
		checkDue, err := r.checkDue(id, ret, now)
		if err != nil {
			return nil, err
		}
		cleanupDue, err := r.cleanupDue(id, ret, now)
		if err != nil {
			return nil, err
		}
		if !checkDue && !cleanupDue {
			continue
		}
		// A running backup holds the repository lock: the cleanup waits and runs
		// after it. Queued and paused backups hold nothing.
		busy, err := r.repositoryBusy(id)
		if err != nil {
			return nil, err
		}
		if busy || slotBusy {
			if cleanupDue {
				waiting[id] = WaitingCleanup{RepositoryID: id, Name: repo.Name}
			}
			continue
		}
		ready = append(ready, candidate{
			repo: repo, policy: policies[id], ret: ret,
			checkDue: checkDue, cleanupDue: cleanupDue,
		})
	}
	r.waitMu.Lock()
	r.waiting = waiting
	r.waitMu.Unlock()
	return ready, nil
}

// noteBlocked adds a repository whose backup started after the scan, or drops
// it when its cleanup is no longer due. It reads the due time again under
// scanMu, so the candidate's stale read cannot bring back a cancelled row.
func (r *Runner) noteBlocked(repo store.Repository, ret Retention, now time.Time) error {
	r.scanMu.Lock()
	defer r.scanMu.Unlock()
	due, err := r.cleanupDue(repo.ID, ret, now)
	if err != nil {
		return err
	}
	r.waitMu.Lock()
	defer r.waitMu.Unlock()
	if !due {
		delete(r.waiting, repo.ID)
		return nil
	}
	if r.waiting == nil {
		r.waiting = make(map[string]WaitingCleanup)
	}
	r.waiting[repo.ID] = WaitingCleanup{RepositoryID: repo.ID, Name: repo.Name}
	return nil
}

// Waiting returns the waiting cleanups sorted by repository id. It reads memory
// only, so the UI can call it on every state poll.
func (r *Runner) Waiting() []WaitingCleanup {
	r.waitMu.Lock()
	defer r.waitMu.Unlock()
	out := make([]WaitingCleanup, 0, len(r.waiting))
	for _, w := range r.waiting {
		out = append(out, w)
	}
	sort.Slice(out, func(i, j int) bool { return out[i].RepositoryID < out[j].RepositoryID })
	return out
}

// ClearWaiting forgets the waiting list when the scheduler stops.
func (r *Runner) ClearWaiting() {
	r.waitMu.Lock()
	defer r.waitMu.Unlock()
	r.waiting = nil
}

// SkipCleanup is the × on a cleanup row. Only the
// cleanup's last-run time moves to now, so it comes due one interval later;
// the health check keeps its own time. A cleanup step that is running stops
// (stopped true); a health check that is running finishes and skips the
// cleanup step.
func (r *Runner) SkipCleanup(repositoryID string) (stopped bool, err error) {
	r.scanMu.Lock()
	defer r.scanMu.Unlock()
	stamp := strconv.FormatInt(r.now().UnixMilli(), 10)
	if err := r.Store.SetPreference(lastCleanupKey(repositoryID), stamp); err != nil {
		return false, err
	}
	r.waitMu.Lock()
	defer r.waitMu.Unlock()
	delete(r.waiting, repositoryID)
	if stop := r.stopCleanup[repositoryID]; stop != nil {
		stop(nil)
		return true, nil
	}
	return false, nil
}

// beginCleanup registers the cleanup step of repositoryID so SkipCleanup can
// stop it. The returned end removes the registration and cancels the step.
func (r *Runner) beginCleanup(ctx context.Context, repositoryID string) (context.Context, func()) {
	stepCtx, stop := context.WithCancelCause(ctx)
	r.waitMu.Lock()
	if r.stopCleanup == nil {
		r.stopCleanup = make(map[string]context.CancelCauseFunc)
	}
	r.stopCleanup[repositoryID] = stop
	r.waitMu.Unlock()
	return stepCtx, func() {
		r.waitMu.Lock()
		delete(r.stopCleanup, repositoryID)
		r.waitMu.Unlock()
		stop(nil)
	}
}

// repositoryBusy reports whether a sync job of the repository is running. A
// queued or paused job does not count: the cleanup runs first,
// or while the backup is paused. A running manual backup holds the shared slot
// instead, which the caller checks.
func (r *Runner) repositoryBusy(repositoryID string) (bool, error) {
	jobs, err := r.Store.SyncJobsByStatus("active")
	if err != nil {
		return false, err
	}
	for _, job := range jobs {
		if job.RepositoryID == repositoryID {
			return true, nil
		}
	}
	return false, nil
}

// lastCheckKey and lastCleanupKey are where each step's last run is stored, as
// a Unix millisecond string. The app's MaintenanceRunner reads and writes the
// same keys (checkLastRunKey and cleanupLastRunKey in maintenance_runner.dart),
// so a Cancel in the app is honoured here too.
func lastCheckKey(repositoryID string) string {
	return "maintenance_last_check::" + repositoryID
}

func lastCleanupKey(repositoryID string) string {
	return "maintenance_last_cleanup::" + repositoryID
}

func (r *Runner) checkDue(repositoryID string, ret Retention, now time.Time) (bool, error) {
	return r.due(lastCheckKey(repositoryID), ret, now, ret.AutoCheck)
}

func (r *Runner) cleanupDue(repositoryID string, ret Retention, now time.Time) (bool, error) {
	return r.due(lastCleanupKey(repositoryID), ret, now, ret.AutoCleanup)
}

// due reports whether the step's interval has elapsed. A missing or
// unparseable timestamp counts as due, so every repository gets its first
// run. The distance counts in both directions: a last run far in the future was
// before the clock was turned back. An interval below one hour is treated as
// one hour. A step the policy does not enable is never due.
func (r *Runner) due(key string, ret Retention, now time.Time, enabled bool) (bool, error) {
	if !enabled {
		return false, nil
	}
	raw, err := r.Store.Preference(key)
	if errors.Is(err, store.ErrNotFound) {
		return true, nil
	}
	if err != nil {
		return false, err
	}
	last, err := strconv.ParseInt(strings.TrimSpace(raw), 10, 64)
	if err != nil {
		return true, nil
	}
	return now.Sub(time.UnixMilli(last)).Abs() >= interval(ret), nil
}

// interval is the time between two runs of a step, one hour at least.
func interval(ret Retention) time.Duration {
	return time.Duration(max(ret.CheckIntervalHours, 1)) * time.Hour
}

// run performs one repository's due steps in order: Check when checkDue, then
// Forget and Prune when cleanupDue (Prune only after a successful Forget). A
// failed Check does not stop the cleanup steps.
func (r *Runner) run(ctx context.Context, repo store.Repository, ret Retention, checkDue, cleanupDue bool, now time.Time) error {
	var (
		stepErr    error
		checkRan   bool
		healthy    bool
		problems   string
		removed    int
		cleanupRan bool
	)
	if checkDue {
		if r.OnStep != nil {
			r.OnStep(repo, "check")
		}
		h, summary, err := r.check(ctx, repo)
		checkRan, healthy, problems = true, h, summary
		if err != nil {
			stepErr = err
		}
		// A cancelled run writes nothing: it runs again on the next
		// evaluation instead of recording a failure.
		if err := ctx.Err(); err != nil {
			return err
		}
		if inUse(err) {
			checkRan, stepErr = false, nil
			if err := r.retrySoon(lastCheckKey(repo.ID), ret, now); err != nil {
				return err
			}
		}
	}
	var cleanupStamp bool
	if cleanupDue {
		out, err := r.cleanupStep(ctx, repo, ret, now)
		if err != nil {
			return err
		}
		cleanupRan = out.started && !out.locked
		if out.locked {
			if err := r.retrySoon(lastCleanupKey(repo.ID), ret, now); err != nil {
				return err
			}
		}
		// A skipped cleanup keeps the last-run time its SkipCleanup wrote.
		cleanupStamp = cleanupRan && !out.skipped
		removed = out.removed
		if out.err != nil && stepErr == nil {
			stepErr = out.err
		}
	}
	if !checkRan && !cleanupRan {
		return nil
	}

	// Written on success and on failure alike: a failing repository is
	// retried at the next interval, not every minute.
	stamp := strconv.FormatInt(now.UnixMilli(), 10)
	if checkRan {
		if err := r.Store.SetPreference(lastCheckKey(repo.ID), stamp); err != nil {
			return err
		}
	}
	if cleanupStamp {
		if err := r.Store.SetPreference(lastCleanupKey(repo.ID), stamp); err != nil {
			return err
		}
	}

	status, title, detail := "success", "Maintenance completed",
		successDetail(checkRan, cleanupRan, removed)
	switch {
	case stepErr != nil:
		status, title, detail = "error", "Maintenance failed", stepErr.Error()
	case checkRan && !healthy:
		status, title, detail = "error", "Health check found problems", problems
	}
	if err := r.Store.RecordActivity(store.ActivityEntry{
		RepositoryID: repo.ID,
		Kind:         "maintenance",
		Status:       status,
		Title:        title,
		Detail:       detail,
	}); err != nil {
		r.logf("record activity: %v", err)
	}
	return nil
}

// cleanupStep runs forget, then prune after a successful forget, under the
// step's own context so SkipCleanup can stop it alone. The due
// time is read again once the step is registered: a Skip that landed during
// the health check has moved it, and then the step does not start. A cancelled
// run returns its error and writes nothing.
func (r *Runner) cleanupStep(ctx context.Context, repo store.Repository, ret Retention, now time.Time) (cleanupOutcome, error) {
	stepCtx, end := r.beginCleanup(ctx, repo.ID)
	defer end()
	due, err := r.cleanupDue(repo.ID, ret, now)
	if err != nil {
		return cleanupOutcome{}, err
	}
	if !due {
		return cleanupOutcome{skipped: true}, nil
	}
	if r.OnStep != nil {
		r.OnStep(repo, "cleanup")
	}
	removed, forgetErr := r.forget(stepCtx, repo, ret)
	if err := ctx.Err(); err != nil {
		return cleanupOutcome{}, err
	}
	if forgetErr != nil && stepCtx.Err() != nil {
		return cleanupOutcome{skipped: true}, nil
	}
	out := cleanupOutcome{started: true, removed: removed, err: forgetErr}
	if inUse(forgetErr) {
		return cleanupOutcome{started: true, locked: true}, nil
	}
	if forgetErr != nil {
		return out, nil
	}
	if r.OnStep != nil {
		r.OnStep(repo, "prune")
	}
	pruneErr := r.prune(stepCtx, repo)
	if err := ctx.Err(); err != nil {
		return cleanupOutcome{}, err
	}
	if pruneErr != nil && stepCtx.Err() != nil {
		out.skipped = true
		return out, nil
	}
	if inUse(pruneErr) {
		out.locked = true
		return out, nil
	}
	out.err = pruneErr
	return out, nil
}

// check, forget and prune run one step. A panic in a step is its failure.
func (r *Runner) check(ctx context.Context, repo store.Repository) (healthy bool, summary string, err error) {
	defer crash.Catch("health check", &err)
	return r.Ops.Check(ctx, repo)
}

func (r *Runner) forget(ctx context.Context, repo store.Repository, ret Retention) (removed int, err error) {
	defer crash.Catch("clean-up", &err)
	return r.Ops.Forget(ctx, repo, ret)
}

func (r *Runner) prune(ctx context.Context, repo store.Repository) (err error) {
	defer crash.Catch("clean-up", &err)
	return r.Ops.Prune(ctx, repo)
}

func successDetail(checkRan, cleanupRan bool, removed int) string {
	parts := make([]string, 0, 2)
	if checkRan {
		parts = append(parts, "Health check passed.")
	}
	if cleanupRan {
		parts = append(parts, fmt.Sprintf("Removed %d old versions.", removed))
	}
	return strings.Join(parts, " ")
}

// normaliseMode mirrors SyncPolicy.fromJson: mode is "backup" unless it is
// "oneWay" or "twoWay" (scheduler.normaliseMode is unexported there).
func normaliseMode(v string) string {
	if v == "oneWay" || v == "twoWay" {
		return v
	}
	return "backup"
}

// normaliseTrigger mirrors SyncPolicy.fromJson: "scheduled", "onFileChange"
// and "onAppOpen" survive; anything else — a blank trigger included — is
// "manual" (scheduler.normaliseTrigger is unexported there).
func normaliseTrigger(v string) string {
	switch v {
	case "scheduled", "onFileChange", "onAppOpen":
		return v
	default:
		return "manual"
	}
}
