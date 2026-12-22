// Package opcancel tracks running engine operations so a user can cancel
// them by kind (or by job owner), and tells such a cancel apart from other
// cancellations.
package opcancel

import (
	"context"
	"encoding/json"
	"errors"
	"sync"
)

// Operation kinds. Each long-running operation registers under one, so
// cancelling a restore never stops a backup.
const (
	Backup   = "backup"
	Restore  = "restore"  // restore to a directory, archive export
	Extract  = "extract"  // files and selections from the snapshot browser
	Check    = "check"    // check, including --read-data
	Prune    = "prune"    // safe to stop: unfinished repacks are unused packs
	Repair   = "repair"   // repair index, repair snapshots
	Forget   = "forget"   // forget by id or policy
	Rewrite  = "rewrite"  // rewrite a snapshot without some paths
	Copy     = "copy"     // copy snapshots between repositories
	Transfer = "transfer" // rclone sync, copy and bisync
	Diff     = "diff"
	Stats    = "stats"
	Unlock   = "unlock" // removing repository locks; stops between removals
)

// errByUser is the cause of a context Cancel ended. Telling it apart from
// other cancellations (a lost repository lock, sleep, shutdown) keeps a user
// cancel from being retried as an interruption.
var errByUser = errors.New("cancelled by the user")

type running struct {
	kind   string
	owner  string
	cancel context.CancelCauseFunc
}

var (
	mu   sync.Mutex
	seq  uint64
	runs = map[uint64]running{}
)

// Start derives a context Cancel(kind) ends. Call release when the operation
// is over. It is StartOwned with an empty owner.
func Start(parent context.Context, kind string) (context.Context, func()) {
	return StartOwned(parent, kind, "")
}

// StartOwned derives a context Cancel(kind) or CancelOwner(kind, owner) ends.
// CancelOwner never ends an operation with an empty owner.
func StartOwned(parent context.Context, kind, owner string) (context.Context, func()) {
	ctx, cancel := context.WithCancelCause(parent)
	mu.Lock()
	seq++
	id := seq
	runs[id] = running{kind: kind, owner: owner, cancel: cancel}
	mu.Unlock()
	return ctx, func() {
		mu.Lock()
		delete(runs, id)
		mu.Unlock()
		cancel(nil)
	}
}

// Running reports whether any operation is running.
func Running() bool {
	mu.Lock()
	defer mu.Unlock()
	return len(runs) > 0
}

// Cancel ends the running operations of kind, or all of them when kind is
// empty, and returns how many it ended.
func Cancel(kind string) int {
	mu.Lock()
	defer mu.Unlock()
	n := 0
	for _, op := range runs {
		if kind == "" || op.kind == kind {
			op.cancel(errByUser)
			n++
		}
	}
	return n
}

// CancelOwner ends only running operations of kind whose owner equals owner.
// An empty owner never matches, so a job-scoped cancel cannot fall back to
// cancelling every operation.
func CancelOwner(kind, owner string) int {
	if owner == "" {
		return 0
	}
	mu.Lock()
	defer mu.Unlock()
	n := 0
	for _, op := range runs {
		if op.kind == kind && op.owner == owner {
			op.cancel(errByUser)
			n++
		}
	}
	return n
}

// ByUser reports whether Cancel ended ctx.
func ByUser(ctx context.Context) bool {
	return errors.Is(context.Cause(ctx), errByUser)
}

// Operation starts a cancellable operation from parent whose result is a
// JSON response envelope ({"success": bool, ...}). finish releases it and,
// when Cancel stopped it and it did not succeed, returns cancelled() instead
// of whatever error the cancel surfaced as.
func Operation(parent context.Context, kind string, cancelled func() string) (context.Context, func(response string) string) {
	return OperationOwned(parent, kind, "", cancelled)
}

// OperationOwned is Operation with a job owner for CancelOwner.
func OperationOwned(parent context.Context, kind, owner string, cancelled func() string) (context.Context, func(response string) string) {
	ctx, release := StartOwned(parent, kind, owner)
	return ctx, func(response string) string {
		byUser := ByUser(ctx)
		release()
		if !byUser {
			return response
		}
		var r struct{ Success bool }
		if json.Unmarshal([]byte(response), &r) == nil && r.Success {
			return response // finished before the cancel landed
		}
		return cancelled()
	}
}
