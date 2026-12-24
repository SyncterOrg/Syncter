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
// file already exists at path. Any failure after the file was created removes
// the database and its journal.
func Create(path, serverURL string) error {
	if _, err := os.Stat(path); err == nil {
		return fmt.Errorf("Syncter database already exists at %s", path)
	} else if !os.IsNotExist(err) {
		return fmt.Errorf("create database: %w", err)
	}
	if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
		return fmt.Errorf("create database: %w", err)
	}
	db, err := sql.Open("sqlite3", "file:"+path+"?_busy_timeout=5000")
	if err != nil {
		return fmt.Errorf("create database: %w", err)
	}
	db.SetMaxOpenConns(1)
	fail := func(err error) error {
		db.Close()
		os.Remove(path)
		os.Remove(path + "-journal")
		return fmt.Errorf("create database: %w", err)
	}

	if serverURL == "" {
		serverURL = DefaultServerURL
	}

	tx, err := db.Begin()
	if err != nil {
		return fail(err)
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
// missing.
func OpenOrCreate(path, serverURL string) (*Store, error) {
	if _, err := os.Stat(path); err != nil {
		if !os.IsNotExist(err) {
			return nil, err
		}
		if err := Create(path, serverURL); err != nil {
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
