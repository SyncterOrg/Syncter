package scheduler

import (
	"context"
	"encoding/json"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/instance"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	"github.com/SyncterOrg/Syncter/go/internal/watch"
)

func testWatcherKeys(svc *Service) []string {
	svc.mu.Lock()
	w := svc.watcher
	svc.mu.Unlock()
	if w == nil {
		return nil
	}
	return w.Keys()
}

func testTriggerSpec(svc *Service, key string) (triggerSpec, bool) {
	svc.mu.Lock()
	trig := svc.triggers
	svc.mu.Unlock()
	if trig == nil {
		return triggerSpec{}, false
	}
	return trig.watchedSpec(key)
}

func hasKey(keys []string, want string) bool {
	for _, key := range keys {
		if key == want {
			return true
		}
	}
	return false
}

func TestServiceReconcilesWatchersOnPolicyAndPairChanges(t *testing.T) {
	svc, st, _, _ := newServiceForTest(t, func(context.Context, store.SyncJob, store.Repository, []string) (BackupResult, error) {
		return BackupResult{SnapshotID: "snap"}, nil
	}, true)
	addRepository(t, st, "repo-1")
	rootA, rootB := t.TempDir(), t.TempDir()

	res, err := svc.Start(StartRequest{})
	if err != nil || res.Lease != "held" {
		t.Fatalf("Start = %+v, %v, want held", res, err)
	}

	rawA, _ := json.Marshal(map[string]any{
		"mode": "backup", "trigger": "onFileChange",
		"syncSources": []string{rootA}, "debounceSeconds": 10,
	})
	setPolicy(t, st, "repo-1", string(rawA))
	svc.Wake()
	waitFor(t, 2*time.Second, "backup watcher added", func() bool {
		spec, ok := testTriggerSpec(svc, "backup:repo-1:0")
		return ok && spec.root == rootA && spec.debounce == 10*time.Second
	})

	rawB, _ := json.Marshal(map[string]any{
		"mode": "backup", "trigger": "onFileChange",
		"syncSources": []string{rootB}, "debounceSeconds": 30,
	})
	setPolicy(t, st, "repo-1", string(rawB))
	svc.Wake()
	waitFor(t, 2*time.Second, "backup watcher edited", func() bool {
		spec, ok := testTriggerSpec(svc, "backup:repo-1:0")
		return ok && spec.root == rootB && spec.debounce == 30*time.Second
	})

	saveTriggerPair(t, st, store.SyncPair{
		ID: "pair-1", RepositoryID: "repo-1", Name: "p1", Mode: "copy",
		Enabled: true, ScheduleType: "onChange", Status: "idle",
		Sources: json.RawMessage(`[{"kind":"local","path":"` + filepath.ToSlash(rootA) +
			`","localPath":"` + filepath.ToSlash(rootA) + `"}]`),
		DebounceSeconds: 7,
		UpdatedAt:       time.Now().UnixMilli(),
	})
	svc.Wake()
	waitFor(t, 2*time.Second, "pair watcher added", func() bool {
		spec, ok := testTriggerSpec(svc, "pair:pair-1")
		// The pair's stored path is slash form on every platform, so compare cleaned paths instead of raw strings.
		return ok && filepath.Clean(spec.root) == filepath.Clean(rootA) &&
			spec.debounce == 7*time.Second
	})

	pair, err := st.SyncPair("pair-1")
	if err != nil {
		t.Fatal(err)
	}
	pair.DebounceSeconds = 12
	if err := st.SaveSyncPair(pair); err != nil {
		t.Fatal(err)
	}
	svc.Wake()
	waitFor(t, 2*time.Second, "pair watcher edited", func() bool {
		spec, ok := testTriggerSpec(svc, "pair:pair-1")
		return ok && spec.debounce == 12*time.Second
	})

	if err := st.DeleteSyncPair("pair-1", time.Now()); err != nil {
		t.Fatal(err)
	}
	svc.Wake()
	waitFor(t, 2*time.Second, "pair watcher deleted", func() bool {
		_, ok := testTriggerSpec(svc, "pair:pair-1")
		keys := testWatcherKeys(svc)
		return !ok && !hasKey(keys, "pair:pair-1")
	})

	if err := st.DeletePreference("sync_policy::repo-1"); err != nil {
		t.Fatal(err)
	}
	svc.Wake()
	waitFor(t, 2*time.Second, "backup watcher deleted", func() bool {
		_, ok := testTriggerSpec(svc, "backup:repo-1:0")
		keys := testWatcherKeys(svc)
		return !ok && !hasKey(keys, "backup:repo-1:0")
	})
	if _, err := svc.Stop("quit"); err != nil {
		t.Fatal(err)
	}
}

func TestServiceWaitingForLeaseRunsNoWatchers(t *testing.T) {
	svc, st, _, _ := newServiceForTest(t, func(context.Context, store.SyncJob, store.Repository, []string) (BackupResult, error) {
		return BackupResult{SnapshotID: "snap"}, nil
	}, true)
	addRepository(t, st, "repo-1")
	root := t.TempDir()
	raw, _ := json.Marshal(map[string]any{
		"mode": "backup", "trigger": "onFileChange",
		"syncSources": []string{root}, "debounceSeconds": 10,
	})
	setPolicy(t, st, "repo-1", string(raw))

	release, err := instance.AcquireFile(filepath.Dir(svc.opts.DatabasePath), instance.SchedulerLockFile)
	if err != nil {
		t.Fatalf("hold scheduler.lock: %v", err)
	}
	res, err := svc.Start(StartRequest{})
	if err != nil {
		t.Fatal(err)
	}
	if res.Status != "waiting_for_lease" || res.Lease != "waiting" {
		t.Fatalf("Start = %+v, want waiting_for_lease", res)
	}
	time.Sleep(150 * time.Millisecond)
	if keys := testWatcherKeys(svc); len(keys) != 0 {
		t.Fatalf("watchers while waiting for lease = %v, want none", keys)
	}
	svc.mu.Lock()
	trig := svc.triggers
	svc.mu.Unlock()
	if trig != nil {
		t.Fatal("triggers created while waiting for lease")
	}

	release()
	svc.Wake()
	waitFor(t, 2*time.Second, "watchers after lease acquired", func() bool {
		spec, ok := testTriggerSpec(svc, "backup:repo-1:0")
		return ok && spec.root == root
	})
	if _, err := svc.Stop("quit"); err != nil {
		t.Fatal(err)
	}
}

func TestServiceStopStopsEveryWatcher(t *testing.T) {
	svc, st, _, _ := newServiceForTest(t, func(context.Context, store.SyncJob, store.Repository, []string) (BackupResult, error) {
		return BackupResult{SnapshotID: "snap"}, nil
	}, true)
	addRepository(t, st, "repo-1")
	root := t.TempDir()
	raw, _ := json.Marshal(map[string]any{
		"mode": "backup", "trigger": "onFileChange",
		"syncSources": []string{root}, "debounceSeconds": 10,
	})
	setPolicy(t, st, "repo-1", string(raw))
	saveTriggerPair(t, st, store.SyncPair{
		ID: "pair-1", RepositoryID: "repo-1", Name: "p1", Mode: "copy",
		Enabled: true, ScheduleType: "onChange", Status: "idle",
		Sources: json.RawMessage(`[{"kind":"local","path":"` + filepath.ToSlash(root) +
			`","localPath":"` + filepath.ToSlash(root) + `"}]`),
		DebounceSeconds: 5,
		UpdatedAt:       time.Now().UnixMilli(),
	})
	if _, err := svc.Start(StartRequest{}); err != nil {
		t.Fatal(err)
	}
	waitFor(t, 2*time.Second, "watchers started", func() bool {
		keys := testWatcherKeys(svc)
		return hasKey(keys, "backup:repo-1:0") && hasKey(keys, "pair:pair-1")
	})
	svc.mu.Lock()
	w := svc.watcher
	svc.mu.Unlock()
	if w == nil {
		t.Fatal("watcher not created")
	}
	if _, err := svc.Stop("quit"); err != nil {
		t.Fatal(err)
	}
	if keys := w.Keys(); len(keys) != 0 {
		t.Fatalf("watcher keys after Stop = %v, want none", keys)
	}
	if err := w.Set("after-stop", root, time.Second); err == nil {
		t.Fatal("watcher still accepts keys after Stop")
	}
	svc.mu.Lock()
	defer svc.mu.Unlock()
	if svc.watcher != nil || svc.triggers != nil {
		t.Fatal("service kept watcher references after Stop")
	}
}

func TestServiceFileChangeQueuesAndRunsBackup(t *testing.T) {
	root := t.TempDir()
	started := make(chan string, 4)
	var ownerKind string
	var svc *Service
	svc, st, _, _ := newServiceForTest(t, func(_ context.Context, job store.SyncJob, _ store.Repository, _ []string) (BackupResult, error) {
		if owner := svc.slot.Owner(); owner != nil {
			ownerKind = owner.Kind
		}
		started <- job.ID
		return BackupResult{SnapshotID: "snap"}, nil
	}, true)
	addRepository(t, st, "repo-1")
	raw, _ := json.Marshal(map[string]any{
		"mode": "backup", "trigger": "onFileChange",
		"syncSources": []string{root}, "debounceSeconds": 2,
	})
	setPolicy(t, st, "repo-1", string(raw))
	if _, err := svc.Start(StartRequest{}); err != nil {
		t.Fatal(err)
	}
	// The first backup covers what changed while Syncter was closed.
	select {
	case <-started:
	case <-time.After(5 * time.Second):
		t.Fatal("no backup at the start")
	}
	waitFor(t, 2*time.Second, "the first backup done", func() bool { return jobStatus(t, st) == "done" })
	if err := os.WriteFile(filepath.Join(root, "doc.txt"), []byte("x"), 0o644); err != nil {
		t.Fatal(err)
	}
	select {
	case <-started:
	case <-time.After(5 * time.Second):
		t.Fatal("file change did not run a backup")
	}
	var job store.SyncJob
	waitFor(t, 2*time.Second, "on-file-change job done", func() bool {
		jobs, err := st.SyncJobs(10)
		if err != nil || len(jobs) != 2 {
			return false
		}
		job, _, err = st.LastSyncJob("repo-1")
		return err == nil && job.Status == "done"
	})
	if job.TriggerType != "onFileChange" || job.SyncMode != "backup" {
		t.Fatalf("job = %+v, want onFileChange backup", job)
	}
	if ownerKind != "scheduled" {
		t.Fatalf("backup slot owner kind = %q, want scheduled", ownerKind)
	}
	if _, err := svc.Stop("quit"); err != nil {
		t.Fatal(err)
	}
}

func TestExcludedServiceWatchPathDoesNotQueueBackup(t *testing.T) {
	root := t.TempDir()
	svc, st, _, _ := newServiceForTest(t, func(context.Context, store.SyncJob, store.Repository, []string) (BackupResult, error) {
		return BackupResult{SnapshotID: "snap"}, nil
	}, true)
	if err := st.UpsertRepository(store.Repository{
		ID: "repo-1", Name: "repo-1", Path: "/tmp/repo-1", Type: "local",
		ExcludeJSON: json.RawMessage(`{"entries":[{"kind":"pattern","value":"*.tmp"}],"follow_gitignore":null,"follow_stignore":null}`),
	}); err != nil {
		t.Fatal(err)
	}
	raw, _ := json.Marshal(map[string]any{
		"mode": "backup", "trigger": "onFileChange",
		"syncSources": []string{root}, "debounceSeconds": 2,
	})
	setPolicy(t, st, "repo-1", string(raw))
	if _, err := svc.Start(StartRequest{}); err != nil {
		t.Fatal(err)
	}
	waitFor(t, 2*time.Second, "backup watcher started", func() bool {
		_, ok := testTriggerSpec(svc, "backup:repo-1:0")
		return ok
	})
	waitFor(t, 2*time.Second, "the backup at the start", func() bool { return jobStatus(t, st) == "done" })
	svc.mu.Lock()
	trig := svc.triggers
	svc.mu.Unlock()
	if trig == nil {
		t.Fatal("triggers not created")
	}
	trig.OnChange("backup:repo-1:0", []watch.Change{{Path: filepath.Join(root, "draft.tmp")}})
	svc.Wake()
	time.Sleep(300 * time.Millisecond)
	if jobs, err := st.SyncJobs(10); err != nil {
		t.Fatal(err)
	} else if len(jobs) != 1 {
		t.Fatalf("excluded path queued jobs: %+v", jobs)
	}
	if _, err := svc.Stop("quit"); err != nil {
		t.Fatal(err)
	}
}

func TestServiceReportsWatchSetupFailure(t *testing.T) {
	svc, st, _, _ := newServiceForTest(t, func(context.Context, store.SyncJob, store.Repository, []string) (BackupResult, error) {
		return BackupResult{SnapshotID: "snap"}, nil
	}, true)
	addRepository(t, st, "repo-1")
	missing := filepath.Join(t.TempDir(), "missing")
	raw, _ := json.Marshal(map[string]any{
		"mode": "backup", "trigger": "onFileChange",
		"syncSources": []string{missing}, "debounceSeconds": 10,
	})
	setPolicy(t, st, "repo-1", string(raw))
	if _, err := svc.Start(StartRequest{}); err != nil {
		t.Fatal(err)
	}
	waitFor(t, 2*time.Second, "watch failure reported in lastError", func() bool {
		state := svc.State()
		return strings.Contains(state.LastError, "watch backup:repo-1:0")
	})
	if keys := testWatcherKeys(svc); len(keys) != 0 {
		t.Fatalf("watcher keys = %v, want none for missing folder", keys)
	}
	if _, err := svc.Stop("quit"); err != nil {
		t.Fatal(err)
	}
}

func TestServiceWatchersLeaveNoGoroutines(t *testing.T) {
	root := t.TempDir()
	svc, st, _, _ := newServiceForTest(t, func(context.Context, store.SyncJob, store.Repository, []string) (BackupResult, error) {
		return BackupResult{SnapshotID: "snap"}, nil
	}, true)
	addRepository(t, st, "repo-1")
	raw, _ := json.Marshal(map[string]any{
		"mode": "backup", "trigger": "onFileChange",
		"syncSources": []string{root}, "debounceSeconds": 10,
	})
	setPolicy(t, st, "repo-1", string(raw))
	cycle := func() {
		if _, err := svc.Start(StartRequest{}); err != nil {
			t.Fatalf("Start: %v", err)
		}
		waitFor(t, 2*time.Second, "watcher started", func() bool {
			return hasKey(testWatcherKeys(svc), "backup:repo-1:0")
		})
		if _, err := svc.Stop("quit"); err != nil {
			t.Fatalf("Stop: %v", err)
		}
	}
	cycle() // warm up one lifecycle
	baseline := runtime.NumGoroutine()
	for i := 0; i < 4; i++ {
		cycle()
	}
	deadline := time.Now().Add(2 * time.Second)
	for runtime.NumGoroutine() > baseline+2 && time.Now().Before(deadline) {
		time.Sleep(20 * time.Millisecond)
	}
	if after := runtime.NumGoroutine(); after > baseline+2 {
		t.Fatalf("goroutines after 4 start/stop cycles = %d, baseline %d (leak)", after, baseline)
	}
}

func TestWakeSafeBeforeStartAfterStopAndConcurrent(t *testing.T) {
	svc, _, _, _ := newServiceForTest(t, func(context.Context, store.SyncJob, store.Repository, []string) (BackupResult, error) {
		return BackupResult{SnapshotID: "snap"}, nil
	}, true)
	// Before Start: no-op, does not block or start the service.
	done := make(chan struct{})
	go func() {
		svc.Wake()
		close(done)
	}()
	select {
	case <-done:
	case <-time.After(time.Second):
		t.Fatal("Wake before Start blocked")
	}
	if svc.State().Running {
		t.Fatal("Wake before Start started the service")
	}

	if _, err := svc.Start(StartRequest{}); err != nil {
		t.Fatal(err)
	}
	var wg sync.WaitGroup
	for i := 0; i < 50; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			svc.Wake()
		}()
	}
	waitCh := make(chan struct{})
	go func() {
		wg.Wait()
		close(waitCh)
	}()
	select {
	case <-waitCh:
	case <-time.After(2 * time.Second):
		t.Fatal("concurrent Wake calls blocked")
	}
	if _, err := svc.Stop("quit"); err != nil {
		t.Fatal(err)
	}
	// After Stop: no-op, does not restart the service.
	svc.Wake()
	if svc.State().Running {
		t.Fatal("Wake after Stop restarted the service")
	}
}
