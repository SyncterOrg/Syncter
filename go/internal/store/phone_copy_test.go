package store

import (
	"path/filepath"
	"testing"
)

// A pair that ran on the old phone must not run by itself on the new one, where
// its folder may still be empty. Only the listed tables go along.
func TestPhoneCopySwitchesPairsOffAndLeavesFileNames(t *testing.T) {
	path, s := newCreatedDB(t, "")
	columns := `(id, repository_id, name, enabled, status, needs_resync, last_run_id, created_at, updated_at)`
	for _, stmt := range []string{
		`INSERT INTO sync_pairs ` + columns + ` VALUES ('p', 'r', 'Camera', 1, 'running', 1, 'run', 1, 2)`,
		`INSERT INTO sync_pairs ` + columns + ` VALUES ('pin-1', '', 'pin', 1, 'idle', 0, NULL, 1, 2)`,
		`INSERT INTO snapshot_directory_tree_store VALUES ('r', 't', '["secret.pdf"]', 1)`,
		`INSERT INTO files_name_index (place, path, parent, location, name, is_folder) VALUES ('p', 'a', '', 'l', 'secret.pdf', 0)`,
	} {
		if _, err := s.db.Exec(stmt); err != nil {
			t.Fatalf("%s: %v", stmt, err)
		}
	}
	copyPath := filepath.Join(t.TempDir(), "copy.sqlite")
	if err := WritePhoneCopy(path, copyPath); err != nil {
		t.Fatal(err)
	}
	c, err := Open(copyPath)
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	pairs, err := c.SyncPairs()
	if err != nil || len(pairs) != 1 {
		t.Fatalf("pairs = %+v, %v", pairs, err)
	}
	if p := pairs[0]; p.Enabled || p.LastRunID != "" || p.NeedsResync || p.Status != "idle" || p.UpdatedAt != 2 {
		t.Errorf("pair = %+v, want it switched off, without a run and with its own date", p)
	}
	if hidden, _ := c.HiddenSyncPairs(); len(hidden) != 0 {
		t.Errorf("pins went along: %+v", hidden)
	}
	rows, err := c.db.Query(`SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%'`)
	if err != nil {
		t.Fatal(err)
	}
	var names []string
	for rows.Next() {
		var name string
		if err := rows.Scan(&name); err != nil {
			t.Fatal(err)
		}
		names = append(names, name)
	}
	rows.Close()
	for _, name := range names {
		var n int
		if err := c.db.QueryRow(`SELECT COUNT(*) FROM "` + name + `"`).Scan(&n); err != nil {
			t.Fatal(err)
		}
		if want := map[string]int{"sync_pairs": 1, "sync_sessions": 1}[name]; n != want {
			t.Errorf("%s has %d rows, want %d", name, n, want)
		}
	}
}
