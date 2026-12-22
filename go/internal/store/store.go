// Package store reads and modifies the Syncter desktop app's local SQLite
// database.
package store

import (
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/ignore"
	_ "github.com/mattn/go-sqlite3"
)

// SupportedSchemaVersion is the newest database schema version this CLI
// understands.
const SupportedSchemaVersion = 14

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

	filesOnce sync.Once
	filesErr  error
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
	// A transaction takes the write lock before it reads, so one that started
	// beside another process's write waits for it instead of failing.
	db, err := sql.Open("sqlite3", "file:"+path+"?_busy_timeout=5000&_txlock=immediate")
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

const repositoryColumns = `id, name, path, COALESCE(rclone_config, ''), type, remote_name, default_compression, COALESCE(connection_id, ''), COALESCE(exclude_json, '{}')`

// Repository is a backup repository row.
type Repository struct {
	ID                 string          `json:"id"`
	Name               string          `json:"name"`
	Path               string          `json:"path"`
	RcloneConfig       string          `json:"rcloneConfig,omitempty"`
	Type               string          `json:"type"`
	RemoteName         string          `json:"remoteName"`
	DefaultCompression string          `json:"defaultCompression"`
	ConnectionID       string          `json:"connectionId,omitempty"`
	ExcludeJSON        json.RawMessage `json:"excludeRules"`
}

func scanRepository(row scanner) (Repository, error) {
	var r Repository
	var excludeJSON []byte
	err := row.Scan(&r.ID, &r.Name, &r.Path, &r.RcloneConfig, &r.Type,
		&r.RemoteName, &r.DefaultCompression, &r.ConnectionID, &excludeJSON)
	r.ExcludeJSON = json.RawMessage(excludeJSON)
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
			(id, name, path, password, rclone_config, type, remote_name, default_compression, connection_id, exclude_json)
		VALUES (?, ?, ?, '', NULLIF(?, ''), ?, ?, ?, NULLIF(?, ''), ?)
		ON CONFLICT(id) DO UPDATE SET
			name = excluded.name,
			path = excluded.path,
			rclone_config = excluded.rclone_config,
			type = excluded.type,
			remote_name = excluded.remote_name,
			default_compression = excluded.default_compression,
			connection_id = excluded.connection_id,
			exclude_json = excluded.exclude_json`,
		r.ID, r.Name, r.Path, r.RcloneConfig, r.Type, r.RemoteName,
		r.DefaultCompression, r.ConnectionID, pairJSONObject(r.ExcludeJSON))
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

// UpdateRepositoryRcloneConfig rewrites the rclone config of the repository
// whose remote name and path match the given values (trimmed on both sides).
// It reports whether a row was updated.
func (s *Store) UpdateRepositoryRcloneConfig(remoteName, path, rcloneConfig string) (bool, error) {
	if err := s.checkWritable(); err != nil {
		return false, err
	}
	res, err := s.db.Exec(
		`UPDATE repositories SET rclone_config = ?
		 WHERE trim(remote_name) = trim(?) AND trim(path) = trim(?)`,
		rcloneConfig, remoteName, path)
	if err != nil {
		return false, err
	}
	n, err := res.RowsAffected()
	if err != nil {
		return false, err
	}
	return n > 0, nil
}

// RemoveRepositorySnapshotData deletes the cached snapshot summaries of a
// repository. Missing rows are not an error.
func (s *Store) RemoveRepositorySnapshotData(repositoryID string) error {
	if err := s.checkWritable(); err != nil {
		return err
	}
	_, err := s.db.Exec(
		`DELETE FROM repository_snapshot_store WHERE repository_id = ?`,
		repositoryID)
	return err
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

// ConnectionRcloneConfig returns the rclone config (OAuth tokens) of a
// connection. It returns ErrNotFound (wrapped) when no row matches.
func (s *Store) ConnectionRcloneConfig(id string) (string, error) {
	var config string
	err := s.db.QueryRow(
		`SELECT rclone_config FROM connections WHERE id = ?`, id).Scan(&config)
	if errors.Is(err, sql.ErrNoRows) {
		return "", fmt.Errorf("connection %q: %w", id, ErrNotFound)
	}
	if err != nil {
		return "", err
	}
	return config, nil
}

// UpdateConnectionRcloneConfig replaces a connection's rclone config and
// bumps updated_at. It returns ErrNotFound (wrapped) when no row was
// updated.
func (s *Store) UpdateConnectionRcloneConfig(id, rcloneConfig string) error {
	if err := s.checkWritable(); err != nil {
		return err
	}
	res, err := s.db.Exec(
		`UPDATE connections SET rclone_config = ?, updated_at = ? WHERE id = ?`,
		rcloneConfig, time.Now().UnixMilli(), id)
	if err != nil {
		return err
	}
	n, err := res.RowsAffected()
	if err != nil {
		return err
	}
	if n == 0 {
		return fmt.Errorf("connection %q: %w", id, ErrNotFound)
	}
	return nil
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

// activityLedgerKey is the app_preferences key holding the activity ledger
// JSON array.
const activityLedgerKey = "activity_ledger_v1"

// ActivitySkippedFile is one skipped file stored with a backup activity
// entry, shaped like the app's BackupPathIssue.
type ActivitySkippedFile struct {
	Path   string `json:"path"`
	Reason string `json:"reason"`
}

// ActivityEntry is one entry prepended to the activity ledger.
type ActivityEntry struct {
	RepositoryID string `json:"repositoryId"`
	Kind         string `json:"kind"`
	Status       string `json:"status"`
	Title        string `json:"title"`
	Detail       string `json:"detail"`
	// RunComplete marks an entry that reports a finished backup run. Pause,
	// cancel and interruption notices are activity entries too, but they must
	// not count as a run that found no problem.
	RunComplete    bool             `json:"-"`
	IgnoreProblems []ignore.Problem `json:"-"`
	// IgnoreProblemsCount is the exact total when the ignore-problems list
	// was capped; the ledger key is ignoreProblemsCount.
	IgnoreProblemsCount int                   `json:"-"`
	SkippedCount        int                   `json:"-"`
	Skipped             []ActivitySkippedFile `json:"-"`
	EmptySources        []string              `json:"-"`
}

// RecordActivity prepends an entry to the activity ledger preference
// (activity_ledger_v1), a JSON array shaped like the Dart
// ActivityLedgerService. Unknown fields of existing entries are preserved and
// the ledger is capped at the newest 200 entries.
func (s *Store) RecordActivity(e ActivityEntry) error {
	if err := s.checkWritable(); err != nil {
		return err
	}
	tx, err := s.db.Begin()
	if err != nil {
		return err
	}
	rollback := func(err error) error {
		tx.Rollback()
		return err
	}

	entries := []any{}
	var raw string
	err = tx.QueryRow(
		`SELECT "value" FROM app_preferences WHERE "key" = ?`,
		activityLedgerKey).Scan(&raw)
	switch {
	case err == nil:
		var parsed []any
		if jsonErr := json.Unmarshal([]byte(raw), &parsed); jsonErr == nil && parsed != nil {
			entries = parsed
		}
	case errors.Is(err, sql.ErrNoRows):
		// Missing ledger starts empty.
	default:
		return rollback(err)
	}

	now := time.Now()
	entry := map[string]any{
		"id":           strconv.FormatInt(now.UnixMicro(), 10),
		"repositoryId": e.RepositoryID,
		"kind":         e.Kind,
		"status":       e.Status,
		"title":        e.Title,
		"detail":       e.Detail,
		"occurredAt":   now.Format("2006-01-02T15:04:05.000000"),
	}
	if e.RunComplete {
		entry["runComplete"] = true
	}
	if len(e.IgnoreProblems) > 0 {
		entry["ignoreProblems"] = e.IgnoreProblems
		if e.IgnoreProblemsCount > 0 {
			entry["ignoreProblemsCount"] = e.IgnoreProblemsCount
		}
	}
	if e.SkippedCount > 0 || len(e.Skipped) > 0 || len(e.EmptySources) > 0 {
		entry["skippedCount"] = e.SkippedCount
		entry["skipped"] = e.Skipped
		entry["emptySources"] = e.EmptySources
	}
	entries = append([]any{entry}, entries...)
	if len(entries) > 200 {
		entries = entries[:200]
	}
	data, err := json.Marshal(entries)
	if err != nil {
		return rollback(err)
	}
	if _, err := tx.Exec(`
		INSERT INTO app_preferences ("key", "value") VALUES (?, ?)
		ON CONFLICT("key") DO UPDATE SET "value" = excluded."value"`,
		activityLedgerKey, string(data)); err != nil {
		return rollback(err)
	}
	return tx.Commit()
}

// SyncPolicies returns every sync policy preference (keys prefixed with
// 'sync_policy::') keyed by repository id. Rows whose value is not valid JSON
// are skipped.
func (s *Store) SyncPolicies() (map[string]json.RawMessage, error) {
	rows, err := s.db.Query(
		`SELECT "key", "value" FROM app_preferences WHERE "key" LIKE 'sync_policy::%'`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := map[string]json.RawMessage{}
	for rows.Next() {
		var key, value string
		if err := rows.Scan(&key, &value); err != nil {
			return nil, err
		}
		if !json.Valid([]byte(value)) {
			continue
		}
		out[strings.TrimPrefix(key, "sync_policy::")] = json.RawMessage(value)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	return out, nil
}

// --- sync pairs ---

const syncPairColumns = `id, repository_id, name, mode, enabled, schedule_type, interval_minutes, status, sources_json, destinations_json, COALESCE(last_run_id, ''), updated_at, include_source_folder, COALESCE(destination_prefix, ''), filters_json, debounce_seconds, COALESCE(conflict_policy, ''), COALESCE(conflict_suffix, ''), max_delete_count, max_delete_percent, trash_enabled, COALESCE(trash_path, ''), trash_retention_days, COALESCE(encryption_mode, ''), COALESCE(crypt_key_id, ''), COALESCE(network_constraint, ''), battery_aware, charging_only, needs_resync, created_at, COALESCE(exclude_json, '{}')`

// SyncPair is a scheduled sync configuration row.
type SyncPair struct {
	ID                  string          `json:"id"`
	RepositoryID        string          `json:"repositoryId"`
	Name                string          `json:"name"`
	Mode                string          `json:"mode"`
	Enabled             bool            `json:"enabled"`
	ScheduleType        string          `json:"scheduleType"`
	IntervalMinutes     int             `json:"intervalMinutes"`
	Status              string          `json:"status"`
	Sources             json.RawMessage `json:"sources"`
	Destinations        json.RawMessage `json:"destinations"`
	LastRunID           string          `json:"lastRunId,omitempty"`
	UpdatedAt           int64           `json:"updatedAt"`
	IncludeSourceFolder bool            `json:"includeSourceFolder"`
	DestinationPrefix   string          `json:"destinationPrefix"`
	Filters             json.RawMessage `json:"filters"`
	DebounceSeconds     int             `json:"debounceSeconds"`
	ConflictPolicy      string          `json:"conflictPolicy"`
	ConflictSuffix      string          `json:"conflictSuffix"`
	MaxDeleteCount      int             `json:"maxDeleteCount"`
	MaxDeletePercent    float64         `json:"maxDeletePercent"`
	TrashEnabled        bool            `json:"trashEnabled"`
	TrashPath           string          `json:"trashPath"`
	TrashRetentionDays  int             `json:"trashRetentionDays"`
	EncryptionMode      string          `json:"encryptionMode"`
	CryptKeyID          string          `json:"cryptKeyId,omitempty"`
	NetworkConstraint   string          `json:"networkConstraint"`
	BatteryAware        bool            `json:"batteryAware"`
	ChargingOnly        bool            `json:"chargingOnly"`
	NeedsResync         bool            `json:"needsResync"`
	CreatedAt           int64           `json:"createdAt"`
	ExcludeJSON         json.RawMessage `json:"excludeRules"`
}

func scanSyncPair(row scanner) (SyncPair, error) {
	var p SyncPair
	var enabled, includeSourceFolder, trashEnabled, batteryAware, chargingOnly, needsResync int
	var sources, destinations, filters, excludes []byte
	err := row.Scan(&p.ID, &p.RepositoryID, &p.Name, &p.Mode, &enabled,
		&p.ScheduleType, &p.IntervalMinutes, &p.Status, &sources, &destinations,
		&p.LastRunID, &p.UpdatedAt, &includeSourceFolder, &p.DestinationPrefix,
		&filters, &p.DebounceSeconds, &p.ConflictPolicy, &p.ConflictSuffix,
		&p.MaxDeleteCount, &p.MaxDeletePercent, &trashEnabled, &p.TrashPath,
		&p.TrashRetentionDays, &p.EncryptionMode, &p.CryptKeyID,
		&p.NetworkConstraint, &batteryAware, &chargingOnly,
		&needsResync, &p.CreatedAt, &excludes)
	p.Enabled = enabled != 0
	p.IncludeSourceFolder = includeSourceFolder != 0
	p.TrashEnabled = trashEnabled != 0
	p.BatteryAware = batteryAware != 0
	p.ChargingOnly = chargingOnly != 0
	p.NeedsResync = needsResync != 0
	p.Sources = json.RawMessage(sources)
	p.Destinations = json.RawMessage(destinations)
	p.Filters = json.RawMessage(filters)
	p.ExcludeJSON = json.RawMessage(excludes)
	return p, err
}

// HiddenPairPrefix starts the IDs of the pairs the engine keeps for itself
// (the one-way copy behind a pinned folder). The app's own pair IDs are UUIDs.
// The app's pair lists skip the same prefix.
const HiddenPairPrefix = "pin-"

// SyncPairs lists the person's sync pairs ordered by name. Hidden pairs are
// left out; SyncPair still finds one by its ID.
func (s *Store) SyncPairs() ([]SyncPair, error) {
	return s.syncPairs(`substr(id, 1, ?) <> ?`)
}

// HiddenSyncPairs lists the pairs the engine keeps for itself. Only the
// scheduler asks for them; they belong in no list a person sees.
func (s *Store) HiddenSyncPairs() ([]SyncPair, error) {
	return s.syncPairs(`substr(id, 1, ?) = ?`)
}

func (s *Store) syncPairs(hiddenTest string) ([]SyncPair, error) {
	rows, err := s.db.Query(`SELECT `+syncPairColumns+
		` FROM sync_pairs WHERE `+hiddenTest+` ORDER BY name COLLATE NOCASE`,
		len(HiddenPairPrefix), HiddenPairPrefix)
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

// UpdateSyncPairRunState records the outcome of a sync run on the pair: the
// status, the last run id (an empty lastRunID keeps the previous value) and,
// when needsResync is non-nil, the needs_resync flag. updated_at is left
// untouched because the app's cloud metadata sync uses it. It returns
// ErrNotFound (wrapped) when no row was updated.
func (s *Store) UpdateSyncPairRunState(id, status, lastRunID string, needsResync *bool) error {
	if err := s.checkWritable(); err != nil {
		return err
	}
	var (
		res sql.Result
		err error
	)
	if needsResync == nil {
		res, err = s.db.Exec(
			`UPDATE sync_pairs
			 SET status = ?, last_run_id = COALESCE(NULLIF(?, ''), last_run_id)
			 WHERE id = ?`,
			status, lastRunID, id)
	} else {
		var flag int
		if *needsResync {
			flag = 1
		}
		res, err = s.db.Exec(
			`UPDATE sync_pairs
			 SET status = ?, last_run_id = COALESCE(NULLIF(?, ''), last_run_id),
			     needs_resync = ?
			 WHERE id = ?`,
			status, lastRunID, flag, id)
	}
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

// pairJSONArray returns the JSON for a sync pair JSON column, defaulting to
// an empty array when the value is empty (as the app's _encodeJson does). It
// is a string because a []byte is stored as a BLOB, which Drift cannot read
// from these TEXT columns: the app would skip the pair as corrupt.
func pairJSONArray(raw json.RawMessage) string {
	if len(strings.TrimSpace(string(raw))) == 0 {
		return "[]"
	}
	return string(raw)
}

// pairJSONObject returns the JSON for an exclude_rules column, defaulting to
// an empty rules object when the caller left it empty.
func pairJSONObject(raw json.RawMessage) string {
	trimmed := strings.TrimSpace(string(raw))
	if trimmed == "" || trimmed == "null" {
		return "{}"
	}
	return trimmed
}

// SaveSyncPair inserts a sync pair or updates every column except id and
// created_at when the id already exists, mirroring the app's
// SyncPairService.save. A tombstone whose deleted_at is not older than
// UpdatedAt wins: the write is dropped so a stale payload cannot resurrect a
// deleted pair; otherwise the tombstone is removed first. An existing row
// keeps its original created_at. Empty JSON columns are stored as '[]' and
// empty CryptKeyID/LastRunID are stored as NULL.
func (s *Store) SaveSyncPair(p SyncPair) error {
	if err := s.checkWritable(); err != nil {
		return err
	}
	tx, err := s.db.Begin()
	if err != nil {
		return err
	}
	rollback := func(err error) error {
		tx.Rollback()
		return err
	}

	var deletedAt int64
	err = tx.QueryRow(
		`SELECT deleted_at FROM sync_pair_tombstones WHERE id = ?`, p.ID).Scan(&deletedAt)
	switch {
	case err == nil:
		if p.UpdatedAt <= deletedAt {
			// A stale run or cloud payload must not resurrect a deleted pair.
			tx.Rollback()
			return nil
		}
		if _, err := tx.Exec(
			`DELETE FROM sync_pair_tombstones WHERE id = ?`, p.ID); err != nil {
			return rollback(err)
		}
	case errors.Is(err, sql.ErrNoRows):
		// No tombstone, the save may proceed.
	default:
		return rollback(err)
	}

	var createdAt int64
	err = tx.QueryRow(
		`SELECT created_at FROM sync_pairs WHERE id = ?`, p.ID).Scan(&createdAt)
	switch {
	case err == nil:
		p.CreatedAt = createdAt
	case errors.Is(err, sql.ErrNoRows):
		// New pair keeps the caller's created_at.
	default:
		return rollback(err)
	}

	var enabled, includeSourceFolder, trashEnabled, batteryAware, chargingOnly, needsResync int
	if p.Enabled {
		enabled = 1
	}
	if p.IncludeSourceFolder {
		includeSourceFolder = 1
	}
	if p.TrashEnabled {
		trashEnabled = 1
	}
	if p.BatteryAware {
		batteryAware = 1
	}
	if p.ChargingOnly {
		chargingOnly = 1
	}
	if p.NeedsResync {
		needsResync = 1
	}
	var lastRunID, cryptKeyID any
	if p.LastRunID != "" {
		lastRunID = p.LastRunID
	}
	if p.CryptKeyID != "" {
		cryptKeyID = p.CryptKeyID
	}

	_, err = tx.Exec(`
		INSERT INTO sync_pairs
			(id, repository_id, name, mode, enabled, schedule_type, interval_minutes,
			 status, sources_json, destinations_json, last_run_id, updated_at,
			 include_source_folder, destination_prefix, filters_json, debounce_seconds,
			 conflict_policy, conflict_suffix, max_delete_count, max_delete_percent,
			 trash_enabled, trash_path, trash_retention_days, encryption_mode,
			 crypt_key_id, network_constraint, battery_aware, charging_only,
			 needs_resync, created_at, exclude_json)
		VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
		ON CONFLICT(id) DO UPDATE SET
			repository_id = excluded.repository_id,
			name = excluded.name,
			mode = excluded.mode,
			enabled = excluded.enabled,
			schedule_type = excluded.schedule_type,
			interval_minutes = excluded.interval_minutes,
			status = excluded.status,
			sources_json = excluded.sources_json,
			destinations_json = excluded.destinations_json,
			last_run_id = excluded.last_run_id,
			updated_at = excluded.updated_at,
			include_source_folder = excluded.include_source_folder,
			destination_prefix = excluded.destination_prefix,
			filters_json = excluded.filters_json,
			debounce_seconds = excluded.debounce_seconds,
			conflict_policy = excluded.conflict_policy,
			conflict_suffix = excluded.conflict_suffix,
			max_delete_count = excluded.max_delete_count,
			max_delete_percent = excluded.max_delete_percent,
			trash_enabled = excluded.trash_enabled,
			trash_path = excluded.trash_path,
			trash_retention_days = excluded.trash_retention_days,
			encryption_mode = excluded.encryption_mode,
			crypt_key_id = excluded.crypt_key_id,
			network_constraint = excluded.network_constraint,
			battery_aware = excluded.battery_aware,
			charging_only = excluded.charging_only,
			needs_resync = excluded.needs_resync,
			exclude_json = excluded.exclude_json`,
		p.ID, p.RepositoryID, p.Name, p.Mode, enabled, p.ScheduleType,
		p.IntervalMinutes, p.Status, pairJSONArray(p.Sources),
		pairJSONArray(p.Destinations), lastRunID, p.UpdatedAt, includeSourceFolder,
		p.DestinationPrefix, pairJSONArray(p.Filters), p.DebounceSeconds,
		p.ConflictPolicy, p.ConflictSuffix, p.MaxDeleteCount, p.MaxDeletePercent,
		trashEnabled, p.TrashPath, p.TrashRetentionDays, p.EncryptionMode,
		cryptKeyID, p.NetworkConstraint, batteryAware, chargingOnly,
		needsResync, p.CreatedAt, pairJSONObject(p.ExcludeJSON))
	if err != nil {
		return rollback(err)
	}
	return tx.Commit()
}

// DeleteSyncPair removes a sync pair together with its runs and conflicts
// and records a tombstone so a stale save cannot resurrect it, mirroring the
// app's SyncPairService.delete. Files on disk are not touched.
func (s *Store) DeleteSyncPair(id string, deletedAt time.Time) error {
	if err := s.checkWritable(); err != nil {
		return err
	}
	tx, err := s.db.Begin()
	if err != nil {
		return err
	}
	rollback := func(err error) error {
		tx.Rollback()
		return err
	}
	for _, query := range []string{
		`DELETE FROM sync_conflicts WHERE pair_id = ?`,
		`DELETE FROM sync_runs WHERE pair_id = ?`,
		`DELETE FROM sync_pairs WHERE id = ?`,
	} {
		if _, err := tx.Exec(query, id); err != nil {
			return rollback(err)
		}
	}
	if _, err := tx.Exec(`
		INSERT INTO sync_pair_tombstones (id, deleted_at) VALUES (?, ?)
		ON CONFLICT(id) DO UPDATE SET deleted_at = excluded.deleted_at`,
		id, deletedAt.UnixMilli()); err != nil {
		return rollback(err)
	}
	return tx.Commit()
}

// --- sync runs ---

const syncRunColumns = `id, pair_id, trigger_type, mode, dry_run, status, started_at, COALESCE(finished_at, 0), stats_json, COALESCE(error_message, ''), COALESCE(heartbeat_at, 0)`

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
	HeartbeatAt  int64           `json:"heartbeatAt,omitempty"`
}

func scanSyncRun(row scanner) (SyncRun, error) {
	var r SyncRun
	var dryRun int
	var stats []byte
	err := row.Scan(&r.ID, &r.PairID, &r.TriggerType, &r.Mode, &dryRun,
		&r.Status, &r.StartedAt, &r.FinishedAt, &stats, &r.ErrorMessage,
		&r.HeartbeatAt)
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

// SaveSyncRun inserts a sync run or updates every column except id and
// attempt when the id already exists. FinishedAt/HeartbeatAt of 0 and an empty
// ErrorMessage are stored as NULL; empty stats become '{}'; an empty
// TriggerType is stored as 'manual'.
func (s *Store) SaveSyncRun(r SyncRun) error {
	if err := s.checkWritable(); err != nil {
		return err
	}
	return saveSyncRun(s.db, r)
}

func saveSyncRun(db execer, r SyncRun) error {
	trigger := r.TriggerType
	if trigger == "" {
		trigger = "manual"
	}
	stats := strings.TrimSpace(string(r.Stats))
	if stats == "" {
		stats = "{}"
	}
	var dryRun int
	if r.DryRun {
		dryRun = 1
	}
	var finishedAt any
	if r.FinishedAt != 0 {
		finishedAt = r.FinishedAt
	}
	var heartbeatAt any
	if r.HeartbeatAt != 0 {
		heartbeatAt = r.HeartbeatAt
	}
	var errorMessage any
	if r.ErrorMessage != "" {
		errorMessage = r.ErrorMessage
	}
	_, err := db.Exec(`
		INSERT INTO sync_runs
			(id, pair_id, trigger_type, mode, dry_run, status, started_at,
			 finished_at, heartbeat_at, attempt, stats_json, error_message)
		VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, 1, ?, ?)
		ON CONFLICT(id) DO UPDATE SET
			pair_id = excluded.pair_id,
			trigger_type = excluded.trigger_type,
			mode = excluded.mode,
			dry_run = excluded.dry_run,
			status = excluded.status,
			started_at = excluded.started_at,
			finished_at = excluded.finished_at,
			heartbeat_at = excluded.heartbeat_at,
			stats_json = excluded.stats_json,
			error_message = excluded.error_message`,
		r.ID, r.PairID, trigger, r.Mode, dryRun, r.Status, r.StartedAt,
		finishedAt, heartbeatAt, stats, errorMessage)
	return err
}

// StartSyncRun records a new run and marks its pair as syncing, unless a run of
// the pair is still live: then it changes nothing and reports false. The check
// and the insert are one step, so of two processes only one starts the pair.
func (s *Store) StartSyncRun(r SyncRun, staleAfter time.Duration) (bool, error) {
	if err := s.checkWritable(); err != nil {
		return false, err
	}
	tx, err := s.db.Begin()
	if err != nil {
		return false, err
	}
	defer tx.Rollback()
	if err := settleSyncRuns(tx, r.PairID, staleAfter); err != nil {
		return false, err
	}
	var live bool
	if err := tx.QueryRow(
		`SELECT EXISTS (SELECT 1 FROM sync_runs WHERE pair_id = ? AND status = 'running')`,
		r.PairID).Scan(&live); err != nil || live {
		return false, err
	}
	if err := saveSyncRun(tx, r); err != nil {
		return false, err
	}
	if _, err := tx.Exec(`UPDATE sync_pairs SET status = 'syncing' WHERE id = ?`, r.PairID); err != nil {
		return false, err
	}
	return true, tx.Commit()
}

// liveSyncRun is the test for a running run whose process is still there. The
// distance counts in both directions: a clock that was turned back must not
// keep a dead run alive until it has caught up.
const liveSyncRun = `status = 'running' AND ABS(COALESCE(heartbeat_at, started_at) - ?) <= ?`

// SettleSyncRuns ends the running runs of a pair whose process is gone: they
// become interrupted and the pair idle again.
func (s *Store) SettleSyncRuns(pairID string, staleAfter time.Duration) error {
	if err := s.checkWritable(); err != nil {
		return err
	}
	tx, err := s.db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	if err := settleSyncRuns(tx, pairID, staleAfter); err != nil {
		return err
	}
	return tx.Commit()
}

func settleSyncRuns(tx *sql.Tx, pairID string, staleAfter time.Duration) error {
	now := time.Now().UnixMilli()
	if _, err := tx.Exec(
		`UPDATE sync_runs SET status = 'interrupted', finished_at = ?
		 WHERE pair_id = ? AND status = 'running' AND NOT (`+liveSyncRun+`)`,
		now, pairID, now, staleAfter.Milliseconds()); err != nil {
		return err
	}
	_, err := tx.Exec(
		`UPDATE sync_pairs SET status = 'idle' WHERE id = ? AND status = 'syncing'
		 AND NOT EXISTS (SELECT 1 FROM sync_runs WHERE pair_id = sync_pairs.id AND status = 'running')`,
		pairID)
	return err
}

// LatestSyncRun returns the newest run of a sync pair that was not a dry run.
// ok is false when there is none. Newest is the one recorded last: started_at
// lies in the future after the clock was turned back.
func (s *Store) LatestSyncRun(pairID string) (SyncRun, bool, error) {
	return s.oneSyncRun(`pair_id = ? AND dry_run = 0 ORDER BY rowid DESC LIMIT 1`, pairID)
}

// ActiveSyncRun returns the run of a sync pair that is going on now, in this
// or another process: its last heartbeat is no older than staleAfter. ok is
// false when there is none.
func (s *Store) ActiveSyncRun(pairID string, staleAfter time.Duration) (SyncRun, bool, error) {
	return s.oneSyncRun(`pair_id = ? AND `+liveSyncRun+` LIMIT 1`,
		pairID, time.Now().UnixMilli(), staleAfter.Milliseconds())
}

func (s *Store) oneSyncRun(where string, args ...any) (SyncRun, bool, error) {
	r, err := scanSyncRun(s.db.QueryRow(`SELECT `+syncRunColumns+` FROM sync_runs WHERE `+where, args...))
	if errors.Is(err, sql.ErrNoRows) {
		return SyncRun{}, false, nil
	}
	if err != nil {
		return SyncRun{}, false, err
	}
	return r, true, nil
}

// PruneHistory deletes finished runs and backup jobs that started before
// cutoff. The newest run of each pair and the newest job of each backup stay:
// they say when the next one is due.
func (s *Store) PruneHistory(cutoff time.Time) (int64, error) {
	if err := s.checkWritable(); err != nil {
		return 0, err
	}
	var deleted int64
	for _, query := range []string{
		`DELETE FROM sync_runs
		 WHERE started_at < ? AND status NOT IN ('running', 'queued')
		   AND rowid NOT IN (SELECT MAX(rowid) FROM sync_runs GROUP BY pair_id)
		   AND rowid NOT IN (SELECT MAX(rowid) FROM sync_runs WHERE dry_run = 0 GROUP BY pair_id)`,
		`DELETE FROM sync_jobs
		 WHERE created_at < ? AND status IN ('done', 'failed', 'dead', 'cancelled')
		   AND rowid NOT IN (SELECT MAX(rowid) FROM sync_jobs GROUP BY repository_id)`,
	} {
		res, err := s.db.Exec(query, cutoff.UnixMilli())
		if err != nil {
			return deleted, err
		}
		n, _ := res.RowsAffected()
		deleted += n
	}
	return deleted, nil
}

// SyncConflict is a file conflict recorded during a sync run. Resolution is
// "unresolved" until the user keeps a side or dismisses it; DetectedAt is the
// start of the run that recorded the conflict (0 when that run is gone).
type SyncConflict struct {
	ID             string `json:"id"`
	PairID         string `json:"pairId"`
	RunID          string `json:"runId"`
	Path           string `json:"path"`
	LocalMetaJSON  string `json:"localMetaJson"`
	RemoteMetaJSON string `json:"remoteMetaJson"`
	Resolution     string `json:"resolution,omitempty"`
	ResolvedAt     int64  `json:"resolvedAt,omitempty"`
	DetectedAt     int64  `json:"detectedAt,omitempty"`
}

// execer is satisfied by *sql.DB and *sql.Tx.
type execer interface {
	Exec(query string, args ...any) (sql.Result, error)
}

// SaveSyncConflict inserts a conflict or resets an existing row to the
// 'unresolved' state with no resolution timestamp. Empty metadata becomes
// '{}'.
func (s *Store) SaveSyncConflict(c SyncConflict) error {
	if err := s.checkWritable(); err != nil {
		return err
	}
	return saveSyncConflict(s.db, c)
}

func saveSyncConflict(db execer, c SyncConflict) error {
	local, remote := c.LocalMetaJSON, c.RemoteMetaJSON
	if strings.TrimSpace(local) == "" {
		local = "{}"
	}
	if strings.TrimSpace(remote) == "" {
		remote = "{}"
	}
	_, err := db.Exec(`
		INSERT INTO sync_conflicts
			(id, pair_id, run_id, path, local_meta_json, remote_meta_json,
			 resolution, resolved_at)
		VALUES (?, ?, ?, ?, ?, ?, 'unresolved', NULL)
		ON CONFLICT(id) DO UPDATE SET
			pair_id = excluded.pair_id,
			run_id = excluded.run_id,
			path = excluded.path,
			local_meta_json = excluded.local_meta_json,
			remote_meta_json = excluded.remote_meta_json,
			resolution = 'unresolved',
			resolved_at = NULL`,
		c.ID, c.PairID, c.RunID, c.Path, local, remote)
	return err
}

// ReplaceSyncConflicts stores the conflicts one run found, one row per file. A
// dismissed conflict stays dismissed while its newest copy is the same. With
// complete (the run saw every file) the rows of files that have no copies any
// more are closed.
func (s *Store) ReplaceSyncConflicts(pairID string, found []SyncConflict, complete bool) error {
	if err := s.checkWritable(); err != nil {
		return err
	}
	tx, err := s.db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	stored, err := syncConflicts(tx, pairID)
	if err != nil {
		return err
	}
	open := map[string]SyncConflict{}
	for _, conflict := range found {
		open[conflict.ID] = conflict
	}
	for _, row := range stored {
		now, still := open[row.ID]
		if row.Resolution == "dismissed" && still && row.Path == now.Path {
			delete(open, row.ID)
			continue
		}
		// Closing a dismissed row too lets the next conflict of the file, which
		// may use the same copy names again, show up.
		if waiting := row.Resolution == "" || row.Resolution == "unresolved"; complete && !still && (waiting || row.Resolution == "dismissed") {
			if _, err := tx.Exec(
				`UPDATE sync_conflicts SET resolution = 'resolved', resolved_at = ? WHERE id = ?`,
				time.Now().UnixMilli(), row.ID); err != nil {
				return err
			}
		}
	}
	for _, conflict := range open {
		if err := saveSyncConflict(tx, conflict); err != nil {
			return err
		}
	}
	return tx.Commit()
}

// syncConflictColumns lists the SyncConflict columns with NULLs normalized
// and the detecting run's start time; c and r alias sync_conflicts and
// sync_runs.
const syncConflictColumns = `c.id, c.pair_id, c.run_id, c.path, c.local_meta_json,
	c.remote_meta_json, COALESCE(c.resolution, ''), COALESCE(c.resolved_at, 0),
	COALESCE(r.started_at, 0)`

func scanSyncConflict(row scanner) (SyncConflict, error) {
	var c SyncConflict
	err := row.Scan(&c.ID, &c.PairID, &c.RunID, &c.Path, &c.LocalMetaJSON,
		&c.RemoteMetaJSON, &c.Resolution, &c.ResolvedAt, &c.DetectedAt)
	return c, err
}

// SyncConflicts lists every conflict of a sync pair ordered by path, like the
// app's conflicts().
func (s *Store) SyncConflicts(pairID string) ([]SyncConflict, error) {
	return syncConflicts(s.db, pairID)
}

func syncConflicts(db interface {
	Query(query string, args ...any) (*sql.Rows, error)
}, pairID string) ([]SyncConflict, error) {
	rows, err := db.Query(`
		SELECT `+syncConflictColumns+`
		FROM sync_conflicts c
		LEFT JOIN sync_runs r ON r.id = c.run_id
		WHERE c.pair_id = ?
		ORDER BY c.path`, pairID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []SyncConflict{}
	for rows.Next() {
		c, err := scanSyncConflict(rows)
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

// ResolveSyncConflict records a conflict's resolution at the current time,
// like the app's resolveConflict. It returns ErrNotFound (wrapped) when no
// row matched.
func (s *Store) ResolveSyncConflict(id, resolution string) error {
	if err := s.checkWritable(); err != nil {
		return err
	}
	res, err := s.db.Exec(
		`UPDATE sync_conflicts SET resolution = ?, resolved_at = ? WHERE id = ?`,
		resolution, time.Now().UnixMilli(), id)
	if err != nil {
		return err
	}
	n, err := res.RowsAffected()
	if err != nil {
		return err
	}
	if n == 0 {
		return fmt.Errorf("sync conflict %q: %w", id, ErrNotFound)
	}
	return nil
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
