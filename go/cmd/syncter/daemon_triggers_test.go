package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/constraints"
	"github.com/SyncterOrg/Syncter/go/internal/scheduler"
	"github.com/SyncterOrg/Syncter/go/internal/store"
)

// fakeTriggerWatcher records Set/Remove calls instead of walking trees.
type fakeTriggerWatcher struct {
	mu      sync.Mutex
	keys    map[string]triggerSpec
	sets    []triggerSpec // one entry per Set call, in order
	setKeys []string
	removes []string
	setErr  error
}

func newFakeTriggerWatcher() *fakeTriggerWatcher {
	return &fakeTriggerWatcher{keys: map[string]triggerSpec{}}
}

func (f *fakeTriggerWatcher) Set(key, root string, debounce time.Duration) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	if f.setErr != nil {
		return f.setErr
	}
	spec := triggerSpec{root: root, debounce: debounce}
	f.keys[key] = spec
	f.setKeys = append(f.setKeys, key)
	f.sets = append(f.sets, spec)
	return nil
}

func (f *fakeTriggerWatcher) Remove(key string) {
	f.mu.Lock()
	defer f.mu.Unlock()
	delete(f.keys, key)
	f.removes = append(f.removes, key)
}

func (f *fakeTriggerWatcher) Keys() []string {
	f.mu.Lock()
	defer f.mu.Unlock()
	out := make([]string, 0, len(f.keys))
	for k := range f.keys {
		out = append(out, k)
	}
	sort.Strings(out)
	return out
}

func (f *fakeTriggerWatcher) resetsFor(key string) []triggerSpec {
	f.mu.Lock()
	defer f.mu.Unlock()
	var out []triggerSpec
	for i, k := range f.setKeys {
		if k == key {
			out = append(out, f.sets[i])
		}
	}
	return out
}

func newTriggerStore(t *testing.T) *store.Store {
	t.Helper()
	path := filepath.Join(t.TempDir(), "syncter.sqlite")
	if err := store.Create(path, ""); err != nil {
		t.Fatalf("store.Create: %v", err)
	}
	st, err := store.Open(path)
	if err != nil {
		t.Fatalf("store.Open: %v", err)
	}
	t.Cleanup(func() { st.Close() })
	return st
}

func addTriggerRepo(t *testing.T, st *store.Store, id string) {
	t.Helper()
	if err := st.UpsertRepository(store.Repository{
		ID: id, Name: id, Path: "/tmp/" + id, Type: "local",
	}); err != nil {
		t.Fatalf("UpsertRepository(%s): %v", id, err)
	}
}

func setTriggerPolicy(t *testing.T, st *store.Store, id, raw string) {
	t.Helper()
	if err := st.SetPreference("sync_policy::"+id, raw); err != nil {
		t.Fatalf("SetPreference(sync_policy::%s): %v", id, err)
	}
}

func saveTriggerPair(t *testing.T, st *store.Store, p store.SyncPair) {
	t.Helper()
	if err := st.SaveSyncPair(p); err != nil {
		t.Fatalf("SaveSyncPair(%s): %v", p.ID, err)
	}
}

// stubPower replaces constraints.ReadPower for one test.
func stubPower(t *testing.T, power constraints.Power) {
	t.Helper()
	old := constraints.ReadPower
	constraints.ReadPower = func() (constraints.Power, error) { return power, nil }
	t.Cleanup(func() { constraints.ReadPower = old })
}

// newTestTriggers builds triggers over a real store and a fake watcher,
// collecting log lines.
func newTestTriggers(t *testing.T, st *store.Store, queue *scheduler.Queue) (
	*triggers, *fakeTriggerWatcher, *[]string) {
	t.Helper()
	var logs []string
	trig := newTriggers(st, queue, nil, func(format string, args ...any) {
		logs = append(logs, fmt.Sprintf(format, args...))
	})
	fake := newFakeTriggerWatcher()
	trig.watcher = fake
	return trig, fake, &logs
}

func TestReconcileSetsPairAndBackupKeys(t *testing.T) {
	st := newTriggerStore(t)
	addTriggerRepo(t, st, "repo-1")
	setTriggerPolicy(t, st, "repo-1",
		`{"mode":"backup","trigger":"onFileChange","syncSources":["/data/a","/data/b"],"debounceSeconds":120}`)
	saveTriggerPair(t, st, store.SyncPair{
		ID: "pair-1", RepositoryID: "repo-1", Name: "p1", Mode: "copy",
		Enabled: true, ScheduleType: "onChange", Status: "idle",
		Sources:         json.RawMessage(`[{"kind":"local","path":"/src","localPath":"/src"}]`),
		DebounceSeconds: 10,
		UpdatedAt:       time.Now().UnixMilli(),
	})

	trig, fake, _ := newTestTriggers(t, st, nil)
	// A key the app removed while the daemon slept.
	fake.keys["pair:gone"] = triggerSpec{root: "/gone", debounce: 2 * time.Second}

	if err := trig.reconcile(); err != nil {
		t.Fatalf("reconcile: %v", err)
	}
	want := map[string]triggerSpec{
		"pair:pair-1":     {root: "/src", debounce: 10 * time.Second},
		"backup:repo-1:0": {root: "/data/a", debounce: 120 * time.Second},
		"backup:repo-1:1": {root: "/data/b", debounce: 120 * time.Second},
	}
	got := map[string]triggerSpec{}
	for _, key := range fake.Keys() {
		specs := fake.resetsFor(key)
		if len(specs) != 1 {
			t.Fatalf("Set(%q) called %d times, want 1", key, len(specs))
		}
		got[key] = specs[0]
	}
	if len(got) != len(want) {
		t.Errorf("watched keys = %v, want %v", got, want)
	}
	for key, spec := range want {
		if got[key] != spec {
			t.Errorf("watched[%q] = %+v, want %+v", key, got[key], spec)
		}
	}
	if len(fake.removes) != 1 || fake.removes[0] != "pair:gone" {
		t.Errorf("removes = %v, want [pair:gone]", fake.removes)
	}

	// A second round with no store changes must not re-Set anything: a Set
	// walks the whole tree again.
	setsBefore := len(fake.setKeys)
	removesBefore := len(fake.removes)
	if err := trig.reconcile(); err != nil {
		t.Fatalf("reconcile: %v", err)
	}
	if len(fake.setKeys) != setsBefore {
		t.Errorf("second round re-Set keys: %v", fake.setKeys[setsBefore:])
	}
	if len(fake.removes) != removesBefore {
		t.Errorf("second round removed keys: %v", fake.removes[removesBefore:])
	}
}

func TestReconcileResetsChangedDebounce(t *testing.T) {
	st := newTriggerStore(t)
	saveTriggerPair(t, st, store.SyncPair{
		ID: "pair-1", RepositoryID: "repo-1", Name: "p1", Mode: "copy",
		Enabled: true, ScheduleType: "onChange", Status: "idle",
		Sources:         json.RawMessage(`[{"kind":"local","path":"/src","localPath":"/src"}]`),
		DebounceSeconds: 10,
		UpdatedAt:       time.Now().UnixMilli(),
	})

	trig, fake, _ := newTestTriggers(t, st, nil)
	if err := trig.reconcile(); err != nil {
		t.Fatalf("reconcile: %v", err)
	}
	sets := len(fake.setKeys)

	p, err := st.SyncPair("pair-1")
	if err != nil {
		t.Fatalf("SyncPair: %v", err)
	}
	p.DebounceSeconds = 60
	saveTriggerPair(t, st, p)
	if err := trig.reconcile(); err != nil {
		t.Fatalf("reconcile: %v", err)
	}

	if len(fake.setKeys) != sets+1 {
		t.Fatalf("Set calls = %d, want %d", len(fake.setKeys), sets+1)
	}
	specs := fake.resetsFor("pair:pair-1")
	if len(specs) != 2 {
		t.Fatalf("pair:pair-1 Set calls = %d, want 2", len(specs))
	}
	if specs[1].debounce != 60*time.Second || specs[1].root != "/src" {
		t.Errorf("re-Set spec = %+v, want root /src debounce 60s", specs[1])
	}
}

func TestDrainRunsPair(t *testing.T) {
	st := newTriggerStore(t)
	saveTriggerPair(t, st, store.SyncPair{
		ID: "pair-1", RepositoryID: "repo-1", Name: "p1", Mode: "copy",
		Enabled: true, ScheduleType: "onChange", Status: "idle",
		Sources:   json.RawMessage(`[{"kind":"local","path":"/src","localPath":"/src"}]`),
		UpdatedAt: time.Now().UnixMilli(),
	})
	stubPower(t, constraints.Power{}) // no battery: never blocks

	trig, _, _ := newTestTriggers(t, st, nil)
	var ran []string
	trig.runPair = func(_ context.Context, pairID string) error {
		ran = append(ran, pairID)
		return nil
	}

	trig.onChange("pair:pair-1")
	trig.drain(context.Background())
	if len(ran) != 1 || ran[0] != "pair-1" {
		t.Errorf("ran = %v, want [pair-1]", ran)
	}

	// Nothing pending: a second drain runs nothing.
	trig.drain(context.Background())
	if len(ran) != 1 {
		t.Errorf("ran = %v, want still one run", ran)
	}
}

// retryableBackupError fails a backup the way an unplugged drive does: the
// job returns to 'queued' inside its retry backoff, so RunQueued stops and
// the queued state is observable between drains.
func retryableBackupError(context.Context, store.Repository, []string) (scheduler.BackupResult, error) {
	return scheduler.BackupResult{}, errors.New("i/o timeout")
}

func TestDrainQueuesOneBackupWhileJobQueued(t *testing.T) {
	st := newTriggerStore(t)
	addTriggerRepo(t, st, "repo-1")
	setTriggerPolicy(t, st, "repo-1",
		`{"mode":"backup","trigger":"onFileChange","syncSources":["/data/a","/data/b"]}`)
	stubPower(t, constraints.Power{}) // no battery: never blocks

	queue := &scheduler.Queue{
		Store:  st,
		Backup: retryableBackupError,
		Logf:   t.Logf,
	}
	trig, _, _ := newTestTriggers(t, st, queue)

	// Two sources of one repository change; one drain collapses them.
	trig.onChange("backup:repo-1:0")
	trig.onChange("backup:repo-1:1")
	trig.drain(context.Background())

	jobs, err := st.SyncJobs(10)
	if err != nil {
		t.Fatalf("SyncJobs: %v", err)
	}
	if len(jobs) != 1 {
		t.Fatalf("jobs = %d, want 1", len(jobs))
	}
	if jobs[0].TriggerType != "onFileChange" || jobs[0].SyncMode != "backup" {
		t.Errorf("job trigger/mode = %q/%q, want onFileChange/backup",
			jobs[0].TriggerType, jobs[0].SyncMode)
	}
	if jobs[0].Status != "queued" {
		t.Errorf("job status = %q, want queued (inside retry backoff)", jobs[0].Status)
	}

	// The same change fires again while the job is queued: no second job.
	trig.onChange("backup:repo-1:0")
	trig.onChange("backup:repo-1:1")
	trig.drain(context.Background())

	jobs, err = st.SyncJobs(10)
	if err != nil {
		t.Fatalf("SyncJobs: %v", err)
	}
	if len(jobs) != 1 {
		t.Errorf("jobs = %d, want 1 (a queued job already covers the change)", len(jobs))
	}
}

func TestDrainSkipsBackupWhenBlocked(t *testing.T) {
	st := newTriggerStore(t)
	addTriggerRepo(t, st, "repo-1")
	setTriggerPolicy(t, st, "repo-1",
		`{"mode":"backup","trigger":"onFileChange","syncSources":["/data/a"]}`)
	// On battery, below 20%: batteryAware (the FromPolicy default) blocks.
	stubPower(t, constraints.Power{HasBattery: true, OnAC: false, Percent: 10})

	queue := &scheduler.Queue{Store: st, Backup: retryableBackupError, Logf: t.Logf}
	trig, _, logs := newTestTriggers(t, st, queue)

	trig.onChange("backup:repo-1:0")
	trig.drain(context.Background())

	jobs, err := st.SyncJobs(10)
	if err != nil {
		t.Fatalf("SyncJobs: %v", err)
	}
	if len(jobs) != 0 {
		t.Fatalf("jobs = %d, want none while blocked", len(jobs))
	}
	blocked := countBlocked(*logs)
	if blocked != 1 {
		t.Fatalf("blocked log lines = %d, want 1: %v", blocked, *logs)
	}

	// Still blocked: the reason must not be logged again.
	trig.onChange("backup:repo-1:0")
	trig.drain(context.Background())
	blocked = countBlocked(*logs)
	if blocked != 1 {
		t.Errorf("blocked log lines = %d, want 1 (log only on change): %v", blocked, *logs)
	}
	// The change is kept: once on a charger, the next round backs up
	// without another file change.
	stubPower(t, constraints.Power{HasBattery: true, OnAC: true, Percent: 10})
	trig.drain(context.Background())
	jobs, err = st.SyncJobs(10)
	if err != nil {
		t.Fatalf("SyncJobs: %v", err)
	}
	if len(jobs) != 1 || jobs[0].TriggerType != "onFileChange" {
		t.Fatalf("jobs = %+v, want one onFileChange job once unblocked", jobs)
	}
}

// countBlocked counts the lines logBlocked wrote.
func countBlocked(logs []string) int {
	n := 0
	for _, line := range logs {
		if strings.HasPrefix(line, "skipping") {
			n++
		}
	}
	return n
}
