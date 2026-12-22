// Package transfers runs the one queue of copy, move, upload and download jobs.
// Jobs are stored in the app database, so queued and paused jobs survive a
// restart. A job runs in the process that holds the queue: the app, or the
// daemon.
package transfers

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"errors"
	"sync"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/locations"
	"github.com/SyncterOrg/Syncter/go/internal/store"
)

// Job states, as the app reads them.
const (
	StateQueued      = "queued"
	StateRunning     = "running"
	StatePaused      = "paused"
	StateNeedsAnswer = "needs_answer"
	StateDone        = "done"
	StateFailed      = "failed"
	StateCancelled   = "cancelled"
)

// Job kinds that run through the queue beside copy, move, upload and download.
// They are run by Hooks, not by the copy code.
const (
	KindSync    = "sync"
	KindPin     = "pin"
	KindRestore = "restore"
	KindUpload  = "upload"
)

// isHookKind reports whether a job of kind runs through Hooks.
func isHookKind(kind string) bool {
	return kind == KindSync || kind == KindPin || kind == KindRestore
}

// Hooks run the job kinds the copy code does not know. The engine sets them;
// they must not call back into the Manager, which holds its lock while the
// queue is pumped.
type Hooks struct {
	// Remotes lists the rclone remotes a job uses, for the slot limits.
	Remotes func(j store.TransferJob) ([]string, error)
	// Fits reports whether a queued pin may start now: the pin limit and the
	// free space leave room for it.
	Fits func(j store.TransferJob) bool
	// Sync runs the sync pair of a sync job, as a dry run when dryRun is set.
	Sync func(ctx context.Context, j store.TransferJob, dryRun bool) error
	// Pin fills the cache copy of a pin. An interrupted pin starts again.
	Pin func(ctx context.Context, j store.TransferJob) error
	// Stage copies a backup item into a new staging folder and returns the
	// path of the item there, named for dst, and the staging folder to remove
	// when the restore is done.
	Stage func(ctx context.Context, j store.TransferJob, dst locations.Resolved) (picked, staged string, err error)
}

// Concurrency limits: how many jobs may touch one Location at a time. A job
// that copies between two Locations counts against both. A device folder is
// local disk, which takes more parallel streams than a network storage.
const (
	LocalLimit  = 4
	RemoteLimit = 2
)

// Manager holds the queue. Its methods are safe for concurrent use.
type Manager struct {
	open    func() (*store.Store, error)
	sources locations.Sources
	now     func() time.Time

	mu      sync.Mutex
	st      *store.Store
	enabled bool // true between Start and Stop: only then do jobs run
	active  map[string]*run
	hooks   Hooks
	wg      sync.WaitGroup
}

// SetHooks sets the functions that run sync, pin and restore jobs. Call it
// before Start.
func (m *Manager) SetHooks(h Hooks) {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.hooks = h
}

// run is one job that is executing now.
type run struct {
	cancel     context.CancelFunc
	remotes    []string
	pausing    bool // set by Pause: stop after the current file
	userCancel bool // set by Cancel: the job ends as cancelled
}

// outcome is how one execution of a job ended. An empty state means the
// execution was interrupted (paused by Stop or cancelled) and the caller
// decides the state.
type outcome struct {
	state string
	code  string
	msg   string
}

// New makes a queue that opens its database with open and resolves Locations
// with sources.
func New(open func() (*store.Store, error), sources locations.Sources) *Manager {
	return &Manager{open: open, sources: sources, now: time.Now, active: map[string]*run{}}
}

// Start opens the database, sets jobs that were running back to queued, and
// starts the jobs that fit. Calling it again while running changes nothing.
func (m *Manager) Start() error {
	m.mu.Lock()
	defer m.mu.Unlock()
	if err := m.openLocked(); err != nil {
		return err
	}
	m.enabled = true
	jobs, err := m.st.TransferJobs()
	if err != nil {
		return err
	}
	for _, j := range jobs {
		if j.State == StateRunning {
			if err := m.updateLocked(j.ID, func(j *store.TransferJob) { j.State = StateQueued }); err != nil {
				return err
			}
		}
	}
	m.pumpLocked()
	return nil
}

// Stop interrupts running jobs. Each returns to queued and resumes at its
// current file on the next Start. It waits until they stop.
func (m *Manager) Stop() {
	m.mu.Lock()
	m.enabled = false
	for _, r := range m.active {
		r.cancel()
	}
	m.mu.Unlock()
	m.wg.Wait()
	m.mu.Lock()
	defer m.mu.Unlock()
	if m.st != nil {
		m.st.Close()
		m.st = nil
	}
}

// Add queues a copy, move, upload or download from one Location to a folder.
// It checks the request now; the job runs when its Locations have a free slot.
func (m *Manager) Add(ctx context.Context, kind, from, to string) (store.TransferJob, error) {
	switch kind {
	case "copy", "move", "upload", "download":
	default:
		return store.TransferJob{}, fail("INVALID_INPUT", "the transfer kind must be copy, move, upload or download")
	}
	src, err := locations.Resolve(from, m.sources)
	if err != nil {
		return store.TransferJob{}, err
	}
	dst, err := locations.Resolve(to, m.sources)
	if err != nil {
		return store.TransferJob{}, err
	}
	if err := locations.CheckTransfer(ctx, m.sources, kind, src, dst); err != nil {
		return store.TransferJob{}, err
	}
	id, err := newID()
	if err != nil {
		return store.TransferJob{}, err
	}
	m.mu.Lock()
	defer m.mu.Unlock()
	if err := m.openLocked(); err != nil {
		return store.TransferJob{}, err
	}
	now := m.stamp()
	j := store.TransferJob{
		ID: id, Kind: kind, Source: src.ID.Format(), Dest: dst.ID.Format(),
		State: StateQueued, Mode: locations.TransferMode(src, dst),
		CreatedAt: now, UpdatedAt: now,
	}
	if err := m.st.SaveTransferJob(j); err != nil {
		return store.TransferJob{}, err
	}
	m.pumpLocked()
	return j, nil
}

// AddPicked queues an upload of each path the person picked, into the folder
// dest. Every path is checked before any job is queued, so one refused path
// queues none. Each path is its own job, so a clash or a pause stops one item.
func (m *Manager) AddPicked(ctx context.Context, paths []string, dest string) ([]store.TransferJob, error) {
	if len(paths) == 0 {
		return nil, fail("INVALID_INPUT", "pick at least one file or folder")
	}
	dst, err := locations.Resolve(dest, m.sources)
	if err != nil {
		return nil, err
	}
	srcs := make([]locations.Resolved, 0, len(paths))
	for _, p := range paths {
		src, err := locations.PickedSource(ctx, m.sources, p)
		if err != nil {
			return nil, err
		}
		if err := locations.CheckTransfer(ctx, m.sources, "upload", src, dst); err != nil {
			return nil, err
		}
		srcs = append(srcs, src)
	}
	m.mu.Lock()
	defer m.mu.Unlock()
	if err := m.openLocked(); err != nil {
		return nil, err
	}
	jobs := make([]store.TransferJob, 0, len(srcs))
	for _, src := range srcs {
		id, err := newID()
		if err != nil {
			return nil, err
		}
		now := m.stamp()
		cur := cursor{Picked: src.Path()}
		j := store.TransferJob{
			ID: id, Kind: "upload", Source: src.ID.Format(), Dest: dst.ID.Format(),
			State: StateQueued, Mode: locations.TransferMode(src, dst),
			Cursor: cur.encode(), CreatedAt: now, UpdatedAt: now,
		}
		if err := m.st.SaveTransferJob(j); err != nil {
			return nil, err
		}
		jobs = append(jobs, j)
	}
	m.pumpLocked()
	return jobs, nil
}

// AddDownload queues a download of each item to the folder the person picked
// on this device. Every item is checked before any job is queued. Each item is
// its own job, as for uploads; the folder stays in the job's cursor.
func (m *Manager) AddDownload(ctx context.Context, sources []string, folder string) ([]store.TransferJob, error) {
	if len(sources) == 0 {
		return nil, fail("INVALID_INPUT", "pick at least one item to download")
	}
	dst, err := locations.PickedFolder(ctx, m.sources, folder)
	if err != nil {
		return nil, err
	}
	srcs := make([]locations.Resolved, 0, len(sources))
	for _, raw := range sources {
		src, err := locations.Resolve(raw, m.sources)
		if err != nil {
			return nil, err
		}
		if err := locations.CheckTransfer(ctx, m.sources, "download", src, dst); err != nil {
			return nil, err
		}
		srcs = append(srcs, src)
	}
	m.mu.Lock()
	defer m.mu.Unlock()
	if err := m.openLocked(); err != nil {
		return nil, err
	}
	jobs := make([]store.TransferJob, 0, len(srcs))
	for _, src := range srcs {
		id, err := newID()
		if err != nil {
			return nil, err
		}
		now := m.stamp()
		cur := cursor{PickedDest: dst.Root}
		j := store.TransferJob{
			ID: id, Kind: "download", Source: src.ID.Format(), Dest: dst.ID.Format(),
			State: StateQueued, Mode: locations.TransferMode(src, dst),
			Cursor: cur.encode(), CreatedAt: now, UpdatedAt: now,
		}
		if err := m.st.SaveTransferJob(j); err != nil {
			return nil, err
		}
		jobs = append(jobs, j)
	}
	m.pumpLocked()
	return jobs, nil
}

// List returns the queue in the order the jobs were added.
func (m *Manager) List() ([]store.TransferJob, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if err := m.openLocked(); err != nil {
		return nil, err
	}
	return m.st.TransferJobs()
}

// Answer gives the answer to a clash that stopped a job. action is replace,
// skip or keep. With applyToRest the same answer covers the other clashes of
// this job.
func (m *Manager) Answer(id, action string, applyToRest bool) error {
	switch action {
	case "replace", "skip", "keep":
	default:
		return fail("INVALID_INPUT", "the answer must be replace, skip or keep")
	}
	return m.change(id, func(j *store.TransferJob) error {
		if j.State != StateNeedsAnswer {
			return fail("JOB_STATE", "this job is not waiting for an answer")
		}
		j.Answer = action
		if applyToRest {
			j.Policy = action
		}
		j.Clash = nil
		j.State = StateQueued
		return nil
	})
}

// Pause stops a job. A running job finishes its current file, then waits.
func (m *Manager) Pause(id string) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	if err := m.openLocked(); err != nil {
		return err
	}
	return m.pauseLocked(id)
}

func (m *Manager) pauseLocked(id string) error {
	return m.updateChecked(id, func(j *store.TransferJob) error {
		if isHookKind(j.Kind) {
			return fail("JOB_STATE", "sync, pin and restore jobs cannot be paused; cancel them")
		}
		switch j.State {
		case StateQueued:
			j.State = StatePaused
		case StateRunning:
			if r := m.active[id]; r != nil {
				r.pausing = true
			}
			j.State = StatePaused
		default:
			return fail("JOB_STATE", "this job cannot be paused now")
		}
		return nil
	})
}

// Resume starts a paused job again from its current file.
func (m *Manager) Resume(id string) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	if err := m.openLocked(); err != nil {
		return err
	}
	return m.resumeLocked(id)
}

func (m *Manager) resumeLocked(id string) error {
	err := m.updateChecked(id, func(j *store.TransferJob) error {
		if j.State != StatePaused {
			return fail("JOB_STATE", "this job is not paused")
		}
		j.State = StateQueued
		if r := m.active[id]; r != nil {
			// Still finishing its current file: keep running.
			r.pausing = false
			j.State = StateRunning
		}
		return nil
	})
	m.pumpLocked()
	return err
}

// Retry runs a failed or cancelled job again. It starts at the file that
// failed; that file is copied again from zero.
func (m *Manager) Retry(id string) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	if err := m.openLocked(); err != nil {
		return err
	}
	err := m.updateChecked(id, func(j *store.TransferJob) error {
		if j.State != StateFailed && j.State != StateCancelled {
			return fail("JOB_STATE", "only a failed or cancelled job can be retried")
		}
		j.State = StateQueued
		j.ErrorCode, j.ErrorMessage = "", ""
		return nil
	})
	m.pumpLocked()
	return err
}

// Cancel ends a job. A running job stops at once; its current file may be
// left partly copied.
func (m *Manager) Cancel(id string) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	if err := m.openLocked(); err != nil {
		return err
	}
	return m.cancelLocked(id)
}

func (m *Manager) cancelLocked(id string) error {
	if r := m.active[id]; r != nil {
		r.userCancel = true
		r.cancel()
		return nil
	}
	return m.updateChecked(id, func(j *store.TransferJob) error {
		switch j.State {
		case StateQueued, StatePaused, StateNeedsAnswer, StateFailed:
			j.State = StateCancelled
			return nil
		}
		return fail("JOB_STATE", "this job cannot be cancelled now")
	})
}

// PauseAll pauses every queued or running job.
func (m *Manager) PauseAll() error {
	return m.each(func(j store.TransferJob) error {
		if j.State == StateQueued || j.State == StateRunning {
			return m.pauseLocked(j.ID)
		}
		return nil
	})
}

// ResumeAll resumes every paused job.
func (m *Manager) ResumeAll() error {
	return m.each(func(j store.TransferJob) error {
		if j.State == StatePaused {
			return m.resumeLocked(j.ID)
		}
		return nil
	})
}

// ClearFinished removes done, failed and cancelled jobs from the queue. It
// reports how many were removed.
func (m *Manager) ClearFinished() (int64, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if err := m.openLocked(); err != nil {
		return 0, err
	}
	return m.st.DeleteTransferJobs(StateDone, StateFailed, StateCancelled)
}

// each runs fn for every job under the queue lock.
func (m *Manager) each(fn func(store.TransferJob) error) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	if err := m.openLocked(); err != nil {
		return err
	}
	jobs, err := m.st.TransferJobs()
	if err != nil {
		return err
	}
	for _, j := range jobs {
		if err := fn(j); err != nil {
			return err
		}
	}
	return nil
}

// openLocked opens the database when it is not open. The queue runs only
// after Start; opening alone lets the app read and change the list.
func (m *Manager) openLocked() error {
	if m.st != nil {
		return nil
	}
	st, err := m.open()
	if err != nil {
		return err
	}
	m.st = st
	return nil
}

// change loads one job under the lock, applies fn and saves it.
func (m *Manager) change(id string, fn func(*store.TransferJob) error) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	if err := m.openLocked(); err != nil {
		return err
	}
	err := m.updateChecked(id, fn)
	m.pumpLocked()
	return err
}

// updateChecked is updateLocked with fn's own error.
func (m *Manager) updateChecked(id string, fn func(*store.TransferJob) error) error {
	j, err := m.st.TransferJobByID(id)
	if errors.Is(err, store.ErrNotFound) {
		return fail("NOT_FOUND", "no transfer with that ID")
	}
	if err != nil {
		return err
	}
	if err := fn(&j); err != nil {
		return err
	}
	j.UpdatedAt = m.stamp()
	return m.st.SaveTransferJob(j)
}

// updateLocked applies fn to a stored job. Callers hold the lock.
func (m *Manager) updateLocked(id string, fn func(*store.TransferJob)) error {
	return m.updateChecked(id, func(j *store.TransferJob) error {
		fn(j)
		return nil
	})
}

// pumpLocked starts every queued job whose Locations have a free slot. It
// runs after any change to the queue.
func (m *Manager) pumpLocked() {
	if !m.enabled || m.st == nil {
		return
	}
	jobs, err := m.st.TransferJobs()
	if err != nil {
		return
	}
	busy := map[string]int{}
	for _, r := range m.active {
		for _, remote := range r.remotes {
			busy[remote]++
		}
	}
	for _, j := range jobs {
		if j.State != StateQueued {
			continue
		}
		var remotes []string
		if isHookKind(j.Kind) {
			if j.Kind == KindPin && m.hooks.Fits != nil && !m.hooks.Fits(j) {
				continue
			}
			if m.hooks.Remotes == nil {
				m.failLocked(j, fail("IO_ERROR", "the transfer did not complete"))
				continue
			}
			r, err := m.hooks.Remotes(j)
			if err != nil {
				m.failLocked(j, err)
				continue
			}
			remotes = r
		} else {
			src, dst, err := m.resolveJob(j)
			if err != nil {
				m.failLocked(j, err)
				continue
			}
			remotes = uniqueRemotes(src.Remote, dst.Remote)
		}
		if !fits(remotes, busy) {
			continue
		}
		for _, remote := range remotes {
			busy[remote]++
		}
		ctx, cancel := context.WithCancel(context.Background())
		m.active[j.ID] = &run{cancel: cancel, remotes: remotes}
		m.wg.Add(1)
		j.State = StateRunning
		j.UpdatedAt = m.stamp()
		if err := m.st.SaveTransferJob(j); err != nil {
			cancel()
			m.wg.Done()
			delete(m.active, j.ID)
			return
		}
		go m.execute(ctx, j.ID)
	}
}

// failLocked stores a job that cannot run.
func (m *Manager) failLocked(j store.TransferJob, err error) {
	j.State = StateFailed
	j.ErrorCode, j.ErrorMessage = errorCode(err)
	j.UpdatedAt = m.stamp()
	_ = m.st.SaveTransferJob(j)
}

// execute runs one job to its next stop and records how it stopped.
func (m *Manager) execute(ctx context.Context, id string) {
	defer m.wg.Done()
	o := m.work(ctx, id)

	m.mu.Lock()
	defer m.mu.Unlock()
	r := m.active[id]
	delete(m.active, id)
	if r == nil {
		r = &run{}
	}
	switch {
	case o.state == "" && r.userCancel:
		o.state = StateCancelled
	case o.state == "":
		o.state = StateQueued // interrupted by Stop: resume on the next Start
	case o.state == StatePaused && !r.pausing:
		o.state = StateQueued
	}
	_ = m.updateLocked(id, func(j *store.TransferJob) {
		j.State = o.state
		j.ErrorCode, j.ErrorMessage = o.code, o.msg
	})
	m.pumpLocked()
}

// resolveJob maps a job's stored Location IDs to their addresses. An upload of
// a picked item keeps its path in the cursor, so its source is not a place.
func (m *Manager) resolveJob(j store.TransferJob) (src, dst locations.Resolved, err error) {
	pos, err := readCursor(j.Cursor)
	if err != nil {
		return src, dst, err
	}
	if pos.Picked != "" {
		if src, err = locations.PickedAt(pos.Picked); err != nil {
			return src, dst, err
		}
	} else if src, err = locations.Resolve(j.Source, m.sources); err != nil {
		return src, dst, err
	}
	if pos.PickedDest != "" {
		dst, err = locations.PickedFolder(context.Background(), m.sources, pos.PickedDest)
		return src, dst, err
	}
	dst, err = locations.Resolve(j.Dest, m.sources)
	return src, dst, err
}

// isPausing reports whether Pause asked a running job to stop after its
// current file.
func (m *Manager) isPausing(id string) bool {
	m.mu.Lock()
	defer m.mu.Unlock()
	r := m.active[id]
	return r != nil && r.pausing
}

// stamp returns the current time for stored rows.
func (m *Manager) stamp() string {
	return m.now().UTC().Format(time.RFC3339Nano)
}

// fits reports whether a job touching remotes can start with the busy counts.
func fits(remotes []string, busy map[string]int) bool {
	for _, remote := range remotes {
		limit := RemoteLimit
		if remote == "local" {
			limit = LocalLimit
		}
		if busy[remote] >= limit {
			return false
		}
	}
	return true
}

// uniqueRemotes lists the remotes of a job's two ends, once each.
func uniqueRemotes(a, b string) []string {
	if a == b {
		return []string{a}
	}
	return []string{a, b}
}

// fail builds a Location error, which carries a code for the app.
func fail(code, msg string) error {
	return &locations.Error{Code: code, Message: msg}
}

// errorCode returns the code and message to store for err.
func errorCode(err error) (string, string) {
	var le *locations.Error
	if errors.As(err, &le) {
		return le.Code, le.Message
	}
	return "IO_ERROR", "the transfer did not complete"
}

func newID() (string, error) {
	b := make([]byte, 8)
	if _, err := rand.Read(b); err != nil {
		return "", err
	}
	return hex.EncodeToString(b), nil
}
