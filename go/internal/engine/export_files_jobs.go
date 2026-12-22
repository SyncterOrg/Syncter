//go:build !js

package engine

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"runtime"
	"syscall"

	"github.com/SyncterOrg/Syncter/go/internal/appdirs"
	"github.com/SyncterOrg/Syncter/go/internal/locations"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	"github.com/SyncterOrg/Syncter/go/internal/transfers"
)

// engineTransferHooks gives the queue what only the engine knows.
func engineTransferHooks() transfers.Hooks {
	return transfers.Hooks{
		Resolve: func(raw string) (locations.Resolved, error) {
			r, wait, err := resolveOrWait(raw)
			return r, jobError(err, wait)
		},
		Closed:       folderClosed,
		Fits:         pinFits,
		Sync:         runSyncJob,
		Pin:          runPinJob,
		Stage:        stageRestore,
		StageRoot:    func() string { return filepath.Join(appdirs.CacheDir(), "restore") },
		CheckRestore: checkRestore,
		KeepLogins:   keepLoginsFresh,
	}
}

// jobError marks an error that can pass, so that the job waits.
func jobError(err error, wait bool) error {
	if err != nil && wait {
		return fmt.Errorf("%w: %w", transfers.ErrNotReady, err)
	}
	return err
}

// appSandboxed reports whether the system gives this process only the folders
// the person picked. The app opens those again at each start.
var appSandboxed = func() bool {
	return runtime.GOOS == "ios" || os.Getenv("APP_SANDBOX_CONTAINER_ID") != ""
}

// folderClosed reports whether the sandbox keeps path closed to Syncter. A
// path that the person has no right to gives another error.
var folderClosed = func(path string) bool {
	if !appSandboxed() {
		return false
	}
	f, err := os.Open(path)
	if err == nil {
		f.Close()
	}
	return errors.Is(err, syscall.EPERM)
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
	return encodeResponse(true, map[string]any{"job": jobWithClashDetail(j)}, "", "")
}

// TransfersAddRestore queues a restore of one backup item into a folder.
// choice "next" (default) and "folder" restore into dest; a name clash gets the
// dated name and nothing is overwritten. choice "replace" gives the item the
// place of current, the item of its name in dest. That item goes to the Trash
// when the restored one is complete. With check set every check runs, also the
// ones that read the backup, and nothing is queued.
func TransfersAddRestore(inputJSON string) string {
	var req struct {
		ID      string `json:"id"`
		Dest    string `json:"dest"`
		Choice  string `json:"choice"`
		Current string `json:"current"`
		Check   bool   `json:"check"`
	}
	if err := json.Unmarshal([]byte(inputJSON), &req); err != nil {
		return encodeResponse(false, nil, "invalid JSON: "+err.Error(), "INVALID_INPUT")
	}
	switch req.Choice {
	case "", "next", "folder":
		req.Current = ""
	case "replace":
		if req.Current == "" {
			return encodeResponse(false, nil, "pick the current item to replace", "INVALID_INPUT")
		}
	default:
		return encodeResponse(false, nil, "choice must be next, folder or replace", "INVALID_INPUT")
	}
	j, err := transferManager().AddRestore(context.Background(), transfers.Restore{
		Item: req.ID, Dest: req.Dest, Replace: req.Current, CheckOnly: req.Check,
	})
	if err != nil {
		return queueFailure(err)
	}
	if req.Check {
		return encodeResponse(true, map[string]any{"checked": true}, "", "")
	}
	return encodeResponse(true, map[string]any{"job": jobWithClashDetail(j)}, "", "")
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
