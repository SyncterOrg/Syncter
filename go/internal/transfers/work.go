package transfers

import (
	"context"
	"encoding/json"
	"errors"
	"io/fs"
	"os"
	"path"
	"path/filepath"
	"sort"
	"strings"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/locations"
	"github.com/SyncterOrg/Syncter/go/internal/rclone"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	fsx "github.com/rclone/rclone/fs"
	"github.com/rclone/rclone/fs/accounting"
	"github.com/rclone/rclone/fs/operations"
)

// beforeStep runs before each step of a job. Tests use it to hold a job at a
// known point; the app never sets it.
var beforeStep = func(ctx context.Context, id string) {}

// step is one entry of a job: the item itself, or something inside it.
type step struct {
	key      string // "." for the item, "./<rel>" below it; a parent sorts before its children
	rel      string // path below the item; "" for the item
	isDir    bool
	link     bool // a symbolic link on this device; target is where it points
	target   string
	size     int64
	modified time.Time
}

// cursor is where a job stands. Key is the last finished step. Kept is the
// new name of the item when Keep both gave it one. Renamed maps each folder
// kept under a new name (by path below the item) to its new path. Picked is
// the path an upload reads from; PickedDest is the folder a download writes
// into. Skipped counts links left out; OwnSkipped counts Syncter's own
// folders an upload left out. Unread counts the items that could not be listed,
// LeftOut those that could not be copied. Staged is the folder that holds a
// restore's copy of its item, Name the name that item gets, and Replace says
// that it takes the place of the item there. The engine reads the cursor; the
// app never does.
type cursor struct {
	Key        string            `json:"key"`
	Kept       string            `json:"kept,omitempty"`
	Renamed    map[string]string `json:"renamed,omitempty"`
	Picked     string            `json:"picked,omitempty"`
	PickedDest string            `json:"picked_dest,omitempty"`
	Skipped    int               `json:"skipped,omitempty"`
	OwnSkipped int               `json:"own_skipped,omitempty"`
	Unread     int               `json:"unread,omitempty"`
	LeftOut    int               `json:"left_out,omitempty"`
	Staged     string            `json:"staged,omitempty"`
	Name       string            `json:"name,omitempty"`
	Replace    bool              `json:"replace,omitempty"`
	DryRun     bool              `json:"dry_run,omitempty"`
	Missing    string            `json:"missing,omitempty"`
}

// readDryRun reports whether a sync job was queued as a dry run.
func readDryRun(s string) bool {
	c, err := readCursor(s)
	return err == nil && c.DryRun
}

// readCursor reads a stored cursor. A job that has not started has none.
func readCursor(s string) (cursor, error) {
	var c cursor
	if s == "" {
		return c, nil
	}
	if err := json.Unmarshal([]byte(s), &c); err != nil {
		return cursor{}, err
	}
	return c, nil
}

// encode stores the cursor.
func (c cursor) encode() string {
	// Strings and maps of strings always marshal.
	b, _ := json.Marshal(c)
	return string(b)
}

// SkippedLinks is how many symbolic links the job left out because the
// target storage cannot hold links.
func SkippedLinks(j store.TransferJob) int {
	c, err := readCursor(j.Cursor)
	if err != nil {
		return 0
	}
	return c.Skipped
}

// SkippedOwnFolders is how many of Syncter's own folders an upload of a
// picked folder left out.
func SkippedOwnFolders(j store.TransferJob) int {
	c, err := readCursor(j.Cursor)
	if err != nil {
		return 0
	}
	return c.OwnSkipped
}

// SkippedItems is how many files and folders the job left out because they
// could not be read or copied. A move leaves them where they are.
func SkippedItems(j store.TransferJob) int {
	c, err := readCursor(j.Cursor)
	if err != nil {
		return 0
	}
	return c.Unread + c.LeftOut
}

// work copies the job's item one step at a time. Each finished step moves the
// cursor, so a pause, a cancel or a restart resumes after it. The file a stop
// interrupts is copied again from zero.
func (m *Manager) work(ctx context.Context, id string) outcome {
	if m.hooks.KeepLogins != nil {
		defer m.hooks.KeepLogins()()
	}
	j, err := m.load(id)
	if err != nil {
		return m.failure(ctx, err)
	}
	switch j.Kind {
	case KindSync:
		return m.hookOutcome(ctx, m.runSync(ctx, j))
	case KindPin:
		return m.hookOutcome(ctx, m.runPin(ctx, j))
	case KindRestore:
		return m.restoreWork(ctx, j)
	}
	return m.copyWork(ctx, id, j.Kind)
}

// hookOutcome turns the result of a hook into the job's stop.
func (m *Manager) hookOutcome(ctx context.Context, err error) outcome {
	if err != nil {
		return m.failure(ctx, err)
	}
	return outcome{state: StateDone}
}

func (m *Manager) runSync(ctx context.Context, j store.TransferJob) error {
	if m.hooks.Sync == nil {
		return fail("IO_ERROR", "the transfer did not complete")
	}
	return m.hooks.Sync(ctx, j, readDryRun(j.Cursor))
}

func (m *Manager) runPin(ctx context.Context, j store.TransferJob) error {
	if m.hooks.Pin == nil {
		return fail("IO_ERROR", "the transfer did not complete")
	}
	return m.hooks.Pin(ctx, j)
}

// copyWork copies the job's item one step at a time. kind is the copy kind
// the steps follow.
func (m *Manager) copyWork(ctx context.Context, id, kind string) outcome {
	j, err := m.load(id)
	if err != nil {
		return m.failure(ctx, err)
	}
	src, dst, err := m.resolveJob(ctx, j)
	if err != nil {
		return m.failure(ctx, err)
	}
	pos, err := readCursor(j.Cursor)
	if err != nil {
		return m.failure(ctx, err)
	}
	check := locations.CheckTransfer
	if pos.Key != "" {
		check = locations.CheckTransferEnds
	}
	if err := check(ctx, m.sources, kind, src, dst); err != nil {
		return m.failure(ctx, err)
	}
	// An upload of a picked folder leaves out Syncter's own folders. A restore
	// leaves out nothing: what the backup holds is the person's.
	var skip func(dir string) bool
	if pos.Picked != "" && pos.Staged == "" {
		skip = func(dir string) bool { return locations.OwnFolder(m.sources, dir) }
	}
	steps, left, err := plan(ctx, src, skip)
	if err != nil {
		return m.failure(ctx, err)
	}
	pos.OwnSkipped, pos.Unread = left.own, left.unread
	bytesTotal, itemsTotal := totals(steps)
	bytesDone, itemsDone := totals(steps[:passed(steps, pos.Key)])
	mode := locations.TransferMode(src, dst)
	ctx, release := locations.OwnStats(ctx)
	defer release()
	stats := accounting.Stats(ctx)
	if err := m.update(id, func(j *store.TransferJob) {
		j.Mode, j.BytesTotal, j.ItemsTotal = mode, bytesTotal, itemsTotal
		j.BytesDone, j.ItemsDone = bytesDone, itemsDone
		j.Cursor = pos.encode()
		m.active[id].stats = stats
	}); err != nil {
		return m.failure(ctx, err)
	}
	if pos.Renamed == nil {
		pos.Renamed = map[string]string{}
	}
	if pos.Key == "" && pos.Kept == "" {
		// Copying an item into the folder it is in: a copy takes the next free
		// name, and a move has nothing to do.
		if locations.SameEntry(ctx, dst.At(childRel(dst.ID.Rel, src.Name())), src) {
			if kind == "move" {
				return outcome{state: StateDone}
			}
			kept, err := locations.KeepBothName(ctx, dst, src.Name(), steps[0].isDir)
			if err != nil {
				return m.failure(ctx, err)
			}
			pos.Kept = kept
		}
	}

	target := dst.At(childRel(dst.ID.Rel, keptName(src, pos.Kept)))
	view := newTargetView(m.sources)
	for i := passed(steps, pos.Key); i < len(steps); i++ {
		st := steps[i]
		beforeStep(ctx, id)
		if ctx.Err() != nil {
			return outcome{}
		}
		if m.isPausing(id) {
			return outcome{state: StatePaused}
		}
		placed := placedRel(st.rel, pos.Renamed)
		res, err := m.doStep(ctx, id, kind, src, target, steps, i, placed, pos.Renamed, view)
		if err != nil && st.rel != "" && ctx.Err() == nil && onlyThisItem(ctx, src.At(childRel(src.ID.Rel, st.rel)), err) {
			pos.LeftOut++
			view.blocked[placed] = st.isDir // nothing below it can be copied either
			res, err = stepResult{}, nil
		}
		if err != nil {
			return m.failure(ctx, err)
		}
		if res.stop != nil {
			return *res.stop
		}
		if res.kept != "" {
			// Only the item itself and folders below it change name; a kept file
			// is placed by its own new name, which nothing else depends on.
			switch {
			case st.rel == "":
				pos.Kept = res.kept
				target = dst.At(childRel(dst.ID.Rel, res.kept))
			case st.isDir:
				pos.Renamed[st.rel] = path.Join(parentOf(placed), res.kept)
			}
		}
		if res.skipped {
			pos.Skipped++
		}
		pos.Key = st.key
		encoded := pos.encode()
		current := childRel(src.Name(), st.rel)
		if err := m.update(id, func(j *store.TransferJob) {
			j.Cursor = encoded
			j.Current = current
			j.Answer = "" // the clash it was for is behind the job
			m.active[id].counted = stats.GetBytes()
			j.ItemsDone += boolInt(!st.isDir)
			if !st.isDir {
				j.BytesDone += st.size
			}
		}); err != nil {
			return m.failure(ctx, err)
		}
	}

	if kind == "move" && steps[0].isDir {
		if err := locations.PruneFolder(ctx, src); err != nil {
			return m.failure(ctx, err)
		}
	}
	return outcome{state: StateDone}
}

// stepResult is what one step did.
type stepResult struct {
	stop    *outcome // set when the job must wait for an answer to a clash
	kept    string   // the new name the entry took under Keep both
	skipped bool     // a link that the target storage cannot hold
}

// doStep copies or creates one entry at its place in the target. placed is the
// entry's path below the item, after folders kept under new names. A file or
// folder in the way of the entry is a clash too; a folder merges into a folder
// that is there already.
func (m *Manager) doStep(ctx context.Context, id, kind string, src, target locations.Resolved, steps []step, i int, placed string, renamed map[string]string, view *targetView) (stepResult, error) {
	st := steps[i]
	from := src.At(childRel(src.ID.Rel, st.rel))
	to := target.At(childRel(target.ID.Rel, placed))
	if blocked, err := view.blockedBelow(ctx, target, placed); err != nil || blocked {
		return stepResult{}, err
	}
	if st.link && to.Remote != "local" {
		return stepResult{skipped: true}, nil
	}
	if err := locations.CheckName(to); err != nil {
		return stepResult{}, err
	}

	info, exists, err := view.look(ctx, to)
	if err != nil {
		return stepResult{}, err
	}
	if exists && st.isDir && info.IsDir {
		return stepResult{}, view.guardMerge(ctx, to)
	}
	var kept string
	if exists {
		// The answer given for this clash, else the choice made for the rest of the job.
		j, err := m.load(id)
		if err != nil {
			return stepResult{}, err
		}
		choice := givenAnswer(j, to.ID.Format())
		if choice == "" {
			choice = j.Policy
		}
		if choice == "" {
			clash, err := clashFor(ctx, target, steps, i, renamed, to, info, view)
			if err != nil {
				return stepResult{}, err
			}
			if err := m.update(id, func(j *store.TransferJob) { j.Clash = clash }); err != nil {
				return stepResult{}, err
			}
			return stepResult{stop: &outcome{state: StateNeedsAnswer}}, nil
		}
		switch choice {
		case "skip":
			return stepResult{}, nil
		case "replace":
			switch {
			case st.isDir || st.link:
				if err := locations.Delete(ctx, m.sources, to); err != nil {
					return stepResult{}, err
				}
			case info.IsDir || to.Remote == "local":
				// The old item goes when the new one has arrived.
				if err := m.replaceItem(ctx, from, to, kind == "move"); err != nil {
					return stepResult{}, err
				}
				view.add(to, false)
				return stepResult{}, nil
			}
			// A storage file is overwritten in place; the storage or rclone keeps
			// the old one until the new one is complete. It must not be from itself.
			if !st.isDir && !st.link && info.Size == st.size {
				if err := view.checkOtherFolder(ctx, from.Parent(), to.Parent()); err != nil {
					return stepResult{}, err
				}
			}
		case "keep":
			name, err := locations.KeepBothName(ctx, to.Parent(), to.Name(), st.isDir)
			if err != nil {
				return stepResult{}, err
			}
			to = to.Parent().At(childRel(to.Parent().ID.Rel, name))
			kept = name
		}
	}
	switch {
	case st.link:
		if err := copyLink(from, to, st.target, kind == "move"); err != nil {
			return stepResult{}, err
		}
	case st.isDir:
		if err := locations.CreateFolder(ctx, to); err != nil {
			return stepResult{}, err
		}
	default:
		if err := copyFile(ctx, from, to, kind == "move"); err != nil {
			return stepResult{}, err
		}
	}
	view.add(to, st.isDir)
	return stepResult{kept: kept}, nil
}

// replaceItem puts the file from in the place of the item to. A copy is made
// complete under a hidden name first, so a copy that stops costs nothing.
func (m *Manager) replaceItem(ctx context.Context, from, to locations.Resolved, move bool) error {
	if move {
		return locations.Replace(ctx, m.sources, from, to)
	}
	tmp := locations.TempIn(to.Parent())
	err := copyFile(ctx, from, tmp, false)
	if err == nil {
		err = locations.Replace(ctx, m.sources, tmp, to)
	}
	if err != nil {
		locations.RemoveTemp(ctx, tmp)
	}
	return err
}

// onlyThisItem reports whether err concerns one item alone: its name cannot be
// used at the target, or the source item is gone or cannot be read. The job
// then leaves the item out and goes on.
func onlyThisItem(ctx context.Context, from locations.Resolved, err error) bool {
	if code, _ := errorCode(err); code == "INVALID_NAME" {
		return true
	}
	info, exists, statErr := locations.Stat(ctx, from)
	if statErr != nil {
		return false
	}
	if !exists {
		return true
	}
	return from.Remote == "local" && !info.IsDir && !info.IsLink && unreadable(from.Path())
}

// unreadable reports whether this device refuses to open the file at p.
func unreadable(p string) bool {
	f, err := os.Open(p)
	if err == nil {
		f.Close()
	}
	return errors.Is(err, fs.ErrPermission)
}

// passed is how many steps a job with the cursor key has finished.
func passed(steps []step, key string) int {
	if key == "" {
		return 0
	}
	return sort.Search(len(steps), func(i int) bool { return steps[i].key > key })
}

// placedRel maps a path below the item to where it lands: a folder kept under
// a new name moves everything below it.
func placedRel(rel string, renamed map[string]string) string {
	if len(renamed) == 0 || rel == "" {
		return rel
	}
	parts := strings.Split(rel, "/")
	for n := len(parts); n > 0; n-- {
		if to, ok := renamed[strings.Join(parts[:n], "/")]; ok {
			return path.Join(to, strings.Join(parts[n:], "/"))
		}
	}
	return rel
}

// parentOf drops the last segment of a relative path.
func parentOf(rel string) string {
	if i := strings.LastIndex(rel, "/"); i >= 0 {
		return rel[:i]
	}
	return ""
}

// clashFor describes the clash at step i. more counts the later files that
// also clash, so the app can offer "apply to the rest".
func clashFor(ctx context.Context, target locations.Resolved, steps []step, i int, renamed map[string]string, to locations.Resolved, info locations.Info, view *targetView) (*store.TransferClash, error) {
	more := 0
	// Under a folder that is a file in the way, nothing later can clash yet.
	later := steps[i+1:]
	if steps[i].isDir {
		later = nil
	}
	for _, later := range later {
		if later.isDir {
			continue
		}
		ok, err := view.has(ctx, target.At(childRel(target.ID.Rel, placedRel(later.rel, renamed))))
		if err != nil {
			return nil, err
		}
		if ok {
			more++
		}
	}
	return &store.TransferClash{
		Name:           to.Name(),
		Target:         to.ID.Format(),
		SourceSize:     steps[i].size,
		SourceModified: fmtTime(steps[i].modified),
		TargetSize:     info.Size,
		TargetModified: fmtTime(info.Modified),
		More:           more,
	}, nil
}

// keptName is the name the item is copied under: its own name, or the name
// Keep both gave it.
func keptName(src locations.Resolved, kept string) string {
	if kept != "" {
		return kept
	}
	return src.Name()
}

// omitted counts what a plan leaves out: folders that skip named, and items on
// this device that cannot be read or are no file, folder or link.
type omitted struct{ own, unread int }

// plan lists the item and everything below it, parents first. skip, when set,
// names folders to leave out with their contents. Only a local item can have
// something left out.
func plan(ctx context.Context, src locations.Resolved, skip func(dir string) bool) ([]step, omitted, error) {
	info, ok, err := locations.Stat(ctx, src)
	if err != nil {
		return nil, omitted{}, err
	}
	if !ok {
		return nil, omitted{}, &locations.Error{Code: "NOT_FOUND", Message: "the item is not there any more"}
	}
	if src.Remote == "local" {
		return planLocal(src, info, skip)
	}
	if !info.IsDir {
		return []step{{key: ".", size: info.Size, modified: info.Modified}}, omitted{}, nil
	}
	ctx = locations.ServerTimes(ctx)
	rfs, err := rclone.NewRcloneFS(ctx, src.Remote, src.Path())
	if err != nil {
		return nil, omitted{}, err
	}
	steps := []step{{key: ".", isDir: true}}
	opt := &operations.ListJSONOpt{Recurse: true, NoMimeType: true}
	err = operations.ListJSON(rfs.OpContext(ctx), rfs.Fs, "", opt, func(it *operations.ListJSONItem) error {
		steps = append(steps, step{
			key:      "./" + it.Path,
			rel:      it.Path,
			isDir:    it.IsDir,
			size:     it.Size,
			modified: it.ModTime.When,
		})
		return nil
	})
	if err != nil {
		return nil, omitted{}, err
	}
	sort.Slice(steps, func(a, b int) bool { return steps[a].key < steps[b].key })
	return steps, omitted{}, nil
}

// planLocal lists a local item below it without following links: a link is
// one step, carried as a link. A folder that skip names is left out with its
// contents, and so is anything that cannot be read or copied.
func planLocal(src locations.Resolved, info locations.Info, skip func(dir string) bool) ([]step, omitted, error) {
	root := src.Path()
	if info.IsLink {
		target, err := os.Readlink(root)
		if err != nil {
			return nil, omitted{}, err
		}
		return []step{{key: ".", link: true, target: target}}, omitted{}, nil
	}
	if !info.IsDir {
		return []step{{key: ".", size: info.Size, modified: info.Modified}}, omitted{}, nil
	}
	steps := []step{{key: ".", isDir: true}}
	var left omitted
	// leave handles an error at one entry below the item. A folder that cannot
	// be listed is a step already, so its place is kept.
	leave := func(d fs.DirEntry, err error) error {
		if !errors.Is(err, fs.ErrPermission) && !errors.Is(err, fs.ErrNotExist) {
			return err
		}
		if errors.Is(err, fs.ErrPermission) {
			left.unread++
		}
		if d.IsDir() {
			return filepath.SkipDir
		}
		return nil
	}
	err := filepath.WalkDir(root, func(p string, d fs.DirEntry, err error) error {
		if p == root {
			return err
		}
		if err != nil {
			return leave(d, err)
		}
		if d.IsDir() && skip != nil && skip(p) {
			left.own++
			return filepath.SkipDir
		}
		if t := d.Type(); !t.IsDir() && !t.IsRegular() && t&fs.ModeSymlink == 0 {
			left.unread++ // a socket or a device
			return nil
		}
		rel, err := filepath.Rel(root, p)
		if err != nil {
			return err
		}
		st := step{key: "./" + filepath.ToSlash(rel), rel: filepath.ToSlash(rel), isDir: d.IsDir()}
		switch {
		case d.Type()&fs.ModeSymlink != 0:
			st.link = true
			if st.target, err = os.Readlink(p); err != nil {
				return leave(d, err)
			}
		case !d.IsDir():
			fi, err := d.Info()
			if err != nil {
				return leave(d, err)
			}
			st.size, st.modified = fi.Size(), fi.ModTime()
		}
		steps = append(steps, st)
		return nil
	})
	if err != nil {
		return nil, omitted{}, err
	}
	sort.Slice(steps, func(a, b int) bool { return steps[a].key < steps[b].key })
	return steps, left, nil
}

// copyFile copies one file, or moves it when move is set. Inside one backend
// rclone copies on the server side; between backends the data passes through
// this device.
func copyFile(ctx context.Context, from, to locations.Resolved, move bool) error {
	fromDir, fromBase := from.Split()
	toDir, toBase := to.Split()
	srcFs, err := rclone.NewRcloneFS(ctx, from.Remote, fromDir)
	if err != nil {
		return err
	}
	dstFs, err := rclone.NewRcloneFS(ctx, to.Remote, toDir)
	if err != nil {
		return err
	}
	// Without this rclone leaves out a file whose size and time are those of the
	// one it replaces, and a move then deletes the only new copy.
	opCtx, ci := fsx.AddConfig(srcFs.OpContext(ctx))
	ci.IgnoreTimes = true
	if move {
		return operations.MoveFile(opCtx, dstFs.Fs, srcFs.Fs, toBase, fromBase)
	}
	return operations.CopyFile(opCtx, dstFs.Fs, srcFs.Fs, toBase, fromBase)
}

// copyLink makes a link at to that points where the link at from points. A
// move also removes the link at from. Links are only made on this device.
func copyLink(from, to locations.Resolved, target string, move bool) error {
	if err := os.Symlink(target, to.Path()); err != nil {
		return err
	}
	if move {
		return os.Remove(from.Path())
	}
	return nil
}

// failure turns an error from a step into the job's stop. An interrupted job
// has no failure.
func (m *Manager) failure(ctx context.Context, err error) outcome {
	if ctx.Err() != nil {
		return outcome{}
	}
	if errors.Is(err, ErrNotReady) {
		return outcome{state: StateQueued, waiting: true}
	}
	code, msg := errorCode(err)
	return outcome{state: StateFailed, code: code, msg: msg}
}

// load reads one job.
func (m *Manager) load(id string) (store.TransferJob, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	return m.st.TransferJobByID(id)
}

// update applies fn to a job and saves it.
func (m *Manager) update(id string, fn func(*store.TransferJob)) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	return m.updateLocked(id, fn)
}

// childRel joins a relative path to a name; an empty name leaves base as it is.
func childRel(base, name string) string {
	if name == "" {
		return base
	}
	return locations.JoinRel(base, name)
}

func totals(steps []step) (bytes, items int64) {
	for _, st := range steps {
		if !st.isDir {
			bytes += st.size
			items++
		}
	}
	return bytes, items
}

func boolInt(b bool) int64 {
	if b {
		return 1
	}
	return 0
}

func fmtTime(t time.Time) string {
	if t.IsZero() {
		return ""
	}
	return t.UTC().Format(time.RFC3339)
}
