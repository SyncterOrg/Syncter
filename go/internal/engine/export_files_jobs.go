//go:build !js

package engine

import (
	"context"
	"encoding/json"
	"path"

	"github.com/SyncterOrg/Syncter/go/internal/locations"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	"github.com/SyncterOrg/Syncter/go/internal/transfers"
)

// engineTransferHooks gives the queue the work of its sync, pin and restore
// jobs.
func engineTransferHooks() transfers.Hooks {
	return transfers.Hooks{
		Remotes: jobRemotes,
		Fits:    pinFits,
		Sync:    runSyncJob,
		Pin:     runPinJob,
		Stage:   stageRestore,
	}
}

// runSyncJob runs the sync pair of a sync job. A dry run records its changes
// in the pair's run history and writes nothing.
func runSyncJob(ctx context.Context, j store.TransferJob, dryRun bool) error {
	id, err := locations.Parse(j.Source)
	if err != nil {
		return err
	}
	st, err := openDriveStore()
	if err != nil {
		return err
	}
	defer st.Close()
	run, err := runFolderSync(ctx, st, id.Head, dryRun)
	if err != nil {
		return err
	}
	if run.ErrorMessage != "" {
		return &locations.Error{Code: "IO_ERROR", Message: "the sync did not finish"}
	}
	return nil
}

// TransfersAddSync queues a sync of a pair: "Sync now", or "Dry run" when
// dry_run is set. A pair with a sync waiting or running returns that job.
func TransfersAddSync(inputJSON string) string {
	var req struct {
		Pair   string `json:"pair"`
		DryRun bool   `json:"dry_run"`
	}
	if err := json.Unmarshal([]byte(inputJSON), &req); err != nil {
		return encodeResponse(false, nil, "invalid JSON: "+err.Error(), "INVALID_INPUT")
	}
	j, err := transferManager().AddSync(req.Pair, req.DryRun)
	if err != nil {
		return queueFailure(err)
	}
	return encodeResponse(true, jobWithClashDetail(j), "", "")
}

// TransfersAddRestore queues a restore of one backup item into a folder.
// choice "next" (default) and "folder" restore into dest; a name clash gets the
// dated name and nothing is overwritten. choice "replace" first moves the item
// named by current to the Trash, then restores into dest under the same name.
func TransfersAddRestore(inputJSON string) string {
	var req struct {
		ID      string `json:"id"`
		Dest    string `json:"dest"`
		Choice  string `json:"choice"`
		Current string `json:"current"`
	}
	if err := json.Unmarshal([]byte(inputJSON), &req); err != nil {
		return encodeResponse(false, nil, "invalid JSON: "+err.Error(), "INVALID_INPUT")
	}
	switch req.Choice {
	case "", "next", "folder":
	case "replace":
		if err := trashForReplace(req.ID, req.Current); err != nil {
			return locationsFailure(err)
		}
	default:
		return encodeResponse(false, nil, "choice must be next, folder or replace", "INVALID_INPUT")
	}
	j, err := transferManager().AddRestore(context.Background(), req.ID, req.Dest)
	if err != nil {
		return queueFailure(err)
	}
	return encodeResponse(true, jobWithClashDetail(j), "", "")
}

// trashForReplace moves the current item to the Trash, as Files delete does,
// so the restore takes its name. The current item must have the restored name.
func trashForReplace(snapID, current string) error {
	if current == "" {
		return &locations.Error{Code: "INVALID_INPUT", Message: "pick the current item to replace"}
	}
	src, err := resolveLocation(snapID)
	if err != nil {
		return err
	}
	target, err := resolveLocation(current)
	if err != nil {
		return err
	}
	if path.Base(src.ID.Rel) != path.Base(target.ID.Rel) {
		return &locations.Error{Code: "INVALID_INPUT", Message: "the current item has another name"}
	}
	return locations.Delete(context.Background(), engineSources{}, target)
}

// folderSyncRun runs a folder sync pair. The foldersync package imports this
// one, so it registers the runner when it starts (SetFolderSyncRunner).
var folderSyncRun func(ctx context.Context, st *store.Store, pairID string, dryRun bool) (store.SyncRun, error)

// SetFolderSyncRunner registers the function that runs a folder sync pair.
// The foldersync package calls it from its init.
func SetFolderSyncRunner(fn func(ctx context.Context, st *store.Store, pairID string, dryRun bool) (store.SyncRun, error)) {
	folderSyncRun = fn
}

// runFolderSync runs a folder sync pair through the registered runner.
func runFolderSync(ctx context.Context, st *store.Store, pairID string, dryRun bool) (store.SyncRun, error) {
	if folderSyncRun == nil {
		return store.SyncRun{}, &locations.Error{Code: "IO_ERROR", Message: "the sync engine is not running"}
	}
	return folderSyncRun(ctx, st, pairID, dryRun)
}
