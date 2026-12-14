// Package foldersync runs folder sync pairs without the Flutter app. It is
// the Go port of frontend/lib/src/features/folder_sync/application/
// folder_sync_runner.dart (start, _buildRequest, _encodeEndpoint,
// _encodeDestination, _failStart, _poll, _recordConflicts) and
// folder_sync_scheduler.dart (runDue) over the shared SQLite database.
package foldersync

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"path/filepath"
	"strings"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/appdirs"
	"github.com/SyncterOrg/Syncter/go/internal/constraints"
	"github.com/SyncterOrg/Syncter/go/internal/engine"
	"github.com/SyncterOrg/Syncter/go/internal/session"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	"github.com/google/uuid"
)

// ErrShutdown is the context cause a runner passes when it stops (the daemon
// got a signal). A run ended that way is "interrupted", not "cancelled", and
// RunDue resumes it on the next start instead of waiting a full interval.
var ErrShutdown = errors.New("syncter is shutting down")

// Engine is the folder-sync part of the engine; tests fake it.
type Engine interface {
	Start(request map[string]any) error
	Poll(runID string) (map[string]any, error)
	Cancel(runID string) error
}

// Secrets is the part of the vault the runner needs; *vault.Vault satisfies it.
type Secrets interface {
	Setting(key string) (any, bool)
	SetSetting(key string, value any) error
	Unlocked() bool
}

// Error is a pair that cannot run. Code is stable for UI mapping and uses
// the same codes as the app.
type Error struct{ Code, Message string }

func (e *Error) Error() string { return e.Message }

// Options tunes one Run.
type Options struct {
	DryRun     bool
	Trigger    string // "": "manual"
	Resync     bool
	ResyncMode string // "": "newer"
}

// Runner starts folder sync pairs and persists their lifecycle, the way the
// app's FolderSyncRunner does.
type Runner struct {
	Store          *store.Store
	Vault          Secrets                                        // nil: no vault; encrypted pairs fail with VAULT_LOCKED
	Engine         Engine                                         // nil: the real engine
	RegisterRemote func(name string, cfg map[string]string) error // nil: session.RegisterRemote
	WorkDir        string                                         // "": filepath.Join(appdirs.DataDir(), "folder_sync", "bisync")
	PollInterval   time.Duration                                  // max poll delay; 0: 500ms
	OnProgress     func(run store.SyncRun, data map[string]any)   // optional, after each poll
}

// engine returns the configured Engine, or the real engine.
func (r *Runner) engine() Engine {
	if r.Engine != nil {
		return r.Engine
	}
	return realEngine{}
}

// registerRemote hands an rclone config to the engine under name.
func (r *Runner) registerRemote(name string, cfg map[string]string) error {
	if r.RegisterRemote != nil {
		return r.RegisterRemote(name, cfg)
	}
	return session.RegisterRemote(name, cfg)
}

// workDir is the bisync working directory root.
func (r *Runner) workDir() string {
	if r.WorkDir != "" {
		return r.WorkDir
	}
	return filepath.Join(appdirs.DataDir(), "folder_sync", "bisync")
}

// Run starts pairID and blocks until the run ends or ctx is cancelled.
func (r *Runner) Run(ctx context.Context, pairID string, opts Options) (store.SyncRun, error) {
	pair, err := r.Store.SyncPair(pairID)
	if err != nil {
		if errors.Is(err, store.ErrNotFound) {
			return store.SyncRun{}, &Error{
				Code:    "PAIR_NOT_FOUND",
				Message: "Sync pair not found.",
			}
		}
		return store.SyncRun{}, err
	}
	sources, err := decodeEndpoints(pair.Sources)
	if err != nil {
		return store.SyncRun{}, err
	}
	destinations, err := decodeEndpoints(pair.Destinations)
	if err != nil {
		return store.SyncRun{}, err
	}
	mode := normalizeMode(pair.Mode)

	if !pair.Enabled {
		return store.SyncRun{}, &Error{
			Code:    "PAIR_DISABLED",
			Message: "This sync pair is disabled.",
		}
	}
	if mode == "twoWay" && (len(sources) != 1 || len(destinations) != 1) {
		return store.SyncRun{}, &Error{
			Code:    "TWO_WAY_ENDPOINTS",
			Message: "Two-way requires exactly one source and one destination.",
		}
	}
	if mode != "copy" && !pair.TrashEnabled {
		return store.SyncRun{}, &Error{
			Code:    "TRASH_REQUIRED",
			Message: "Mirror/Move/Two-way can replace files. Enable trash before running.",
		}
	}
	if len(sources) == 0 || len(destinations) == 0 {
		return store.SyncRun{}, &Error{
			Code:    "NO_ENDPOINTS",
			Message: "The pair needs at least one source and one destination.",
		}
	}
	// The CLI or daemon may be running this pair; its runs write a heartbeat
	// every poll. A stale 'running' row is a crashed run.
	if _, active, err := r.Store.ActiveSyncRun(pair.ID, 30*time.Second); err != nil {
		return store.SyncRun{}, err
	} else if active {
		return store.SyncRun{}, &Error{
			Code:    "ALREADY_RUNNING",
			Message: "A sync run is already active for this pair.",
		}
	}

	runID := uuid.NewString()
	request, err := r.buildRequest(ctx, pair, runID, mode, sources, destinations, opts)
	if err != nil {
		// Request-building failures happen before any database write, as in
		// the app.
		return store.SyncRun{}, err
	}
	trigger := opts.Trigger
	if trigger == "" {
		trigger = "manual"
	}
	run := store.SyncRun{
		ID:          runID,
		PairID:      pair.ID,
		TriggerType: trigger,
		Mode:        mode,
		DryRun:      opts.DryRun,
		Status:      "running",
		StartedAt:   time.Now().UnixMilli(),
	}
	if err := r.Store.SaveSyncRun(run); err != nil {
		return store.SyncRun{}, err
	}
	if err := r.Store.UpdateSyncPairRunState(pair.ID, "syncing", "", nil); err != nil {
		return store.SyncRun{}, err
	}

	if err := r.engine().Start(request); err != nil {
		message := err.Error()
		code := "SYNC_START_FAILED"
		var engineErr *session.EngineError
		if errors.As(err, &engineErr) {
			message = engineErr.Message
			if engineErr.Code != "" {
				code = engineErr.Code
			}
		}
		return r.failStart(pair, run, message, code)
	}
	return r.poll(ctx, pair, run)
}

// failStart records a run that could not start: the run row fails and the
// pair moves to error with the run id.
func (r *Runner) failStart(pair store.SyncPair, run store.SyncRun, message, code string) (store.SyncRun, error) {
	run.Status = "failed"
	run.FinishedAt = time.Now().UnixMilli()
	run.ErrorMessage = message
	// Best effort, as in the app: the pair still records the failure.
	_ = r.Store.SaveSyncRun(run)
	_ = r.Store.UpdateSyncPairRunState(pair.ID, "error", run.ID, nil)
	return run, &Error{Code: code, Message: message}
}

// poll waits for the run to reach a terminal status, persisting every poll.
func (r *Runner) poll(ctx context.Context, pair store.SyncPair, run store.SyncRun) (store.SyncRun, error) {
	pollInterval := r.PollInterval
	if pollInterval <= 0 {
		pollInterval = 500 * time.Millisecond
	}
	// Poll quickly at first, then back off to the poll interval: an unchanged
	// folder syncs in tens of milliseconds, and a fixed 500 ms poll made every
	// such run look half a second slow.
	delay := 50 * time.Millisecond
	eng := r.engine()
	for {
		select {
		case <-ctx.Done():
			cancelErr := eng.Cancel(run.ID)
			pairStatus := "paused"
			run.Status = "cancelled"
			if errors.Is(context.Cause(ctx), ErrShutdown) {
				run.Status, pairStatus = "interrupted", "idle"
			}
			run.FinishedAt = time.Now().UnixMilli()
			// These writes must still happen after the cancel, so they are
			// best effort and never skipped.
			_ = r.Store.SaveSyncRun(run)
			_ = r.Store.UpdateSyncPairRunState(pair.ID, pairStatus, run.ID, nil)
			return run, cancelErr
		case <-time.After(delay):
		}
		delay = nextPollDelay(delay, pollInterval)

		data, err := eng.Poll(run.ID)
		if err != nil {
			run.Status = "failed"
			run.FinishedAt = time.Now().UnixMilli()
			run.ErrorMessage = err.Error()
			_ = r.Store.SaveSyncRun(run)
			_ = r.Store.UpdateSyncPairRunState(pair.ID, "error", run.ID, nil)
			return run, err
		}
		status := parseRunStatus(data["status"])
		run.Status = status
		run.HeartbeatAt = time.Now().UnixMilli()
		stats, _ := json.Marshal(data)
		run.Stats = json.RawMessage(stats)
		run.ErrorMessage = strings.TrimSpace(toString(data["error"]))
		if isTerminalStatus(status) {
			run.FinishedAt = time.Now().UnixMilli()
		}
		// A missed heartbeat is harmless; giving up here would leave the
		// engine run going with nobody polling it.
		if err := r.Store.SaveSyncRun(run); err != nil {
			session.Warnf("save sync run %s: %v", run.ID, err)
		}
		if r.OnProgress != nil {
			r.OnProgress(run, data)
		}
		if !isTerminalStatus(status) {
			continue
		}

		if err := r.recordConflicts(pair, run.ID, data); err != nil {
			return run, err
		}
		needsResync := strings.Contains(strings.ToUpper(run.ErrorMessage), "NEEDS_RESYNC")
		pairStatus := "error"
		switch status {
		case "success":
			pairStatus = "idle"
		case "cancelled":
			pairStatus = "paused"
		default:
			if needsResync {
				pairStatus = "needsResync"
			}
		}
		needsResyncFlag := needsResync || pair.NeedsResync
		if status == "success" {
			needsResyncFlag = false
		}
		if err := r.Store.UpdateSyncPairRunState(pair.ID, pairStatus, run.ID, &needsResyncFlag); err != nil {
			return run, err
		}
		return run, nil
	}
}

// recordConflicts saves every conflict the run reported, like the app's
// _recordConflicts.
func (r *Runner) recordConflicts(pair store.SyncPair, runID string, data map[string]any) error {
	raw, ok := data["conflicts"]
	if !ok {
		return nil
	}
	list, ok := raw.([]any)
	if !ok {
		return nil
	}
	for _, entry := range list {
		obj, ok := entry.(map[string]any)
		if !ok {
			continue
		}
		path := strings.TrimSpace(toString(obj["path"]))
		side := strings.TrimSpace(toString(obj["side"]))
		if path == "" || side == "" {
			continue
		}
		meta, err := json.Marshal(map[string]string{"side": side})
		if err != nil {
			return err
		}
		if err := r.Store.SaveSyncConflict(store.SyncConflict{
			ID:             pair.ID + ":" + side + ":" + path,
			PairID:         pair.ID,
			RunID:          runID,
			Path:           path,
			LocalMetaJSON:  string(meta),
			RemoteMetaJSON: "{}",
		}); err != nil {
			return err
		}
	}
	return nil
}

// RunDue runs every due pair one after another (port of
// FolderSyncScheduler.runDue, without the file watchers: the daemon calls
// this periodically, so "onChange" pairs run on each call).
func (r *Runner) RunDue(ctx context.Context, now time.Time) (ran int, errs []error) {
	pairs, err := r.Store.SyncPairs()
	if err != nil {
		return 0, []error{err}
	}
	for _, pair := range pairs {
		if ctx.Err() != nil {
			break
		}
		if !pair.Enabled {
			continue
		}
		if _, active, err := r.Store.ActiveSyncRun(pair.ID, 30*time.Second); err != nil {
			errs = append(errs, fmt.Errorf("%s: %w", pair.Name, err))
			continue
		} else if active {
			continue
		}
		latest, ok, err := r.Store.LatestSyncRun(pair.ID)
		if err != nil {
			errs = append(errs, fmt.Errorf("%s: %w", pair.Name, err))
			continue
		}
		if ok && latest.Status == "running" {
			// No fresh heartbeat (checked above): the process running it
			// crashed or was killed.
			latest.Status = "interrupted"
			latest.FinishedAt = now.UnixMilli()
			if err := r.Store.SaveSyncRun(latest); err != nil {
				errs = append(errs, fmt.Errorf("%s: %w", pair.Name, err))
				continue
			}
		}
		if pair.ScheduleType == "manual" {
			continue
		}
		// Two-way needs an explicit first-run/resync trust choice; never
		// auto-resync in the background.
		if normalizeMode(pair.Mode) == "twoWay" && (pair.LastRunID == "" || pair.NeedsResync) {
			continue
		}
		// An interrupted run resumes now; rclone skips what it already copied.
		if pair.ScheduleType == "interval" && latest.Status != "interrupted" {
			if ok {
				minutes := pair.IntervalMinutes
				if minutes < 1 {
					minutes = 1
				}
				if minutes > 10080 {
					minutes = 10080
				}
				dueAt := time.UnixMilli(latest.StartedAt).Add(time.Duration(minutes) * time.Minute)
				if now.Before(dueAt) {
					continue
				}
			}
		}
		// Only automatic runs are gated: the manual path (Run) is not.
		// Checked last: reading the power state forks pmset on macOS.
		rules := constraints.Rules{
			Network:      pair.NetworkConstraint,
			BatteryAware: pair.BatteryAware,
			ChargingOnly: pair.ChargingOnly,
		}
		if _, blocked := rules.Blocked(); blocked {
			continue
		}
		run, err := r.Run(ctx, pair.ID, Options{Trigger: "scheduled"})
		if run.ID != "" {
			ran++
		}
		if err != nil {
			errs = append(errs, fmt.Errorf("%s: %w", pair.Name, err))
		}
	}
	return ran, errs
}

// realEngine is the production Engine: the shared engine's entry points,
// decoded through session envelopes.
type realEngine struct{}

func (realEngine) Start(request map[string]any) error {
	_, err := session.ParseEnvelope(engine.SyncStart(session.MustJSON(request)))
	return err
}

func (realEngine) Poll(runID string) (map[string]any, error) {
	raw, err := session.ParseEnvelope(engine.SyncPoll(runID))
	if err != nil {
		return nil, err
	}
	data := map[string]any{}
	if len(raw) > 0 {
		// Non-object payloads (null, arrays) carry no data: an empty map.
		_ = json.Unmarshal(raw, &data)
	}
	if data == nil {
		data = map[string]any{}
	}
	return data, nil
}

func (realEngine) Cancel(runID string) error {
	_, err := session.ParseEnvelope(engine.SyncCancel(runID))
	return err
}

// nextPollDelay doubles the delay, capped at max. The stored delay itself
// must stay capped: doubling it forever overflowed the Dart runner's int and
// turned the poll into a busy loop.
func nextPollDelay(current, max time.Duration) time.Duration {
	if current >= max {
		return max
	}
	next := current * 2
	if next > max {
		return max
	}
	return next
}

// parseRunStatus mirrors SyncRunStatus.fromWire: unknown values are queued.
func parseRunStatus(raw any) string {
	var text string
	switch value := raw.(type) {
	case nil:
	case string:
		text = value
	default:
		text = fmt.Sprint(value)
	}
	text = strings.TrimSpace(text)
	switch text {
	case "queued", "running", "success", "failed", "cancelled", "interrupted":
		return text
	default:
		return "queued"
	}
}

// isTerminalStatus mirrors the Dart extension on SyncRunStatus.
func isTerminalStatus(status string) bool {
	switch status {
	case "success", "failed", "cancelled", "interrupted":
		return true
	default:
		return false
	}
}

// normalizeMode mirrors SyncMode.fromWire: unknown or malformed values fall
// back to copy.
func normalizeMode(raw string) string {
	switch mode := strings.TrimSpace(raw); mode {
	case "copy", "mirror", "move", "twoWay":
		return mode
	default:
		return "copy"
	}
}

// toString mirrors Dart's value?.toString(): nil becomes "", strings stay
// themselves.
func toString(value any) string {
	switch v := value.(type) {
	case nil:
		return ""
	case string:
		return v
	default:
		return fmt.Sprint(v)
	}
}
