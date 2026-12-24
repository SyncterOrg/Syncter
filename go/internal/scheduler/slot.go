package scheduler

import (
	"context"
	"errors"
	"sync"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/instance"
)

// ErrSlotBusy reports that the shared backup slot is owned by another job and
// the caller chose not to wait (or its wait timed out).
var ErrSlotBusy = errors.New("backup slot is busy")

// SlotOwner identifies the job that owns the process-wide backup slot.
type SlotOwner struct {
	Kind       string `json:"kind"`
	JobID      string `json:"jobId"`
	AcquiredAt int64  `json:"acquiredAt"`
}

// SlotBusyError carries the current owner for BACKUP_BUSY/NOT_OWNER data.
type SlotBusyError struct {
	Owner *SlotOwner
	Msg   string
}

func (e *SlotBusyError) Error() string {
	if e.Msg != "" {
		return e.Msg
	}
	return ErrSlotBusy.Error()
}

func (e *SlotBusyError) Unwrap() error { return ErrSlotBusy }

type slotWaiter struct {
	kind   string
	jobID  string
	result chan slotResult
	gone   bool
}

type slotResult struct {
	owner *SlotOwner
	err   error
}

// Slot is the one process-wide backup slot shared by manual and scheduled
// backups. Waiters are granted strictly in FIFO order. When LockDir is set,
// the slot also holds <LockDir>/backup.lock so another Syncter process (the
// headless daemon or the app) cannot run a backup or repository maintenance
// at the same time. The lock is an OS file lock, so a crash releases it even
// when the lock file remains.
type Slot struct {
	mu         sync.Mutex
	owner      *SlotOwner
	extRelease func()
	waiters    []*slotWaiter
	LockDir    string
	// OnChange, when set, is called outside the lock after ownership changes.
	OnChange func()
}

const slotPollInterval = 50 * time.Millisecond

func (sl *Slot) notify() {
	if sl.OnChange != nil {
		sl.OnChange()
	}
}

// SetLockDir updates the directory of the cross-process backup.lock.
func (sl *Slot) SetLockDir(dir string) {
	sl.mu.Lock()
	sl.LockDir = dir
	sl.mu.Unlock()
}

// acquireExternal takes <LockDir>/backup.lock when LockDir is set. A caller that
// asks again anyway does not wait here for the lock.
func (sl *Slot) acquireExternal(asksAgain bool) (func(), error) {
	if sl.LockDir == "" {
		return func() {}, nil
	}
	if asksAgain {
		return instance.TryAcquireFile(sl.LockDir, instance.BackupLockFile)
	}
	return instance.AcquireFile(sl.LockDir, instance.BackupLockFile)
}

func copyOwner(o *SlotOwner) *SlotOwner {
	if o == nil {
		return nil
	}
	c := *o
	return &c
}

// Owner returns a copy of the current owner, or nil when free.
func (sl *Slot) Owner() *SlotOwner {
	sl.mu.Lock()
	defer sl.mu.Unlock()
	return copyOwner(sl.owner)
}

// Acquire tries to take the slot for owner. With wait false or timeout <= 0
// it returns a SlotBusyError immediately when the slot is taken. With wait
// true it queues in FIFO order; timeout > 0 bounds the wait, timeout <= 0
// waits until granted or ctx ends. The returned release is idempotent and
// safe to call more than once.
func (sl *Slot) Acquire(ctx context.Context, kind, owner string, timeout time.Duration, wait bool) (*SlotOwner, func(), error) {
	if owner == "" {
		return nil, nil, errors.New("backup slot owner is empty")
	}
	sl.mu.Lock()
	if sl.owner != nil && sl.owner.JobID == owner {
		got := copyOwner(sl.owner)
		sl.mu.Unlock()
		return got, func() {}, nil
	}
	if sl.owner == nil && len(sl.waiters) == 0 {
		ext, err := sl.acquireExternal(wait)
		if err == nil {
			sl.extRelease = ext
			sl.owner = &SlotOwner{Kind: kind, JobID: owner, AcquiredAt: time.Now().UnixMilli()}
			got := copyOwner(sl.owner)
			sl.mu.Unlock()
			sl.notify()
			return got, sl.releaseFunc(owner), nil
		}
		if !errors.Is(err, instance.ErrHeld) {
			sl.mu.Unlock()
			return nil, nil, err
		}
		if !wait {
			sl.mu.Unlock()
			return nil, nil, &SlotBusyError{}
		}
	} else if sl.owner != nil {
		if !wait {
			busy := &SlotBusyError{Owner: copyOwner(sl.owner)}
			sl.mu.Unlock()
			return nil, nil, busy
		}
	} else {
		// A waiter ahead of this caller is already waiting for another
		// process to release backup.lock; do not jump the FIFO line.
		if !wait {
			sl.mu.Unlock()
			return nil, nil, &SlotBusyError{}
		}
	}
	waiter := &slotWaiter{kind: kind, jobID: owner, result: make(chan slotResult, 1)}
	sl.waiters = append(sl.waiters, waiter)
	hasExternalLock := sl.LockDir != ""
	sl.mu.Unlock()

	var timer *time.Timer
	var timerC <-chan time.Time
	if timeout > 0 {
		timer = time.NewTimer(timeout)
		defer timer.Stop()
		timerC = timer.C
	}
	var pollC <-chan time.Time
	if hasExternalLock {
		poll := time.NewTicker(slotPollInterval)
		defer poll.Stop()
		pollC = poll.C
	}
	for {
		select {
		case res := <-waiter.result:
			if res.err != nil {
				return nil, nil, res.err
			}
			return res.owner, sl.releaseFunc(owner), nil
		case <-pollC:
			got, err, ok := sl.tryPromoteHead(waiter)
			if err != nil {
				return nil, nil, err
			}
			if ok {
				return got, sl.releaseFunc(owner), nil
			}
		case <-ctx.Done():
			if sl.removeWaiter(waiter) {
				sl.mu.Lock()
				ownerNow := copyOwner(sl.owner)
				sl.mu.Unlock()
				return nil, nil, &SlotBusyError{Owner: ownerNow, Msg: ctx.Err().Error()}
			}
			// Granted at the same moment as ctx ended: release it at once.
			res := <-waiter.result
			if res.err == nil {
				sl.Release(owner)
			}
			return nil, nil, ctx.Err()
		case <-timerC:
			if sl.removeWaiter(waiter) {
				sl.mu.Lock()
				ownerNow := copyOwner(sl.owner)
				sl.mu.Unlock()
				return nil, nil, &SlotBusyError{Owner: ownerNow}
			}
			res := <-waiter.result
			if res.err == nil {
				sl.Release(owner)
			}
			sl.mu.Lock()
			ownerNow := copyOwner(sl.owner)
			sl.mu.Unlock()
			return nil, nil, &SlotBusyError{Owner: ownerNow}
		}
	}
}

// tryPromoteHead grants the cross-process lock to the head waiter when no
// in-process owner exists and backup.lock is free.
func (sl *Slot) tryPromoteHead(w *slotWaiter) (*SlotOwner, error, bool) {
	sl.mu.Lock()
	if sl.owner != nil || w.gone || len(sl.waiters) == 0 || sl.waiters[0] != w {
		sl.mu.Unlock()
		return nil, nil, false
	}
	ext, err := sl.acquireExternal(true)
	if err != nil {
		if errors.Is(err, instance.ErrHeld) {
			sl.mu.Unlock()
			return nil, nil, false
		}
		w.gone = true
		sl.waiters = sl.waiters[1:]
		sl.mu.Unlock()
		return nil, err, false
	}
	sl.waiters = sl.waiters[1:]
	w.gone = true
	sl.extRelease = ext
	sl.owner = &SlotOwner{Kind: w.kind, JobID: w.jobID, AcquiredAt: time.Now().UnixMilli()}
	got := copyOwner(sl.owner)
	sl.mu.Unlock()
	sl.notify()
	return got, nil, true
}

// removeWaiter removes w from the queue if it was not granted. It reports
// true when the waiter was still queued and is now removed.
func (sl *Slot) removeWaiter(w *slotWaiter) bool {
	sl.mu.Lock()
	defer sl.mu.Unlock()
	if w.gone {
		return false
	}
	for i, cur := range sl.waiters {
		if cur == w {
			w.gone = true
			sl.waiters = append(sl.waiters[:i], sl.waiters[i+1:]...)
			return true
		}
	}
	return false
}

// AcquireWait waits in FIFO order until the slot is free or ctx ends.
func (sl *Slot) AcquireWait(ctx context.Context, kind, owner string) (*SlotOwner, func(), error) {
	return sl.Acquire(ctx, kind, owner, 0, true)
}

// Wait is AcquireWait for a round of scheduled work, which goes on without a slot that
// stays busy: that answers ErrDeferred. A stop answers ctx's error.
func (sl *Slot) Wait(ctx context.Context, kind, owner string) (func(), error) {
	_, release, err := sl.AcquireWait(ctx, kind, owner)
	switch {
	case err == nil:
		return release, nil
	case ctx.Err() != nil:
		return nil, ctx.Err()
	case errors.Is(err, ErrSlotBusy):
		return nil, ErrDeferred
	}
	return nil, err
}

func (sl *Slot) releaseFunc(owner string) func() {
	var once sync.Once
	return func() {
		once.Do(func() { sl.Release(owner) })
	}
}

// Release releases the slot when owner matches. It grants the oldest FIFO
// waiter, if any, and reports whether the caller owned the slot.
func (sl *Slot) Release(owner string) bool {
	sl.mu.Lock()
	if sl.owner == nil || sl.owner.JobID != owner {
		sl.mu.Unlock()
		return false
	}
	if len(sl.waiters) > 0 {
		w := sl.waiters[0]
		sl.waiters = sl.waiters[1:]
		w.gone = true
		sl.owner = &SlotOwner{Kind: w.kind, JobID: w.jobID, AcquiredAt: time.Now().UnixMilli()}
		w.result <- slotResult{owner: copyOwner(sl.owner)}
		sl.mu.Unlock()
		sl.notify()
		return true
	}
	sl.owner = nil
	ext := sl.extRelease
	sl.extRelease = nil
	if ext != nil {
		ext()
	}
	sl.mu.Unlock()
	sl.notify()
	return true
}

// RemoveWaiter cancels a queued waiter for jobID (for a job paused while
// waiting for the slot). It never affects the current owner.
func (sl *Slot) RemoveWaiter(jobID string) bool {
	sl.mu.Lock()
	defer sl.mu.Unlock()
	for i, w := range sl.waiters {
		if w.jobID == jobID {
			w.gone = true
			sl.waiters = append(sl.waiters[:i], sl.waiters[i+1:]...)
			w.result <- slotResult{err: ErrSlotBusy}
			return true
		}
	}
	return false
}
