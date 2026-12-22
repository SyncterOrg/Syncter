package scheduler

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"path/filepath"
	"runtime"
	"slices"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/constraints"
	"github.com/SyncterOrg/Syncter/go/internal/store"
)

const duePolicy = `{"mode":"backup","trigger":"scheduled","cronExpression":"@hourly","syncSources":["/data"]}`

func newQueueStore(t *testing.T) (*store.Store, string) {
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
	return st, path
}

func addRepository(t *testing.T, st *store.Store, id string) {
	t.Helper()
	if err := st.UpsertRepository(store.Repository{
		ID: id, Name: id, Path: "/tmp/" + id, Type: "local",
	}); err != nil {
		t.Fatalf("UpsertRepository(%s): %v", id, err)
	}
}

func setPolicy(t *testing.T, st *store.Store, id, raw string) {
	t.Helper()
	if err := st.SetPreference("sync_policy::"+id, raw); err != nil {
		t.Fatalf("SetPreference(sync_policy::%s): %v", id, err)
	}
}

// openRaw opens a second connection to the same database for the raw SQL the
// store API does not expose (seeding and backdating rows).
func openRaw(t *testing.T, path string) *sql.DB {
	t.Helper()
	db, err := sql.Open("sqlite3", "file:"+path+"?_busy_timeout=5000")
	if err != nil {
		t.Fatalf("sql.Open: %v", err)
	}
	db.SetMaxOpenConns(1)
	t.Cleanup(func() { db.Close() })
	return db
}

func seedSnapshotCache(t *testing.T, db *sql.DB, repoID string) {
	t.Helper()
	if _, err := db.Exec(
		`INSERT INTO repository_snapshot_store
			(repository_id, snapshot_ids_fingerprint, summaries_json,
			 stats_json, last_fetched_at, last_validated_at)
		 VALUES (?, 'fp', '[]', '{}', 1, 1)`, repoID); err != nil {
		t.Fatalf("seed snapshot cache: %v", err)
	}
}

func snapshotCacheRows(t *testing.T, db *sql.DB, repoID string) int {
	t.Helper()
	var n int
	if err := db.QueryRow(
		`SELECT COUNT(*) FROM repository_snapshot_store WHERE repository_id = ?`,
		repoID).Scan(&n); err != nil {
		t.Fatalf("count snapshot cache rows: %v", err)
	}
	return n
}

func onlyJob(t *testing.T, st *store.Store) store.SyncJob {
	t.Helper()
	jobs, err := st.SyncJobs(10)
	if err != nil {
		t.Fatalf("SyncJobs: %v", err)
	}
	if len(jobs) != 1 {
		t.Fatalf("len(SyncJobs) = %d, want 1", len(jobs))
	}
	return jobs[0]
}

func latestActivity(t *testing.T, st *store.Store) map[string]any {
	t.Helper()
	raw, err := st.Preference("activity_ledger_v1")
	if err != nil {
		t.Fatalf("Preference(activity_ledger_v1): %v", err)
	}
	var entries []map[string]any
	if err := json.Unmarshal([]byte(raw), &entries); err != nil {
		t.Fatalf("parse activity ledger: %v", err)
	}
	if len(entries) == 0 {
		t.Fatal("activity ledger is empty")
	}
	return entries[0]
}

func TestEvaluateRunsDueScheduledBackup(t *testing.T) {
	st, path := newQueueStore(t)
	addRepository(t, st, "repo-1")
	setPolicy(t, st, "repo-1", duePolicy)

	db := openRaw(t, path)
	seedSnapshotCache(t, db, "repo-1")

	var gotRepo string
	var gotSources []string
	q := &Queue{
		Store: st,
		Backup: func(_ context.Context, repo store.Repository, sources []string) (BackupResult, error) {
			gotRepo = repo.ID
			gotSources = sources
			return BackupResult{SnapshotID: "snap-1", FilesNew: 2, FilesChanged: 3, DataAdded: 100}, nil
		},
	}
	if err := q.Evaluate(context.Background()); err != nil {
		t.Fatalf("Evaluate: %v", err)
	}

	if gotRepo != "repo-1" {
		t.Errorf("backup repository = %q, want repo-1", gotRepo)
	}
	if !slices.Equal(gotSources, []string{"/data"}) {
		t.Errorf("backup sources = %v, want [/data]", gotSources)
	}

	job := onlyJob(t, st)
	if job.Status != "done" || job.SyncMode != "backup" ||
		job.TriggerType != "scheduled" || job.FilesChanged != 5 ||
		job.BytesTransferred != 100 || job.SnapshotID != "snap-1" {
		t.Errorf("job = %+v, want done scheduled backup with stats", job)
	}

	entry := latestActivity(t, st)
	if entry["title"] != "Backup completed" || entry["status"] != "success" ||
		entry["kind"] != "backup" || entry["detail"] != "New version saved." ||
		entry["repositoryId"] != "repo-1" {
		t.Errorf("activity = %v, want Backup completed for repo-1", entry)
	}

	if n := snapshotCacheRows(t, db, "repo-1"); n != 0 {
		t.Errorf("snapshot cache rows = %d, want 0 after a new version", n)
	}
}

func TestEvaluateRespectsScheduleInterval(t *testing.T) {
	cases := []struct {
		name       string
		lastJobAge time.Duration
		wantRuns   int
		wantJobs   int
	}{
		{"job 10 minutes old under @hourly", 10 * time.Minute, 0, 1},
		{"job 2 hours old under @hourly", 2 * time.Hour, 1, 2},
		{"job in the future after the clock was turned back", -48 * time.Hour, 1, 2},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			st, path := newQueueStore(t)
			addRepository(t, st, "repo-1")
			setPolicy(t, st, "repo-1", duePolicy)

			lastID, err := st.InsertSyncJob("repo-1", "backup", "scheduled")
			if err != nil {
				t.Fatalf("InsertSyncJob: %v", err)
			}
			if err := st.MarkSyncJobDone(lastID, 1, 0, "snap-old"); err != nil {
				t.Fatalf("MarkSyncJobDone: %v", err)
			}
			db := openRaw(t, path)
			if _, err := db.Exec(
				`UPDATE sync_jobs SET created_at = ? WHERE id = ?`,
				time.Now().Add(-c.lastJobAge).UnixMilli(), lastID); err != nil {
				t.Fatalf("backdate last job: %v", err)
			}

			runs := 0
			q := &Queue{
				Store: st,
				Backup: func(context.Context, store.Repository, []string) (BackupResult, error) {
					runs++
					return BackupResult{SnapshotID: "snap-new"}, nil
				},
			}
			if err := q.Evaluate(context.Background()); err != nil {
				t.Fatalf("Evaluate: %v", err)
			}
			if runs != c.wantRuns {
				t.Errorf("backup runs = %d, want %d", runs, c.wantRuns)
			}
			jobs, err := st.SyncJobs(10)
			if err != nil {
				t.Fatalf("SyncJobs: %v", err)
			}
			if len(jobs) != c.wantJobs {
				t.Errorf("jobs = %d, want %d", len(jobs), c.wantJobs)
			}
			if last, _, _ := st.LastSyncJob("repo-1"); c.wantRuns == 1 && last.ID == lastID {
				t.Error("due policy did not enqueue a fresh job")
			}
		})
	}
}

// TestEvaluateSkipsBlockedPolicy covers the charging-only gate: a due
// scheduled backup waits on a low battery and runs once on AC.
func TestEvaluateSkipsBlockedPolicy(t *testing.T) {
	st, _ := newQueueStore(t)
	addRepository(t, st, "repo-1")
	setPolicy(t, st, "repo-1",
		`{"mode":"backup","trigger":"scheduled","cronExpression":"@hourly","syncSources":["/data"],"chargingOnly":true}`)

	runs := 0
	q := &Queue{
		Store: st,
		Backup: func(context.Context, store.Repository, []string) (BackupResult, error) {
			runs++
			return BackupResult{SnapshotID: "snap-1"}, nil
		},
	}

	original := constraints.ReadPower
	t.Cleanup(func() { constraints.ReadPower = original })

	constraints.ReadPower = func() (constraints.Power, error) {
		return constraints.Power{HasBattery: true, Percent: 15}, nil
	}
	if err := q.Evaluate(context.Background()); err != nil {
		t.Fatalf("Evaluate on battery: %v", err)
	}
	if runs != 0 {
		t.Errorf("backup runs on battery = %d, want 0", runs)
	}
	jobs, err := st.SyncJobs(10)
	if err != nil {
		t.Fatalf("SyncJobs: %v", err)
	}
	if len(jobs) != 0 {
		t.Errorf("jobs queued on battery = %d, want 0", len(jobs))
	}

	constraints.ReadPower = func() (constraints.Power, error) {
		return constraints.Power{HasBattery: true, OnAC: true, Percent: 15}, nil
	}
	if err := q.Evaluate(context.Background()); err != nil {
		t.Fatalf("Evaluate on AC: %v", err)
	}
	if runs != 1 {
		t.Errorf("backup runs on AC = %d, want 1", runs)
	}
}

func TestEvaluateSkipsPoliciesThatAreNotDueBackups(t *testing.T) {
	st, _ := newQueueStore(t)
	for _, id := range []string{
		"repo-manual", "repo-oneway", "repo-blank",
		"repo-badjson", "repo-badshape",
	} {
		addRepository(t, st, id)
	}
	setPolicy(t, st, "repo-manual",
		`{"mode":"backup","trigger":"manual","cronExpression":"@hourly","syncSources":["/data"]}`)
	setPolicy(t, st, "repo-oneway",
		`{"mode":"oneWay","trigger":"scheduled","cronExpression":"@hourly","syncSources":["/data"]}`)
	setPolicy(t, st, "repo-blank",
		`{"mode":"backup","trigger":"scheduled","cronExpression":"@hourly","syncSources":["  "]}`)
	setPolicy(t, st, "repo-badjson", `{not json`)
	setPolicy(t, st, "repo-badshape",
		`{"trigger":"scheduled","syncSources":"nope"}`)
	// A schedule for a location that no longer exists.
	setPolicy(t, st, "ghost", duePolicy)

	runs := 0
	q := &Queue{
		Store: st,
		Backup: func(context.Context, store.Repository, []string) (BackupResult, error) {
			runs++
			return BackupResult{}, nil
		},
	}
	if err := q.Evaluate(context.Background()); err != nil {
		t.Fatalf("Evaluate: %v", err)
	}
	if runs != 0 {
		t.Errorf("backup runs = %d, want 0", runs)
	}
	jobs, err := st.SyncJobs(10)
	if err != nil {
		t.Fatalf("SyncJobs: %v", err)
	}
	if len(jobs) != 0 {
		t.Errorf("jobs queued = %d, want 0", len(jobs))
	}
}

func TestBackupFailuresRetryUntilDead(t *testing.T) {
	st, _ := newQueueStore(t)
	addRepository(t, st, "repo-1")
	setPolicy(t, st, "repo-1", duePolicy)

	base := time.Now()
	current := base
	runs := 0
	q := &Queue{
		Store: st,
		Now:   func() time.Time { return current },
		Backup: func(context.Context, store.Repository, []string) (BackupResult, error) {
			runs++
			return BackupResult{}, errors.New("engine exploded")
		},
	}
	ctx := context.Background()

	if err := q.Evaluate(ctx); err != nil {
		t.Fatalf("Evaluate: %v", err)
	}
	if runs != 1 {
		t.Fatalf("backup runs after Evaluate = %d, want 1", runs)
	}
	job := onlyJob(t, st)
	if job.Status != "queued" || job.RetryCount != 1 ||
		job.ErrorMessage != "engine exploded" {
		t.Errorf("job = %+v, want queued retry 1 with the error", job)
	}
	if entry := latestActivity(t, st); entry["title"] != "Backup failed" ||
		entry["status"] != "error" || entry["detail"] != "engine exploded" {
		t.Errorf("activity = %v, want Backup failed", entry)
	}

	// Past the 1-minute backoff of the first failure.
	current = base.Add(2 * time.Minute)
	if err := q.RunQueued(ctx); err != nil {
		t.Fatalf("RunQueued #2: %v", err)
	}
	if runs != 2 {
		t.Fatalf("backup runs after retry = %d, want 2", runs)
	}
	job = onlyJob(t, st)
	if job.Status != "queued" || job.RetryCount != 2 {
		t.Errorf("job = %+v, want queued retry 2", job)
	}

	// Past the 2-minute backoff of the second failure: retries are exhausted.
	current = base.Add(4 * time.Minute)
	if err := q.RunQueued(ctx); err != nil {
		t.Fatalf("RunQueued #3: %v", err)
	}
	if runs != 3 {
		t.Fatalf("backup runs after second retry = %d, want 3", runs)
	}
	job = onlyJob(t, st)
	if job.Status != "dead" || job.RetryCount != 3 {
		t.Errorf("job = %+v, want dead retry 3", job)
	}
}

func TestSkippedBackupKeepsSnapshotCache(t *testing.T) {
	st, path := newQueueStore(t)
	addRepository(t, st, "repo-1")
	setPolicy(t, st, "repo-1", duePolicy)

	db := openRaw(t, path)
	seedSnapshotCache(t, db, "repo-1")

	q := &Queue{
		Store: st,
		Backup: func(context.Context, store.Repository, []string) (BackupResult, error) {
			return BackupResult{Skipped: true}, nil
		},
	}
	if err := q.Evaluate(context.Background()); err != nil {
		t.Fatalf("Evaluate: %v", err)
	}

	job := onlyJob(t, st)
	if job.Status != "done" || job.SnapshotID != "" || job.FilesChanged != 0 {
		t.Errorf("job = %+v, want done with no snapshot", job)
	}
	entry := latestActivity(t, st)
	if entry["title"] != "Backup skipped" || entry["status"] != "info" ||
		entry["detail"] != "No changes detected. Version creation was skipped." {
		t.Errorf("activity = %v, want Backup skipped", entry)
	}
	if n := snapshotCacheRows(t, db, "repo-1"); n != 1 {
		t.Errorf("snapshot cache rows = %d, want 1 kept after a skip", n)
	}
}

func TestNonBackupJobDiesWithoutRunning(t *testing.T) {
	st, _ := newQueueStore(t)
	id, err := st.InsertSyncJob("repo-1", "oneWay", "manual")
	if err != nil {
		t.Fatalf("InsertSyncJob: %v", err)
	}

	q := &Queue{
		Store: st,
		Backup: func(context.Context, store.Repository, []string) (BackupResult, error) {
			t.Error("Backup called for a oneWay job")
			return BackupResult{}, nil
		},
	}
	if err := q.RunQueued(context.Background()); err != nil {
		t.Fatalf("RunQueued: %v", err)
	}

	jobs, err := st.SyncJobs(10)
	if err != nil {
		t.Fatalf("SyncJobs: %v", err)
	}
	if len(jobs) != 1 {
		t.Fatalf("jobs = %d, want 1", len(jobs))
	}
	job := jobs[0]
	if job.ID != id || job.Status != "dead" || job.RetryCount != 1 ||
		job.ErrorMessage != "Only scheduled backups run outside the Syncter app." {
		t.Errorf("job = %+v, want dead with the outside-the-app message", job)
	}
}

func TestScheduleInterval(t *testing.T) {
	cases := []struct {
		cron string
		want time.Duration
	}{
		{"@hourly", time.Hour},
		{" @hourly ", time.Hour},
		{"@daily", 24 * time.Hour},
		{"@weekly", 7 * 24 * time.Hour},
		{"*/5 * * * *", 24 * time.Hour},
		{"", 24 * time.Hour},
		{"@hourlyly", 24 * time.Hour},
	}
	for _, c := range cases {
		if got := ScheduleInterval(c.cron); got != c.want {
			t.Errorf("ScheduleInterval(%q) = %v, want %v", c.cron, got, c.want)
		}
	}
}

func TestExcludeBackupLocation(t *testing.T) {
	cases := []struct {
		name string
		repo store.Repository
		want []string
	}{
		{"local folder", store.Repository{Type: "local", Path: "/tmp/backup/"},
			[]string{"/tmp/backup"}},
		{"local folder without trailing slash",
			store.Repository{Type: "local", Path: "/tmp/backup"},
			[]string{"/tmp/backup"}},
		{"local folder blank", store.Repository{Type: "local", Path: "  "},
			[]string{}},
		{"rclone repository", store.Repository{Type: "s3", Path: "bucket/x"},
			[]string{}},
		{"missing type", store.Repository{Type: "", Path: "/tmp/backup"},
			[]string{}},
	}
	for _, c := range cases {
		got := excludeBackupLocation(c.repo)
		if !slices.Equal(got, c.want) {
			t.Errorf("%s: excludeBackupLocation = %v, want %v", c.name, got, c.want)
		}
	}
	// A Windows path is stored in slash form too.
	if runtime.GOOS == "windows" {
		got := excludeBackupLocation(store.Repository{Type: "local", Path: `C:\Data\Backups\`})
		if !slices.Equal(got, []string{"C:/Data/Backups"}) {
			t.Errorf("windows-style local folder: excludeBackupLocation = %v, want [C:/Data/Backups]", got)
		}
	}
}
