package store

import (
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"reflect"
	"regexp"
	"strings"
	"sync"
	"testing"
	"time"
)

// newTestDB builds a current-schema database in a temp dir and returns its path.
func newTestDB(t *testing.T) string {
	t.Helper()
	path := filepath.Join(t.TempDir(), "syncter.sqlite")

	db, err := sql.Open("sqlite3", path)
	if err != nil {
		t.Fatalf("open: %v", err)
	}
	schema, err := os.ReadFile(filepath.Join("testdata", "schema.sql"))
	if err != nil {
		db.Close()
		t.Fatalf("read schema: %v", err)
	}
	for _, stmt := range strings.Split(string(schema), ";") {
		stmt = strings.TrimSpace(stmt)
		if stmt == "" {
			continue
		}
		if _, err := db.Exec(stmt); err != nil {
			db.Close()
			t.Fatalf("exec schema statement %q: %v", stmt, err)
		}
	}
	if _, err := db.Exec(fmt.Sprintf(`PRAGMA user_version = %d`, SupportedSchemaVersion)); err != nil {
		db.Close()
		t.Fatalf("set user_version: %v", err)
	}
	if err := db.Close(); err != nil {
		t.Fatalf("close: %v", err)
	}
	return path
}

func mustOpen(t *testing.T, path string) *Store {
	t.Helper()
	s, err := Open(path)
	if err != nil {
		t.Fatalf("Open(%q): %v", path, err)
	}
	t.Cleanup(func() { s.Close() })
	return s
}

func TestOpenMissingFile(t *testing.T) {
	path := filepath.Join(t.TempDir(), "syncter.sqlite")

	_, err := Open(path)
	if err == nil {
		t.Fatal("Open on missing file succeeded, want error")
	}
	if want := "Syncter database not found at " + path; !strings.Contains(err.Error(), want) {
		t.Fatalf("error = %q, want it to contain %q", err, want)
	}
	if _, statErr := os.Stat(path); !os.IsNotExist(statErr) {
		t.Fatalf("Open created the file (stat err = %v)", statErr)
	}
}

func TestRepositoryRoundTrip(t *testing.T) {
	s := mustOpen(t, newTestDB(t))

	in := Repository{
		ID: "repo-1", Name: "Backup", Path: "/srv/backup",
		Type: "restic", RemoteName: "b2", DefaultCompression: "max",
		ExcludeJSON: json.RawMessage(`{"entries":[{"kind":"pattern","value":"*.tmp"}],"follow_gitignore":true,"follow_stignore":null}`),
	}
	if err := s.UpsertRepository(in); err != nil {
		t.Fatalf("UpsertRepository: %v", err)
	}

	byID, err := s.Repository("repo-1")
	if err != nil {
		t.Fatalf("Repository by id: %v", err)
	}
	if !reflect.DeepEqual(byID, in) {
		t.Errorf("by id = %+v, want %+v", byID, in)
	}
	if byID.RcloneConfig != "" || byID.ConnectionID != "" {
		t.Errorf("NULL columns = %q/%q, want empty strings", byID.RcloneConfig, byID.ConnectionID)
	}

	byName, err := s.Repository("bAcKuP")
	if err != nil {
		t.Fatalf("Repository by cased name: %v", err)
	}
	if !reflect.DeepEqual(byName, byID) {
		t.Errorf("by name = %+v, want %+v", byName, byID)
	}

	list, err := s.Repositories()
	if err != nil {
		t.Fatalf("Repositories: %v", err)
	}
	if len(list) != 1 {
		t.Fatalf("len(Repositories()) = %d, want 1", len(list))
	}

	in.Name = "Backup Renamed"
	if err := s.UpsertRepository(in); err != nil {
		t.Fatalf("UpsertRepository update: %v", err)
	}
	updated, err := s.Repository("repo-1")
	if err != nil {
		t.Fatalf("Repository after update: %v", err)
	}
	if updated.Name != "Backup Renamed" {
		t.Errorf("Name = %q, want %q", updated.Name, "Backup Renamed")
	}
	if updated.Path != in.Path || updated.Type != in.Type {
		t.Errorf("other columns lost: %+v", updated)
	}
	if _, err := s.Repository("Backup"); !errors.Is(err, ErrNotFound) {
		t.Errorf("old name err = %v, want ErrNotFound", err)
	}

	if err := s.DeleteRepository("repo-1"); err != nil {
		t.Fatalf("DeleteRepository: %v", err)
	}
	if err := s.DeleteRepository("repo-1"); !errors.Is(err, ErrNotFound) {
		t.Errorf("second delete err = %v, want ErrNotFound", err)
	}
}

func TestRepositoryAmbiguousName(t *testing.T) {
	s := mustOpen(t, newTestDB(t))

	for _, r := range []Repository{
		{ID: "id-a", Name: "Same", Path: "/a"},
		{ID: "id-b", Name: "Same", Path: "/b"},
	} {
		if err := s.UpsertRepository(r); err != nil {
			t.Fatalf("UpsertRepository(%q): %v", r.ID, err)
		}
	}

	_, err := s.Repository("same")
	if err == nil {
		t.Fatal("Repository(ambiguous name) succeeded, want error")
	}
	if !strings.Contains(err.Error(), "ambiguous") {
		t.Errorf("error = %q, want it to contain %q", err, "ambiguous")
	}
	if errors.Is(err, ErrNotFound) {
		t.Errorf("error = %v, must not wrap ErrNotFound", err)
	}
	// Exact id still resolves despite the name clash.
	if got, err := s.Repository("id-a"); err != nil || got.Path != "/a" {
		t.Errorf("Repository(id-a) = %+v, %v", got, err)
	}
}

func TestPreferences(t *testing.T) {
	s := mustOpen(t, newTestDB(t))

	if err := s.SetPreference("theme", "dark"); err != nil {
		t.Fatalf("SetPreference: %v", err)
	}
	if err := s.SetPreference("lang", "en"); err != nil {
		t.Fatalf("SetPreference: %v", err)
	}
	if got, err := s.Preference("theme"); err != nil || got != "dark" {
		t.Errorf("Preference(theme) = %q, %v, want dark", got, err)
	}
	if _, err := s.Preference("missing"); !errors.Is(err, ErrNotFound) {
		t.Errorf("Preference(missing) err = %v, want ErrNotFound", err)
	}
	all, err := s.Preferences()
	if err != nil {
		t.Fatalf("Preferences: %v", err)
	}
	if len(all) != 2 || all["theme"] != "dark" || all["lang"] != "en" {
		t.Errorf("Preferences() = %v, want 2 entries", all)
	}

	// Upsert overwrites.
	if err := s.SetPreference("theme", "light"); err != nil {
		t.Fatalf("SetPreference overwrite: %v", err)
	}
	if got, _ := s.Preference("theme"); got != "light" {
		t.Errorf("Preference(theme) = %q, want light", got)
	}

	if err := s.DeletePreference("theme"); err != nil {
		t.Fatalf("DeletePreference: %v", err)
	}
	if err := s.DeletePreference("theme"); err != nil {
		t.Errorf("DeletePreference of missing key = %v, want nil", err)
	}
	if _, err := s.Preference("theme"); !errors.Is(err, ErrNotFound) {
		t.Errorf("Preference after delete err = %v, want ErrNotFound", err)
	}
}

func TestSyncPairs(t *testing.T) {
	path := newTestDB(t)

	raw, err := sql.Open("sqlite3", path)
	if err != nil {
		t.Fatalf("raw open: %v", err)
	}
	// Only NOT NULL columns without defaults.
	if _, err := raw.Exec(
		`INSERT INTO sync_pairs (id, repository_id, name, created_at, updated_at)
		 VALUES (?, ?, ?, ?, ?)`,
		"pair-1", "repo-1", "Nightly", int64(1000), int64(1000)); err != nil {
		raw.Close()
		t.Fatalf("raw insert: %v", err)
	}
	if err := raw.Close(); err != nil {
		t.Fatalf("raw close: %v", err)
	}

	s := mustOpen(t, path)

	pairs, err := s.SyncPairs()
	if err != nil {
		t.Fatalf("SyncPairs: %v", err)
	}
	if len(pairs) != 1 {
		t.Fatalf("len(SyncPairs()) = %d, want 1", len(pairs))
	}
	p := pairs[0]
	if p.ID != "pair-1" || p.Name != "Nightly" || p.RepositoryID != "repo-1" {
		t.Errorf("row = %+v", p)
	}
	if !p.Enabled {
		t.Error("Enabled = false, want default true")
	}
	if string(p.Sources) != "[]" || string(p.Destinations) != "[]" {
		t.Errorf("Sources/Destinations = %s/%s, want []/[]", p.Sources, p.Destinations)
	}
	if p.UpdatedAt != 1000 {
		t.Errorf("UpdatedAt = %d, want 1000", p.UpdatedAt)
	}

	byName, err := s.SyncPair("nightly")
	if err != nil {
		t.Fatalf("SyncPair by name: %v", err)
	}
	if byName.ID != "pair-1" {
		t.Errorf("SyncPair(nightly).ID = %q, want pair-1", byName.ID)
	}

	if err := s.SetSyncPairEnabled("pair-1", false); err != nil {
		t.Fatalf("SetSyncPairEnabled: %v", err)
	}
	after, err := s.SyncPair("pair-1")
	if err != nil {
		t.Fatalf("SyncPair after enable flip: %v", err)
	}
	if after.Enabled {
		t.Error("Enabled = true, want false")
	}
	if after.UpdatedAt <= 1000 {
		t.Errorf("UpdatedAt = %d, want > 1000", after.UpdatedAt)
	}

	if err := s.SetSyncPairEnabled("no-such-pair", true); !errors.Is(err, ErrNotFound) {
		t.Errorf("SetSyncPairEnabled(missing) err = %v, want ErrNotFound", err)
	}
}

func TestSyncRunsLimit(t *testing.T) {
	path := newTestDB(t)

	raw, err := sql.Open("sqlite3", path)
	if err != nil {
		t.Fatalf("raw open: %v", err)
	}
	for _, run := range []struct {
		id        string
		startedAt int64
	}{
		{"run-old", 1000},
		{"run-new", 2000},
	} {
		if _, err := raw.Exec(
			`INSERT INTO sync_runs (id, pair_id, started_at) VALUES (?, ?, ?)`,
			run.id, "pair-1", run.startedAt); err != nil {
			raw.Close()
			t.Fatalf("raw insert %q: %v", run.id, err)
		}
	}
	if err := raw.Close(); err != nil {
		t.Fatalf("raw close: %v", err)
	}

	s := mustOpen(t, path)

	newest, err := s.SyncRuns("pair-1", 1)
	if err != nil {
		t.Fatalf("SyncRuns: %v", err)
	}
	if len(newest) != 1 {
		t.Fatalf("len(SyncRuns(pair-1, 1)) = %d, want 1", len(newest))
	}
	if newest[0].ID != "run-new" {
		t.Errorf("newest ID = %q, want run-new", newest[0].ID)
	}
	if newest[0].StartedAt != 2000 {
		t.Errorf("StartedAt = %d, want 2000", newest[0].StartedAt)
	}

	all, err := s.SyncRuns("pair-1", 10)
	if err != nil {
		t.Fatalf("SyncRuns all: %v", err)
	}
	if len(all) != 2 {
		t.Fatalf("len(SyncRuns(pair-1, 10)) = %d, want 2", len(all))
	}
	if all[0].ID != "run-new" || all[1].ID != "run-old" {
		t.Errorf("order = %s, %s, want run-new, run-old", all[0].ID, all[1].ID)
	}
}

func TestSchemaVersionNewer(t *testing.T) {
	path := newTestDB(t)
	raw, err := sql.Open("sqlite3", path)
	if err != nil {
		t.Fatalf("raw open: %v", err)
	}
	if _, err := raw.Exec(fmt.Sprintf(`PRAGMA user_version = %d`, SupportedSchemaVersion+1)); err != nil {
		raw.Close()
		t.Fatalf("set user_version: %v", err)
	}
	if err := raw.Close(); err != nil {
		t.Fatalf("raw close: %v", err)
	}

	s, err := Open(path)
	if err != nil {
		t.Fatalf("Open: %v", err)
	}
	defer s.Close()
	if !s.ReadOnly {
		t.Fatal("ReadOnly = false, want true")
	}
	if _, err := s.Preferences(); err != nil {
		t.Errorf("read on newer schema: %v", err)
	}
	err = s.SetPreference("a", "b")
	if err == nil {
		t.Fatal("SetPreference succeeded on read-only store, want error")
	}
	if want := "database schema is newer than this CLI; update Syncter"; err.Error() != want {
		t.Errorf("err = %q, want %q", err, want)
	}
}

func TestSchemaVersionOlder(t *testing.T) {
	path := newTestDB(t)
	raw, err := sql.Open("sqlite3", path)
	if err != nil {
		t.Fatalf("raw open: %v", err)
	}
	if _, err := raw.Exec(`PRAGMA user_version = 11`); err != nil {
		raw.Close()
		t.Fatalf("set user_version: %v", err)
	}
	if err := raw.Close(); err != nil {
		t.Fatalf("raw close: %v", err)
	}

	_, err = Open(path)
	if err == nil {
		t.Fatal("Open succeeded on schema 10, want error")
	}
	want := fmt.Sprintf("Syncter database schema 11 is older than %d; open the Syncter app once to upgrade it", SupportedSchemaVersion)
	if !strings.Contains(err.Error(), want) {
		t.Errorf("err = %q, want it to contain %q", err, want)
	}
}

func TestConnectionOmitsSecrets(t *testing.T) {
	path := newTestDB(t)

	raw, err := sql.Open("sqlite3", path)
	if err != nil {
		t.Fatalf("raw open: %v", err)
	}
	if _, err := raw.Exec(
		`INSERT INTO connections
			(id, provider, display_name, rclone_config, refresh_token, token_expires_at, created_at, updated_at)
		 VALUES (?, ?, ?, ?, ?, ?, ?, ?)`,
		"conn-1", "google", "Google", `{"token":"SECRET"}`, "SECRET",
		int64(123), int64(1), int64(2)); err != nil {
		raw.Close()
		t.Fatalf("raw insert: %v", err)
	}
	if err := raw.Close(); err != nil {
		t.Fatalf("raw close: %v", err)
	}

	s := mustOpen(t, path)

	c, err := s.Connection("conn-1")
	if err != nil {
		t.Fatalf("Connection: %v", err)
	}
	if c.Provider != "google" || c.DisplayName != "Google" {
		t.Errorf("connection = %+v", c)
	}
	if c.TokenExpiresAt != 123 {
		t.Errorf("TokenExpiresAt = %d, want 123", c.TokenExpiresAt)
	}

	encoded, err := json.Marshal(c)
	if err != nil {
		t.Fatalf("json.Marshal: %v", err)
	}
	if strings.Contains(string(encoded), "SECRET") {
		t.Errorf("marshaled connection leaks a secret: %s", encoded)
	}

	list, err := s.Connections()
	if err != nil {
		t.Fatalf("Connections: %v", err)
	}
	if len(list) != 1 || list[0].ID != "conn-1" {
		t.Errorf("Connections() = %+v", list)
	}
	if _, err := s.Connection("nope"); !errors.Is(err, ErrNotFound) {
		t.Errorf("Connection(missing) err = %v, want ErrNotFound", err)
	}
}

// insertSyncPairRaw inserts the minimal sync_pairs row via raw SQL.
func insertSyncPairRaw(t *testing.T, path string) {
	t.Helper()
	raw, err := sql.Open("sqlite3", path)
	if err != nil {
		t.Fatalf("raw open: %v", err)
	}
	if _, err := raw.Exec(
		`INSERT INTO sync_pairs (id, repository_id, name, created_at, updated_at)
		 VALUES (?, ?, ?, ?, ?)`,
		"pair-1", "repo-1", "Nightly", int64(1000), int64(1000)); err != nil {
		raw.Close()
		t.Fatalf("raw insert: %v", err)
	}
	if err := raw.Close(); err != nil {
		t.Fatalf("raw close: %v", err)
	}
}

func TestUpdateSyncPairRunState(t *testing.T) {
	path := newTestDB(t)
	insertSyncPairRaw(t, path)
	s := mustOpen(t, path)

	if err := s.UpdateSyncPairRunState("pair-1", "running", "run-1", nil); err != nil {
		t.Fatalf("UpdateSyncPairRunState: %v", err)
	}
	p, err := s.SyncPair("pair-1")
	if err != nil {
		t.Fatalf("SyncPair: %v", err)
	}
	if p.Status != "running" || p.LastRunID != "run-1" {
		t.Errorf("state = status %q lastRunID %q, want running/run-1", p.Status, p.LastRunID)
	}
	if p.NeedsResync {
		t.Error("NeedsResync = true with nil arg, want false")
	}
	if p.UpdatedAt != 1000 {
		t.Errorf("UpdatedAt = %d, want 1000 (must not change)", p.UpdatedAt)
	}

	// Empty lastRunID keeps the old value; nil needsResync leaves it alone.
	if err := s.UpdateSyncPairRunState("pair-1", "running", "", nil); err != nil {
		t.Fatalf("UpdateSyncPairRunState (keep lastRunID): %v", err)
	}
	p, err = s.SyncPair("pair-1")
	if err != nil {
		t.Fatalf("SyncPair: %v", err)
	}
	if p.LastRunID != "run-1" {
		t.Errorf("LastRunID = %q, want run-1 kept", p.LastRunID)
	}
	if p.UpdatedAt != 1000 {
		t.Errorf("UpdatedAt = %d, want 1000 (must not change)", p.UpdatedAt)
	}

	yes := true
	if err := s.UpdateSyncPairRunState("pair-1", "idle", "run-2", &yes); err != nil {
		t.Fatalf("UpdateSyncPairRunState (needsResync): %v", err)
	}
	p, err = s.SyncPair("pair-1")
	if err != nil {
		t.Fatalf("SyncPair: %v", err)
	}
	if p.Status != "idle" || p.LastRunID != "run-2" || !p.NeedsResync {
		t.Errorf("state = status %q lastRunID %q needsResync %v, want idle/run-2/true",
			p.Status, p.LastRunID, p.NeedsResync)
	}
	if p.UpdatedAt != 1000 {
		t.Errorf("UpdatedAt = %d, want 1000 (must not change)", p.UpdatedAt)
	}

	if err := s.UpdateSyncPairRunState("missing", "idle", "", nil); !errors.Is(err, ErrNotFound) {
		t.Errorf("UpdateSyncPairRunState(missing) err = %v, want ErrNotFound", err)
	}
}

func TestSaveSyncRunRoundTrip(t *testing.T) {
	s := mustOpen(t, newTestDB(t))
	now := time.Now().UnixMilli()

	in := SyncRun{
		ID: "run-1", PairID: "pair-1", Mode: "copy", Status: "running",
		StartedAt: now, HeartbeatAt: now, Stats: []byte(`{"files":1}`),
	}
	if err := s.SaveSyncRun(in); err != nil {
		t.Fatalf("SaveSyncRun (insert): %v", err)
	}
	got, ok, err := s.LatestSyncRun("pair-1")
	if err != nil || !ok {
		t.Fatalf("LatestSyncRun = ok %v, err %v", ok, err)
	}
	if got.Status != "running" || got.StartedAt != now || got.HeartbeatAt != now {
		t.Errorf("run = %+v, want running/now heartbeat", got)
	}
	if got.TriggerType != "manual" {
		t.Errorf("TriggerType = %q, want manual default", got.TriggerType)
	}
	if string(got.Stats) != `{"files":1}` {
		t.Errorf("Stats = %s, want {\"files\":1}", got.Stats)
	}

	// Update: finished run, empty stats becomes '{}', error message kept.
	in.Status = "done"
	in.FinishedAt = now + 5
	in.ErrorMessage = "boom"
	in.TriggerType = "onChange"
	in.Stats = nil
	if err := s.SaveSyncRun(in); err != nil {
		t.Fatalf("SaveSyncRun (update): %v", err)
	}
	got, ok, err = s.LatestSyncRun("pair-1")
	if err != nil || !ok {
		t.Fatalf("LatestSyncRun after update = ok %v, err %v", ok, err)
	}
	if got.Status != "done" || got.FinishedAt != now+5 || got.ErrorMessage != "boom" {
		t.Errorf("run = %+v, want done/now+5/boom", got)
	}
	if got.TriggerType != "onChange" {
		t.Errorf("TriggerType = %q, want onChange", got.TriggerType)
	}
	if string(got.Stats) != "{}" {
		t.Errorf("Stats = %s, want {}", got.Stats)
	}

	// attempt is not part of the update set.
	var attempt int
	if err := s.db.QueryRow(
		`SELECT attempt FROM sync_runs WHERE id = 'run-1'`).Scan(&attempt); err != nil {
		t.Fatalf("read attempt: %v", err)
	}
	if attempt != 1 {
		t.Errorf("attempt = %d, want 1", attempt)
	}

	if _, ok, err := s.LatestSyncRun("no-such-pair"); err != nil || ok {
		t.Errorf("LatestSyncRun(missing) = ok %v, err %v, want false/nil", ok, err)
	}
}

func TestActiveSyncRun(t *testing.T) {
	s := mustOpen(t, newTestDB(t))
	staleAfter := 30 * time.Second
	now := time.Now().UnixMilli()

	// No runs at all.
	if _, ok, err := s.ActiveSyncRun("pair-1", staleAfter); err != nil || ok {
		t.Fatalf("ActiveSyncRun(no runs) = ok %v, err %v, want false/nil", ok, err)
	}

	// Fresh running run: heartbeat 10s old.
	run := SyncRun{
		ID: "run-1", PairID: "pair-1", Status: "running",
		StartedAt: now - 20_000, HeartbeatAt: now - 10_000,
	}
	if err := s.SaveSyncRun(run); err != nil {
		t.Fatalf("SaveSyncRun: %v", err)
	}
	got, ok, err := s.ActiveSyncRun("pair-1", staleAfter)
	if err != nil || !ok {
		t.Fatalf("ActiveSyncRun(fresh) = ok %v, err %v, want true/nil", ok, err)
	}
	if got.ID != "run-1" {
		t.Errorf("run ID = %q, want run-1", got.ID)
	}

	// Stale: heartbeat 1 minute old, started older still.
	run.StartedAt = now - 70_000
	run.HeartbeatAt = now - 60_000
	if err := s.SaveSyncRun(run); err != nil {
		t.Fatalf("SaveSyncRun (stale): %v", err)
	}
	if _, ok, err := s.ActiveSyncRun("pair-1", staleAfter); err != nil || ok {
		t.Errorf("ActiveSyncRun(stale) = ok %v, err %v, want false/nil", ok, err)
	}

	// Finished status never counts as active, however fresh.
	run.Status = "done"
	run.StartedAt = now - 1_000
	run.HeartbeatAt = now
	if err := s.SaveSyncRun(run); err != nil {
		t.Fatalf("SaveSyncRun (done): %v", err)
	}
	if _, ok, err := s.ActiveSyncRun("pair-1", staleAfter); err != nil || ok {
		t.Errorf("ActiveSyncRun(done) = ok %v, err %v, want false/nil", ok, err)
	}
}

func TestSaveSyncConflict(t *testing.T) {
	s := mustOpen(t, newTestDB(t))

	c := SyncConflict{ID: "c-1", PairID: "pair-1", RunID: "run-1", Path: "/a.txt"}
	if err := s.SaveSyncConflict(c); err != nil {
		t.Fatalf("SaveSyncConflict: %v", err)
	}
	var resolution string
	var resolvedAt sql.NullInt64
	var local string
	if err := s.db.QueryRow(
		`SELECT resolution, resolved_at, local_meta_json FROM sync_conflicts WHERE id = 'c-1'`,
	).Scan(&resolution, &resolvedAt, &local); err != nil {
		t.Fatalf("read conflict: %v", err)
	}
	if resolution != "unresolved" || resolvedAt.Valid {
		t.Errorf("resolution = %q resolvedAt = %v, want unresolved/NULL", resolution, resolvedAt)
	}
	if local != "{}" {
		t.Errorf("local_meta_json = %q, want {}", local)
	}

	// Resolve it, then re-save: the row must reset to unresolved.
	if _, err := s.db.Exec(
		`UPDATE sync_conflicts SET resolution = 'keep', resolved_at = 123 WHERE id = 'c-1'`,
	); err != nil {
		t.Fatalf("raw resolve: %v", err)
	}
	c.LocalMetaJSON = `{"size":1}`
	if err := s.SaveSyncConflict(c); err != nil {
		t.Fatalf("SaveSyncConflict (re-save): %v", err)
	}
	if err := s.db.QueryRow(
		`SELECT resolution, resolved_at, local_meta_json FROM sync_conflicts WHERE id = 'c-1'`,
	).Scan(&resolution, &resolvedAt, &local); err != nil {
		t.Fatalf("read conflict: %v", err)
	}
	if resolution != "unresolved" || resolvedAt.Valid {
		t.Errorf("resolution = %q resolvedAt = %v, want unresolved/NULL after re-save",
			resolution, resolvedAt)
	}
	if local != `{"size":1}` {
		t.Errorf("local_meta_json = %q, want {\"size\":1}", local)
	}
}

func TestUpdateRepositoryRcloneConfig(t *testing.T) {
	path := newTestDB(t)

	raw, err := sql.Open("sqlite3", path)
	if err != nil {
		t.Fatalf("raw open: %v", err)
	}
	if _, err := raw.Exec(
		`INSERT INTO repositories (id, name, path, password, remote_name)
		 VALUES (?, ?, ?, ?, ?)`,
		"repo-1", "Backup", "  /srv/backup  ", "", "  b2  "); err != nil {
		raw.Close()
		t.Fatalf("raw insert: %v", err)
	}
	if err := raw.Close(); err != nil {
		t.Fatalf("raw close: %v", err)
	}

	s := mustOpen(t, path)

	ok, err := s.UpdateRepositoryRcloneConfig("b2", "/srv/backup", "[remote]\ntype = s3")
	if err != nil {
		t.Fatalf("UpdateRepositoryRcloneConfig: %v", err)
	}
	if !ok {
		t.Fatal("UpdateRepositoryRcloneConfig matched no row, want true")
	}
	var config string
	if err := s.db.QueryRow(
		`SELECT rclone_config FROM repositories WHERE id = 'repo-1'`,
	).Scan(&config); err != nil {
		t.Fatalf("read rclone_config: %v", err)
	}
	if config != "[remote]\ntype = s3" {
		t.Errorf("rclone_config = %q, want the written config", config)
	}

	ok, err = s.UpdateRepositoryRcloneConfig("nope", "/srv/backup", "x")
	if err != nil {
		t.Fatalf("UpdateRepositoryRcloneConfig (no match): %v", err)
	}
	if ok {
		t.Error("UpdateRepositoryRcloneConfig(no match) = true, want false")
	}
}

func TestConnectionRcloneConfigUpdate(t *testing.T) {
	path := newTestDB(t)

	raw, err := sql.Open("sqlite3", path)
	if err != nil {
		t.Fatalf("raw open: %v", err)
	}
	if _, err := raw.Exec(
		`INSERT INTO connections
			(id, provider, display_name, rclone_config, created_at, updated_at)
		 VALUES (?, ?, ?, ?, ?, ?)`,
		"conn-1", "google", "Google", `{"token":"old"}`, int64(1), int64(1)); err != nil {
		raw.Close()
		t.Fatalf("raw insert: %v", err)
	}
	if err := raw.Close(); err != nil {
		t.Fatalf("raw close: %v", err)
	}

	s := mustOpen(t, path)

	got, err := s.ConnectionRcloneConfig("conn-1")
	if err != nil {
		t.Fatalf("ConnectionRcloneConfig: %v", err)
	}
	if got != `{"token":"old"}` {
		t.Errorf("ConnectionRcloneConfig = %q, want old token", got)
	}
	if _, err := s.ConnectionRcloneConfig("nope"); !errors.Is(err, ErrNotFound) {
		t.Errorf("ConnectionRcloneConfig(missing) err = %v, want ErrNotFound", err)
	}

	if err := s.UpdateConnectionRcloneConfig("conn-1", `{"token":"new"}`); err != nil {
		t.Fatalf("UpdateConnectionRcloneConfig: %v", err)
	}
	got, err = s.ConnectionRcloneConfig("conn-1")
	if err != nil {
		t.Fatalf("ConnectionRcloneConfig after update: %v", err)
	}
	if got != `{"token":"new"}` {
		t.Errorf("ConnectionRcloneConfig = %q, want new token", got)
	}
	if err := s.UpdateConnectionRcloneConfig("nope", "x"); !errors.Is(err, ErrNotFound) {
		t.Errorf("UpdateConnectionRcloneConfig(missing) err = %v, want ErrNotFound", err)
	}
}

func TestRemoveRepositorySnapshotData(t *testing.T) {
	path := newTestDB(t)

	raw, err := sql.Open("sqlite3", path)
	if err != nil {
		t.Fatalf("raw open: %v", err)
	}
	if _, err := raw.Exec(
		`INSERT INTO repository_snapshot_store
			(repository_id, snapshot_ids_fingerprint, summaries_json, stats_json,
			 last_fetched_at, last_validated_at)
		 VALUES (?, ?, ?, ?, ?, ?)`,
		"repo-1", "fp", "[]", "{}", int64(1), int64(1)); err != nil {
		raw.Close()
		t.Fatalf("raw insert: %v", err)
	}
	if err := raw.Close(); err != nil {
		t.Fatalf("raw close: %v", err)
	}

	s := mustOpen(t, path)
	if err := s.RemoveRepositorySnapshotData("repo-1"); err != nil {
		t.Fatalf("RemoveRepositorySnapshotData: %v", err)
	}
	var n int
	if err := s.db.QueryRow(
		`SELECT COUNT(*) FROM repository_snapshot_store WHERE repository_id = 'repo-1'`,
	).Scan(&n); err != nil {
		t.Fatalf("count: %v", err)
	}
	if n != 0 {
		t.Errorf("rows left = %d, want 0", n)
	}
	// Missing repository is not an error.
	if err := s.RemoveRepositorySnapshotData("missing"); err != nil {
		t.Errorf("RemoveRepositorySnapshotData(missing) = %v, want nil", err)
	}
}

func TestRecordActivity(t *testing.T) {
	s := mustOpen(t, newTestDB(t))

	// Pre-existing ledger with an unknown field must survive.
	if err := s.SetPreference("activity_ledger_v1",
		`[{"custom":"keep","title":"old"}]`); err != nil {
		t.Fatalf("SetPreference: %v", err)
	}

	readLedger := func(t *testing.T) []map[string]any {
		t.Helper()
		raw, err := s.Preference("activity_ledger_v1")
		if err != nil {
			t.Fatalf("Preference: %v", err)
		}
		var entries []map[string]any
		if err := json.Unmarshal([]byte(raw), &entries); err != nil {
			t.Fatalf("unmarshal ledger %q: %v", raw, err)
		}
		return entries
	}

	for _, title := range []string{"first", "second", "third"} {
		if err := s.RecordActivity(ActivityEntry{
			RepositoryID: "repo-1", Kind: "sync", Status: "done",
			Title: title, Detail: "d",
		}); err != nil {
			t.Fatalf("RecordActivity(%q): %v", title, err)
		}
	}

	entries := readLedger(t)
	if len(entries) != 4 {
		t.Fatalf("len(ledger) = %d, want 4", len(entries))
	}
	if entries[0]["title"] != "third" || entries[1]["title"] != "second" ||
		entries[2]["title"] != "first" {
		t.Errorf("order = %v, want newest first", titles(entries))
	}
	if entries[3]["custom"] != "keep" {
		t.Errorf("unknown field lost: %v", entries[3])
	}
	if entries[3]["title"] != "old" {
		t.Errorf("old entry = %v", entries[3])
	}
	id, _ := entries[0]["id"].(string)
	if id == "" {
		t.Error("new entry has no id")
	}
	occurred, _ := entries[0]["occurredAt"].(string)
	if !regexp.MustCompile(`^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{6}$`).MatchString(occurred) {
		t.Errorf("occurredAt = %q, want Dart-style local timestamp", occurred)
	}

	// Cap: 200 more entries leaves exactly the newest 200.
	for i := 0; i < 200; i++ {
		if err := s.RecordActivity(ActivityEntry{RepositoryID: "repo-1", Title: "bulk"}); err != nil {
			t.Fatalf("RecordActivity(bulk %d): %v", i, err)
		}
	}
	entries = readLedger(t)
	if len(entries) != 200 {
		t.Fatalf("len(ledger) after cap = %d, want 200", len(entries))
	}
	if entries[0]["title"] != "bulk" {
		t.Errorf("entries[0].title = %v, want bulk", entries[0]["title"])
	}
	// The oldest survivor is one of the three named entries; the seeded
	// "old" entry was pushed out.
	if entries[len(entries)-1]["title"] == "old" {
		t.Error("oldest entry not evicted")
	}
}

func titles(entries []map[string]any) []string {
	out := make([]string, len(entries))
	for i, e := range entries {
		s, _ := e["title"].(string)
		out[i] = s
	}
	return out
}

func TestSyncPolicies(t *testing.T) {
	s := mustOpen(t, newTestDB(t))

	if err := s.SetPreference("sync_policy::repo-1", `{"mode":"mirror"}`); err != nil {
		t.Fatalf("SetPreference: %v", err)
	}
	if err := s.SetPreference("sync_policy::repo-2", `not-json`); err != nil {
		t.Fatalf("SetPreference: %v", err)
	}
	if err := s.SetPreference("theme", `dark`); err != nil {
		t.Fatalf("SetPreference: %v", err)
	}

	policies, err := s.SyncPolicies()
	if err != nil {
		t.Fatalf("SyncPolicies: %v", err)
	}
	if len(policies) != 1 {
		t.Fatalf("len(SyncPolicies()) = %d, want 1 (invalid + non-prefix skipped)", len(policies))
	}
	if got, ok := policies["repo-1"]; !ok || string(got) != `{"mode":"mirror"}` {
		t.Errorf("policies[repo-1] = %s ok=%v, want {\"mode\":\"mirror\"}", got, ok)
	}
}

func TestSaveSyncPairRoundTrip(t *testing.T) {
	s := mustOpen(t, newTestDB(t))

	in := SyncPair{
		ID: "pair-1", RepositoryID: "repo-1", Name: "Nightly",
		Mode: "twoWay", Enabled: false, ScheduleType: "interval",
		IntervalMinutes: 45, Status: "idle",
		Sources: json.RawMessage(
			`[{"kind":"local","connectionId":null,"remoteName":null,"path":"/a","localPath":"/a"}]`),
		Destinations: json.RawMessage(
			`[{"kind":"remote","connectionId":"conn-1","remoteName":"conn-1","path":"b","localPath":null}]`),
		LastRunID: "run-1", UpdatedAt: 1000,
		IncludeSourceFolder: false, DestinationPrefix: "pfx",
		Filters: json.RawMessage(`["*.tmp"]`), DebounceSeconds: 7,
		ConflictPolicy: "keep", ConflictSuffix: ".x",
		MaxDeleteCount: 5, MaxDeletePercent: 12.5,
		TrashEnabled: false, TrashPath: "t", TrashRetentionDays: 3,
		EncryptionMode: "none", CryptKeyID: "ck-1",
		NetworkConstraint: "lan", BatteryAware: false, ChargingOnly: true,
		NeedsResync: true, CreatedAt: 1000,
		ExcludeJSON: json.RawMessage(`{"entries":[{"kind":"path","value":"/a/secret"}],"follow_gitignore":false,"follow_stignore":true}`),
	}
	if err := s.SaveSyncPair(in); err != nil {
		t.Fatalf("SaveSyncPair (insert): %v", err)
	}
	got, err := s.SyncPair("pair-1")
	if err != nil {
		t.Fatalf("SyncPair: %v", err)
	}
	if !reflect.DeepEqual(got, in) {
		t.Errorf("round trip = %+v\nwant %+v", got, in)
	}

	// Empty JSON columns become []; empty NULL columns read back as "".
	empty := in
	empty.ID = "pair-2"
	empty.Sources, empty.Destinations, empty.Filters = nil, nil, nil
	empty.ExcludeJSON = nil
	empty.CryptKeyID, empty.LastRunID = "", ""
	if err := s.SaveSyncPair(empty); err != nil {
		t.Fatalf("SaveSyncPair (empty JSON): %v", err)
	}
	got, err = s.SyncPair("pair-2")
	if err != nil {
		t.Fatalf("SyncPair(pair-2): %v", err)
	}
	if string(got.Sources) != "[]" || string(got.Destinations) != "[]" ||
		string(got.Filters) != "[]" {
		t.Errorf("JSON columns = %s/%s/%s, want []/[]/[]",
			got.Sources, got.Destinations, got.Filters)
	}
	if got.CryptKeyID != "" || got.LastRunID != "" {
		t.Errorf("NULL columns = %q/%q, want empty strings",
			got.CryptKeyID, got.LastRunID)
	}
	if string(got.ExcludeJSON) != "{}" {
		t.Errorf("empty ExcludeJSON = %s, want {}", got.ExcludeJSON)
	}

	// A second save keeps the original created_at.
	in.Name = "Renamed"
	in.CreatedAt = 9999
	in.UpdatedAt = 2000
	if err := s.SaveSyncPair(in); err != nil {
		t.Fatalf("SaveSyncPair (update): %v", err)
	}
	got, err = s.SyncPair("pair-1")
	if err != nil {
		t.Fatalf("SyncPair after update: %v", err)
	}
	if got.CreatedAt != 1000 {
		t.Errorf("CreatedAt = %d, want the original 1000", got.CreatedAt)
	}
	if got.Name != "Renamed" || got.UpdatedAt != 2000 {
		t.Errorf("after update = name %q updatedAt %d, want Renamed/2000",
			got.Name, got.UpdatedAt)
	}
}

func TestSaveSyncPairTombstone(t *testing.T) {
	s := mustOpen(t, newTestDB(t))

	p := SyncPair{
		ID: "pair-1", RepositoryID: "repo-1", Name: "Nightly",
		Mode: "copy", Status: "idle", CreatedAt: 1000, UpdatedAt: 1000,
	}
	if err := s.SaveSyncPair(p); err != nil {
		t.Fatalf("SaveSyncPair: %v", err)
	}
	if err := s.DeleteSyncPair("pair-1", time.UnixMilli(5000)); err != nil {
		t.Fatalf("DeleteSyncPair: %v", err)
	}

	// A stale write (UpdatedAt <= deleted_at) must not resurrect the pair.
	p.Name = "Stale"
	p.UpdatedAt = 5000
	if err := s.SaveSyncPair(p); err != nil {
		t.Fatalf("SaveSyncPair (stale): %v", err)
	}
	if _, err := s.SyncPair("pair-1"); !errors.Is(err, ErrNotFound) {
		t.Errorf("stale save resurrected the pair: err = %v", err)
	}
	var tombs int
	if err := s.db.QueryRow(
		`SELECT COUNT(*) FROM sync_pair_tombstones WHERE id = 'pair-1'`,
	).Scan(&tombs); err != nil {
		t.Fatalf("count tombstones: %v", err)
	}
	if tombs != 1 {
		t.Errorf("tombstones = %d, want 1 kept", tombs)
	}

	// A newer write wins: the pair returns and the tombstone is removed.
	p.Name = "Fresh"
	p.UpdatedAt = 5001
	if err := s.SaveSyncPair(p); err != nil {
		t.Fatalf("SaveSyncPair (fresh): %v", err)
	}
	got, err := s.SyncPair("pair-1")
	if err != nil {
		t.Fatalf("SyncPair after fresh save: %v", err)
	}
	if got.Name != "Fresh" {
		t.Errorf("Name = %q, want Fresh", got.Name)
	}
	if err := s.db.QueryRow(
		`SELECT COUNT(*) FROM sync_pair_tombstones WHERE id = 'pair-1'`,
	).Scan(&tombs); err != nil {
		t.Fatalf("count tombstones: %v", err)
	}
	if tombs != 0 {
		t.Errorf("tombstones = %d, want 0 removed", tombs)
	}
}

func TestDeleteSyncPair(t *testing.T) {
	s := mustOpen(t, newTestDB(t))

	p := SyncPair{
		ID: "pair-1", RepositoryID: "repo-1", Name: "Nightly",
		Mode: "copy", Status: "idle", CreatedAt: 1, UpdatedAt: 1,
	}
	if err := s.SaveSyncPair(p); err != nil {
		t.Fatalf("SaveSyncPair: %v", err)
	}
	if err := s.SaveSyncRun(SyncRun{
		ID: "run-1", PairID: "pair-1", Mode: "copy", Status: "success", StartedAt: 10,
	}); err != nil {
		t.Fatalf("SaveSyncRun: %v", err)
	}
	if err := s.SaveSyncConflict(SyncConflict{
		ID: "c-1", PairID: "pair-1", RunID: "run-1", Path: "/a.txt",
	}); err != nil {
		t.Fatalf("SaveSyncConflict: %v", err)
	}

	if err := s.DeleteSyncPair("pair-1", time.UnixMilli(7000)); err != nil {
		t.Fatalf("DeleteSyncPair: %v", err)
	}
	if _, err := s.SyncPair("pair-1"); !errors.Is(err, ErrNotFound) {
		t.Errorf("SyncPair after delete err = %v, want ErrNotFound", err)
	}
	runs, err := s.SyncRuns("pair-1", 10)
	if err != nil {
		t.Fatalf("SyncRuns: %v", err)
	}
	if len(runs) != 0 {
		t.Errorf("len(SyncRuns()) = %d, want 0", len(runs))
	}
	for _, table := range []string{"sync_runs", "sync_conflicts"} {
		var n int
		if err := s.db.QueryRow(
			`SELECT COUNT(*) FROM ` + table + ` WHERE pair_id = 'pair-1'`,
		).Scan(&n); err != nil {
			t.Fatalf("count %s: %v", table, err)
		}
		if n != 0 {
			t.Errorf("%s rows left = %d, want 0", table, n)
		}
	}
	var deletedAt int64
	if err := s.db.QueryRow(
		`SELECT deleted_at FROM sync_pair_tombstones WHERE id = 'pair-1'`,
	).Scan(&deletedAt); err != nil {
		t.Fatalf("read tombstone: %v", err)
	}
	if deletedAt != 7000 {
		t.Errorf("deleted_at = %d, want 7000", deletedAt)
	}
}

// The app's Drift reads the pair JSON columns as TEXT; a BLOB row is skipped
// as corrupt, hiding a pair the CLI created.
func TestSaveSyncPairStoresJSONAsText(t *testing.T) {
	s := mustOpen(t, newTestDB(t))
	if err := s.SaveSyncPair(SyncPair{ID: "p", RepositoryID: "r", Name: "n", Mode: "copy",
		Sources: json.RawMessage(`[{"kind":"local"}]`)}); err != nil {
		t.Fatal(err)
	}
	var types string
	if err := s.db.QueryRow(`SELECT typeof(sources_json) || typeof(destinations_json) || typeof(filters_json) FROM sync_pairs`).Scan(&types); err != nil {
		t.Fatal(err)
	}
	if types != "texttexttext" {
		t.Fatalf("column types = %s, want text", types)
	}
}

func TestSyncConflicts(t *testing.T) {
	s := mustOpen(t, newTestDB(t))
	now := time.Now().UnixMilli()

	// The detecting run, so DetectedAt has a source.
	if err := s.SaveSyncRun(SyncRun{
		ID: "run-1", PairID: "pair-1", Mode: "copy", Status: "success",
		StartedAt: now, HeartbeatAt: now,
	}); err != nil {
		t.Fatalf("SaveSyncRun: %v", err)
	}
	// Two conflicts of pair-1 inserted out of path order, one of pair-2.
	for _, c := range []SyncConflict{
		{ID: "pair-1:path1:b.txt", PairID: "pair-1", RunID: "run-1", Path: "b.txt"},
		{ID: "pair-1:path1:a.txt", PairID: "pair-1", RunID: "run-1", Path: "a.txt"},
		{ID: "pair-2:path1:c.txt", PairID: "pair-2", RunID: "run-1", Path: "c.txt"},
	} {
		if err := s.SaveSyncConflict(c); err != nil {
			t.Fatalf("SaveSyncConflict(%s): %v", c.ID, err)
		}
	}

	got, err := s.SyncConflicts("pair-1")
	if err != nil {
		t.Fatalf("SyncConflicts: %v", err)
	}
	if len(got) != 2 {
		t.Fatalf("len = %d, want 2 (pair-2 excluded)", len(got))
	}
	if got[0].Path != "a.txt" || got[1].Path != "b.txt" {
		t.Errorf("order = %q, %q, want a.txt, b.txt", got[0].Path, got[1].Path)
	}
	for _, c := range got {
		if c.Resolution != "unresolved" || c.ResolvedAt != 0 {
			t.Errorf("%s = resolution %q resolvedAt %d, want unresolved/0",
				c.ID, c.Resolution, c.ResolvedAt)
		}
		if c.DetectedAt != now {
			t.Errorf("%s DetectedAt = %d, want run start %d", c.ID, c.DetectedAt, now)
		}
		if c.RunID != "run-1" || c.LocalMetaJSON != "{}" {
			t.Errorf("%s = run %q local %q, want run-1/{}", c.ID, c.RunID, c.LocalMetaJSON)
		}
	}

	// A resolved conflict keeps its resolution in the listing.
	if err := s.ResolveSyncConflict("pair-1:path1:a.txt", "local"); err != nil {
		t.Fatalf("ResolveSyncConflict: %v", err)
	}
	got, err = s.SyncConflicts("pair-1")
	if err != nil {
		t.Fatalf("SyncConflicts (after resolve): %v", err)
	}
	if got[0].Resolution != "local" || got[0].ResolvedAt == 0 {
		t.Errorf("a.txt = resolution %q resolvedAt %d, want local/nonzero",
			got[0].Resolution, got[0].ResolvedAt)
	}
	if got[1].Resolution != "unresolved" {
		t.Errorf("b.txt resolution = %q, want unresolved", got[1].Resolution)
	}
}

func TestResolveSyncConflict(t *testing.T) {
	path := newTestDB(t)
	s := mustOpen(t, path)

	if err := s.SaveSyncConflict(SyncConflict{
		ID: "c-1", PairID: "pair-1", RunID: "run-1", Path: "a.txt",
	}); err != nil {
		t.Fatalf("SaveSyncConflict: %v", err)
	}
	before := time.Now().UnixMilli()
	if err := s.ResolveSyncConflict("c-1", "dismissed"); err != nil {
		t.Fatalf("ResolveSyncConflict: %v", err)
	}
	var resolution string
	var resolvedAt int64
	if err := s.db.QueryRow(
		`SELECT resolution, resolved_at FROM sync_conflicts WHERE id = 'c-1'`,
	).Scan(&resolution, &resolvedAt); err != nil {
		t.Fatalf("read conflict: %v", err)
	}
	if resolution != "dismissed" {
		t.Errorf("resolution = %q, want dismissed", resolution)
	}
	if resolvedAt < before || resolvedAt > time.Now().UnixMilli() {
		t.Errorf("resolved_at = %d, want between %d and now", resolvedAt, before)
	}

	if err := s.ResolveSyncConflict("no-such-conflict", "local"); !errors.Is(err, ErrNotFound) {
		t.Errorf("ResolveSyncConflict(missing) err = %v, want ErrNotFound", err)
	}

	// A read-only store still reads conflicts but never writes them.
	raw, err := sql.Open("sqlite3", path)
	if err != nil {
		t.Fatalf("raw open: %v", err)
	}
	if _, err := raw.Exec(fmt.Sprintf(`PRAGMA user_version = %d`, SupportedSchemaVersion+1)); err != nil {
		raw.Close()
		t.Fatalf("set user_version: %v", err)
	}
	if err := raw.Close(); err != nil {
		t.Fatalf("raw close: %v", err)
	}
	ro, err := Open(path)
	if err != nil {
		t.Fatalf("Open (newer schema): %v", err)
	}
	defer ro.Close()
	if _, err := ro.SyncConflicts("pair-1"); err != nil {
		t.Errorf("read on newer schema: %v", err)
	}
	if err := ro.ResolveSyncConflict("c-1", "local"); err == nil {
		t.Error("ResolveSyncConflict on read-only store succeeded, want error")
	}
}

func TestSyncPairsLeaveOutHiddenPairs(t *testing.T) {
	path := newTestDB(t)

	raw, err := sql.Open("sqlite3", path)
	if err != nil {
		t.Fatalf("raw open: %v", err)
	}
	for _, row := range [][2]string{{"pair-1", "Nightly"}, {HiddenPairPrefix + "p1", "Pin p1"}} {
		if _, err := raw.Exec(
			`INSERT INTO sync_pairs (id, repository_id, name, created_at, updated_at)
			 VALUES (?, ?, ?, ?, ?)`,
			row[0], "", row[1], int64(1000), int64(1000)); err != nil {
			raw.Close()
			t.Fatalf("raw insert: %v", err)
		}
	}
	if err := raw.Close(); err != nil {
		t.Fatalf("raw close: %v", err)
	}

	s := mustOpen(t, path)
	pairs, err := s.SyncPairs()
	if err != nil {
		t.Fatalf("SyncPairs: %v", err)
	}
	if len(pairs) != 1 || pairs[0].ID != "pair-1" {
		t.Fatalf("SyncPairs() = %+v, want only pair-1", pairs)
	}
	if p, err := s.SyncPair(HiddenPairPrefix + "p1"); err != nil || p.Name != "Pin p1" {
		t.Fatalf("SyncPair(hidden) = %+v, %v", p, err)
	}
}

// Two processes that start one pair at the same moment: exactly one may run it.
func TestStartSyncRunLetsOneProcessWin(t *testing.T) {
	path := newTestDB(t)
	first, second := mustOpen(t, path), mustOpen(t, path)
	if _, err := first.db.Exec(`INSERT INTO sync_pairs (id, repository_id, name, mode, sources_json, destinations_json, created_at, updated_at)
		VALUES ('p', '', 'p', 'copy', '[]', '[]', 1, 1)`); err != nil {
		t.Fatal(err)
	}
	for round := range 20 {
		var wg sync.WaitGroup
		started := make([]bool, 2)
		for i, s := range []*Store{first, second} {
			wg.Add(1)
			go func() {
				defer wg.Done()
				var err error
				started[i], err = s.StartSyncRun(SyncRun{
					ID: fmt.Sprintf("run-%d-%d", round, i), PairID: "p", Status: "running",
					StartedAt: time.Now().UnixMilli(),
				}, 30*time.Second)
				if err != nil {
					t.Errorf("round %d: %v", round, err)
				}
			}()
		}
		wg.Wait()
		if started[0] == started[1] {
			t.Fatalf("round %d: started = %v, want exactly one", round, started)
		}
		if _, err := first.db.Exec(`UPDATE sync_runs SET status = 'success'`); err != nil {
			t.Fatal(err)
		}
	}
}

// A transaction that reads first and then writes must wait for the write of
// another process instead of failing at once.
func TestTransactionsWaitForAnotherWriter(t *testing.T) {
	path := newTestDB(t)
	s, other := mustOpen(t, path), mustOpen(t, path)
	tx, err := other.db.Begin()
	if err != nil {
		t.Fatal(err)
	}
	if _, err := tx.Exec(`DELETE FROM sync_runs`); err != nil {
		t.Fatal(err)
	}
	go func() {
		time.Sleep(100 * time.Millisecond)
		tx.Commit()
	}()
	if err := s.SettleSyncRuns("p", 30*time.Second); err != nil {
		t.Errorf("SettleSyncRuns beside another write: %v", err)
	}
}

func TestPruneHistoryKeepsTheNewest(t *testing.T) {
	s := mustOpen(t, newTestDB(t))
	exec := func(query string, args ...any) {
		t.Helper()
		if _, err := s.db.Exec(query, args...); err != nil {
			t.Fatal(err)
		}
	}
	cutoff := time.Now().Add(-90 * 24 * time.Hour)
	old, recent := cutoff.Add(-time.Hour).UnixMilli(), cutoff.Add(time.Hour).UnixMilli()
	for _, r := range []struct {
		id, pair, status string
		dry              int
		at               int64
	}{
		{"a-1", "a", "success", 0, old},
		{"a-2", "a", "success", 0, old}, // the newest real run of a: it says when a is due
		{"a-3", "a", "success", 1, old}, // the newest of all
		{"b-1", "b", "running", 0, old},
		{"b-2", "b", "failed", 0, old},
		{"b-3", "b", "success", 0, recent},
	} {
		exec(`INSERT INTO sync_runs (id, pair_id, mode, dry_run, status, started_at) VALUES (?, ?, 'copy', ?, ?, ?)`,
			r.id, r.pair, r.dry, r.status, r.at)
	}
	for _, j := range []struct {
		id, repo, status string
		at               int64
	}{
		{"r-1", "r", "done", old},
		{"r-2", "r", "paused", old},
		{"r-3", "r", "cancelled", old},
		{"r-4", "r", "done", old},
	} {
		exec(`INSERT INTO sync_jobs (id, repository_id, status, created_at) VALUES (?, ?, ?, ?)`, j.id, j.repo, j.status, j.at)
	}
	n, err := s.PruneHistory(cutoff)
	if err != nil {
		t.Fatal(err)
	}
	var left string
	if err := s.db.QueryRow(`SELECT group_concat(id, ' ') FROM
		(SELECT id FROM sync_runs UNION ALL SELECT id FROM sync_jobs ORDER BY id)`).Scan(&left); err != nil {
		t.Fatal(err)
	}
	if n != 4 || left != "a-2 a-3 b-1 b-3 r-2 r-4" {
		t.Errorf("deleted %d, left %q, want 4 and the newest, live and paused rows", n, left)
	}
}
