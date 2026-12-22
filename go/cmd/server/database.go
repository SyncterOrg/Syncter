package main

import (
	"errors"
	"log"
	"os"
	"strings"

	"gorm.io/driver/postgres"
	"gorm.io/driver/sqlite"
	"gorm.io/gorm"
)

// openDatabase opens PostgreSQL when DATABASE_URL is a postgres URL and SQLite
// at DB_PATH otherwise. The URL holds a password, so errors never echo it.
func openDatabase() (*gorm.DB, error) {
	config := &gorm.Config{}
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
	return gorm.Open(sqlite.Open(dbPath), config)
}

// autoMigrateCore creates the tables that predate the account model. It runs
// the same on SQLite and PostgreSQL.
func autoMigrateCore(db *gorm.DB) error {
	return db.AutoMigrate(&User{}, &AccessLog{}, &OAuthProviderCredential{}, &Share{}, &UserShareKey{})
}

func isPostgresURL(raw string) bool {
	lower := strings.ToLower(raw)
	return strings.HasPrefix(lower, "postgres://") || strings.HasPrefix(lower, "postgresql://")
}
