package transfers

import (
	"context"
	"os"
	"path"
	"path/filepath"
	"strings"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/crash"
	"github.com/SyncterOrg/Syncter/go/internal/locations"
	"github.com/SyncterOrg/Syncter/go/internal/store"
)

// keepFailedStaged is how long the staged copy of a failed restore stays on
// the device, so that Retry goes on with it.
const keepFailedStaged = 24 * time.Hour

// Restore is a request to copy one item of a backup into a folder.
type Restore struct {
	Item string // Location ID of the backup item
	Dest string // Location ID of the folder it goes into
	// Replace is the Location ID of the item in Dest that the restored one
	// takes the place of. It is empty when nothing may be replaced: a taken name
	// then gets the date of the backup.
	Replace string
	// CheckOnly runs every check, also the ones that read the backup, and
	// queues nothing.
	CheckOnly bool
}

// Staging says where and how a backup item is staged.
type Staging struct {
	Dir     string // an empty folder on this device
	Name    string // the name an earlier try chose; "" chooses one
	Replace bool   // the item keeps its own name, also when it is taken
	// Progress takes the counts of the copy as it runs.
	Progress func(bytesDone, bytesTotal, itemsDone, itemsTotal int64)
}

// codeIncomplete is the code of a restore that could not read every file. Stage
// answers it together with the item when the rest of the item is there.
const codeIncomplete = "INCOMPLETE_RESTORE"

// AddRestore queues a restore. The item is staged first. On this device it
// then takes its place with one rename; to a storage it is copied as an upload.
func (m *Manager) AddRestore(ctx context.Context, req Restore) (store.TransferJob, error) {
	src, err := m.resolve(req.Item)
	if err != nil {
		return store.TransferJob{}, err
	}
	if src.ID.Kind != locations.KindSnap {
		return store.TransferJob{}, fail("INVALID_INPUT", "only a backup item can be restored")
	}
	if src.ID.Rel == "" {
		return store.TransferJob{}, fail("INVALID_INPUT", "pick an item inside the backup, not the backup itself")
	}
	dst, err := m.resolve(req.Dest)
	if err != nil {
		return store.TransferJob{}, err
	}
	if err := locations.Check(locations.ActionRead, src); err != nil {
		return store.TransferJob{}, err
	}
	if err := m.checkRestoreFolder(ctx, dst); err != nil {
		return store.TransferJob{}, err
	}
	if req.Replace != "" {
		current, err := m.resolve(req.Replace)
		if err != nil {
			return store.TransferJob{}, err
		}
		if path.Base(src.ID.Rel) != path.Base(current.ID.Rel) {
			return store.TransferJob{}, fail("INVALID_INPUT", "the current item has another name")
		}
		if !locations.SameEntry(ctx, current, dst.At(childRel(dst.ID.Rel, current.Name()))) {
			return store.TransferJob{}, fail("INVALID_INPUT", "the current item is not in that folder")
		}
		if err := locations.Check(locations.ActionDelete, current); err != nil {
			return store.TransferJob{}, err
		}
		if err := locations.GuardWrite(ctx, m.sources, locations.ActionDelete, current); err != nil {
			return store.TransferJob{}, err
		}
	}
	// The item itself is read only on request: that opens the backup. Staging
	// reports an item that is not in it, before anything in dst changes.
	if req.CheckOnly {
		if m.hooks.CheckRestore == nil {
			return store.TransferJob{}, nil
		}
		return store.TransferJob{}, m.hooks.CheckRestore(ctx, src, dst)
	}
	jobs, err := m.queue(store.TransferJob{
		Kind: KindRestore, Source: src.ID.Format(), Dest: dst.ID.Format(),
		Cursor: cursor{Replace: req.Replace != ""}.encode(),
	})
	if err != nil {
		return store.TransferJob{}, err
	}
	return jobs[0], nil
}

// checkRestoreFolder checks the folder a restore goes into.
func (m *Manager) checkRestoreFolder(ctx context.Context, dst locations.Resolved) error {
	if err := locations.Check(locations.ActionWrite, dst); err != nil {
		return err
	}
	info, ok, err := locations.Stat(ctx, dst)
	if err != nil {
		return err
	}
	if !ok || !info.IsDir {
		return fail("NOT_FOUND", "the destination is not a folder")
	}
	return locations.GuardWrite(ctx, m.sources, locations.ActionWrite, dst)
}

// restoreWork stages the backup item and then gives it its place. Nothing in
// the destination changes before the whole item is on this device.
func (m *Manager) restoreWork(ctx context.Context, j store.TransferJob) outcome {
	pos, err := readCursor(j.Cursor)
	if err != nil {
		return m.failure(ctx, err)
	}
	dst, err := m.resolve(j.Dest)
	if err != nil {
		return m.failure(ctx, err)
	}
	if dst.Remote == "local" && m.closed(dst.Path()) {
		return m.failure(ctx, ErrNotReady)
	}
	if err := m.checkRestoreFolder(ctx, dst); err != nil {
		return m.failure(ctx, err)
	}
	if err := m.stage(ctx, j, &pos, dst); err != nil {
		m.dropStaged(j.ID) // half a copy is of no use to another try
		return m.failure(ctx, err)
	}
	if pos.Missing != "" && pos.Replace {
		m.dropStaged(j.ID)
		return m.failure(ctx, fail(codeIncomplete, pos.Missing+"; the current item stays as it is"))
	}
	// What could be read has its place now. The job says what is missing.
	placed := func() outcome {
		m.dropStaged(j.ID)
		if pos.Missing != "" {
			return outcome{state: StateFailed, code: codeIncomplete, msg: pos.Missing + "; the rest is there"}
		}
		return outcome{state: StateDone}
	}
	to := dst.At(childRel(dst.ID.Rel, pos.Name))
	if dst.Remote == "local" {
		err := locations.PutInPlace(ctx, m.sources, pos.Picked, to, pos.Replace)
		if err == nil {
			return placed()
		}
		if code, _ := errorCode(err); code != "NAME_EXISTS" {
			return m.failure(ctx, err)
		}
		// The name was taken while the item was staged: ask, as for any copy.
	} else if pos.Replace {
		if err := m.makeRoom(ctx, j.ID, &pos, to); err != nil {
			return m.failure(ctx, err)
		}
	}
	o := m.copyWork(ctx, j.ID, KindUpload)
	if o.state == StateDone {
		return placed()
	}
	return o
}

// stage brings the backup item to this device, unless an earlier try did. A
// restore to a folder on this device stages in a hidden folder inside it, so
// the item never needs room twice; any other goes through the cache.
func (m *Manager) stage(ctx context.Context, j store.TransferJob, pos *cursor, dst locations.Resolved) error {
	if pos.Picked != "" {
		if _, err := os.Lstat(pos.Picked); err == nil {
			return nil
		}
		pos.Picked = "" // the system emptied the cache
	}
	pos.Missing = ""
	if m.hooks.Stage == nil {
		return fail("IO_ERROR", "the transfer did not complete")
	}
	if pos.Staged == "" {
		if dst.Remote == "local" {
			pos.Staged = locations.TempIn(dst).Path()
		} else {
			pos.Staged = filepath.Join(m.hooks.StageRoot(), "job-"+j.ID)
		}
	}
	// Stored before the folder exists, so that no stop can leave it unknown.
	if err := m.savePlace(j.ID, *pos); err != nil {
		return err
	}
	if err := removeStaged(pos.Staged); err != nil {
		return err
	}
	if err := os.MkdirAll(pos.Staged, 0o700); err != nil {
		return err
	}
	item, err := m.hooks.Stage(ctx, j, dst, Staging{
		Dir: pos.Staged, Name: pos.Name, Replace: pos.Replace,
		Progress: func(bytesDone, bytesTotal, itemsDone, itemsTotal int64) {
			_ = m.update(j.ID, func(j *store.TransferJob) {
				j.BytesDone, j.BytesTotal, j.ItemsDone, j.ItemsTotal = bytesDone, bytesTotal, itemsDone, itemsTotal
			})
		},
	})
	if err != nil {
		code, msg := errorCode(err)
		if item == "" || code != codeIncomplete {
			return err
		}
		pos.Missing = msg
	}
	pos.Picked, pos.Name = item, filepath.Base(item)
	return m.savePlace(j.ID, *pos)
}

// makeRoom clears the way for a staged item that replaces to on a storage. A
// file is overwritten when its upload has arrived. A folder, or a file that a
// folder replaces, goes now; a later try must not remove what was uploaded.
func (m *Manager) makeRoom(ctx context.Context, id string, pos *cursor, to locations.Resolved) error {
	info, exists, err := locations.Stat(ctx, to)
	if err != nil {
		return err
	}
	item, err := os.Lstat(pos.Picked)
	if err != nil {
		return err
	}
	answer := ""
	switch {
	case !exists:
	case info.IsDir || item.IsDir():
		if err := locations.Delete(ctx, m.sources, to); err != nil {
			return err
		}
	default:
		answer = answerFor("replace", to.ID.Format())
	}
	pos.Replace = false
	return m.update(id, func(j *store.TransferJob) { j.Cursor, j.Answer = pos.encode(), answer })
}

func (m *Manager) savePlace(id string, pos cursor) error {
	return m.update(id, func(j *store.TransferJob) { j.Cursor = pos.encode() })
}

// dropStaged removes the staged copy of a restore job, if it has one.
func (m *Manager) dropStaged(id string) {
	j, err := m.load(id)
	if err != nil {
		return
	}
	pos, err := readCursor(j.Cursor)
	if err != nil || pos.Staged == "" {
		return
	}
	if removeStaged(pos.Staged) != nil {
		return // the job still names it, so the next start tries again
	}
	_ = m.update(id, func(j *store.TransferJob) { j.Cursor = pos.unstaged().encode() })
}

// unstaged is the cursor without a staged copy. The chosen name stays.
func (c cursor) unstaged() cursor {
	c.Staged, c.Picked = "", ""
	return c
}

// sweepStagedLocked removes the staged copies that no job needs any more: of
// jobs that ended, of failed ones nobody tried again for a day, and of jobs
// that are not in the list.
func (m *Manager) sweepStagedLocked(jobs []store.TransferJob) {
	needed := map[string]bool{}
	var drop []string
	for _, j := range jobs {
		pos, err := readCursor(j.Cursor)
		if err != nil || pos.Staged == "" {
			continue
		}
		changed, _ := time.Parse(time.RFC3339Nano, j.UpdatedAt)
		old := j.State == StateFailed && m.now().Sub(changed) > keepFailedStaged
		if j.State != StateDone && j.State != StateCancelled && !old {
			needed[pos.Staged] = true
			continue
		}
		drop = append(drop, pos.Staged)
		_ = m.updateLocked(j.ID, func(j *store.TransferJob) { j.Cursor = pos.unstaged().encode() })
	}
	if m.hooks.StageRoot != nil {
		root := m.hooks.StageRoot()
		entries, _ := os.ReadDir(root)
		for _, e := range entries {
			if dir := filepath.Join(root, e.Name()); strings.HasPrefix(e.Name(), "job-") && !needed[dir] {
				drop = append(drop, dir)
			}
		}
	}
	go func() {
		defer crash.Guard("staged restores")
		for _, dir := range drop {
			_ = removeStaged(dir)
		}
	}()
}

// removeStaged deletes a staging folder. A restored folder can lack the rights
// that deleting its content needs, so a refused delete sets them first.
func removeStaged(dir string) error {
	if err := os.RemoveAll(dir); err == nil {
		return nil
	}
	_ = filepath.WalkDir(dir, func(p string, d os.DirEntry, _ error) error {
		if d != nil && d.IsDir() {
			_ = os.Chmod(p, 0o700)
		}
		return nil
	})
	return os.RemoveAll(dir)
}
