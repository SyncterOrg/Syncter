// Package maintenance runs the app's repository maintenance — the "Auto-check
// weekly" and "Clean up old versions" switches of the retention policy — for
// the headless daemon. It mirrors frontend/lib/src/features/sync/application/
// maintenance_runner.dart (evaluateMaintenance) over the shared SQLite
// database, with retention.autoCleanup replacing the never-run
// retention.autoPrune key.
package maintenance

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"sort"
	"strconv"
	"strings"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/store"
)

// Retention is the policy's retention object (app_preferences key
// "sync_policy::<repositoryId>", JSON field "retention").
type Retention struct {
	Hourly, Daily, Weekly, Monthly, Yearly int
	AutoCleanup, AutoCheck                 bool
	CheckIntervalHours                     int
}

// ParseRetention decodes a retention object with the app's defaults
// (sync_types.dart RetentionPolicy): hourly 24, daily 7, weekly 4, monthly 6,
// yearly 2, autoCheck true, checkIntervalHours 168, autoCleanup false. The
// legacy retention.autoPrune key is ignored: it never ran anything, so users
// who flipped it must not suddenly lose versions.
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
	r.Hourly = readInt(m, "hourly", "keepHourly", 24)
	r.Daily = readInt(m, "daily", "keepDaily", 7)
	r.Weekly = readInt(m, "weekly", "keepWeekly", 4)
	r.Monthly = readInt(m, "monthly", "keepMonthly", 6)
	r.Yearly = readInt(m, "yearly", "keepYearly", 2)
	if v, ok := m["autoCheck"].(bool); ok {
		r.AutoCheck = v
	}
	if v, ok := m["autoCleanup"].(bool); ok {
		r.AutoCleanup = v
	}
	if v, ok := m["checkIntervalHours"].(float64); ok {
		r.CheckIntervalHours = int(v)
	}
	return r
}

// readInt prefers the current lower-case key, falling back to the legacy
// camelCase key of older builds, as the app does.
func readInt(m map[string]any, key, legacyKey string, fallback int) int {
	if v, ok := m[key].(float64); ok {
		return int(v)
	}
	if v, ok := m[legacyKey].(float64); ok {
		return int(v)
	}
	return fallback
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
	policies, err := r.Store.SyncPolicies()
	if err != nil {
		return err
	}
	repos, err := r.Store.Repositories()
	if err != nil {
		return err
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

	now := r.now()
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
		// A backup holds the repository lock; maintenance must wait for it.
		active, err := r.Store.SyncJobActiveForRepository(id)
		if err != nil {
			return err
		}
		if active {
			continue
		}
		due, err := r.due(id, ret, now)
		if err != nil {
			return err
		}
		if !due {
			continue
		}
		if r.Allowed != nil && !r.Allowed(policies[id]) {
			continue
		}
		if err := r.run(ctx, repo, ret, now); err != nil {
			return err
		}
	}
	return nil
}

// lastCheckKey is where a repository's last maintenance run is stored, as a
// Unix millisecond string.
func lastCheckKey(repositoryID string) string {
	return "maintenance_last_check::" + repositoryID
}

// due reports whether the repository's check interval has elapsed. A missing
// or unparseable timestamp counts as due, so every repository gets its first
// run. An interval below one hour is treated as one hour.
func (r *Runner) due(repositoryID string, ret Retention, now time.Time) (bool, error) {
	hours := ret.CheckIntervalHours
	if hours < 1 {
		hours = 1
	}
	raw, err := r.Store.Preference(lastCheckKey(repositoryID))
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
	return now.Sub(time.UnixMilli(last)) >= time.Duration(hours)*time.Hour, nil
}

// run performs one repository's steps in order: Check when autoCheck, then
// Forget and Prune when autoCleanup (Prune only after a successful Forget). A
// failed Check does not stop the cleanup steps.
func (r *Runner) run(ctx context.Context, repo store.Repository, ret Retention, now time.Time) error {
	var (
		stepErr  error
		checkRan bool
		healthy  bool
		problems string
		removed  int
	)
	if ret.AutoCheck {
		h, summary, err := r.Ops.Check(ctx, repo)
		checkRan, healthy, problems = true, h, summary
		if err != nil {
			stepErr = err
		}
		// A cancelled run writes nothing: it runs again on the next
		// evaluation instead of recording a failure.
		if err := ctx.Err(); err != nil {
			return err
		}
	}
	if ret.AutoCleanup {
		n, forgetErr := r.Ops.Forget(ctx, repo, ret)
		removed = n
		if forgetErr != nil && stepErr == nil {
			stepErr = forgetErr
		}
		if err := ctx.Err(); err != nil {
			return err
		}
		if forgetErr == nil {
			if pruneErr := r.Ops.Prune(ctx, repo); pruneErr != nil && stepErr == nil {
				stepErr = pruneErr
			}
			if err := ctx.Err(); err != nil {
				return err
			}
		}
	}

	// Written on success and on failure alike: a failing repository is
	// retried at the next interval, not every minute.
	if err := r.Store.SetPreference(lastCheckKey(repo.ID),
		strconv.FormatInt(now.UnixMilli(), 10)); err != nil {
		return err
	}

	status, title, detail := "success", "Maintenance completed",
		successDetail(checkRan, ret.AutoCleanup, removed)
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
