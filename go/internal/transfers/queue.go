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
	"slices"
	"strings"
	"sync"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/crash"
	"github.com/SyncterOrg/Syncter/go/internal/locations"
	"github.com/SyncterOrg/Syncter/go/internal/resticops"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	"github.com/rclone/rclone/fs/accounting"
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

// ErrNotReady marks a place that cannot be used yet: the vault that holds its
// login is locked, the server did not show its key yet, or the system keeps its
// folder closed until the app opens it. A job that meets it stays queued and is tried again.
var ErrNotReady = errors.New("the place is not open yet")

// readyRetry is how long a job waits before its places are tried again when
// nothing tells the queue that they opened.
const readyRetry = time.Minute

// saveRetry is how long a job that ended waits before it is saved again, when
// the database could not be written.
const saveRetry = time.Second

// Hooks give the queue what the copy code does not know. The engine sets them.
// They must not call back into the Manager.
type Hooks struct {
	// Resolve maps a Location ID to its address, and opens its connection when
	// that is needed. An error that wraps ErrNotReady makes the job wait.
	Resolve func(raw string) (locations.Resolved, error)
	// Closed reports whether the system keeps the folder or file at path closed
	// to Syncter for now.
	Closed func(path string) bool
	// Fits reports whether a queued pin may start now: the pin limit and the
	// free space leave room for it. The queue holds its lock meanwhile.
	Fits func(j store.TransferJob) bool
	// Sync runs the sync pair of a sync job, as a dry run when dryRun is set.
	Sync func(ctx context.Context, j store.TransferJob, dryRun bool) error
	// Pin fills the cache copy of a pin. An interrupted pin starts again.
	Pin func(ctx context.Context, j store.TransferJob) error
	// Stage copies the backup item of a restore job into the empty folder of s
	// and returns the path of the item there, which has the name it gets in dst.
	Stage func(ctx context.Context, j store.TransferJob, dst locations.Resolved, s Staging) (item string, err error)
	// StageRoot is the folder on this device that holds the copies of restores
	// to a storage.
	StageRoot func() string
	// CheckRestore reports whether the backup item src can be read now and has
	// room on its way to dst.
	CheckRestore func(ctx context.Context, src, dst locations.Resolved) error
	// KeepLogins keeps the cloud sign-ins valid while a job runs, until the
	// function it returns is called.
	KeepLogins func() (stop func())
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
	enabled bool            // true between Start and Stop: only then do jobs run
	only    map[string]bool // when set, the only jobs that run; see StartOnly
	active  map[string]*run
	waiting map[string]bool // queued jobs whose places are not open, or that have no room, yet
	wake    *time.Timer     // tries the waiting jobs again
	hooks   Hooks
	wg      sync.WaitGroup
}

// SetHooks sets what the engine gives the queue. Call it before Start.
func (m *Manager) SetHooks(h Hooks) {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.hooks = h
}

// run is one job that is executing now.
type run struct {
	cancel     context.CancelFunc
	slots      []string
	pausing    bool                  // set by Pause: stop after the current file
	userCancel bool                  // set by Cancel: the job ends as cancelled
	ended      chan struct{}         // closed when the job has stopped
	stats      *accounting.StatsInfo // counts the job's bytes as they move
	counted    int64                 // the bytes of stats that the stored job already has
}

// outcome is how one execution of a job ended. An empty state means the
// execution was interrupted (paused by Stop or cancelled) and the caller
// decides the state.
type outcome struct {
	state   string
	code    string
	msg     string
	waiting bool // queued again until its places are open
}

// New makes a queue that opens its database with open and resolves Locations
// with sources.
func New(open func() (*store.Store, error), sources locations.Sources) *Manager {
	return &Manager{open: open, sources: sources, now: time.Now, active: map[string]*run{}, waiting: map[string]bool{}}
}

// Start opens the database, sets jobs that were running back to queued, and
// starts the jobs that fit. Call it again when places may have opened, such as
// after the vault opens: the jobs that waited for them are tried at once.
func (m *Manager) Start() error {
	m.mu.Lock()
	defer m.mu.Unlock()
	if err := m.openLocked(); err != nil {
		return err
	}
	if !m.enabled {
		jobs, err := m.st.TransferJobs()
		if err != nil {
			return err
		}
		for _, j := range jobs {
			if j.State == StateRunning && m.active[j.ID] == nil {
				if err := m.updateLocked(j.ID, func(j *store.TransferJob) { j.State = StateQueued }); err != nil {
					return err
				}
			}
		}
		m.sweepStagedLocked(jobs)
		m.enabled = true
	}
	clear(m.waiting)
	m.pumpLocked()
	return nil
}

// StartOnly is Start for the jobs named by ids. The other jobs stay queued.
func (m *Manager) StartOnly(ids []string) error {
	m.mu.Lock()
	m.only = make(map[string]bool, len(ids))
	for _, id := range ids {
		m.only[id] = true
	}
	m.mu.Unlock()
	return m.Start()
}

// Look takes over what another process changed in the stored list: jobs it
// added, answered or resumed start, and running jobs it paused or cancelled stop.
func (m *Manager) Look() {
	m.mu.Lock()
	defer m.mu.Unlock()
	if !m.enabled {
		return
	}
	m.followListLocked()
	m.pumpLocked()
}

func (m *Manager) followListLocked() {
	for id, r := range m.active {
		m.followLocked(id, r)
	}
}

func (m *Manager) followLocked(id string, r *run) {
	j, err := m.st.TransferJobByID(id)
	if err != nil {
		return
	}
	switch j.State {
	case StateCancelled:
		r.userCancel = true
		r.cancel()
	case StatePaused:
		r.pausing = true
	case StateQueued: // resumed while its current file was still copied
		if r.userCancel {
			return // cancelled, then retried: it starts again once this run has ended
		}
		r.pausing = false
		_ = m.updateChecked(id, func(j *store.TransferJob) error {
			if j.State != StateQueued {
				return fail("JOB_STATE", "this job was changed meanwhile")
			}
			j.State = StateRunning
			return nil
		})
	}
}

// Stop interrupts running jobs. Each returns to queued and resumes at its
// current file on the next Start. It waits until they stop.
func (m *Manager) Stop() {
	m.mu.Lock()
	m.enabled = false
	m.only = nil
	if m.wake != nil {
		m.wake.Stop()
	}
	m.followListLocked() // a pause or cancel of another process still counts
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
	src, err := m.resolve(from)
	if err != nil {
		return store.TransferJob{}, err
	}
	if src.ID.Kind == locations.KindSnap && kind == "copy" {
		// A copy out of a backup reads the snapshot, as a restore does.
		return m.AddRestore(ctx, Restore{Item: from, Dest: to})
	}
	dst, err := m.resolve(to)
	if err != nil {
		return store.TransferJob{}, err
	}
	if err := locations.CheckTransfer(ctx, m.sources, kind, src, dst); err != nil {
		return store.TransferJob{}, err
	}
	jobs, err := m.queue(store.TransferJob{
		Kind: kind, Source: src.ID.Format(), Dest: dst.ID.Format(), Mode: locations.TransferMode(src, dst),
	})
	if err != nil {
		return store.TransferJob{}, err
	}
	return jobs[0], nil
}

// queue stores jobs as queued, all or none, and starts what fits.
func (m *Manager) queue(jobs ...store.TransferJob) ([]store.TransferJob, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if err := m.openLocked(); err != nil {
		return nil, err
	}
	return m.queueLocked(jobs...)
}

func (m *Manager) queueLocked(jobs ...store.TransferJob) ([]store.TransferJob, error) {
	for i := range jobs {
		id, err := newID()
		if err != nil {
			return nil, err
		}
		now := m.stamp()
		jobs[i].ID, jobs[i].State, jobs[i].CreatedAt, jobs[i].UpdatedAt = id, StateQueued, now, now
	}
	if err := m.st.SaveTransferJobs(jobs); err != nil {
		return nil, err
	}
	m.pumpLocked()
	return jobs, nil
}

// AddPicked queues an upload of each path the person picked, into the folder
// dest. Every path is checked before any job is queued, so one refused path
// queues none. Each path is its own job, so a clash or a pause stops one item.
func (m *Manager) AddPicked(ctx context.Context, paths []string, dest string) ([]store.TransferJob, error) {
	if len(paths) == 0 {
		return nil, fail("INVALID_INPUT", "pick at least one file or folder")
	}
	dst, err := m.resolve(dest)
	if err != nil {
		return nil, err
	}
	jobs := make([]store.TransferJob, 0, len(paths))
	for _, p := range paths {
		src, err := locations.PickedSource(ctx, m.sources, p)
		if err != nil {
			return nil, err
		}
		if err := locations.CheckTransfer(ctx, m.sources, "upload", src, dst); err != nil {
			return nil, err
		}
		jobs = append(jobs, store.TransferJob{
			Kind: "upload", Source: src.ID.Format(), Dest: dst.ID.Format(),
			Mode: locations.TransferMode(src, dst), Cursor: cursor{Picked: src.Path()}.encode(),
		})
	}
	return m.queue(jobs...)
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
	jobs := make([]store.TransferJob, 0, len(sources))
	for _, raw := range sources {
		src, err := m.resolve(raw)
		if err != nil {
			return nil, err
		}
		if err := locations.CheckTransfer(ctx, m.sources, "download", src, dst); err != nil {
			return nil, err
		}
		jobs = append(jobs, store.TransferJob{
			Kind: "download", Source: src.ID.Format(), Dest: dst.ID.Format(),
			Mode: locations.TransferMode(src, dst), Cursor: cursor{PickedDest: dst.Root}.encode(),
		})
	}
	return m.queue(jobs...)
}

// List returns the queue in the order the jobs were added. A running job also
// counts the bytes of the file it copies now.
func (m *Manager) List() ([]store.TransferJob, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if err := m.openLocked(); err != nil {
		return nil, err
	}
	jobs, err := m.st.TransferJobs()
	for i := range jobs {
		if r := m.active[jobs[i].ID]; r != nil && r.stats != nil {
			done := jobs[i].BytesDone + r.stats.GetBytes() - r.counted
			jobs[i].BytesDone = max(jobs[i].BytesDone, min(done, jobs[i].BytesTotal))
		}
	}
	return jobs, err
}

// Waiting reports whether a queued job waits for a place that is not open yet,
// or a pin for room.
func (m *Manager) Waiting(id string) bool {
	m.mu.Lock()
	defer m.mu.Unlock()
	return m.waiting[id]
}

// Answer gives the answer to a clash that stopped a job. action is replace,
// skip or keep. With applyToRest the same answer covers the other clashes of
// this job. target, when given, is the clash the person saw: a job that has
// moved on to another one refuses the answer.
func (m *Manager) Answer(id, action string, applyToRest bool, target string) error {
	switch action {
	case "replace", "skip", "keep":
	default:
		return fail("INVALID_INPUT", "the answer must be replace, skip or keep")
	}
	return m.change(id, func(j *store.TransferJob) error {
		if j.State != StateNeedsAnswer {
			return fail("JOB_STATE", "this job is not waiting for an answer")
		}
		at := ""
		if j.Clash != nil {
			at = j.Clash.Target
		}
		if target != "" && target != at {
			return fail("JOB_STATE", "this job is at another item now")
		}
		j.Answer = answerFor(action, at)
		if applyToRest {
			j.Policy = action
		}
		j.Clash = nil
		j.State = StateQueued
		return nil
	})
}

// answerFor is an answer as it is stored: the action, then the Location it was
// given for. The job uses it nowhere else.
func answerFor(action, target string) string { return action + " " + target }

// givenAnswer returns the answer stored in j when it is for target.
func givenAnswer(j store.TransferJob, target string) string {
	action, at, _ := strings.Cut(j.Answer, " ")
	if at != "" && at != target {
		return ""
	}
	return action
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
		j.Clash = nil
		j.ErrorCode, j.ErrorMessage = "", ""
		return nil
	})
	m.pumpLocked()
	return err
}

// Cancel ends a job. A running job stops at once; its current file may be
// left partly copied.
func (m *Manager) Cancel(id string) error {
	_, err := m.cancel(id)
	return err
}

// CancelAndWait is Cancel that returns when the job has stopped.
func (m *Manager) CancelAndWait(id string) error {
	running, err := m.cancel(id)
	if running != nil {
		<-running.ended
	}
	return err
}

// cancel marks a job as cancelled. It returns the run to wait for when the job
// is running; that run cleans up after itself. A job that runs in another process
// is marked only: that process stops it when it looks at the list.
func (m *Manager) cancel(id string) (*run, error) {
	running, elsewhere, err := m.markCancelled(id)
	if err == nil && running == nil && !elsewhere {
		m.dropStaged(id)
	}
	return running, err
}

func (m *Manager) markCancelled(id string) (running *run, elsewhere bool, err error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if err := m.openLocked(); err != nil {
		return nil, false, err
	}
	if r := m.active[id]; r != nil {
		m.followLocked(id, r) // a resume of another process came before this cancel
		r.userCancel = true
		r.cancel()
		return r, false, nil
	}
	err = m.updateChecked(id, func(j *store.TransferJob) error {
		switch j.State {
		case StateQueued, StateRunning, StatePaused, StateNeedsAnswer, StateFailed:
			elsewhere = j.State == StateRunning
			j.State = StateCancelled
			return nil
		}
		return fail("JOB_STATE", "this job cannot be cancelled now")
	})
	return nil, elsewhere, err
}

// PauseAll pauses every queued or running job that can be paused. Sync, pin and
// restore jobs cannot; they go on.
func (m *Manager) PauseAll() error {
	return m.each(func(j store.TransferJob) error {
		if !isHookKind(j.Kind) && (j.State == StateQueued || j.State == StateRunning) {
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
	jobs, err := m.List()
	if err != nil {
		return 0, err
	}
	for _, j := range jobs {
		if j.State == StateFailed {
			m.dropStaged(j.ID)
		}
	}
	m.mu.Lock()
	defer m.mu.Unlock()
	if err := m.openLocked(); err != nil {
		return 0, err
	}
	return m.st.DeleteTransferJobs(StateDone, StateFailed, StateCancelled)
}

// each runs fn for every job under the queue lock. A job that fails does not
// stop the ones after it; the first error is returned.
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
	var first error
	for _, j := range jobs {
		if err := fn(j); err != nil && first == nil {
			first = err
		}
	}
	return first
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
	err := m.st.UpdateTransferJob(id, func(j *store.TransferJob) error {
		if err := fn(j); err != nil {
			return err
		}
		j.UpdatedAt = m.stamp()
		return nil
	})
	if errors.Is(err, store.ErrNotFound) {
		return fail("NOT_FOUND", "no transfer with that ID")
	}
	return err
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
		m.wakeLocked()
		return
	}
	busy := map[string]int{}
	for _, r := range m.active {
		for _, slot := range r.slots {
			busy[slot]++
		}
	}
	for _, j := range jobs {
		if j.State != StateQueued || m.waiting[j.ID] || m.active[j.ID] != nil || (m.only != nil && !m.only[j.ID]) {
			continue
		}
		if j.Kind == KindPin && m.hooks.Fits != nil && !m.hooks.Fits(j) {
			m.waitLocked(j.ID) // room can come from anywhere, so it is tried again
			continue
		}
		slots := m.slots(j)
		if !fits(slots, busy) {
			continue
		}
		for _, slot := range slots {
			busy[slot]++
		}
		ctx, cancel := context.WithCancel(context.Background())
		m.active[j.ID] = &run{cancel: cancel, slots: slots, ended: make(chan struct{})}
		m.wg.Add(1)
		if err := m.updateChecked(j.ID, func(j *store.TransferJob) error {
			if j.State != StateQueued {
				return fail("JOB_STATE", "this job was changed meanwhile")
			}
			j.State = StateRunning
			return nil
		}); err != nil {
			cancel()
			m.wg.Done()
			delete(m.active, j.ID)
			m.wakeLocked() // it stays queued when the database could not be written
			continue
		}
		go m.execute(ctx, j.ID)
	}
}

// slots names what a job uses, for the concurrency limits: "local" for this
// device, else the connection or backup of its Location. It reads the IDs only.
// Opening a connection can take long, and the queue holds its lock here.
func (m *Manager) slots(j store.TransferJob) []string {
	var out []string
	use := func(raw string) {
		slot := "local" // a pin's destination is no Location: its copy is on this device
		if id, err := locations.Parse(raw); err == nil && id.Kind != locations.KindLocal {
			slot = string(id.Kind) + ":" + id.Head
		}
		if !slices.Contains(out, slot) {
			out = append(out, slot)
		}
	}
	for _, raw := range []string{j.Source, j.Dest} {
		id, err := locations.Parse(raw)
		if err != nil || id.Kind != locations.KindPair {
			use(raw)
			continue
		}
		a, b, _ := m.sources.Pair(id.Head)
		if id.Side == "b" {
			a = b
		}
		use(a)
	}
	if j.Kind == KindSync {
		out = append(out, "pair:"+j.Source) // one run of a pair at a time
	}
	return out
}

// waitLocked keeps a queued job back until its places open or there is room. Start and Kick try
// it again, and so does a timer.
func (m *Manager) waitLocked(id string) {
	m.waiting[id] = true
	m.wakeLocked()
}

// wakeLocked looks for jobs to start again after readyRetry.
func (m *Manager) wakeLocked() {
	if m.wake == nil {
		m.wake = time.AfterFunc(readyRetry, func() {
			defer crash.Guard("transfer queue")
			m.Kick()
		})
		return
	}
	m.wake.Reset(readyRetry)
}

// execute runs one job to its next stop and records how it stopped.
func (m *Manager) execute(ctx context.Context, id string) {
	defer m.wg.Done()
	o := m.guardedWork(ctx, id)

	m.mu.Lock()
	defer m.mu.Unlock()
	r := m.active[id]
	m.followLocked(id, r)
	if r.userCancel && o.state != StateDone {
		m.mu.Unlock()
		m.dropStaged(id)
		m.mu.Lock()
	}
	defer close(r.ended)
	save := func(j *store.TransferJob) {
		// Another process can change the job until this very write.
		switch j.State {
		case StateCancelled:
			r.userCancel = true
		case StatePaused:
			r.pausing = true
		case StateQueued:
			r.pausing = false
		}
		switch {
		case r.userCancel && o.state != StateDone && j.State == StateQueued:
			o = outcome{state: StateQueued} // retried while it was still stopping
		case r.userCancel && o.state != StateDone:
			o = outcome{state: StateCancelled}
		case o.state == "" && r.pausing:
			o.state = StatePaused // stopped before the current file was done; the pause still holds
		case o.state == "":
			o.state = StateQueued // interrupted by Stop: resume on the next Start
		case o.state == StatePaused && !r.pausing:
			o.state = StateQueued
		}
		j.State = o.state
		j.ErrorCode, j.ErrorMessage = o.code, o.msg
		// The job has changed its folders, also when it stopped halfway.
		for _, raw := range []string{j.Source, j.Dest} {
			if place, err := locations.Parse(raw); err == nil {
				locations.Default.Forget(place)
			}
		}
	}
	// Until it is saved, the list shows the job as running, although it has ended.
	// Only a removed job gives a Location error here. After Stop, Start queues it again.
	var removed *locations.Error
	for err := m.updateLocked(id, save); err != nil && !errors.As(err, &removed) && m.enabled; err = m.updateLocked(id, save) {
		m.mu.Unlock()
		time.Sleep(saveRetry)
		m.mu.Lock()
	}
	delete(m.active, id)
	if o.waiting {
		m.waitLocked(id)
	}
	m.pumpLocked()
}

// guardedWork is work whose panic fails this job only.
func (m *Manager) guardedWork(ctx context.Context, id string) (o outcome) {
	defer func() {
		if r := recover(); r != nil {
			crash.Log("transfer", r)
			o = outcome{state: StateFailed, code: crash.Code, msg: crash.Message}
		}
	}()
	return m.work(ctx, id)
}

// resolve maps a Location ID to its address. Never call it with the lock held:
// it may open a connection.
func (m *Manager) resolve(raw string) (locations.Resolved, error) {
	if m.hooks.Resolve != nil {
		return m.hooks.Resolve(raw)
	}
	return locations.Resolve(raw, m.sources)
}

// resolveJob maps a job's stored Location IDs to their addresses. An upload of
// a picked item keeps its path in the cursor, so its source is not a place.
func (m *Manager) resolveJob(ctx context.Context, j store.TransferJob) (src, dst locations.Resolved, err error) {
	pos, err := readCursor(j.Cursor)
	if err != nil {
		return src, dst, err
	}
	if pos.Picked != "" {
		src, err = locations.PickedAt(pos.Picked)
	} else {
		src, err = m.resolve(j.Source)
	}
	if err != nil {
		return src, dst, err
	}
	if src.Remote == "local" && m.closed(src.Path()) {
		return src, dst, ErrNotReady
	}
	if pos.PickedDest != "" {
		if m.closed(pos.PickedDest) {
			return src, dst, ErrNotReady
		}
		dst, err = locations.PickedFolder(ctx, m.sources, pos.PickedDest)
		return src, dst, err
	}
	if dst, err = m.resolve(j.Dest); err == nil && dst.Remote == "local" && m.closed(dst.Path()) {
		err = ErrNotReady
	}
	return src, dst, err
}

func (m *Manager) closed(path string) bool {
	return m.hooks.Closed != nil && m.hooks.Closed(path)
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

// fits reports whether a job that uses slots can start with the busy counts.
func fits(slots []string, busy map[string]int) bool {
	for _, slot := range slots {
		limit := RemoteLimit
		switch {
		case slot == "local":
			limit = LocalLimit
		case strings.HasPrefix(slot, "pair:"):
			limit = 1
		}
		if busy[slot] >= limit {
			return false
		}
	}
	return true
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
	if errors.Is(err, crash.Err) {
		return crash.Code, crash.Message
	}
	if resticops.IsDiskFullError(err) {
		return "DISK_FULL", "there is not enough space on the destination"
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
