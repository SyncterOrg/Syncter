//go:build !js

package engine

import (
	"context"
	"errors"
	"sync"
	"sync/atomic"

	"github.com/SyncterOrg/Syncter/go/internal/adapter"
	"github.com/SyncterOrg/Syncter/go/internal/resticops"
	"github.com/restic/restic/pkg/client_adapter"
)

// restoreOutcome is what a restore wrote and what it could not.
type restoreOutcome = resticops.RestoreOutcome

// readersRunning counts operations that read a backup under its shared lock.
var readersRunning atomic.Int64

// readLocked runs fn under the shared repository lock, with a current index,
// so that no device cleans up data that fn still needs.
func readLocked(ctx context.Context, repo *client_adapter.Repository, fn func(ctx context.Context) error) error {
	unlock, lockedCtx, err := resticops.LockForRead(ctx, repo)
	if err != nil {
		return err
	}
	defer unlock()
	readersRunning.Add(1)
	defer readersRunning.Add(-1)
	err = fn(lockedCtx)
	if err != nil && lockedCtx.Err() != nil && ctx.Err() == nil {
		return &resticops.Error{Code: "REPO_LOCK_ERROR", Err: errors.New("the lock on the backup was lost; try again")}
	}
	return err
}

// runRestorer restores into dst and goes on after an item that fails. It
// stops when it is cancelled, the lock is lost, the disk is full, or the
// storage cannot be reached: then every later file would fail too.
func runRestorer(ctx context.Context, repo *client_adapter.Repository, res *client_adapter.Restorer, dst string) (restoreOutcome, error) {
	var (
		outcome restoreOutcome
		mu      sync.Mutex // restic reports from several goroutines
		first   error
	)
	err := readLocked(ctx, repo, func(ctx context.Context) error {
		res.Error = func(location string, err error) error {
			if ctx.Err() != nil {
				return ctx.Err()
			}
			if resticops.IsDiskFullError(err) || adapter.IsUnreachable(err) {
				return err
			}
			mu.Lock()
			defer mu.Unlock()
			if first == nil {
				first = err
			}
			outcome.Fail(location, err)
			return nil
		}
		restored, err := res.RestoreTo(ctx, dst)
		outcome.Restored = restored
		if err != nil || outcome.FailedCount == 0 {
			return err
		}
		// Every file fails when the drive with the backup was unplugged, or
		// when nothing may be written here. That is one problem, not a list.
		if err := resticops.RequireRepository(ctx, repo); err != nil {
			return err
		}
		if restored == 0 && resticops.IsPermissionError(first) {
			return first
		}
		return nil
	})
	return outcome, err
}
