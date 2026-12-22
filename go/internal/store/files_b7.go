package store

import (
	"database/sql"
	"errors"
	"strings"
)

// Pin is a connection folder or file kept on this device. The cache copy is
// the pin's own folder under the Files cache; the app never sees its path.
type Pin struct {
	ID        string `json:"id"`
	Location  string `json:"location"`
	Kind      string `json:"kind"`
	CachePath string `json:"-"`
	PairID    string `json:"-"`
	EstBytes  int64  `json:"-"`
	State     string `json:"state"`
	JobID     string `json:"-"`
	CreatedAt string `json:"created_at"`
	PinnedAt  string `json:"pinned_at,omitempty"`
}

// NameRow is one entry of the opt-in name index: a name in a place, which is
// a connection or a backup repository.
type NameRow struct {
	Place    string
	Path     string
	Location string
	Name     string
	IsFolder bool
}

const pinColumns = `id, location, kind, cache_path, pair_id, est_bytes, state, job_id, created_at, pinned_at`

func scanPin(row scanner) (Pin, error) {
	var p Pin
	err := row.Scan(&p.ID, &p.Location, &p.Kind, &p.CachePath, &p.PairID, &p.EstBytes,
		&p.State, &p.JobID, &p.CreatedAt, &p.PinnedAt)
	return p, err
}

// Pins lists the pins, oldest first. A database from before the Files tables
// has none.
func (s *Store) Pins() ([]Pin, error) {
	rows, err := s.db.Query(`SELECT ` + pinColumns + ` FROM files_pins ORDER BY created_at, id`)
	if missingTable(err) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []Pin
	for rows.Next() {
		p, err := scanPin(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, p)
	}
	return out, rows.Err()
}

// PinByID returns one pin, or ErrNotFound.
func (s *Store) PinByID(id string) (Pin, error) {
	if err := s.ensureFiles(); err != nil {
		return Pin{}, err
	}
	p, err := scanPin(s.db.QueryRow(`SELECT `+pinColumns+` FROM files_pins WHERE id = ?`, id))
	if errors.Is(err, sql.ErrNoRows) {
		return Pin{}, ErrNotFound
	}
	return p, err
}

// PinByLocation returns the pin of a connection path, or ErrNotFound.
func (s *Store) PinByLocation(location string) (Pin, error) {
	if err := s.ensureFiles(); err != nil {
		return Pin{}, err
	}
	p, err := scanPin(s.db.QueryRow(`SELECT `+pinColumns+` FROM files_pins WHERE location = ?`, location))
	if errors.Is(err, sql.ErrNoRows) {
		return Pin{}, ErrNotFound
	}
	return p, err
}

// SavePin inserts a pin or replaces the row of the same ID.
func (s *Store) SavePin(p Pin) error {
	if err := s.ensureFiles(); err != nil {
		return err
	}
	_, err := s.db.Exec(`INSERT INTO files_pins (`+pinColumns+`)
		VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
		ON CONFLICT(id) DO UPDATE SET
			location = excluded.location, kind = excluded.kind, cache_path = excluded.cache_path,
			pair_id = excluded.pair_id, est_bytes = excluded.est_bytes, state = excluded.state,
			job_id = excluded.job_id, pinned_at = excluded.pinned_at`,
		p.ID, p.Location, p.Kind, p.CachePath, p.PairID, p.EstBytes, p.State, p.JobID, p.CreatedAt, p.PinnedAt)
	return err
}

// FinishPin records that the copy of a pin is complete, with its size. It
// reports false and stores nothing when the pin was removed meanwhile.
func (s *Store) FinishPin(p Pin) (bool, error) {
	if err := s.ensureFiles(); err != nil {
		return false, err
	}
	res, err := s.db.Exec(`UPDATE files_pins SET state = ?, est_bytes = ?, pinned_at = ? WHERE id = ?`,
		p.State, p.EstBytes, p.PinnedAt, p.ID)
	if err != nil {
		return false, err
	}
	n, err := res.RowsAffected()
	return n > 0, err
}

// DeletePin removes a pin row. It reports whether a row was removed.
func (s *Store) DeletePin(id string) (bool, error) {
	if err := s.ensureFiles(); err != nil {
		return false, err
	}
	res, err := s.db.Exec(`DELETE FROM files_pins WHERE id = ?`, id)
	if err != nil {
		return false, err
	}
	n, err := res.RowsAffected()
	return n > 0, err
}

// Setting reads one Files setting. ok is false when it was never set.
func (s *Store) Setting(key string) (string, bool, error) {
	var v string
	err := s.db.QueryRow(`SELECT value FROM files_settings WHERE key = ?`, key).Scan(&v)
	if missingTable(err) || errors.Is(err, sql.ErrNoRows) {
		return "", false, nil
	}
	if err != nil {
		return "", false, err
	}
	return v, true, nil
}

// SetSetting stores one Files setting.
func (s *Store) SetSetting(key, value string) error {
	if err := s.ensureFiles(); err != nil {
		return err
	}
	_, err := s.db.Exec(`INSERT INTO files_settings (key, value) VALUES (?, ?)
		ON CONFLICT(key) DO UPDATE SET value = excluded.value`, key, value)
	return err
}

// IndexPlaces lists the places with the name index on, in the order turned on.
func (s *Store) IndexPlaces() ([]string, error) {
	rows, err := s.db.Query(`SELECT place FROM files_index_places ORDER BY added_at, place`)
	if missingTable(err) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []string
	for rows.Next() {
		var p string
		if err := rows.Scan(&p); err != nil {
			return nil, err
		}
		out = append(out, p)
	}
	return out, rows.Err()
}

// IndexPlaceOn reports whether a place has the name index on.
func (s *Store) IndexPlaceOn(place string) (bool, error) {
	places, err := s.IndexPlaces()
	if err != nil {
		return false, err
	}
	for _, p := range places {
		if p == place {
			return true, nil
		}
	}
	return false, nil
}

// SetIndexPlace turns the name index on or off for a place. Turning it off
// removes the place's rows.
func (s *Store) SetIndexPlace(place string, on bool, at string) error {
	if err := s.ensureFiles(); err != nil {
		return err
	}
	tx, err := s.db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	if on {
		if _, err := tx.Exec(`INSERT INTO files_index_places (place, added_at) VALUES (?, ?)
			ON CONFLICT(place) DO NOTHING`, place, at); err != nil {
			return err
		}
	} else {
		if _, err := tx.Exec(`DELETE FROM files_index_places WHERE place = ?`, place); err != nil {
			return err
		}
		if _, err := tx.Exec(`DELETE FROM files_name_index WHERE place = ?`, place); err != nil {
			return err
		}
	}
	return tx.Commit()
}

// ReplaceIndexPlace swaps every row of a place for rows, in one transaction.
func (s *Store) ReplaceIndexPlace(place string, rows []NameRow) error {
	if err := s.ensureFiles(); err != nil {
		return err
	}
	tx, err := s.db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	if _, err := tx.Exec(`DELETE FROM files_name_index WHERE place = ?`, place); err != nil {
		return err
	}
	if err := insertNameRows(tx, place, rows); err != nil {
		return err
	}
	return tx.Commit()
}

// ReplaceIndexFolder swaps the rows of the entries directly inside folder
// (path folder) for rows; the rows below them are kept. Entries that a listing
// no longer returns leave the index, with everything below them.
func (s *Store) ReplaceIndexFolder(place, folder string, rows []NameRow) error {
	if err := s.ensureFiles(); err != nil {
		return err
	}
	tx, err := s.db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	gone, err := indexedFolders(tx, place, folder)
	if err != nil {
		return err
	}
	for _, r := range rows {
		if r.IsFolder {
			delete(gone, r.Path)
		}
	}
	for p := range gone {
		// "0" is the character after "/": this is everything below the folder.
		if _, err := tx.Exec(`DELETE FROM files_name_index WHERE place = ? AND path > ? AND path < ?`, place, p+"/", p+"0"); err != nil {
			return err
		}
	}
	if _, err := tx.Exec(`DELETE FROM files_name_index WHERE place = ? AND parent = ?`, place, folder); err != nil {
		return err
	}
	if err := insertNameRows(tx, place, rows); err != nil {
		return err
	}
	return tx.Commit()
}

// indexedFolders returns the paths of the folders directly inside folder.
func indexedFolders(tx *sql.Tx, place, folder string) (map[string]bool, error) {
	rows, err := tx.Query(`SELECT path FROM files_name_index WHERE place = ? AND parent = ? AND is_folder = 1`, place, folder)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := map[string]bool{}
	for rows.Next() {
		var p string
		if err := rows.Scan(&p); err != nil {
			return nil, err
		}
		out[p] = true
	}
	return out, rows.Err()
}

func insertNameRows(tx *sql.Tx, place string, rows []NameRow) error {
	stmt, err := tx.Prepare(`INSERT INTO files_name_index (place, path, parent, location, name, is_folder) VALUES (?, ?, ?, ?, ?, ?)`)
	if err != nil {
		return err
	}
	defer stmt.Close()
	for _, r := range rows {
		folder := 0
		if r.IsFolder {
			folder = 1
		}
		parent := ""
		if i := strings.LastIndex(r.Path, "/"); i >= 0 {
			parent = r.Path[:i]
		}
		if _, err := stmt.Exec(place, r.Path, parent, r.Location, r.Name, folder); err != nil {
			return err
		}
	}
	return nil
}

// SearchNameIndex returns the indexed names that contain query, ignoring case.
// LIKE wildcards in query match only themselves.
func (s *Store) SearchNameIndex(query string, limit int) ([]NameRow, error) {
	pattern := "%" + likeEscaper.Replace(query) + "%"
	rows, err := s.db.Query(`SELECT place, path, location, name, is_folder FROM files_name_index
		WHERE name LIKE ? ESCAPE '\' COLLATE NOCASE ORDER BY name COLLATE NOCASE, location, path LIMIT ?`, pattern, limit)
	if missingTable(err) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []NameRow
	for rows.Next() {
		var r NameRow
		var folder int
		if err := rows.Scan(&r.Place, &r.Path, &r.Location, &r.Name, &folder); err != nil {
			return nil, err
		}
		r.IsFolder = folder != 0
		out = append(out, r)
	}
	return out, rows.Err()
}

var likeEscaper = strings.NewReplacer(`\`, `\\`, `%`, `\%`, `_`, `\_`)
