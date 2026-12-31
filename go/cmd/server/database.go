package main

import (
	"errors"
	"io"
	"log"
	"os"
	"strings"
	"time"

	"gorm.io/driver/postgres"
	"gorm.io/driver/sqlite"
	"gorm.io/gorm"
	"gorm.io/gorm/logger"
)

// openDatabase opens PostgreSQL when DATABASE_URL is a postgres URL and SQLite
// at DB_PATH otherwise. The URL holds a password, so errors never echo it.
func openDatabase() (*gorm.DB, error) {
	config := &gorm.Config{Logger: databaseLogger(os.Stderr)}
	rawURL := strings.TrimSpace(os.Getenv("DATABASE_URL"))
	if isPostgresURL(rawURL) {
		db, err := gorm.Open(postgres.Open(rawURL), config)
		if err != nil {
			return nil, errors.New(strings.ReplaceAll(err.Error(), rawURL, "<DATABASE_URL>"))
		}
		return db, nil
	}
	if rawURL != "" {
		log.Printf("DATABASE_URL is not a PostgreSQL URL; using SQLite")
	}

	dbPath := strings.TrimSpace(os.Getenv("DB_PATH"))
	if dbPath == "" {
		dbPath = "sync.db"
	}
	return gorm.Open(sqlite.Open(sqliteDSN(dbPath)), config)
}

// sqliteDSN adds the settings that let requests run at the same time. A transaction
// takes the write lock when it starts, so it waits for its turn; one that reads first
// and locks later is refused at once with "database is locked". WAL lets reads go on
// during a write.
func sqliteDSN(path string) string {
	separator := "?"
	if strings.Contains(path, "?") {
		separator = "&"
	}
	return path + separator + "_txlock=immediate&_journal_mode=WAL&_busy_timeout=5000"
}

// databaseLogger reports failed and slow statements without their values, which hold
// email addresses and token hashes. A row that is not there is an ordinary answer.
func databaseLogger(out io.Writer) logger.Interface {
	return logger.New(log.New(out, "", log.LstdFlags), logger.Config{
		SlowThreshold:             time.Second,
		LogLevel:                  logger.Warn,
		IgnoreRecordNotFoundError: true,
		ParameterizedQueries:      true,
	})
}

// createTables makes every table that is not there yet, the same on SQLite and
// PostgreSQL.
func createTables(db *gorm.DB) error {
	if err := db.AutoMigrate(
		&User{},
		&AccessLog{},
		&Share{},
		&DeviceShareKey{},
		&ShareBlock{},
		&ShareReport{},
		&MFAFactor{},
		&MFARecoveryCode{},
		&AccountOTP{},
		&SocialIdentity{},
		&Device{},
		&DeletedDevice{},
		&SessionChallenge{},
		&KeyBundle{},
		&KeyCopy{},
		&KeyBundleArchive{},
		&DeviceApproval{},
		&MFAChallenge{},
		&SignInTap{},
		&Workspace{},
		&WorkspaceMember{},
		&WorkspaceRole{},
		&WorkspacePolicy{},
		&WorkspaceKeyCopy{},
		&WorkspaceAuditKeyCopy{},
		&WorkspaceBundle{},
		&WorkspaceBundleArchive{},
		&WorkspaceInvite{},
		&WorkspaceRemoval{},
		&WorkspaceRestoreRequest{},
		&WorkspaceAuditEntry{},
		&WorkspaceSSOConfig{},
		&WorkspaceDomain{},
		&WorkspaceSSOFlow{},
		&SocialSignInFlow{},
		&AppleRevocation{},
		&KeyHandover{},
		&PasswordChangeGrant{},
		&AccountAlert{},
		&AccountAlertRead{},
		&AccountSignInFailure{},
		&PasskeyCredential{},
		&PasskeyCeremony{},
	); err != nil {
		return err
	}
	// Accounts are looked up by lower(email), which the index on email cannot serve. It
	// comes after AutoMigrate, because a table that SQLite rebuilds loses it.
	return db.Exec("CREATE INDEX IF NOT EXISTS idx_users_lower_email ON users (lower(email))").Error
}

func isPostgresURL(raw string) bool {
	lower := strings.ToLower(raw)
	return strings.HasPrefix(lower, "postgres://") || strings.HasPrefix(lower, "postgresql://")
}
