//go:build !js

package engine

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"sync"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/crash"
	"github.com/SyncterOrg/Syncter/go/internal/debuglog"
	"github.com/SyncterOrg/Syncter/go/internal/locations"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	"github.com/SyncterOrg/Syncter/go/internal/transfers"
)

// ============================================================================
// FILES TRANSFER QUEUE
// ============================================================================

// The queue is one per process. It runs jobs only between a lease acquired and
// released, so the app and the daemon never run the same job at once.
var (
	transfersMu     sync.Mutex
	transfersSingle *transfers.Manager
)

// transferManager returns the process's queue, made on first use.
func transferManager() *transfers.Manager {
	transfersMu.Lock()
	defer transfersMu.Unlock()
	if transfersSingle == nil {
		transfersSingle = transfers.New(openDriveStore, engineSources{})
		transfersSingle.SetHooks(engineTransferHooks())
	}
	return transfersSingle
}

// startTransfers starts the queue, or tries its waiting jobs when it runs.
func startTransfers() error {
	sweepPins()
	return transferManager().Start()
}

// transfersLookEvery is how often a running queue looks for what another process,
// such as the command line, changed in the list.
const transfersLookEvery = time.Second

var transfersLookStop chan struct{} // guarded by transfersMu

// TransfersLeaseAcquired starts the queue when this process takes the scheduler
// lock. It runs after DriveLeaseAcquired, so the database path is set.
func TransfersLeaseAcquired() {
	if err := startTransfers(); err != nil {
		fmt.Fprintln(os.Stderr, "transfer queue did not start:", err)
	}
	watchTransferList()
}

// TransfersRunOnly runs the named jobs in this process and leaves the others
// queued. The caller holds the scheduler lock and calls TransfersLeaseReleased
// at the end.
func TransfersRunOnly(ids []string) error {
	if err := transferManager().StartOnly(ids); err != nil {
		return err
	}
	watchTransferList()
	return nil
}

// watchTransferList has the queue look at the list until the lease is released.
func watchTransferList() {
	m := transferManager()
	transfersMu.Lock()
	defer transfersMu.Unlock()
	if transfersLookStop != nil {
		return
	}
	stop := make(chan struct{})
	transfersLookStop = stop
	go func() {
		defer crash.Guard("transfer list")
		every := time.NewTicker(transfersLookEvery)
		defer every.Stop()
		for {
			select {
			case <-stop:
				return
			case <-every.C:
				m.Look()
			}
		}
	}()
}

// TransfersLeaseReleased stops the queue when this process gives up the lock.
// Running jobs return to queued and resume on the next start.
func TransfersLeaseReleased() {
	transfersMu.Lock()
	if transfersLookStop != nil {
		close(transfersLookStop)
		transfersLookStop = nil
	}
	transfersMu.Unlock()
	transferManager().Stop()
}

// queueFailure encodes a queue error with its stable code.
func queueFailure(err error) string {
	var le *locations.Error
	if errors.As(err, &le) {
		return encodeResponse(false, nil, le.Message, le.Code)
	}
	debuglog.Printf("[Transfers] %v", err)
	return encodeResponse(false, nil, "the transfer list could not be read or saved", "STORE_ERROR")
}

// TransfersStart starts the queue on a device with no scheduler (phones). The
// app also calls it when the vault has opened and the picked folders are open
// again: jobs that waited for them go on at once.
func TransfersStart() string {
	if err := startTransfers(); err != nil {
		return queueFailure(err)
	}
	return encodeResponse(true, nil, "", "")
}

// TransfersStop stops the queue. Running jobs wait for the next start.
func TransfersStop() string {
	transferManager().Stop()
	return encodeResponse(true, nil, "", "")
}

// TransfersAdd queues a copy, move, upload or download.
func TransfersAdd(inputJSON string) string {
	var req struct {
		Kind   string `json:"kind"`
		Source string `json:"source"`
		Dest   string `json:"dest"`
	}
	if err := json.Unmarshal([]byte(inputJSON), &req); err != nil {
		return encodeResponse(false, nil, "invalid JSON: "+err.Error(), "INVALID_INPUT")
	}
	job, err := transferManager().Add(context.Background(), req.Kind, req.Source, req.Dest)
	if err != nil {
		return queueFailure(err)
	}
	return encodeResponse(true, job, "", "")
}

// TransfersList returns the queue, oldest job first.
func TransfersList() string {
	jobs, err := transferManager().List()
	if err != nil {
		return queueFailure(err)
	}
	out := make([]map[string]any, 0, len(jobs))
	for _, j := range jobs {
		out = append(out, jobWithClashDetail(j))
	}
	return encodeResponse(true, map[string]any{"jobs": out}, "", "")
}

// TransfersAddUpload queues an upload of each path the person picked, into a
// folder. Each path becomes one job. The paths stay in the job; no output
// names them.
func TransfersAddUpload(inputJSON string) string {
	var req struct {
		Paths []string `json:"paths"`
		Dest  string   `json:"dest"`
	}
	if err := json.Unmarshal([]byte(inputJSON), &req); err != nil {
		return encodeResponse(false, nil, "invalid JSON: "+err.Error(), "INVALID_INPUT")
	}
	jobs, err := transferManager().AddPicked(context.Background(), req.Paths, req.Dest)
	if err != nil {
		return queueFailure(err)
	}
	out := make([]map[string]any, 0, len(jobs))
	for _, j := range jobs {
		out = append(out, jobWithClashDetail(j))
	}
	return encodeResponse(true, map[string]any{"jobs": out}, "", "")
}

// TransfersAddDownload queues a download of each item to a folder the person
// picked on this device. Each item becomes one job. The folder stays in the
// job; no job output names it.
func TransfersAddDownload(inputJSON string) string {
	var req struct {
		Sources []string `json:"sources"`
		Folder  string   `json:"folder"`
	}
	if err := json.Unmarshal([]byte(inputJSON), &req); err != nil {
		return encodeResponse(false, nil, "invalid JSON: "+err.Error(), "INVALID_INPUT")
	}
	jobs, err := transferManager().AddDownload(context.Background(), req.Sources, req.Folder)
	if err != nil {
		return queueFailure(err)
	}
	out := make([]map[string]any, 0, len(jobs))
	for _, j := range jobs {
		out = append(out, jobWithClashDetail(j))
	}
	return encodeResponse(true, map[string]any{"jobs": out}, "", "")
}

// jobWithClashDetail is the job as the app reads it, with the clash's
// replace_loses_old: whether Replace at the target loses the old file,
// skipped_links: how many links the job left out, skipped_own_folders: how
// many of Syncter's own folders an upload left out, skipped_items: how many
// items could not be read or copied, and waiting: whether a queued job waits
// for the vault, the account, a server or a folder to open.
func jobWithClashDetail(j store.TransferJob) map[string]any {
	raw, _ := json.Marshal(j)
	var out map[string]any
	_ = json.Unmarshal(raw, &out)
	if n := transfers.SkippedLinks(j); n > 0 {
		out["skipped_links"] = n
	}
	if n := transfers.SkippedOwnFolders(j); n > 0 {
		out["skipped_own_folders"] = n
	}
	if n := transfers.SkippedItems(j); n > 0 {
		out["skipped_items"] = n
	}
	if j.State == transfers.StateQueued && transferManager().Waiting(j.ID) {
		out["waiting"] = true
	}
	if j.Clash == nil {
		return out
	}
	clash, ok := out["clash"].(map[string]any)
	if !ok {
		return out
	}
	target, err := resolveLocation(j.Clash.Target)
	if err == nil {
		clash["replace_loses_old"] = locations.ReplaceLosesOld(target)
		return out
	}
	// A folder picked for a download is on this device but is not a known
	// place; Replace there goes to the Trash.
	if id, perr := locations.Parse(j.Clash.Target); perr == nil && id.Kind == locations.KindLocal {
		clash["replace_loses_old"] = false
	}
	return out
}

// TransfersAnswer answers the clash that stopped a job. target, when given, is
// the clash's target that the person saw; a job that is at another one refuses.
func TransfersAnswer(inputJSON string) string {
	var req struct {
		ID          string `json:"id"`
		Action      string `json:"action"`
		ApplyToRest bool   `json:"apply_to_rest"`
		Target      string `json:"target"`
	}
	if err := json.Unmarshal([]byte(inputJSON), &req); err != nil {
		return encodeResponse(false, nil, "invalid JSON: "+err.Error(), "INVALID_INPUT")
	}
	if err := transferManager().Answer(req.ID, req.Action, req.ApplyToRest, req.Target); err != nil {
		return queueFailure(err)
	}
	return encodeResponse(true, nil, "", "")
}

// TransfersPause pauses one job.
func TransfersPause(id string) string {
	return queueResult(transferManager().Pause(id))
}

// TransfersResume resumes one paused job.
func TransfersResume(id string) string {
	return queueResult(transferManager().Resume(id))
}

// TransfersRetry runs a failed or cancelled job again.
func TransfersRetry(id string) string {
	return queueResult(transferManager().Retry(id))
}

// TransfersCancel cancels one job.
func TransfersCancel(id string) string {
	return queueResult(transferManager().Cancel(id))
}

// TransfersPauseAll pauses every queued or running job.
func TransfersPauseAll() string {
	return queueResult(transferManager().PauseAll())
}

// TransfersResumeAll resumes every paused job.
func TransfersResumeAll() string {
	return queueResult(transferManager().ResumeAll())
}

// TransfersClearFinished removes done, failed and cancelled jobs.
func TransfersClearFinished() string {
	removed, err := transferManager().ClearFinished()
	if err != nil {
		return queueFailure(err)
	}
	return encodeResponse(true, map[string]any{"removed": removed}, "", "")
}

// queueResult encodes the outcome of a call that returns nothing.
func queueResult(err error) string {
	if err != nil {
		return queueFailure(err)
	}
	return encodeResponse(true, nil, "", "")
}
