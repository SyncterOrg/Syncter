package store

import (
	"database/sql"
	"encoding/json"
	"errors"
)

// LocalFolder is a folder the person added on this device.
type LocalFolder struct {
	ID      string `json:"id"`
	Path    string `json:"path"`
	AddedAt string `json:"added_at"`
}

// LocalFolders lists the folders added on this device, in the order added.
func (s *Store) LocalFolders() ([]LocalFolder, error) {
	rows, err := s.db.Query(`SELECT id, path, added_at FROM files_local_folders ORDER BY added_at, id`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []LocalFolder
	for rows.Next() {
		var f LocalFolder
		if err := rows.Scan(&f.ID, &f.Path, &f.AddedAt); err != nil {
			return nil, err
		}
		out = append(out, f)
	}
	return out, rows.Err()
}

// AddLocalFolder records a folder added on this device.
func (s *Store) AddLocalFolder(f LocalFolder) error {
	if err := s.checkWritable(); err != nil {
		return err
	}
	_, err := s.db.Exec(`INSERT INTO files_local_folders (id, path, added_at) VALUES (?, ?, ?)`,
		f.ID, f.Path, f.AddedAt)
	return err
}

// RemoveLocalFolder forgets an added folder. The folder itself is not touched.
// It reports whether a row was removed.
func (s *Store) RemoveLocalFolder(id string) (bool, error) {
	if err := s.checkWritable(); err != nil {
		return false, err
	}
	res, err := s.db.Exec(`DELETE FROM files_local_folders WHERE id = ?`, id)
	if err != nil {
		return false, err
	}
	n, err := res.RowsAffected()
	return n > 0, err
}

// TransferClash describes the item a transfer stopped at: a name that already
// exists in the destination folder.
type TransferClash struct {
	Name           string `json:"name"`
	Target         string `json:"target"`
	SourceSize     int64  `json:"source_size"`
	SourceModified string `json:"source_modified,omitempty"`
	TargetSize     int64  `json:"target_size"`
	TargetModified string `json:"target_modified,omitempty"`
	More           int    `json:"more"`
}

// TransferJob is one copy, move, upload or download in the transfer queue.
// Cursor and Answer are for the engine and are not sent to the app.
type TransferJob struct {
	ID           string         `json:"id"`
	Kind         string         `json:"kind"`
	Source       string         `json:"source"`
	Dest         string         `json:"dest"`
	State        string         `json:"state"`
	Mode         string         `json:"mode,omitempty"`
	BytesDone    int64          `json:"bytes_done"`
	BytesTotal   int64          `json:"bytes_total"`
	ItemsDone    int64          `json:"items_done"`
	ItemsTotal   int64          `json:"items_total"`
	Current      string         `json:"current,omitempty"`
	Policy       string         `json:"policy,omitempty"`
	Clash        *TransferClash `json:"clash,omitempty"`
	ErrorCode    string         `json:"error_code,omitempty"`
	ErrorMessage string         `json:"error_message,omitempty"`
	CreatedAt    string         `json:"created_at"`
	UpdatedAt    string         `json:"updated_at"`
	Cursor       string         `json:"-"`
	Answer       string         `json:"-"`
}

const transferColumns = `id, kind, source, dest, state, mode, bytes_done, bytes_total,
	items_done, items_total, current, policy, clash_json, error_code, error_message,
	created_at, updated_at, cursor, answer`

func scanTransferJob(row scanner) (TransferJob, error) {
	var j TransferJob
	var clash string
	err := row.Scan(&j.ID, &j.Kind, &j.Source, &j.Dest, &j.State, &j.Mode, &j.BytesDone,
		&j.BytesTotal, &j.ItemsDone, &j.ItemsTotal, &j.Current, &j.Policy, &clash,
		&j.ErrorCode, &j.ErrorMessage, &j.CreatedAt, &j.UpdatedAt, &j.Cursor, &j.Answer)
	if err != nil {
		return j, err
	}
	if clash != "" {
		var c TransferClash
		if err := json.Unmarshal([]byte(clash), &c); err != nil {
			return j, err
		}
		j.Clash = &c
	}
	return j, nil
}

// TransferJobs lists the transfer queue in the order the jobs were added.
func (s *Store) TransferJobs() ([]TransferJob, error) {
	rows, err := s.db.Query(`SELECT ` + transferColumns + ` FROM files_transfer_jobs ORDER BY seq`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []TransferJob
	for rows.Next() {
		j, err := scanTransferJob(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, j)
	}
	return out, rows.Err()
}

// TransferJobByID returns one job, or ErrNotFound.
func (s *Store) TransferJobByID(id string) (TransferJob, error) {
	if err := s.checkWritable(); err != nil {
		return TransferJob{}, err
	}
	j, err := scanTransferJob(s.db.QueryRow(`SELECT `+transferColumns+` FROM files_transfer_jobs WHERE id = ?`, id))
	if errors.Is(err, sql.ErrNoRows) {
		return TransferJob{}, ErrNotFound
	}
	return j, err
}

// UpdateTransferJob changes the stored job with fn. Nothing else, in this
// process or another, writes the list between the read and the write.
func (s *Store) UpdateTransferJob(id string, fn func(*TransferJob) error) error {
	if err := s.checkWritable(); err != nil {
		return err
	}
	tx, err := s.db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	j, err := scanTransferJob(tx.QueryRow(`SELECT `+transferColumns+` FROM files_transfer_jobs WHERE id = ?`, id))
	if errors.Is(err, sql.ErrNoRows) {
		return ErrNotFound
	}
	if err != nil {
		return err
	}
	if err := fn(&j); err != nil {
		return err
	}
	if err := saveTransferJob(tx, j); err != nil {
		return err
	}
	return tx.Commit()
}

// SaveTransferJob inserts a job or replaces the stored row of the same ID.
func (s *Store) SaveTransferJob(j TransferJob) error {
	return s.SaveTransferJobs([]TransferJob{j})
}

// SaveTransferJobs is SaveTransferJob for several jobs: all are saved, or none.
func (s *Store) SaveTransferJobs(jobs []TransferJob) error {
	if err := s.checkWritable(); err != nil {
		return err
	}
	tx, err := s.db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	for _, j := range jobs {
		if err := saveTransferJob(tx, j); err != nil {
			return err
		}
	}
	return tx.Commit()
}

func saveTransferJob(tx *sql.Tx, j TransferJob) error {
	clash := ""
	if j.Clash != nil {
		b, err := json.Marshal(j.Clash)
		if err != nil {
			return err
		}
		clash = string(b)
	}
	_, err := tx.Exec(`INSERT INTO files_transfer_jobs (`+transferColumns+`)
		VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
		ON CONFLICT(id) DO UPDATE SET
			kind = excluded.kind, source = excluded.source, dest = excluded.dest,
			state = excluded.state, mode = excluded.mode,
			bytes_done = excluded.bytes_done, bytes_total = excluded.bytes_total,
			items_done = excluded.items_done, items_total = excluded.items_total,
			current = excluded.current, policy = excluded.policy, clash_json = excluded.clash_json,
			error_code = excluded.error_code, error_message = excluded.error_message,
			updated_at = excluded.updated_at, cursor = excluded.cursor, answer = excluded.answer`,
		j.ID, j.Kind, j.Source, j.Dest, j.State, j.Mode, j.BytesDone, j.BytesTotal,
		j.ItemsDone, j.ItemsTotal, j.Current, j.Policy, clash,
		j.ErrorCode, j.ErrorMessage, j.CreatedAt, j.UpdatedAt, j.Cursor, j.Answer)
	return err
}

// DeleteTransferJobs removes the jobs in the given states and reports how
// many rows went.
func (s *Store) DeleteTransferJobs(states ...string) (int64, error) {
	if err := s.checkWritable(); err != nil {
		return 0, err
	}
	var n int64
	for _, state := range states {
		res, err := s.db.Exec(`DELETE FROM files_transfer_jobs WHERE state = ?`, state)
		if err != nil {
			return n, err
		}
		rows, err := res.RowsAffected()
		if err != nil {
			return n, err
		}
		n += rows
	}
	return n, nil
}
