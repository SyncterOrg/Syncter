package scheduler

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"reflect"
	"sort"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/constraints"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	"github.com/SyncterOrg/Syncter/go/internal/watch"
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
func newTestTriggers(t *testing.T, st *store.Store, queue *Queue) (
	*Triggers, *fakeTriggerWatcher, *[]string) {
	t.Helper()
	var logs []string
	trig := NewTriggers(st, queue, nil, func(format string, args ...any) {
		logs = append(logs, fmt.Sprintf(format, args...))
	}, nil)
	fake := newFakeTriggerWatcher()
	trig.SetWatcher(fake)
	return trig, fake, &logs
}

func TestReconcileSetsPairAndBackupKeys(t *testing.T) {
	st := newTriggerStore(t)
	addTriggerRepo(t, st, "repo-1")
	setTriggerPolicy(t, st, "repo-1",
		`{"trigger":"onFileChange","syncSources":["/data/a","/data/b"],"debounceSeconds":120}`)
	saveTriggerPair(t, st, store.SyncPair{
		ID: "pair-1", RepositoryID: "repo-1", Name: "p1", Mode: "copy",
		Enabled: true, ScheduleType: "onChange", Status: "idle",
		Sources:         json.RawMessage(`[{"kind":"local","localPath":"/src"}]`),
		DebounceSeconds: 10,
		UpdatedAt:       time.Now().UnixMilli(),
	})

	trig, fake, _ := newTestTriggers(t, st, nil)
	// A key the app removed while the daemon slept.
	fake.keys["pair:gone"] = triggerSpec{root: "/gone", debounce: 2 * time.Second}

	if err := trig.Reconcile(); err != nil {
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
	if err := trig.Reconcile(); err != nil {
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
		Sources:         json.RawMessage(`[{"kind":"local","localPath":"/src"}]`),
		DebounceSeconds: 10,
		UpdatedAt:       time.Now().UnixMilli(),
	})

	trig, fake, _ := newTestTriggers(t, st, nil)
	if err := trig.Reconcile(); err != nil {
		t.Fatalf("reconcile: %v", err)
	}
	sets := len(fake.setKeys)

	p, err := st.SyncPair("pair-1")
	if err != nil {
		t.Fatalf("SyncPair: %v", err)
	}
	p.DebounceSeconds = 60
	saveTriggerPair(t, st, p)
	if err := trig.Reconcile(); err != nil {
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
		Sources:   json.RawMessage(`[{"kind":"local","localPath":"/src"}]`),
		UpdatedAt: time.Now().UnixMilli(),
	})
	stubPower(t, constraints.Power{}) // no battery: never blocks

	trig, _, _ := newTestTriggers(t, st, nil)
	var ran []string
	trig.runPair = func(_ context.Context, pair store.SyncPair) error {
		ran = append(ran, pair.ID)
		return nil
	}

	trig.OnChange("pair:pair-1", []watch.Change{{Path: "/src/x"}})
	drainAll(trig)
	if len(ran) != 1 || ran[0] != "pair-1" {
		t.Errorf("ran = %v, want [pair-1]", ran)
	}

	// Nothing pending: a second drain runs nothing.
	drainAll(trig)
	if len(ran) != 1 {
		t.Errorf("ran = %v, want still one run", ran)
	}
}

// retryableBackupError fails a backup the way an unplugged drive does: the
// job returns to 'queued' inside its retry backoff, so RunQueued stops and
// the queued state is observable between drains.
func retryableBackupError(context.Context, store.Repository, []string) (BackupResult, error) {
	return BackupResult{}, errors.New("i/o timeout")
}

func TestDrainQueuesOneBackupWhileJobQueued(t *testing.T) {
	st := newTriggerStore(t)
	addTriggerRepo(t, st, "repo-1")
	setTriggerPolicy(t, st, "repo-1",
		`{"trigger":"onFileChange","syncSources":["/data/a","/data/b"]}`)
	stubPower(t, constraints.Power{}) // no battery: never blocks

	queue := &Queue{
		Store:  st,
		Backup: retryableBackupError,
		Logf:   t.Logf,
	}
	trig, _, _ := newTestTriggers(t, st, queue)

	// Two sources of one repository change; one drain collapses them.
	trig.OnChange("backup:repo-1:0", []watch.Change{{Path: "/data/a/x"}})
	trig.OnChange("backup:repo-1:1", []watch.Change{{Path: "/data/b/y"}})
	drainAll(trig)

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
	trig.OnChange("backup:repo-1:0", []watch.Change{{Path: "/data/a/x"}})
	trig.OnChange("backup:repo-1:1", []watch.Change{{Path: "/data/b/y"}})
	drainAll(trig)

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
		`{"trigger":"onFileChange","syncSources":["/data/a"]}`)
	// On battery, below 20%: batteryAware (the FromPolicy default) blocks.
	stubPower(t, constraints.Power{HasBattery: true, OnAC: false, Percent: 10})

	queue := &Queue{Store: st, Backup: retryableBackupError, Logf: t.Logf}
	trig, _, logs := newTestTriggers(t, st, queue)

	trig.OnChange("backup:repo-1:0", []watch.Change{{Path: "/data/a/x"}})
	drainAll(trig)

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
	trig.OnChange("backup:repo-1:0", []watch.Change{{Path: "/data/a/x"}})
	drainAll(trig)
	blocked = countBlocked(*logs)
	if blocked != 1 {
		t.Errorf("blocked log lines = %d, want 1 (log only on change): %v", blocked, *logs)
	}
	// The change is kept: once on a charger, the next round backs up
	// without another file change.
	stubPower(t, constraints.Power{HasBattery: true, OnAC: true, Percent: 10})
	drainAll(trig)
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

func TestReconcileClampsDebounceForPairsAndBackups(t *testing.T) {
	st := newTriggerStore(t)
	addTriggerRepo(t, st, "repo-1")
	for id, debounce := range map[string]int{
		"repo-small": 1, "repo-zero": 0, "repo-huge": 9999,
	} {
		if id != "repo-1" {
			addTriggerRepo(t, st, id)
		}
		raw := fmt.Sprintf(
			`{"trigger":"onFileChange","syncSources":["/data/%s"],"debounceSeconds":%d}`,
			id, debounce)
		setTriggerPolicy(t, st, id, raw)
	}
	setTriggerPolicy(t, st, "repo-1",
		`{"trigger":"onFileChange","syncSources":["/data/repo-1"],"debounceSeconds":1}`)
	for _, tc := range []struct {
		id       string
		debounce int
	}{
		{"pair-small", 1}, {"pair-zero", 0}, {"pair-huge", 9999},
	} {
		saveTriggerPair(t, st, store.SyncPair{
			ID: tc.id, RepositoryID: "repo-1", Name: tc.id, Mode: "copy",
			Enabled: true, ScheduleType: "onChange", Status: "idle",
			Sources:         json.RawMessage(`[{"kind":"local","localPath":"/src/` + tc.id + `","localPath":"/src/` + tc.id + `"}]`),
			DebounceSeconds: tc.debounce,
			UpdatedAt:       time.Now().UnixMilli(),
		})
	}

	trig, fake, _ := newTestTriggers(t, st, nil)
	if err := trig.Reconcile(); err != nil {
		t.Fatalf("reconcile: %v", err)
	}
	want := map[string]time.Duration{
		"pair:pair-small":     2 * time.Second,
		"pair:pair-zero":      2 * time.Second,
		"pair:pair-huge":      300 * time.Second,
		"backup:repo-1:0":     2 * time.Second,
		"backup:repo-small:0": 2 * time.Second,
		"backup:repo-zero:0":  60 * time.Second,
		"backup:repo-huge:0":  3600 * time.Second,
	}
	for key, debounce := range want {
		specs := fake.resetsFor(key)
		if len(specs) != 1 || specs[0].debounce != debounce {
			t.Errorf("%s = %+v, want debounce %v", key, specs, debounce)
		}
	}
	// A zero backup debounce defaults to 60 seconds before clamping.
	st2 := newTriggerStore(t)
	addTriggerRepo(t, st2, "repo-default")
	setTriggerPolicy(t, st2, "repo-default",
		`{"trigger":"onFileChange","syncSources":["/data/x"],"debounceSeconds":0}`)
	trig2, fake2, _ := newTestTriggers(t, st2, nil)
	if err := trig2.Reconcile(); err != nil {
		t.Fatal(err)
	}
	if specs := fake2.resetsFor("backup:repo-default:0"); len(specs) != 1 || specs[0].debounce != 60*time.Second {
		t.Errorf("default backup debounce = %+v, want 60s", specs)
	}
}

func TestDrainRetriesAfterActiveRunEnds(t *testing.T) {
	st := newTriggerStore(t)
	addTriggerRepo(t, st, "repo-1")
	setTriggerPolicy(t, st, "repo-1",
		`{"trigger":"onFileChange","syncSources":["/data/a"]}`)
	stubPower(t, constraints.Power{})
	runs := 0
	queue := &Queue{
		Store: st,
		Backup: func(context.Context, store.Repository, []string) (BackupResult, error) {
			runs++
			return BackupResult{SnapshotID: "snap"}, nil
		},
		Logf: t.Logf,
	}
	trig, _, _ := newTestTriggers(t, st, queue)
	jobID, err := st.InsertSyncJob("repo-1", "backup", "manual")
	if err != nil {
		t.Fatal(err)
	}
	if ok, err := st.ClaimSyncJob(jobID); err != nil || !ok {
		t.Fatalf("ClaimSyncJob = %v, %v", ok, err)
	}

	trig.OnChange("backup:repo-1:0", []watch.Change{{Path: "/data/a/x"}})
	drainAll(trig)
	if jobs, _ := st.SyncJobs(10); len(jobs) != 1 || runs != 0 {
		t.Fatalf("while active: jobs=%d runs=%d, want 1/0", len(jobs), runs)
	}
	if err := st.MarkSyncJobDone(jobID, 0, 0, "snap-old"); err != nil {
		t.Fatal(err)
	}
	// The retried change runs without another file event.
	drainAll(trig)
	jobs, err := st.SyncJobs(10)
	if err != nil {
		t.Fatal(err)
	}
	if len(jobs) != 2 || runs != 1 {
		t.Fatalf("after active run: jobs=%d runs=%d, want 2/1", len(jobs), runs)
	}
	if jobs[0].TriggerType != "onFileChange" {
		t.Fatalf("retried job trigger = %q, want onFileChange", jobs[0].TriggerType)
	}
}

func TestDrainSkipsBackupWhilePaused(t *testing.T) {
	st := newTriggerStore(t)
	addTriggerRepo(t, st, "repo-1")
	setTriggerPolicy(t, st, "repo-1",
		`{"trigger":"onFileChange","syncSources":["/data/a"]}`)
	stubPower(t, constraints.Power{})
	runs := 0
	queue := &Queue{
		Store: st,
		Backup: func(context.Context, store.Repository, []string) (BackupResult, error) {
			runs++
			return BackupResult{SnapshotID: "snap"}, nil
		},
		Logf: t.Logf,
	}
	trig, _, _ := newTestTriggers(t, st, queue)
	jobID, err := st.InsertSyncJob("repo-1", "backup", "manual")
	if err != nil {
		t.Fatal(err)
	}
	if ok, err := st.PauseSyncJob(jobID); err != nil || !ok {
		t.Fatalf("PauseSyncJob = %v, %v", ok, err)
	}
	trig.OnChange("backup:repo-1:0", []watch.Change{{Path: "/data/a/x"}})
	drainAll(trig)
	if jobs, _ := st.SyncJobs(10); len(jobs) != 1 || runs != 0 {
		t.Fatalf("while paused: jobs=%d runs=%d, want 1/0", len(jobs), runs)
	}
}

func TestDrainIgnoresPolicyNoLongerOnFileChange(t *testing.T) {
	st := newTriggerStore(t)
	addTriggerRepo(t, st, "repo-1")
	setTriggerPolicy(t, st, "repo-1",
		`{"trigger":"scheduled","syncSources":["/data/a"]}`)
	stubPower(t, constraints.Power{})
	runs := 0
	queue := &Queue{
		Store: st,
		Backup: func(context.Context, store.Repository, []string) (BackupResult, error) {
			runs++
			return BackupResult{SnapshotID: "snap"}, nil
		},
		Logf: t.Logf,
	}
	trig, _, _ := newTestTriggers(t, st, queue)
	trig.OnChange("backup:repo-1:0", []watch.Change{{Path: "/data/a/x"}})
	drainAll(trig)
	if jobs, _ := st.SyncJobs(10); len(jobs) != 0 || runs != 0 {
		t.Fatalf("stale policy change queued %d jobs, ran %d, want 0/0", len(jobs), runs)
	}
}

func TestDrainIgnoresPairNoLongerOnChange(t *testing.T) {
	st := newTriggerStore(t)
	saveTriggerPair(t, st, store.SyncPair{
		ID: "pair-1", RepositoryID: "repo-1", Name: "p1", Mode: "copy",
		Enabled: true, ScheduleType: "interval", Status: "idle",
		Sources:   json.RawMessage(`[{"kind":"local","localPath":"/src"}]`),
		UpdatedAt: time.Now().UnixMilli(),
	})
	stubPower(t, constraints.Power{})
	trig, _, _ := newTestTriggers(t, st, nil)
	ran := 0
	trig.runPair = func(context.Context, store.SyncPair) error {
		ran++
		return nil
	}
	trig.OnChange("pair:pair-1", []watch.Change{{Path: "/src/x"}})
	drainAll(trig)
	if ran != 0 {
		t.Fatalf("stale interval pair ran %d times, want 0", ran)
	}
}

func TestDrainNeverAutoResyncsTwoWayPair(t *testing.T) {
	st := newTriggerStore(t)
	saveTriggerPair(t, st, store.SyncPair{
		ID: "pair-1", RepositoryID: "repo-1", Name: "p1", Mode: "twoWay",
		Enabled: true, ScheduleType: "onChange", Status: "idle",
		Sources:   json.RawMessage(`[{"kind":"local","localPath":"/src"}]`),
		UpdatedAt: time.Now().UnixMilli(),
	})
	stubPower(t, constraints.Power{})
	trig, _, _ := newTestTriggers(t, st, nil)
	ran := 0
	trig.runPair = func(context.Context, store.SyncPair) error {
		ran++
		return nil
	}
	trig.OnChange("pair:pair-1", []watch.Change{{Path: "/src/x"}})
	drainAll(trig)
	if ran != 0 {
		t.Fatalf("two-way pair without a first run resynced %d times, want 0", ran)
	}
	p, err := st.SyncPair("pair-1")
	if err != nil {
		t.Fatal(err)
	}
	p.LastRunID = "run-1"
	saveTriggerPair(t, st, p)
	trig.OnChange("pair:pair-1", []watch.Change{{Path: "/src/x"}})
	drainAll(trig)
	if ran != 1 {
		t.Fatalf("two-way pair after first run ran %d times, want 1", ran)
	}
}

func TestDrainWaitsForBackupSlotBeforePairRun(t *testing.T) {
	st := newTriggerStore(t)
	saveTriggerPair(t, st, store.SyncPair{
		ID: "pair-1", RepositoryID: "repo-1", Name: "p1", Mode: "copy",
		Enabled: true, ScheduleType: "onChange", Status: "idle",
		Sources:   json.RawMessage(`[{"kind":"local","localPath":"/src"}]`),
		UpdatedAt: time.Now().UnixMilli(),
	})
	stubPower(t, constraints.Power{})
	trig, _, _ := newTestTriggers(t, st, nil)
	busy := true
	trig.busy = func() bool { return busy }
	ran := 0
	trig.runPair = func(context.Context, store.SyncPair) error {
		ran++
		return nil
	}
	trig.OnChange("pair:pair-1", []watch.Change{{Path: "/src/x"}})
	drainAll(trig)
	if ran != 0 {
		t.Fatalf("pair ran while backup slot busy: %d", ran)
	}
	busy = false
	drainAll(trig)
	if ran != 1 {
		t.Fatalf("pair runs after slot free = %d, want 1", ran)
	}
}

func TestReconcileRenamedFolderDropsAndRewatchRunsOnce(t *testing.T) {
	st := newTriggerStore(t)
	parent := t.TempDir()
	root := filepath.Join(parent, "watched")
	if err := os.Mkdir(root, 0o755); err != nil {
		t.Fatal(err)
	}
	saveTriggerPair(t, st, store.SyncPair{
		ID: "pair-1", RepositoryID: "repo-1", Name: "p1", Mode: "copy",
		Enabled: true, ScheduleType: "onChange", Status: "idle",
		Sources:         json.RawMessage(`[{"kind":"local","localPath":"` + filepath.ToSlash(root) + `"}]`),
		DebounceSeconds: 2,
		UpdatedAt:       time.Now().UnixMilli(),
	})
	stubPower(t, constraints.Power{})
	var logs []string
	trig := NewTriggers(st, nil, nil, func(format string, args ...any) {
		logs = append(logs, fmt.Sprintf(format, args...))
	}, nil)
	w, err := watch.NewWithChanges(trig.OnChange, nil)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = w.Close() })
	trig.SetWatcher(w)
	if err := trig.Reconcile(); err != nil {
		t.Fatalf("initial reconcile: %v (%v)", err, logs)
	}
	if keys := w.Keys(); len(keys) != 1 || keys[0] != "pair:pair-1" {
		t.Fatalf("keys = %v, want pair:pair-1", keys)
	}
	ran := 0
	trig.runPair = func(context.Context, store.SyncPair) error {
		ran++
		return nil
	}

	if err := os.Rename(root, filepath.Join(parent, "moved")); err != nil {
		t.Fatal(err)
	}
	waitFor(t, 3*time.Second, "watcher key dropped after rename", func() bool {
		return len(w.Keys()) == 0
	})
	// Reconcile while the folder is gone must fail soft and keep no watch.
	if err := trig.Reconcile(); err == nil {
		t.Fatal("reconcile missing folder: want reported error, got nil")
	}
	if keys := w.Keys(); len(keys) != 0 {
		t.Fatalf("keys while folder missing = %v, want none", keys)
	}

	if err := os.Mkdir(root, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(root, "new.txt"), []byte("x"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := trig.Reconcile(); err != nil {
		t.Fatalf("reconcile returned folder: %v", err)
	}
	if keys := w.Keys(); len(keys) != 1 {
		t.Fatalf("keys after folder returns = %v, want 1", keys)
	}
	drainAll(trig)
	if ran != 1 {
		t.Fatalf("runs after folder returns = %d, want 1 (files written while missing)", ran)
	}
}

// Files that changed while Syncter was closed are backed up at the start: one
// backup per location, however many folders it has, and only the first time.
func TestFirstWatchOfABackupRunsItOnce(t *testing.T) {
	st := newTriggerStore(t)
	addTriggerRepo(t, st, "repo-1")
	setTriggerPolicy(t, st, "repo-1",
		`{"trigger":"onFileChange","syncSources":["/data/a","/data/b "]}`)
	var backups [][]string
	trig, fake, _ := newTestTriggers(t, st, &Queue{
		Store: st,
		Backup: func(_ context.Context, _ store.Repository, sources []string) (BackupResult, error) {
			backups = append(backups, sources)
			return BackupResult{SnapshotID: "snap"}, nil
		},
	})
	for range 2 {
		if err := trig.Reconcile(); err != nil {
			t.Fatal(err)
		}
		drainAll(trig)
	}
	if want := [][]string{{"/data/a", "/data/b "}}; !reflect.DeepEqual(backups, want) {
		t.Errorf("backups = %q, want %q", backups, want)
	}
	if specs := fake.resetsFor("backup:repo-1:1"); len(specs) != 1 || specs[0].root != "/data/b " {
		t.Errorf("second folder watched as %+v, want its own name", specs)
	}
}

// A backup that was given up runs again without a new file change: the edits of
// an evening without a network must not wait for the next edit.
func TestFailedBackupOnFileChangeIsTriedAgain(t *testing.T) {
	const offline = "dial tcp: lookup s3: no such host"
	for _, c := range []struct {
		name, status, message string
		age                   time.Duration
		missing               bool
		want                  int
	}{
		{name: "just given up", status: "dead", message: offline, age: 59 * time.Minute},
		{name: "given up an hour ago", status: "dead", message: offline, age: 61 * time.Minute, want: 1},
		{name: "unreadable folder, an hour", status: "dead", message: "stopped (SOURCE_UNREADABLE)", age: 61 * time.Minute},
		{name: "unreadable folder, a day", status: "dead", message: "stopped (SOURCE_UNREADABLE)", age: 25 * time.Hour, want: 1},
		{name: "folder on an unplugged drive", status: "dead", message: offline, age: 25 * time.Hour, missing: true},
		{name: "cancelled", status: "cancelled", age: 25 * time.Hour},
		{name: "done", status: "done", age: 25 * time.Hour},
	} {
		t.Run(c.name, func(t *testing.T) {
			path := filepath.Join(t.TempDir(), "syncter.sqlite")
			if err := store.Create(path, ""); err != nil {
				t.Fatal(err)
			}
			st, err := store.Open(path)
			if err != nil {
				t.Fatal(err)
			}
			defer func() { _ = st.Close() }()
			addTriggerRepo(t, st, "repo-1")
			source := t.TempDir()
			raw, _ := json.Marshal(map[string]any{"trigger": "onFileChange", "syncSources": []string{source}})
			setTriggerPolicy(t, st, "repo-1", string(raw))
			backups := 0
			trig, _, _ := newTestTriggers(t, st, &Queue{
				Store: st,
				Backup: func(context.Context, store.Repository, []string) (BackupResult, error) {
					backups++
					return BackupResult{SnapshotID: "snap"}, nil
				},
			})
			round := func() {
				if err := trig.Reconcile(); err != nil && !c.missing {
					t.Fatal(err)
				}
				drainAll(trig)
			}
			round() // the first look at a folder backs it up once
			if _, err := openRaw(t, path).Exec(`UPDATE sync_jobs SET status = ?, error_message = ?, finished_at = ?`,
				c.status, c.message, time.Now().Add(-c.age).UnixMilli()); err != nil {
				t.Fatal(err)
			}
			if c.missing {
				if err := os.Remove(source); err != nil {
					t.Fatal(err)
				}
			}
			backups = 0
			round()
			round()
			if backups != c.want {
				t.Errorf("%d backups, want %d", backups, c.want)
			}
		})
	}
}

// A chosen file, or a folder beyond what the system can watch, is still backed
// up: once now and then once an hour. A folder that is not there waits.
func TestUnwatchableFolderIsBackedUpEveryHour(t *testing.T) {
	st := newTriggerStore(t)
	addTriggerRepo(t, st, "repo-1")
	file := filepath.Join(t.TempDir(), "notes.txt")
	if err := os.WriteFile(file, []byte("x"), 0o600); err != nil {
		t.Fatal(err)
	}
	policy := func(sources ...string) {
		raw, _ := json.Marshal(map[string]any{"trigger": "onFileChange", "syncSources": sources})
		setTriggerPolicy(t, st, "repo-1", string(raw))
	}
	policy(file)
	backups := 0
	trig, fake, _ := newTestTriggers(t, st, &Queue{
		Store: st,
		Backup: func(context.Context, store.Repository, []string) (BackupResult, error) {
			backups++
			return BackupResult{SnapshotID: "snap"}, nil
		},
	})
	fake.setErr = errors.New("too many open files")
	round := func(times int) {
		t.Helper()
		for range times {
			if err := trig.Reconcile(); err == nil {
				t.Fatal("Reconcile did not report the folder it cannot watch")
			}
			drainAll(trig)
		}
	}
	round(5)
	if backups != 1 {
		t.Fatalf("backups after 5 rounds = %d, want 1", backups)
	}
	trig.unwatched["backup:repo-1:0"] = time.Now().Add(-unwatchedInterval - time.Minute)
	round(3)
	if backups != 2 {
		t.Fatalf("backups an hour later = %d, want 2", backups)
	}
	ledger, err := st.Preference("activity_ledger_v1")
	if err != nil {
		t.Fatal(err)
	}
	notes := strings.Count(ledger, "Folder can't be watched for changes")
	if notes != 1 {
		t.Errorf("the person was told %d times, want once", notes)
	}

	policy(filepath.Join(t.TempDir(), "unplugged"))
	round(2)
	if backups != 2 {
		t.Errorf("a missing folder started a backup")
	}
}

// A change waits for the battery. It must not get lost because another folder
// of the same backup is unplugged meanwhile.
func TestWaitingChangeOutlivesAnUnpluggedFolder(t *testing.T) {
	st := newTriggerStore(t)
	addTriggerRepo(t, st, "repo-1")
	setTriggerPolicy(t, st, "repo-1",
		`{"trigger":"onFileChange","batteryAware":true,"syncSources":["/no/such/drive","/data/b"]}`)
	backups := 0
	trig, fake, _ := newTestTriggers(t, st, &Queue{
		Store: st,
		Backup: func(context.Context, store.Repository, []string) (BackupResult, error) {
			backups++
			return BackupResult{SnapshotID: "snap"}, nil
		},
	})
	fake.setErr = errors.New("no such folder")
	stubPower(t, constraints.Power{HasBattery: true, Percent: 5})
	trig.OnChange("backup:repo-1:1", []watch.Change{{Path: "/data/b/x"}})
	drainAll(trig)
	_ = trig.Reconcile()
	if backups != 0 {
		t.Fatal("ran on an empty battery")
	}
	stubPower(t, constraints.Power{HasBattery: true, OnAC: true, Percent: 5})
	drainAll(trig)
	if backups != 1 {
		t.Errorf("backups after charging = %d, want 1", backups)
	}
}

// drainAll handles every pending change, as one round does.
func drainAll(trig *Triggers) {
	trig.Drain(context.Background())
	trig.DrainPairs(context.Background())
}
