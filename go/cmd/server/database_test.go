package main

import (
	"crypto/rand"
	"fmt"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"gorm.io/driver/postgres"
	"gorm.io/driver/sqlite"
	"gorm.io/gorm"
)

func TestIsPostgresURL(t *testing.T) {
	cases := map[string]bool{
		"postgres://u:p@h/db":       true,
		"postgresql://u:p@h/db":     true,
		"POSTGRES://u:p@h/db":       true,
		"  postgres://u:p@h/db  ":   false,
		"mysql://u:p@h/db":          false,
		"":                          false,
		"/var/lib/syncter/sync.db":  false,
		"postgres:/missing-slashes": false,
	}
	for raw, want := range cases {
		if got := isPostgresURL(raw); got != want {
			t.Errorf("isPostgresURL(%q) = %v, want %v", raw, got, want)
		}
	}
}

func TestOpenDatabaseKeepsSQLiteByDefault(t *testing.T) {
	path := filepath.Join(t.TempDir(), "sync.db")
	t.Setenv("DATABASE_URL", "")
	t.Setenv("DB_PATH", path)

	db, err := openDatabase()
	if err != nil {
		t.Fatalf("openDatabase: %v", err)
	}
	if _, err := os.Stat(path); err != nil {
		t.Fatalf("SQLite file not created at DB_PATH: %v", err)
	}
	if sqlDB, err := db.DB(); err == nil {
		_ = sqlDB.Close()
	}
}

func TestOpenDatabaseIgnoresNonPostgresURL(t *testing.T) {
	path := filepath.Join(t.TempDir(), "fallback.db")
	t.Setenv("DATABASE_URL", "mysql://user:secret-value@example.invalid/db")
	t.Setenv("DB_PATH", path)

	db, err := openDatabase()
	if err != nil {
		t.Fatalf("openDatabase: %v", err)
	}
	if _, err := os.Stat(path); err != nil {
		t.Fatalf("expected SQLite fallback at DB_PATH: %v", err)
	}
	if sqlDB, err := db.DB(); err == nil {
		_ = sqlDB.Close()
	}
}

func TestOpenDatabaseErrorNeverEchoesURLSecret(t *testing.T) {
	const secret = "pw-never-logged-7f3a"
	// Port 1 refuses connections at once, so the open fails without a real server.
	rawURL := "postgres://syncter:" + secret + "@127.0.0.1:1/syncter?sslmode=disable&connect_timeout=2"
	t.Setenv("DATABASE_URL", rawURL)

	db, err := openDatabase()
	if err == nil {
		if sqlDB, dbErr := db.DB(); dbErr == nil {
			_ = sqlDB.Close()
		}
		t.Fatal("expected connection failure")
	}
	if strings.Contains(err.Error(), secret) || strings.Contains(err.Error(), rawURL) {
		t.Fatalf("error leaks the database URL: %v", err)
	}
}

// TestPostgresAccountLifecycle runs the account schema and the device session
// flow on PostgreSQL. It is skipped unless SYNCTER_TEST_POSTGRES_URL points at a
// throwaway database; the URL holds a password and is never printed.
func TestPostgresAccountLifecycle(t *testing.T) {
	baseURL := strings.TrimSpace(os.Getenv("SYNCTER_TEST_POSTGRES_URL"))
	if !isPostgresURL(baseURL) {
		t.Skip("SYNCTER_TEST_POSTGRES_URL not set; PostgreSQL not run")
	}

	schema := fmt.Sprintf("p9_test_%d", randomSchemaSuffix(t))
	admin, err := gorm.Open(postgres.Open(baseURL), &gorm.Config{})
	if err != nil {
		t.Fatalf("connect for schema setup: %v", err)
	}
	if err := admin.Exec("CREATE SCHEMA " + schema).Error; err != nil {
		t.Fatalf("create schema: %v", err)
	}
	t.Cleanup(func() {
		admin.Exec("DROP SCHEMA IF EXISTS " + schema + " CASCADE")
		if sqlDB, err := admin.DB(); err == nil {
			_ = sqlDB.Close()
		}
	})

	scopedURL := baseURL + "&search_path=" + schema
	if !strings.Contains(baseURL, "?") {
		scopedURL = baseURL + "?search_path=" + schema
	}
	t.Setenv("DATABASE_URL", scopedURL)
	db, err := openDatabase()
	if err != nil {
		t.Fatalf("openDatabase on PostgreSQL: %v", err)
	}
	if err := autoMigrateCore(db); err != nil {
		t.Fatalf("core migrate on PostgreSQL: %v", err)
	}

	s := newAccountTestServerWithDB(t, db)

	first := newSessionTestDevice(t, "Phone")
	key := sessionTestSignInKey(t)
	session := s.signUpForTest(t, "pg@example.com", first, key)
	s.confirmEmailForTest(t, sessionString(t, session, "accessToken"))

	second := newSessionTestDevice(t, "Laptop")
	laptop := s.loginForTest(t, "pg@example.com", second, key)
	refreshed := s.refreshForTest(t, sessionDeviceID(t, laptop), sessionString(t, laptop, "refreshToken"), second)
	accountTestExpectStatus(t, refreshed, http.StatusOK)

	signOut := accountTestDo(t, s.mux, http.MethodPost,
		"/api/v1/accounts/devices/"+sessionDeviceID(t, session)+"/sign-out", nil,
		accountTestMap(t, refreshed)["accessToken"].(string))
	accountTestExpectStatus(t, signOut, http.StatusOK)

	wiped := s.refreshForTest(t, sessionDeviceID(t, session), sessionString(t, session, "refreshToken"), first)
	accountTestExpectStatus(t, wiped, http.StatusUnauthorized)
	if accountTestMap(t, wiped)["code"] != "device_wipe_required" {
		t.Fatalf("signed-out device refresh on PostgreSQL: %s", wiped.Body.String())
	}
}

func randomSchemaSuffix(t *testing.T) uint32 {
	t.Helper()
	raw := make([]byte, 4)
	if _, err := rand.Read(raw); err != nil {
		t.Fatalf("random suffix: %v", err)
	}
	return uint32(raw[0])<<24 | uint32(raw[1])<<16 | uint32(raw[2])<<8 | uint32(raw[3])
}

// TestFreshDatabaseHasNoRemovedTables guards the cleanup of the server-side
// copies of keys and repository data. A new database must not create them.
func TestFreshDatabaseHasNoRemovedTables(t *testing.T) {
	t.Setenv("DATABASE_URL", "")
	t.Setenv("DB_PATH", filepath.Join(t.TempDir(), "fresh.db"))
	db, err := openDatabase()
	if err != nil {
		t.Fatalf("openDatabase: %v", err)
	}
	if err := autoMigrateCore(db); err != nil {
		t.Fatalf("core migrate: %v", err)
	}
	if err := migrateAccountModels(db); err != nil {
		t.Fatalf("account migrate: %v", err)
	}
	for _, table := range []string{"repository_data", "user_vaults", "cloud_recovery_enrollments", "cloud_recovery_requests", "cloud_recovery_audits", "user_settings", "sync_documents"} {
		if db.Migrator().HasTable(table) {
			t.Errorf("fresh database has removed table %q", table)
		}
	}
	for _, table := range []string{"key_bundles", "key_copies", "devices", "mfa_factors"} {
		if !db.Migrator().HasTable(table) {
			t.Errorf("fresh database lacks table %q", table)
		}
	}
	if !db.Migrator().HasTable(&OAuthProviderCredential{}) {
		t.Error("fresh database lacks the custom OAuth app table")
	}
}

// TestOldSchemaStartsAndSignsUp opens a database made by the old server: it has
// the password column, user_settings and sync_documents. The server must start
// on it, keep those tables and rows, and still sign up and sign in.
func TestOldSchemaStartsAndSignsUp(t *testing.T) {
	path := filepath.Join(t.TempDir(), "old.db")
	t.Setenv("DATABASE_URL", "")
	t.Setenv("DB_PATH", path)
	old, err := gorm.Open(sqlite.Open(path), &gorm.Config{})
	if err != nil {
		t.Fatal(err)
	}
	for _, stmt := range []string{
		`CREATE TABLE users (id text PRIMARY KEY, email text UNIQUE, password text, email_verified numeric DEFAULT false, email_verified_at datetime, created_at datetime, updated_at datetime, last_sync_at datetime)`,
		`CREATE TABLE user_settings (id text PRIMARY KEY, user_id text UNIQUE, theme text, language text, auto_backup numeric, backup_interval integer, created_at datetime, updated_at datetime)`,
		`CREATE TABLE sync_documents (id text PRIMARY KEY, user_id text, body blob, created_at datetime, updated_at datetime)`,
		`INSERT INTO users (id, email, password) VALUES ('old-user', 'old@example.com', '$2a$10$legacyhashlegacyhashlegacyhashlegacyhashlegacyhashlegac')`,
		`INSERT INTO user_settings (id, user_id, theme) VALUES ('old-settings', 'old-user', 'dark')`,
		`INSERT INTO sync_documents (id, user_id, body) VALUES ('old-doc', 'old-user', x'00')`,
	} {
		if err := old.Exec(stmt).Error; err != nil {
			t.Fatalf("old schema %q: %v", stmt, err)
		}
	}
	if sqlDB, err := old.DB(); err == nil {
		_ = sqlDB.Close()
	}

	db, err := openDatabase()
	if err != nil {
		t.Fatalf("openDatabase on old schema: %v", err)
	}
	if err := autoMigrateCore(db); err != nil {
		t.Fatalf("core migrate on old schema: %v", err)
	}
	if err := migrateAccountModels(db); err != nil {
		t.Fatalf("account migrate on old schema: %v", err)
	}
	for _, table := range []string{"user_settings", "sync_documents"} {
		if !db.Migrator().HasTable(table) {
			t.Errorf("old table %q was dropped", table)
		}
	}
	var legacy int64
	db.Table("users").Where("id = ? AND password IS NOT NULL", "old-user").Count(&legacy)
	if legacy != 1 {
		t.Fatalf("legacy user row changed: count=%d", legacy)
	}

	s := newAccountTestServerWithDB(t, db)
	key := sessionTestSignInKey(t)
	s.forgetSignUpLimit()
	s.signUpForTest(t, "new@example.com", newSessionTestDevice(t, "Phone"), key)
	s.markVerifiedForTest(t, "new@example.com")
	login := s.loginRawForTest(t, "new@example.com", key, newSessionTestDevice(t, "Laptop"))
	accountTestExpectStatus(t, login, http.StatusOK)
}
