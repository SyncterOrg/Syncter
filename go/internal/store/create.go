package store

import (
	"database/sql"
	_ "embed"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
)

//go:embed schema.sql
var freshSchema string

// DefaultServerURL is the hosted server, for a device that names no other one. It
// matches the app's RuntimeConfig.syncServerUrl default. Development and tests name
// their server in SYNCTER_SERVER_URL.
const DefaultServerURL = "https://api.syncter.com"

// Create builds a fresh current-schema database at path and records serverURL in
// sync_sessions (DefaultServerURL when serverURL is empty). It fails when a
// file already exists at path. A failure leaves an empty file, which OpenOrCreate
// fills later: another process may be creating the same database.
func Create(path, serverURL string) error {
	if _, err := os.Stat(path); err == nil {
		return fmt.Errorf("Syncter database already exists at %s", path)
	} else if !os.IsNotExist(err) {
		return fmt.Errorf("create database: %w", err)
	}
	return create(path, serverURL)
}

// create makes the tables in one transaction, unless another process did it first.
func create(path, serverURL string) error {
	if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
		return fmt.Errorf("create database: %w", err)
	}
	db, err := sql.Open("sqlite3", dsn(path))
	if err != nil {
		return fmt.Errorf("create database: %w", err)
	}
	db.SetMaxOpenConns(1)
	fail := func(err error) error {
		db.Close()
		return fmt.Errorf("create database: %w", err)
	}

	if serverURL == "" {
		serverURL = DefaultServerURL
	}

	tx, err := db.Begin()
	if err != nil {
		return fail(err)
	}
	var version int
	if err := tx.QueryRow("PRAGMA user_version").Scan(&version); err != nil {
		tx.Rollback()
		return fail(err)
	}
	if version > 0 {
		tx.Rollback()
		return db.Close()
	}
	for _, line := range strings.Split(freshSchema, "\n") {
		stmt := strings.TrimSpace(line)
		if stmt == "" || strings.HasPrefix(stmt, "--") {
			continue
		}
		if _, err := tx.Exec(stmt); err != nil {
			tx.Rollback()
			return fail(err)
		}
	}
	if _, err := tx.Exec(
		`INSERT INTO sync_sessions (id, server_url) VALUES (1, ?)`,
		serverURL); err != nil {
		tx.Rollback()
		return fail(err)
	}
	if _, err := tx.Exec(fmt.Sprintf(
		`PRAGMA user_version = %d`, SupportedSchemaVersion)); err != nil {
		tx.Rollback()
		return fail(err)
	}
	if err := tx.Commit(); err != nil {
		return fail(err)
	}
	if err := db.Close(); err != nil {
		return fail(err)
	}
	return nil
}

// OpenOrCreate opens the database at path, creating it first when the file is
// missing or empty.
func OpenOrCreate(path, serverURL string) (*Store, error) {
	info, err := os.Stat(path)
	if err != nil && !os.IsNotExist(err) {
		return nil, err
	}
	if err != nil || info.Size() == 0 {
		if err := create(path, serverURL); err != nil {
			return nil, err
		}
	}
	return Open(path)
}

// ServerURL returns the server URL stored in sync_sessions. It returns an
// empty string when the row is missing.
func (s *Store) ServerURL() (string, error) {
	var url string
	err := s.db.QueryRow(
		`SELECT server_url FROM sync_sessions WHERE id = 1`).Scan(&url)
	if errors.Is(err, sql.ErrNoRows) {
		return "", nil
	}
	if err != nil {
		return "", err
	}
	return url, nil
}
