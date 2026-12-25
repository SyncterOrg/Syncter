package scheduler

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"maps"
	"os"
	"path/filepath"
	"slices"
	"sort"
	"strings"
	"sync"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/appdirs"
	"github.com/SyncterOrg/Syncter/go/internal/constraints"
	"github.com/SyncterOrg/Syncter/go/internal/engine"
	"github.com/SyncterOrg/Syncter/go/internal/foldersync"
	"github.com/SyncterOrg/Syncter/go/internal/ignore"
	"github.com/SyncterOrg/Syncter/go/internal/maintenance"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	"github.com/SyncterOrg/Syncter/go/internal/watch"
)

// TriggerWatcher is the part of *watch.Watcher the triggers need.
type TriggerWatcher interface {
	Set(key, root string, debounce time.Duration) error
	Remove(key string)
	Keys() []string
}

// rootVerifier is implemented by watchers that can detect a root folder that
// vanished, was renamed or was replaced by another directory at the same path.
type rootVerifier interface {
	MissingRoots() []string
}

// triggerSpec is what one key watches: a root and its debounce. Reconcile
// compares specs so an unchanged key is never re-Set (a Set re-walks the
// whole tree).
type triggerSpec struct {
	root     string
	debounce time.Duration
}

// Triggers turns file changes into folder sync runs and backup jobs. It is
// wired into a scheduler loop: reconcile at the start of every round, drain
// on every wake and at each round start, pairs with the folder syncs. The app service and the headless
// daemon use this same implementation.
type Triggers struct {
	st      *store.Store
	queue   *Queue
	runner  *foldersync.Runner
	watcher TriggerWatcher
	notify  func() // wakes the owning loop; may be nil
	logf    func(format string, args ...any)

	// runPair runs one pair; the daemon leaves it defaulted, the app service
	// overrides it so runs update SchedulerState and cancellation hooks. A
	// run that reaches its empty-side tries steps aside and keeps waiting in
	// the background, so the trigger loop goes on.
	runPair func(ctx context.Context, pair store.SyncPair) error
	// busy reports whether the shared backup slot is in use; a file-change
	// folder sync waits like the scheduled folder sync does.
	busy func() bool

	mu         sync.Mutex
	pending    map[string]map[string]watch.Change // key -> changed path -> change
	watched    map[string]triggerSpec
	blockedLog map[string]string // key -> last blocked reason logged
	// unwatched is when a backup was last queued for a folder that is there but
	// cannot be watched.
	unwatched map[string]time.Time
}

// unwatchedInterval is how often a chosen backup folder is backed up while the
// system cannot watch it: a single file, or more folders than the system allows.
const unwatchedInterval = time.Hour

// NewTriggers builds the shared file-change trigger set. notify, when set, is
// called from watcher callbacks after recording the changed key; it must only
// enqueue a wake, never touch the store or engine.
func NewTriggers(
	st *store.Store,
	queue *Queue,
	runner *foldersync.Runner,
	logf func(format string, args ...any),
	notify func(),
) *Triggers {
	t := &Triggers{
		st:         st,
		queue:      queue,
		runner:     runner,
		notify:     notify,
		logf:       logf,
		pending:    map[string]map[string]watch.Change{},
		watched:    map[string]triggerSpec{},
		blockedLog: map[string]string{},
		unwatched:  map[string]time.Time{},
	}
	if runner != nil {
		t.runPair = func(ctx context.Context, pair store.SyncPair) error {
			// The daemon's trigger path has no per-pair hooks to release;
			// the run's own context ends with the daemon's.
			_, _, err := runner.RunBackground(ctx, pair, foldersync.Options{Trigger: "fileChange"}, nil)
			return err
		}
	}
	return t
}

// SetWatcher attaches the watcher that receives reconciled keys. Tests use a
// fake here.
func (t *Triggers) SetWatcher(w TriggerWatcher) {
	t.watcher = w
}

func (t *Triggers) log(format string, args ...any) {
	if t.logf != nil {
		t.logf(format, args...)
	}
}

// OnChange runs on watcher goroutines. It must not touch the store or the
// engine: it records the key and changed paths and nudges the loop, that is
// all.
func (t *Triggers) OnChange(key string, changes []watch.Change) {
	t.mu.Lock()
	if t.pending[key] == nil {
		t.pending[key] = map[string]watch.Change{}
	}
	if len(changes) == 0 {
		t.pending[key][""] = watch.Change{}
	}
	for _, change := range changes {
		if change.Path == "" {
			continue
		}
		if old, ok := t.pending[key][change.Path]; ok && old.IsDir {
			change.IsDir = true
		}
		t.pending[key][change.Path] = change
	}
	t.mu.Unlock()
	if t.notify != nil {
		t.notify()
	}
}

// retry puts a key's changes back for the next drain without waking the loop:
// a change seen while its run was blocked or busy still runs later instead of
// waiting for the next change.
func (t *Triggers) retry(key string, changes []watch.Change) {
	t.mu.Lock()
	if t.pending[key] == nil {
		t.pending[key] = map[string]watch.Change{}
	}
	if len(changes) == 0 {
		t.pending[key][""] = watch.Change{}
	}
	for _, change := range changes {
		if change.Path == "" {
			continue
		}
		if old, ok := t.pending[key][change.Path]; ok && old.IsDir {
			change.IsDir = true
		}
		t.pending[key][change.Path] = change
	}
	t.mu.Unlock()
}

// Reconcile brings the watcher in line with the store: keys for enabled
// onChange pairs and for onFileChange backup sources of existing
// repositories. Set runs only for a new key, one whose root or debounce
// changed, or one whose root folder disappeared. A folder that comes back and a
// backup folder that is new here get a pending change, so files written while
// they were unwatched are covered.
func (t *Triggers) Reconcile() error {
	if t.watcher == nil {
		return nil
	}
	wanted, err := t.wantedKeys()
	if err != nil {
		return err
	}
	var firstErr error
	if verifier, ok := t.watcher.(rootVerifier); ok {
		for _, key := range verifier.MissingRoots() {
			// Drop the dead watch before Set; the watched spec is kept so a
			// folder that returns at the same path is re-watched and runs once.
			t.watcher.Remove(key)
			t.clearPending(key)
		}
	}
	keys := t.watcher.Keys()
	hasKey := make(map[string]bool, len(keys))
	for _, key := range keys {
		hasKey[key] = true
	}
	for _, key := range t.watchedKeys(keys) {
		if _, ok := wanted[key]; !ok {
			t.watcher.Remove(key)
			t.setWatched(key, triggerSpec{}, false)
			t.clearPending(key)
		}
	}
	for _, key := range sortedSpecKeys(wanted) {
		spec := wanted[key]
		old, had := t.watchedSpec(key)
		if had && old == spec && hasKey[key] {
			continue
		}
		if err := t.watcher.Set(key, spec.root, spec.debounce); err != nil {
			// A missing or non-directory root keeps no watch; the next
			// round tries again (an external drive may be back by then).
			t.log("watch %s: %v", key, err)
			t.watcher.Remove(key)
			t.clearPending(key)
			if !(had && old == spec) {
				t.setWatched(key, triggerSpec{}, false)
			}
			t.coverUnwatched(key, spec.root)
			// Return the first failure after reconciling everything else so
			// the service can report why triggers are not active.
			if firstErr == nil {
				firstErr = fmt.Errorf("watch %s: %w", key, err)
			}
			continue
		}
		t.setWatched(key, spec, true)
		delete(t.unwatched, key)
		// A backup folder that nobody watched until now may have changed while
		// Syncter was closed: one backup covers it, and it stores nothing when
		// nothing changed. A pair gets its run from the first folder sync round.
		if (had && old == spec && !hasKey[key]) || (!had && strings.HasPrefix(key, "backup:")) {
			t.retry(key, []watch.Change{{Path: spec.root, IsDir: true}})
		}
	}
	t.retryFailed(wanted)
	return firstErr
}

// failedInterval is how long a backup that was given up waits for its next try,
// and failedSourceInterval the same when a chosen folder cannot be read or has
// no files.
const (
	failedInterval       = time.Hour
	failedSourceInterval = 24 * time.Hour
)

// retryFailed queues the backups again whose last job was given up. A schedule
// has a next time; a folder may never change again, and the changes of the
// failed run would stay without a backup. A job that the person cancelled stays
// cancelled, and a backup with a missing folder waits until the folder is back.
func (t *Triggers) retryFailed(wanted map[string]triggerSpec) {
	present := map[string]bool{}
	for key, spec := range wanted {
		if rest, ok := strings.CutPrefix(key, "backup:"); ok {
			id, _, _ := strings.Cut(rest, ":")
			_, err := os.Stat(spec.root)
			seen, known := present[id]
			present[id] = err == nil && (seen || !known)
		}
	}
	for id, ok := range present {
		if !ok {
			continue
		}
		last, found, err := t.st.LastSyncJob(id)
		if err != nil {
			t.log("on-file-change backup for %s: %v", id, err)
			continue
		}
		if !found || last.Status != "dead" {
			continue
		}
		wait := failedInterval
		if permanentSourceFailure(errors.New(last.ErrorMessage)) {
			wait = failedSourceInterval
		}
		if time.Since(time.UnixMilli(last.FinishedAt)).Abs() >= wait {
			t.retry(retryKey(id), nil)
		}
	}
}

// coverUnwatched queues a backup once per unwatchedInterval for a folder that
// is there but cannot be watched. A folder pair needs none: it also runs on a
// clock. A missing folder needs none either: an unplugged drive is normal, and
// the next round tries it again.
func (t *Triggers) coverUnwatched(key, root string) {
	if !strings.HasPrefix(key, "backup:") {
		return
	}
	if _, err := os.Stat(root); err != nil {
		return
	}
	last, known := t.unwatched[key]
	if known && time.Since(last).Abs() < unwatchedInterval {
		return
	}
	t.unwatched[key] = time.Now()
	id, _, _ := strings.Cut(strings.TrimPrefix(key, "backup:"), ":")
	if !known && t.queue != nil {
		t.queue.record(id, "info", "Folder can't be watched for changes",
			filepath.Base(root)+" is backed up every hour instead.")
	}
	t.retry(retryKey(id), nil)
}

// retryKey holds the waiting changes of a backup. No folder uses it, so a
// folder that cannot be watched does not drop them.
func retryKey(id string) string { return "backup:" + id + ":retry" }

func (t *Triggers) watchedSpec(key string) (triggerSpec, bool) {
	t.mu.Lock()
	defer t.mu.Unlock()
	spec, ok := t.watched[key]
	return spec, ok
}

func (t *Triggers) setWatched(key string, spec triggerSpec, present bool) {
	t.mu.Lock()
	defer t.mu.Unlock()
	if present {
		t.watched[key] = spec
	} else {
		delete(t.watched, key)
	}
}

func (t *Triggers) watchedKeys(extra []string) []string {
	t.mu.Lock()
	seen := make(map[string]bool, len(t.watched)+len(extra))
	out := make([]string, 0, len(t.watched)+len(extra))
	for key := range t.watched {
		seen[key] = true
		out = append(out, key)
	}
	t.mu.Unlock()
	for _, key := range extra {
		if !seen[key] {
			seen[key] = true
			out = append(out, key)
		}
	}
	return out
}

func sortedSpecKeys(wanted map[string]triggerSpec) []string {
	keys := make([]string, 0, len(wanted))
	for key := range wanted {
		keys = append(keys, key)
	}
	sort.Strings(keys)
	return keys
}

// clearPending drops queued changes for a key that was removed or disabled.
func (t *Triggers) clearPending(key string) {
	t.mu.Lock()
	delete(t.pending, key)
	t.mu.Unlock()
}

// wantedKeys computes the keys the store asks for right now.
func (t *Triggers) wantedKeys() (map[string]triggerSpec, error) {
	wanted := map[string]triggerSpec{}

	pairs, err := t.st.SyncPairs()
	if err != nil {
		return nil, err
	}
	for _, pair := range pairs {
		if !pair.Enabled || pair.ScheduleType != "onChange" {
			continue
		}
		root, ok := firstLocalSource(pair.Sources)
		if !ok {
			continue
		}
		seconds := clampInt(pair.DebounceSeconds, 2, 300)
		wanted["pair:"+pair.ID] = triggerSpec{
			root:     root,
			debounce: time.Duration(seconds) * time.Second,
		}
	}

	policies, err := t.st.SyncPolicies()
	if err != nil {
		return nil, err
	}
	repos, err := t.st.Repositories()
	if err != nil {
		return nil, err
	}
	existing := make(map[string]bool, len(repos))
	for _, repo := range repos {
		existing[repo.ID] = true
	}
	for id, raw := range policies {
		// A removed location keeps no watchers, as in the scheduler.
		if !existing[id] {
			continue
		}
		var p triggerPolicy
		if err := json.Unmarshal(raw, &p); err != nil {
			continue // an unreadable policy is skipped, as in the app
		}
		// Only policies with the file-change trigger watch sources.
		if maintenance.NormaliseTrigger(p.Trigger) != "onFileChange" {
			continue
		}
		seconds := p.DebounceSeconds
		if seconds <= 0 {
			seconds = 60 // SyncPolicy.fromJson default
		}
		seconds = clampInt(seconds, 2, 3600)
		for i, source := range p.SyncSources {
			if strings.TrimSpace(source) == "" {
				continue
			}
			wanted[fmt.Sprintf("backup:%s:%d", id, i)] = triggerSpec{
				root:     source,
				debounce: time.Duration(seconds) * time.Second,
			}
		}
	}
	return wanted, nil
}

// takePending removes and returns the pending changes of the keys with prefix,
// joined by the ID that follows it: several changed sources of one repository
// are one backup, not one per key.
func (t *Triggers) takePending(prefix string) (ids []string, byID map[string][]watch.Change) {
	t.mu.Lock()
	taken := map[string]map[string]watch.Change{}
	for key, changes := range t.pending {
		if strings.HasPrefix(key, prefix) {
			taken[key] = changes
			delete(t.pending, key)
		}
	}
	t.mu.Unlock()
	byID = map[string][]watch.Change{}
	for _, key := range slices.Sorted(maps.Keys(taken)) {
		id, _, _ := strings.Cut(strings.TrimPrefix(key, prefix), ":")
		byID[id] = append(byID[id], sortedChanges(taken[key])...)
	}
	return slices.Sorted(maps.Keys(byID)), byID
}

// DrainPairs runs the folder syncs whose files changed since the last time. It
// belongs in the folder sync part of a round (RunFolderRound): a run can take
// days.
func (t *Triggers) DrainPairs(ctx context.Context) {
	ids, changes := t.takePending("pair:")
	for _, id := range ids {
		if ctx.Err() != nil {
			return
		}
		t.handlePair(ctx, "pair:"+id, id, changes[id])
	}
}

// Drain queues and runs the backups whose files changed since the last time: on
// every wake and at the start of every round.
func (t *Triggers) Drain(ctx context.Context) {
	ids, changes := t.takePending("backup:")
	if len(ids) == 0 {
		return
	}
	policies, err := t.st.SyncPolicies()
	if err != nil {
		t.log("read sync policies: %v", err)
		return
	}
	for _, id := range ids {
		if ctx.Err() != nil {
			return
		}
		t.handleBackup(ctx, retryKey(id), id, changes[id], policies)
	}
}

func sortedChanges(changes map[string]watch.Change) []watch.Change {
	if len(changes) == 0 {
		return nil
	}
	paths := make([]string, 0, len(changes))
	for path := range changes {
		paths = append(paths, path)
	}
	sort.Strings(paths)
	out := make([]watch.Change, 0, len(paths))
	for _, path := range paths {
		out = append(out, changes[path])
	}
	return out
}

// handlePair runs one pair whose watched tree changed.
func (t *Triggers) handlePair(ctx context.Context, key, pairID string, changes []watch.Change) {
	pair, err := t.st.SyncPair(pairID)
	if err != nil {
		if !errors.Is(err, store.ErrNotFound) {
			t.log("folder sync %v", fmt.Errorf("%s: %w", pairID, err))
		}
		return // a removed pair: reconcile drops the key
	}
	if !pair.Enabled || pair.ScheduleType != "onChange" {
		return
	}
	if root, ok := firstLocalSource(pair.Sources); !ok || !pairChangeRelevant(pair, root, changes) {
		return
	}
	// Two-way needs an explicit first-run/resync trust choice, mirroring the
	// rule in foldersync.RunDue: never auto-resync in the background.
	if strings.TrimSpace(pair.Mode) == "twoWay" &&
		(pair.LastRunID == "" || pair.NeedsResync) {
		return
	}
	if _, active, err := t.st.ActiveSyncRun(pair.ID, 30*time.Second); err != nil {
		t.log("folder sync %v", fmt.Errorf("%s: %w", pair.Name, err))
		return
	} else if active {
		t.retry(key, changes) // runs again once this run ends
		return
	}
	if t.busy != nil && t.busy() {
		t.retry(key, changes)
		return
	}
	// Checked last: reading the power state forks pmset on macOS, as in
	// foldersync.RunDue.
	rules := constraints.Rules{
		Network:      pair.NetworkConstraint,
		BatteryAware: pair.BatteryAware,
		ChargingOnly: pair.ChargingOnly,
	}
	if reason, blocked := rules.Blocked(); blocked {
		t.logBlocked(key, reason,
			"skipping folder sync %s: %s", pair.Name, reason)
		t.retry(key, changes)
		return
	}
	t.logBlocked(key, "", "")
	if t.runPair == nil {
		return
	}
	if err := t.runPair(ctx, pair); err != nil {
		if errors.Is(err, ErrDeferred) {
			t.retry(key, changes)
			return
		}
		t.log("folder sync %v", fmt.Errorf("%s: %w", pair.Name, err))
	}
}

// handleBackup queues one backup job for a repository whose watched source
// changed, then runs the queue. policies is the SyncPolicies snapshot drain
// read once.
func (t *Triggers) handleBackup(
	ctx context.Context, key, repoID string, changes []watch.Change,
	policies map[string]json.RawMessage) {
	raw, ok := policies[repoID]
	if !ok {
		return // the policy is gone; reconcile drops the key
	}
	repo, err := t.st.Repository(repoID)
	if err != nil {
		if !errors.Is(err, store.ErrNotFound) {
			t.log("on-file-change backup for %s: %v", repoID, err)
		}
		return // a removed location keeps no watchers
	}
	var policy triggerPolicy
	if err := json.Unmarshal(raw, &policy); err != nil {
		return
	}
	if maintenance.NormaliseTrigger(policy.Trigger) != "onFileChange" {
		return
	}
	if !backupChangeRelevant(repo, policy.SyncSources, changes) {
		return
	}
	active, err := t.st.SyncJobActiveForRepository(repoID)
	if err != nil {
		t.log("on-file-change backup for %s: %v", repoID, err)
		return
	}
	if active {
		// The running backup may have missed this change.
		t.retry(key, changes)
		return
	}
	last, found, err := t.st.LastSyncJob(repoID)
	if err != nil {
		t.log("on-file-change backup for %s: %v", repoID, err)
		return
	}
	// A job still queued or paused already covers this change; a second one
	// would run the same backup twice or ignore the user's pause.
	if found && (last.Status == "queued" || last.Status == "paused") {
		return
	}
	if reason, blocked := constraints.FromPolicy(raw).Blocked(); blocked {
		t.logBlocked("backup:"+repoID, reason,
			"skipping on-file-change backup for %s: %s", repoID, reason)
		t.retry(key, changes)
		return
	}
	t.logBlocked("backup:"+repoID, "", "")
	if _, err := t.st.InsertSyncJob(repoID, "backup", "onFileChange"); err != nil {
		t.log("on-file-change backup for %s: %v", repoID, err)
		return
	}
	t.log("queued on-file-change backup for %s", repoID)
	if t.queue != nil {
		if err := t.queue.RunQueued(ctx); err != nil && ctx.Err() == nil {
			t.log("on-file-change backups: %v", err)
		}
	}
}

// pairChangeRelevant reports whether at least one changed path is not excluded
// by the pair's Never sync entries or followed ignore files.
func pairChangeRelevant(pair store.SyncPair, root string, changes []watch.Change) bool {
	if len(changes) == 0 {
		return true
	}
	matcher := newPairMatcher(pair, root)
	for _, change := range changes {
		if change.Path == "" {
			return true
		}
		rel, ok := relativeToRoot(root, change.Path)
		if !ok {
			return true
		}
		if !matcher.Excluded(rel, change.IsDir) {
			return true
		}
	}
	return false
}

func newPairMatcher(pair store.SyncPair, root string) *ignore.Matcher {
	rules := ignore.ParseRules(pair.ExcludeJSON)
	tree := localIgnoreTree(root)
	picked := ignore.PickedRelativePaths(rules, root)
	mode := strings.TrimSpace(pair.Mode)
	if mode == "" {
		mode = "copy"
	}
	if mode != "copy" {
		for _, dst := range localDestinationRoots(pair, root) {
			picked = append(picked, ignore.PickedRelativePaths(rules, dst)...)
		}
	}
	return ignore.NewMatcher(rules, tree, picked)
}

// localDestinationRoots mirrors the local destination roots the sync engine
// uses, for applying absolute Never sync path entries on either side.
func localDestinationRoots(pair store.SyncPair, sourceRoot string) []string {
	mode := strings.TrimSpace(pair.Mode)
	if mode == "" {
		mode = "copy"
	}
	endpoints := parseTriggerEndpoints(pair.Destinations)
	var out []string
	for _, ep := range endpoints {
		if ep.Kind == "remote" {
			continue
		}
		dest := ep.LocalPath
		if dest == "" {
			continue
		}
		if pair.IncludeSourceFolder && mode != "twoWay" {
			base := filepath.Base(filepath.Clean(sourceRoot))
			if base != "." && base != string(filepath.Separator) && base != "/" && base != `\` {
				if cleaned := filepath.Clean(dest); cleaned == "." {
					dest = base
				} else {
					dest = filepath.Join(cleaned, base)
				}
			}
		}
		if dest != "" {
			out = append(out, dest)
		}
	}
	return out
}

// backupChangeRelevant reports whether at least one changed path is not
// excluded by the repository's Never back up entries or followed ignore files.
func backupChangeRelevant(repo store.Repository, sources []string, changes []watch.Change) bool {
	if len(changes) == 0 {
		return true
	}
	targets := withoutBlanks(sources)
	if len(targets) == 0 {
		return true
	}
	matcher := ignore.NewSourceMatcher(ignore.SourceMatcherOptions{
		Targets: targets,
		Rules:   ignore.ParseRules(repo.ExcludeJSON),
		TreeFor: func(target string) ignore.Tree {
			return localIgnoreTree(target)
		},
	})
	for _, change := range changes {
		if change.Path == "" {
			return true
		}
		if !matcher.Excluded(change.Path, change.IsDir) {
			return true
		}
	}
	return false
}

func localIgnoreTree(root string) ignore.Tree {
	cleaned := filepath.Clean(root)
	return ignore.Tree{
		RootAbs: cleaned,
		ReadFile: func(rel string) ([]byte, bool, error) {
			full := filepath.Join(cleaned, filepath.FromSlash(rel))
			info, err := os.Lstat(full)
			if err != nil {
				if os.IsNotExist(err) {
					return nil, false, nil
				}
				return nil, false, err
			}
			if info.IsDir() {
				return nil, false, nil
			}
			content, err := os.ReadFile(full)
			if err != nil {
				return nil, false, err
			}
			return content, true, nil
		},
		PathOf: func(rel string) string {
			return filepath.Join(cleaned, filepath.FromSlash(rel))
		},
	}
}

func relativeToRoot(root, path string) (string, bool) {
	rel, err := filepath.Rel(filepath.Clean(root), filepath.Clean(path))
	if err != nil {
		return "", false
	}
	if rel == ".." || strings.HasPrefix(rel, ".."+string(filepath.Separator)) {
		return "", false
	}
	if rel == "." {
		return "", true
	}
	return filepath.ToSlash(rel), true
}

// logBlocked logs a blocked reason only when it changes, the same way the
// scheduler's blockedLog does. An empty reason means no longer blocked.
func (t *Triggers) logBlocked(key, reason, format string, args ...any) {
	t.mu.Lock()
	changed := t.blockedLog[key] != reason
	t.blockedLog[key] = reason
	t.mu.Unlock()
	if changed && reason != "" {
		t.log(format, args...)
	}
}

// triggerPolicy is the part of a stored SyncPolicy (app_preferences key
// "sync_policy::<repositoryId>") the watchers need.
type triggerPolicy struct {
	Trigger         string   `json:"trigger"`
	SyncSources     []string `json:"syncSources"`
	DebounceSeconds int      `json:"debounceSeconds"`
}

type triggerEndpoint struct {
	Kind      string `json:"kind"`
	LocalPath string `json:"localPath"`
}

func parseTriggerEndpoints(raw json.RawMessage) []triggerEndpoint {
	text := strings.TrimSpace(string(raw))
	if text == "" || text == "null" {
		return nil
	}
	var list []triggerEndpoint
	if err := json.Unmarshal([]byte(text), &list); err != nil {
		return nil
	}
	return list
}

// firstLocalSource mirrors FolderSyncScheduler._firstLocalSource: the path
// of the first non-remote source endpoint.
func firstLocalSource(raw json.RawMessage) (string, bool) {
	for _, ep := range parseTriggerEndpoints(raw) {
		if ep.Kind == "remote" {
			continue
		}
		if strings.TrimSpace(ep.LocalPath) != "" {
			return ep.LocalPath, true
		}
	}
	return "", false
}

// watcherIgnoreRoots lists Syncter's own data, cache and temp folders. They
// change during every run, so a watched folder that contains them would
// trigger itself forever.
func watcherIgnoreRoots(dataDir, cacheDir, tempDir string) []string {
	roots := []string{
		strings.TrimSpace(dataDir),
		strings.TrimSpace(cacheDir),
		strings.TrimSpace(tempDir),
		engine.TempDir(),
	}
	if home, err := os.UserHomeDir(); err == nil && home != "" {
		// The macOS app's container holds its own caches.
		roots = append(roots, filepath.Join(home, "Library/Containers", appdirs.AppID))
	}
	return roots
}

// clampInt bounds v to [lo, hi].
func clampInt(v, lo, hi int) int {
	if v < lo {
		return lo
	}
	if v > hi {
		return hi
	}
	return v
}
