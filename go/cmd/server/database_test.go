package main

import (
	"crypto/rand"
	"fmt"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"gorm.io/driver/postgres"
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
	if err := createTables(db); err != nil {
		t.Fatalf("create tables on PostgreSQL: %v", err)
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

// openTestDatabase opens a new SQLite file the way the server does.
func openTestDatabase(t *testing.T) *gorm.DB {
	t.Helper()
	t.Setenv("DATABASE_URL", "")
	t.Setenv("DB_PATH", filepath.Join(t.TempDir(), "sync.db"))
	db, err := openDatabase()
	if err != nil {
		t.Fatal(err)
	}
	return db
}

// Requests that read and then write at the same time wait for each other. None fails
// with "database is locked".
func TestSQLiteTakesParallelWrites(t *testing.T) {
	s := newAccountTestServerWithDB(t, openTestDatabase(t))
	s.keyWriteMax = 1000000
	var tokens []string
	for i := range 8 {
		s.resetRateLimits()
		tokens = append(tokens, s.workspaceTestUser(t, fmt.Sprintf("parallel-%d@example.com", i)).token)
	}
	var mu sync.Mutex
	failed := map[string]int{}
	var wg sync.WaitGroup
	for _, token := range tokens {
		wg.Go(func() {
			for generation := 1; generation <= 15; generation++ {
				if rec := s.putBundleForTest(t, token, int64(generation)); rec.Code != http.StatusOK {
					mu.Lock()
					failed[rec.Body.String()]++
					mu.Unlock()
					return
				}
			}
		})
	}
	wg.Wait()
	if len(failed) != 0 {
		t.Fatalf("parallel writes failed: %v", failed)
	}
}

// The log holds neither addresses nor token hashes, and nothing about rows that are
// simply not there.
func TestDatabaseLogHoldsNoValues(t *testing.T) {
	db := openTestDatabase(t)
	if err := createTables(db); err != nil {
		t.Fatal(err)
	}
	var out strings.Builder
	db = db.Session(&gorm.Session{Logger: databaseLogger(&out)})

	_ = db.Where("lower(email) = ?", "private.person@example.com").First(&User{}).Error
	if out.Len() != 0 {
		t.Fatalf("a missing row is logged: %s", out.String())
	}
	device := Device{ID: "device", UserID: "person", RefreshTokenHash: "HASHED-REFRESH-TOKEN"}
	if err := db.Create(&device).Error; err != nil {
		t.Fatal(err)
	}
	if err := db.Create(&device).Error; err == nil {
		t.Fatal("the same device was saved twice")
	}
	if text := out.String(); text == "" || strings.Contains(text, "HASHED-REFRESH-TOKEN") || strings.Contains(text, "person") {
		t.Fatalf("log of a failed statement = %q", text)
	}
}

func TestCleanUpRemovesOldAccessLogs(t *testing.T) {
	db := openTestDatabase(t)
	if err := createTables(db); err != nil {
		t.Fatal(err)
	}
	s := newAccountTestServerWithDB(t, db)
	now := time.Now()
	for id, at := range map[string]time.Time{"new": now, "old": now.Add(-accessLogMaxAge - time.Hour)} {
		if err := s.db.Create(&AccessLog{ID: id, UserID: "person", Action: "login", CreatedAt: at}).Error; err != nil {
			t.Fatal(err)
		}
	}
	s.sweepAccessLogs(now)
	var left []string
	if err := s.db.Model(&AccessLog{}).Pluck("id", &left).Error; err != nil {
		t.Fatal(err)
	}
	if len(left) != 1 || left[0] != "new" {
		t.Fatalf("entries left = %v", left)
	}
}

// Sign-in looks an account up by lower(email). Without an index each try reads the
// whole table.
func TestAccountLookupUsesAnIndex(t *testing.T) {
	db := openTestDatabase(t)
	// Twice, as at the second start of a server.
	for range 2 {
		if err := createTables(db); err != nil {
			t.Fatal(err)
		}
	}
	var plan []struct{ Detail string }
	if err := db.Raw("EXPLAIN QUERY PLAN SELECT * FROM users WHERE lower(email) = 'a@example.com'").Scan(&plan).Error; err != nil {
		t.Fatal(err)
	}
	if len(plan) != 1 || !strings.Contains(plan[0].Detail, "idx_users_lower_email") {
		t.Fatalf("plan = %v, want the index", plan)
	}
}

func TestCleanUpRemovesOldCodesAndAlerts(t *testing.T) {
	s := newAccountTestServerWithDB(t, openTestDatabase(t))
	now := time.Now()
	for id, age := range map[string]time.Duration{"new": 0, "old": 366 * 24 * time.Hour} {
		at := now.Add(-age)
		for _, row := range []any{
			&AccountOTP{ID: id, UserID: "person", Purpose: "p", CodeHash: "h", Salt: "s", ExpiresAt: at, CreatedAt: at},
			&AccountAlert{ID: id, UserID: "person", Kind: alertNewShare, CreatedAt: at},
			&AccountAlertRead{AlertID: id, DeviceID: "phone", ReadAt: at},
		} {
			if err := s.db.Create(row).Error; err != nil {
				t.Fatal(err)
			}
		}
	}
	s.cleanUp(now)
	for table, column := range map[any]string{&AccountOTP{}: "id", &AccountAlert{}: "id", &AccountAlertRead{}: "alert_id"} {
		var left []string
		if err := s.db.Model(table).Pluck(column, &left).Error; err != nil {
			t.Fatal(err)
		}
		if len(left) != 1 || left[0] != "new" {
			t.Errorf("%T left = %v", table, left)
		}
	}
}

// Failed sign-ins at the same moment must not count past the fifth without the alert.
func TestParallelFailedSignInsSendOneAlert(t *testing.T) {
	s := newAccountTestServerWithDB(t, openTestDatabase(t))
	user, _ := s.createUser(t, "parallel-failures@example.com")
	for round := range 20 {
		s.accountClearFailedSignIns(user.ID)
		var wg sync.WaitGroup
		for range 12 {
			wg.Go(func() { s.accountNoteFailedSignIn(user.ID, "") })
		}
		wg.Wait()
		s.background.Wait()
		if sent := s.mailer.Count("alert:" + alertFailedSignIns); sent != round+1 {
			t.Fatalf("alerts after round %d = %d", round+1, sent)
		}
	}
}
