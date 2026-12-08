package store

import (
	"database/sql"
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// newTestDB builds a schema-11 database in a temp dir and returns its path.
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
	if _, err := db.Exec(`PRAGMA user_version = 11`); err != nil {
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
	}
	if err := s.UpsertRepository(in); err != nil {
		t.Fatalf("UpsertRepository: %v", err)
	}

	byID, err := s.Repository("repo-1")
	if err != nil {
		t.Fatalf("Repository by id: %v", err)
	}
	if byID != in {
		t.Errorf("by id = %+v, want %+v", byID, in)
	}
	if byID.RcloneConfig != "" || byID.ConnectionID != "" {
		t.Errorf("NULL columns = %q/%q, want empty strings", byID.RcloneConfig, byID.ConnectionID)
	}

	byName, err := s.Repository("bAcKuP")
	if err != nil {
		t.Fatalf("Repository by cased name: %v", err)
	}
	if byName != byID {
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
	if _, err := raw.Exec(`PRAGMA user_version = 12`); err != nil {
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
	if _, err := raw.Exec(`PRAGMA user_version = 10`); err != nil {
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
	want := "Syncter database schema 10 is older than 11; open the Syncter app once to upgrade it"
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
