// Package store reads and modifies the Syncter desktop app's local SQLite
// database.
package store

import (
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"time"

	_ "github.com/mattn/go-sqlite3"
)

// SupportedSchemaVersion is the newest database schema version this CLI
// understands.
const SupportedSchemaVersion = 11

// ErrNotFound is returned when a requested row does not exist. Test with
// errors.Is.
var ErrNotFound = errors.New("not found")

const errSchemaNewer = "database schema is newer than this CLI; update Syncter"

// Store is a handle to the Syncter database. ReadOnly is true when the
// database schema is newer than SupportedSchemaVersion; reads still work but
// every write method fails.
type Store struct {
	db       *sql.DB
	ReadOnly bool
}

// scanner is satisfied by *sql.Row and *sql.Rows.
type scanner interface {
	Scan(dest ...any) error
}

// Open opens the database at path without creating it. It fails when the file
// is missing or its schema version is older than SupportedSchemaVersion.
func Open(path string) (*Store, error) {
	if _, err := os.Stat(path); err != nil {
		if os.IsNotExist(err) {
			return nil, fmt.Errorf("Syncter database not found at %s", path)
		}
		return nil, err
	}
	db, err := sql.Open("sqlite3", "file:"+path+"?_busy_timeout=5000")
	if err != nil {
		return nil, err
	}
	db.SetMaxOpenConns(1)

	var version int
	if err := db.QueryRow("PRAGMA user_version").Scan(&version); err != nil {
		db.Close()
		return nil, fmt.Errorf("read schema version: %w", err)
	}

	s := &Store{db: db}
	switch {
	case version > SupportedSchemaVersion:
		s.ReadOnly = true
	case version < SupportedSchemaVersion:
		db.Close()
		return nil, fmt.Errorf(
			"Syncter database schema %d is older than %d; open the Syncter app once to upgrade it",
			version, SupportedSchemaVersion)
	}
	return s, nil
}

// Close releases the underlying database handle.
func (s *Store) Close() error { return s.db.Close() }

// checkWritable returns the read-only error for write methods.
func (s *Store) checkWritable() error {
	if s.ReadOnly {
		return errors.New(errSchemaNewer)
	}
	return nil
}

// --- repositories ---

const repositoryColumns = `id, name, path, COALESCE(rclone_config, ''), type, remote_name, default_compression, COALESCE(connection_id, '')`

// Repository is a backup repository row.
type Repository struct {
	ID                 string `json:"id"`
	Name               string `json:"name"`
	Path               string `json:"path"`
	RcloneConfig       string `json:"rcloneConfig,omitempty"`
	Type               string `json:"type"`
	RemoteName         string `json:"remoteName"`
	DefaultCompression string `json:"defaultCompression"`
	ConnectionID       string `json:"connectionId,omitempty"`
}

func scanRepository(row scanner) (Repository, error) {
	var r Repository
	err := row.Scan(&r.ID, &r.Name, &r.Path, &r.RcloneConfig, &r.Type,
		&r.RemoteName, &r.DefaultCompression, &r.ConnectionID)
	return r, err
}

// Repositories lists all repositories ordered by name.
func (s *Store) Repositories() ([]Repository, error) {
	rows, err := s.db.Query(`SELECT ` + repositoryColumns +
		` FROM repositories ORDER BY name COLLATE NOCASE, id`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []Repository{}
	for rows.Next() {
		r, err := scanRepository(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, r)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	return out, nil
}

// Repository looks a repository up by exact id first, then by
// case-insensitive name. It returns ErrNotFound (wrapped) when nothing
// matches and an error when the name matches more than one row.
func (s *Store) Repository(idOrName string) (Repository, error) {
	var r Repository
	err := lookupByIDOrName(s, "repositories", repositoryColumns, idOrName, "repository",
		func(row scanner) error {
			got, err := scanRepository(row)
			r = got
			return err
		})
	if err != nil {
		return Repository{}, err
	}
	return r, nil
}

// UpsertRepository inserts a repository or updates every column except id and
// password when the id already exists. Empty RcloneConfig and ConnectionID
// are stored as NULL.
func (s *Store) UpsertRepository(r Repository) error {
	if err := s.checkWritable(); err != nil {
		return err
	}
	_, err := s.db.Exec(`
		INSERT INTO repositories
			(id, name, path, password, rclone_config, type, remote_name, default_compression, connection_id)
		VALUES (?, ?, ?, '', NULLIF(?, ''), ?, ?, ?, NULLIF(?, ''))
		ON CONFLICT(id) DO UPDATE SET
			name = excluded.name,
			path = excluded.path,
			rclone_config = excluded.rclone_config,
			type = excluded.type,
			remote_name = excluded.remote_name,
			default_compression = excluded.default_compression,
			connection_id = excluded.connection_id`,
		r.ID, r.Name, r.Path, r.RcloneConfig, r.Type, r.RemoteName,
		r.DefaultCompression, r.ConnectionID)
	return err
}

// DeleteRepository removes a repository. It returns ErrNotFound (wrapped)
// when no row was deleted.
func (s *Store) DeleteRepository(id string) error {
	if err := s.checkWritable(); err != nil {
		return err
	}
	res, err := s.db.Exec(`DELETE FROM repositories WHERE id = ?`, id)
	if err != nil {
		return err
	}
	n, err := res.RowsAffected()
	if err != nil {
		return err
	}
	if n == 0 {
		return fmt.Errorf("repository %q: %w", id, ErrNotFound)
	}
	return nil
}

// --- connections ---

const connectionColumns = `id, provider, display_name, rclone_config, COALESCE(token_expires_at, 0), created_at, updated_at`

// Connection is a cloud provider connection row. RcloneConfig holds OAuth
// tokens and is never serialized. refresh_token is never read.
type Connection struct {
	ID             string `json:"id"`
	Provider       string `json:"provider"`
	DisplayName    string `json:"displayName"`
	RcloneConfig   string `json:"-"`
	TokenExpiresAt int64  `json:"tokenExpiresAt,omitempty"`
	CreatedAt      int64  `json:"createdAt"`
	UpdatedAt      int64  `json:"updatedAt"`
}

func scanConnection(row scanner) (Connection, error) {
	var c Connection
	err := row.Scan(&c.ID, &c.Provider, &c.DisplayName, &c.RcloneConfig,
		&c.TokenExpiresAt, &c.CreatedAt, &c.UpdatedAt)
	return c, err
}

// Connections lists all connections ordered by display name.
func (s *Store) Connections() ([]Connection, error) {
	rows, err := s.db.Query(`SELECT ` + connectionColumns +
		` FROM connections ORDER BY display_name COLLATE NOCASE`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []Connection{}
	for rows.Next() {
		c, err := scanConnection(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, c)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	return out, nil
}

// Connection looks a connection up by exact id. It returns ErrNotFound
// (wrapped) when no row matches.
func (s *Store) Connection(id string) (Connection, error) {
	c, err := scanConnection(s.db.QueryRow(
		`SELECT `+connectionColumns+` FROM connections WHERE id = ?`, id))
	if errors.Is(err, sql.ErrNoRows) {
		return Connection{}, fmt.Errorf("connection %q: %w", id, ErrNotFound)
	}
	if err != nil {
		return Connection{}, err
	}
	return c, nil
}

// --- preferences ---

// Preferences lists all key/value preferences.
func (s *Store) Preferences() (map[string]string, error) {
	rows, err := s.db.Query(`SELECT "key", "value" FROM app_preferences ORDER BY "key"`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := map[string]string{}
	for rows.Next() {
		var key, value string
		if err := rows.Scan(&key, &value); err != nil {
			return nil, err
		}
		out[key] = value
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	return out, nil
}

// Preference returns one preference value. It returns ErrNotFound (wrapped)
// when the key does not exist.
func (s *Store) Preference(key string) (string, error) {
	var value string
	err := s.db.QueryRow(`SELECT "value" FROM app_preferences WHERE "key" = ?`, key).Scan(&value)
	if errors.Is(err, sql.ErrNoRows) {
		return "", fmt.Errorf("preference %q: %w", key, ErrNotFound)
	}
	if err != nil {
		return "", err
	}
	return value, nil
}

// SetPreference inserts or updates a preference.
func (s *Store) SetPreference(key, value string) error {
	if err := s.checkWritable(); err != nil {
		return err
	}
	_, err := s.db.Exec(`
		INSERT INTO app_preferences ("key", "value") VALUES (?, ?)
		ON CONFLICT("key") DO UPDATE SET "value" = excluded."value"`, key, value)
	return err
}

// DeletePreference removes a preference. Missing keys are not an error.
func (s *Store) DeletePreference(key string) error {
	if err := s.checkWritable(); err != nil {
		return err
	}
	_, err := s.db.Exec(`DELETE FROM app_preferences WHERE "key" = ?`, key)
	return err
}

// --- sync pairs ---

const syncPairColumns = `id, repository_id, name, mode, enabled, schedule_type, interval_minutes, status, sources_json, destinations_json, COALESCE(last_run_id, ''), updated_at`

// SyncPair is a scheduled sync configuration row.
type SyncPair struct {
	ID              string          `json:"id"`
	RepositoryID    string          `json:"repositoryId"`
	Name            string          `json:"name"`
	Mode            string          `json:"mode"`
	Enabled         bool            `json:"enabled"`
	ScheduleType    string          `json:"scheduleType"`
	IntervalMinutes int             `json:"intervalMinutes"`
	Status          string          `json:"status"`
	Sources         json.RawMessage `json:"sources"`
	Destinations    json.RawMessage `json:"destinations"`
	LastRunID       string          `json:"lastRunId,omitempty"`
	UpdatedAt       int64           `json:"updatedAt"`
}

func scanSyncPair(row scanner) (SyncPair, error) {
	var p SyncPair
	var enabled int
	var sources, destinations []byte
	err := row.Scan(&p.ID, &p.RepositoryID, &p.Name, &p.Mode, &enabled,
		&p.ScheduleType, &p.IntervalMinutes, &p.Status, &sources, &destinations,
		&p.LastRunID, &p.UpdatedAt)
	p.Enabled = enabled != 0
	p.Sources = json.RawMessage(sources)
	p.Destinations = json.RawMessage(destinations)
	return p, err
}

// SyncPairs lists all sync pairs ordered by name.
func (s *Store) SyncPairs() ([]SyncPair, error) {
	rows, err := s.db.Query(`SELECT ` + syncPairColumns +
		` FROM sync_pairs ORDER BY name COLLATE NOCASE`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []SyncPair{}
	for rows.Next() {
		p, err := scanSyncPair(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, p)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	return out, nil
}

// SyncPair looks a sync pair up by exact id first, then by case-insensitive
// name. It returns ErrNotFound (wrapped) when nothing matches and an error
// when the name matches more than one row.
func (s *Store) SyncPair(idOrName string) (SyncPair, error) {
	var p SyncPair
	err := lookupByIDOrName(s, "sync_pairs", syncPairColumns, idOrName, "sync pair",
		func(row scanner) error {
			got, err := scanSyncPair(row)
			p = got
			return err
		})
	if err != nil {
		return SyncPair{}, err
	}
	return p, nil
}

// SetSyncPairEnabled flips the enabled flag and bumps updated_at. It returns
// ErrNotFound (wrapped) when no row was updated.
func (s *Store) SetSyncPairEnabled(id string, enabled bool) error {
	if err := s.checkWritable(); err != nil {
		return err
	}
	var flag int
	if enabled {
		flag = 1
	}
	res, err := s.db.Exec(
		`UPDATE sync_pairs SET enabled = ?, updated_at = ? WHERE id = ?`,
		flag, time.Now().UnixMilli(), id)
	if err != nil {
		return err
	}
	n, err := res.RowsAffected()
	if err != nil {
		return err
	}
	if n == 0 {
		return fmt.Errorf("sync pair %q: %w", id, ErrNotFound)
	}
	return nil
}

// --- sync runs ---

const syncRunColumns = `id, pair_id, trigger_type, mode, dry_run, status, started_at, COALESCE(finished_at, 0), stats_json, COALESCE(error_message, '')`

// SyncRun is one execution of a sync pair.
type SyncRun struct {
	ID           string          `json:"id"`
	PairID       string          `json:"pairId"`
	TriggerType  string          `json:"triggerType"`
	Mode         string          `json:"mode"`
	DryRun       bool            `json:"dryRun"`
	Status       string          `json:"status"`
	StartedAt    int64           `json:"startedAt"`
	FinishedAt   int64           `json:"finishedAt,omitempty"`
	Stats        json.RawMessage `json:"stats"`
	ErrorMessage string          `json:"errorMessage,omitempty"`
}

func scanSyncRun(row scanner) (SyncRun, error) {
	var r SyncRun
	var dryRun int
	var stats []byte
	err := row.Scan(&r.ID, &r.PairID, &r.TriggerType, &r.Mode, &dryRun,
		&r.Status, &r.StartedAt, &r.FinishedAt, &stats, &r.ErrorMessage)
	r.DryRun = dryRun != 0
	r.Stats = json.RawMessage(stats)
	return r, err
}

// SyncRuns lists the newest runs of a sync pair, at most limit rows.
func (s *Store) SyncRuns(pairID string, limit int) ([]SyncRun, error) {
	rows, err := s.db.Query(`SELECT `+syncRunColumns+
		` FROM sync_runs WHERE pair_id = ? ORDER BY started_at DESC LIMIT ?`,
		pairID, limit)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []SyncRun{}
	for rows.Next() {
		r, err := scanSyncRun(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, r)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	return out, nil
}

// --- shared lookup ---

// lookupByIDOrName finds one row in table by exact id, falling back to a
// case-insensitive name match. scanFn must store the scanned row.
func lookupByIDOrName(s *Store, table, columns, idOrName, label string, scanFn func(scanner) error) error {
	err := scanFn(s.db.QueryRow(`SELECT `+columns+` FROM `+table+` WHERE id = ?`, idOrName))
	if err == nil {
		return nil
	}
	if !errors.Is(err, sql.ErrNoRows) {
		return err
	}

	rows, err := s.db.Query(
		`SELECT `+columns+` FROM `+table+` WHERE name = ? COLLATE NOCASE`, idOrName)
	if err != nil {
		return err
	}
	defer rows.Close()
	matches := 0
	for rows.Next() {
		if err := scanFn(rows); err != nil {
			return err
		}
		matches++
	}
	if err := rows.Err(); err != nil {
		return err
	}
	switch matches {
	case 0:
		return fmt.Errorf("%s %q: %w", label, idOrName, ErrNotFound)
	case 1:
		return nil
	default:
		return fmt.Errorf("%s name %q is ambiguous; use its id", label, idOrName)
	}
}
