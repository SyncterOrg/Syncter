package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"sort"
	"strings"
	"sync"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/constraints"
	"github.com/SyncterOrg/Syncter/go/internal/foldersync"
	"github.com/SyncterOrg/Syncter/go/internal/scheduler"
	"github.com/SyncterOrg/Syncter/go/internal/store"
)

// triggerWatcher is the part of *watch.Watcher the daemon's triggers need.
type triggerWatcher interface {
	Set(key, root string, debounce time.Duration) error
	Remove(key string)
	Keys() []string
}

// triggerSpec is what one key watches: a root and its debounce. reconcile
// compares specs so an unchanged key is never re-Set (a Set re-walks the
// whole tree).
type triggerSpec struct {
	root     string
	debounce time.Duration
}

// triggers turns file changes into folder sync runs and backup jobs. It is
// wired into the daemon loop: reconcile at the start of every round, drain
// on every wake and at each round start.
type triggers struct {
	st      *store.Store
	queue   *scheduler.Queue
	runner  *foldersync.Runner
	watcher triggerWatcher
	wake    chan struct{} // buffered 1; the watcher goroutine nudges the loop
	logf    func(format string, args ...any)

	// runPair runs one pair; the daemon leaves it nil-shaped through
	// newTriggers, tests fake it so no engine is needed.
	runPair func(ctx context.Context, pairID string) error

	mu      sync.Mutex
	pending map[string]struct{} // keys changed since the last drain

	// watched and blockedLog are only touched from the daemon loop (and
	// from tests on one goroutine): no lock needed.
	watched    map[string]triggerSpec
	blockedLog map[string]string // key -> last blocked reason logged
}

func newTriggers(st *store.Store, queue *scheduler.Queue, runner *foldersync.Runner,
	logf func(format string, args ...any)) *triggers {
	t := &triggers{
		st:         st,
		queue:      queue,
		runner:     runner,
		wake:       make(chan struct{}, 1),
		logf:       logf,
		pending:    map[string]struct{}{},
		watched:    map[string]triggerSpec{},
		blockedLog: map[string]string{},
	}
	t.runPair = func(ctx context.Context, pairID string) error {
		_, err := t.runner.Run(ctx, pairID, foldersync.Options{Trigger: "fileChange"})
		return err
	}
	return t
}

func (t *triggers) log(format string, args ...any) {
	if t.logf != nil {
		t.logf(format, args...)
	}
}

// onChange runs on watcher goroutines. It must not touch the store or the
// engine: it records the key and nudges the loop, that is all.
func (t *triggers) onChange(key string) {
	t.mu.Lock()
	t.pending[key] = struct{}{}
	t.mu.Unlock()
	select {
	case t.wake <- struct{}{}:
	default: // a wake is already pending
	}
}

// retry puts a key back for the next drain without waking the loop: a
// change seen while its run was blocked or busy still runs later instead of
// waiting for the next change.
func (t *triggers) retry(key string) {
	t.mu.Lock()
	t.pending[key] = struct{}{}
	t.mu.Unlock()
}

// reconcile brings the watcher in line with the store: keys for enabled
// onChange pairs and for onFileChange backup sources of existing
// repositories. Set runs only for a new key or one whose root or debounce
// changed, so big trees are not re-walked every round.
func (t *triggers) reconcile() error {
	wanted, err := t.wantedKeys()
	if err != nil {
		return err
	}
	for _, key := range t.watcher.Keys() {
		if _, ok := wanted[key]; !ok {
			t.watcher.Remove(key)
			delete(t.watched, key)
		}
	}
	for key, spec := range wanted {
		if t.watched[key] == spec {
			continue
		}
		if err := t.watcher.Set(key, spec.root, spec.debounce); err != nil {
			// A missing or non-directory root keeps no watch; the next
			// round tries again (an external drive may be back by then).
			t.log("watch %s: %v", key, err)
			continue
		}
		t.watched[key] = spec
	}
	return nil
}

// wantedKeys computes the keys the store asks for right now.
func (t *triggers) wantedKeys() (map[string]triggerSpec, error) {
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
		// backupPolicyMode mirrors scheduler.normaliseMode and the trigger
		// check mirrors scheduler.normaliseTrigger (both unexported there):
		// only "onFileChange" survives as itself.
		if backupPolicyMode(p.Mode) != "backup" || p.Trigger != "onFileChange" {
			continue
		}
		seconds := p.DebounceSeconds
		if seconds <= 0 {
			seconds = 60 // SyncPolicy.fromJson default
		}
		seconds = clampInt(seconds, 2, 3600)
		for i, source := range p.SyncSources {
			root := strings.TrimSpace(source)
			if root == "" {
				continue
			}
			wanted[fmt.Sprintf("backup:%s:%d", id, i)] = triggerSpec{
				root:     root,
				debounce: time.Duration(seconds) * time.Second,
			}
		}
	}
	return wanted, nil
}

// drain runs the keys that changed since the last drain: on every wake and
// at the start of every round.
func (t *triggers) drain(ctx context.Context) {
	t.mu.Lock()
	keys := make([]string, 0, len(t.pending))
	for key := range t.pending {
		keys = append(keys, key)
	}
	t.pending = map[string]struct{}{}
	t.mu.Unlock()
	if len(keys) == 0 {
		return
	}
	sort.Strings(keys)

	var pairIDs []string
	repoSet := map[string]struct{}{}
	for _, key := range keys {
		switch {
		case strings.HasPrefix(key, "pair:"):
			pairIDs = append(pairIDs, strings.TrimPrefix(key, "pair:"))
		case strings.HasPrefix(key, "backup:"):
			// Several changed sources of one repository collapse into one
			// repository: one job, not one per key.
			rest := strings.TrimPrefix(key, "backup:")
			if i := strings.Index(rest, ":"); i > 0 {
				repoSet[rest[:i]] = struct{}{}
			}
		}
	}

	for _, id := range pairIDs {
		if ctx.Err() != nil {
			return
		}
		t.handlePair(ctx, id)
	}
	if len(repoSet) == 0 {
		return
	}
	repos := make([]string, 0, len(repoSet))
	for id := range repoSet {
		repos = append(repos, id)
	}
	sort.Strings(repos)
	policies, err := t.st.SyncPolicies()
	if err != nil {
		t.log("read sync policies: %v", err)
		return
	}
	for _, id := range repos {
		if ctx.Err() != nil {
			return
		}
		t.handleBackup(ctx, id, policies)
	}
}

// handlePair runs one pair whose watched tree changed.
func (t *triggers) handlePair(ctx context.Context, pairID string) {
	pair, err := t.st.SyncPair(pairID)
	if err != nil {
		if !errors.Is(err, store.ErrNotFound) {
			t.log("folder sync %v", fmt.Errorf("%s: %w", pairID, err))
		}
		return // a removed pair: reconcile drops the key
	}
	if !pair.Enabled {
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
		t.retry("pair:" + pair.ID) // runs again once this run ends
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
		t.logBlocked("pair:"+pair.ID, reason,
			"skipping folder sync %s: %s", pair.Name, reason)
		t.retry("pair:" + pair.ID)
		return
	}
	delete(t.blockedLog, "pair:"+pair.ID)
	if err := t.runPair(ctx, pair.ID); err != nil {
		t.log("folder sync %v", fmt.Errorf("%s: %w", pair.Name, err))
	}
}

// handleBackup queues one backup job for a repository whose watched source
// changed, then runs the queue. policies is the SyncPolicies snapshot drain
// read once.
func (t *triggers) handleBackup(
	ctx context.Context, repoID string, policies map[string]json.RawMessage) {
	active, err := t.st.SyncJobActiveForRepository(repoID)
	if err != nil {
		t.log("on-file-change backup for %s: %v", repoID, err)
		return
	}
	if active {
		// The running backup may have missed this change.
		t.retry("backup:" + repoID + ":0")
		return
	}
	last, found, err := t.st.LastSyncJob(repoID)
	if err != nil {
		t.log("on-file-change backup for %s: %v", repoID, err)
		return
	}
	// A job still queued already covers this change; a second one would run
	// the same backup twice.
	if found && last.Status == "queued" {
		return
	}
	raw, ok := policies[repoID]
	if !ok {
		return // the policy is gone; reconcile drops the key
	}
	if reason, blocked := constraints.FromPolicy(raw).Blocked(); blocked {
		t.logBlocked("backup:"+repoID, reason,
			"skipping on-file-change backup for %s: %s", repoID, reason)
		t.retry("backup:" + repoID + ":0")
		return
	}
	delete(t.blockedLog, "backup:"+repoID)
	if _, err := t.st.InsertSyncJob(repoID, "backup", "onFileChange"); err != nil {
		t.log("on-file-change backup for %s: %v", repoID, err)
		return
	}
	t.log("queued on-file-change backup for %s", repoID)
	if err := t.queue.RunQueued(ctx); err != nil && ctx.Err() == nil {
		t.log("on-file-change backups: %v", err)
	}
}

// logBlocked logs a blocked reason only when it changes, the same way the
// scheduler's blockedLog does.
func (t *triggers) logBlocked(key, reason, format string, args ...any) {
	if t.blockedLog[key] == reason {
		return
	}
	t.blockedLog[key] = reason
	t.log(format, args...)
}

// triggerPolicy is the part of a stored SyncPolicy (app_preferences key
// "sync_policy::<repositoryId>") the watchers need.
type triggerPolicy struct {
	Mode            string   `json:"mode"`
	Trigger         string   `json:"trigger"`
	SyncSources     []string `json:"syncSources"`
	DebounceSeconds int      `json:"debounceSeconds"`
}

// backupPolicyMode mirrors scheduler.normaliseMode (unexported there): the
// mode is "backup" unless it is "oneWay" or "twoWay".
func backupPolicyMode(v string) string {
	if v == "oneWay" || v == "twoWay" {
		return v
	}
	return "backup"
}

// firstLocalSource mirrors FolderSyncScheduler._firstLocalSource: the path
// of the first non-remote source endpoint, localPath else path. It decodes
// minimally because foldersync's decodeEndpoints is unexported, using the
// same rule: kind is "remote" only when the JSON says so.
func firstLocalSource(raw json.RawMessage) (string, bool) {
	text := strings.TrimSpace(string(raw))
	if text == "" || text == "null" {
		return "", false
	}
	var list []struct {
		Kind      string `json:"kind"`
		Path      string `json:"path"`
		LocalPath string `json:"localPath"`
	}
	if err := json.Unmarshal([]byte(text), &list); err != nil {
		return "", false
	}
	for _, ep := range list {
		if ep.Kind == "remote" {
			continue
		}
		root := strings.TrimSpace(ep.LocalPath)
		if root == "" {
			root = strings.TrimSpace(ep.Path)
		}
		if root != "" {
			return root, true
		}
	}
	return "", false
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
