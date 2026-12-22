package foldersync

import (
	"context"

	"github.com/SyncterOrg/Syncter/go/internal/engine"
	"github.com/SyncterOrg/Syncter/go/internal/store"
)

// The Files browser runs sync pairs (sync jobs and folder pins) through this
// runner. The engine cannot import this package, so the runner is registered
// here.
func init() {
	engine.SetFolderSyncRunner(func(ctx context.Context, st *store.Store, pairID string, dryRun bool) (store.SyncRun, error) {
		return (&Runner{Store: st}).Run(ctx, pairID, Options{DryRun: dryRun})
	})
}
