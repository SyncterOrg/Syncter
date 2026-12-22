package store

import (
	"database/sql"
	"fmt"
	"os"
)

// phoneCopySteps carry over what means the same on another phone. Everything
// else stays: lists of file names, history, waiting transfers, pins and folder
// permissions belong to this phone, and some of them name files that only the
// encrypted backups may name.
//
// A sync pair arrives switched off and without a last run. The folders of the
// new phone may still be empty, and a pair must not take that for deletions.
var phoneCopySteps = []string{
	`INSERT INTO repositories SELECT * FROM live.repositories`,
	`INSERT INTO connections SELECT * FROM live.connections`,
	`INSERT INTO sync_pairs SELECT * FROM live.sync_pairs WHERE substr(id, 1, 4) <> '` + HiddenPairPrefix + `'`,
	`UPDATE sync_pairs SET enabled = 0, status = 'idle', needs_resync = 0, last_run_id = NULL`,
	`INSERT INTO sync_pair_tombstones SELECT * FROM live.sync_pair_tombstones`,
	`INSERT INTO files_settings SELECT * FROM live.files_settings WHERE key = 'pin_limit_bytes'`,
	`INSERT INTO app_preferences SELECT * FROM live.app_preferences
	 WHERE "key" IN ('sync_preferences', 'global_backup_defaults', 'appearance_settings', 'selected_repository_id')
	    OR "key" LIKE 'sync\_policy::%' ESCAPE '\'`,
	`UPDATE sync_sessions SET server_url = (SELECT server_url FROM live.sync_sessions WHERE id = 1)
	 WHERE EXISTS (SELECT 1 FROM live.sync_sessions WHERE id = 1)`,
}

// WritePhoneCopy makes a new database at path with the part of the database
// livePath that another phone can use.
func WritePhoneCopy(livePath, path string) error {
	live, err := Open(livePath)
	if err != nil {
		return err
	}
	readOnly := live.ReadOnly
	live.Close()
	if readOnly {
		return fmt.Errorf("phone copy: %s", errSchemaNewer)
	}
	if err := Create(path, ""); err != nil {
		return err
	}
	if err := fillPhoneCopy(livePath, path); err != nil {
		os.Remove(path)
		return fmt.Errorf("phone copy: %w", err)
	}
	return nil
}

func fillPhoneCopy(livePath, path string) error {
	db, err := sql.Open("sqlite3", "file:"+path+"?_busy_timeout=5000")
	if err != nil {
		return err
	}
	defer db.Close()
	db.SetMaxOpenConns(1) // the attached database belongs to one connection
	if _, err := db.Exec(`ATTACH DATABASE ? AS live`, livePath); err != nil {
		return err
	}
	tx, err := db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	for _, step := range phoneCopySteps {
		if _, err := tx.Exec(step); err != nil {
			return err
		}
	}
	return tx.Commit()
}
