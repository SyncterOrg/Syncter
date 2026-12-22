package foldersync

import (
	"context"
	"errors"

	"github.com/SyncterOrg/Syncter/go/internal/engine"
	"github.com/SyncterOrg/Syncter/go/internal/store"
)

// The Files browser runs sync pairs (sync jobs and folder pins) through this
// runner. The engine cannot import this package, so the runner is registered
// here.
func init() {
	engine.SetFolderSyncRunner(runForJob)
}

// runForJob runs a pair for a job. A run that was stopped is an error here: it
// is none for the pair, but the job has not got what it asked for.
func runForJob(ctx context.Context, st *store.Store, pairID string, dryRun bool) (store.SyncRun, error) {
	run, err := (&Runner{Store: st}).Run(ctx, pairID, Options{DryRun: dryRun})
	if err == nil && (run.Status == "cancelled" || run.Status == "interrupted") {
		err = context.Cause(ctx)
		if err == nil {
			err = errors.New("the sync was stopped before it was done")
		}
	}
	return run, err
}
