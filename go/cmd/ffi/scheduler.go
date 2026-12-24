//go:build !js

package main

import "C"

import (
	"encoding/base64"
	"encoding/json"
	"errors"
	"sync"

	"github.com/SyncterOrg/Syncter/go/internal/engine"
	"github.com/SyncterOrg/Syncter/go/internal/scheduler"
	"github.com/SyncterOrg/Syncter/go/internal/vault"
)

// One process-wide scheduler service shared by every Flutter engine/isolate
// in this process.
var (
	schedulerSvcMu sync.Mutex
	schedulerSvc   *scheduler.Service
)

func getSchedulerSvc() *scheduler.Service {
	schedulerSvcMu.Lock()
	defer schedulerSvcMu.Unlock()
	if schedulerSvc == nil {
		schedulerSvc = scheduler.NewService(scheduler.Options{})
		schedulerSvc.FollowEngineVault()
	}
	return schedulerSvc
}

func schedulerResponse(success bool, data any, errMsg, code string) *C.char {
	body := map[string]any{
		"success":   success,
		"exit_code": 0,
	}
	if !success {
		body["exit_code"] = 1
	}
	if data != nil {
		body["data"] = data
	}
	if errMsg != "" {
		body["error"] = errMsg
	}
	if code != "" {
		body["code"] = code
	}
	raw, err := json.Marshal(body)
	if err != nil {
		raw = []byte(`{"success":false,"exit_code":1,"error":"response marshal failed","code":"INTERNAL"}`)
	}
	return C.CString(string(raw))
}

func schedulerFail(err error) *C.char {
	var schedErr *scheduler.Error
	if errors.As(err, &schedErr) {
		var data any
		if schedErr.Code == "BACKUP_BUSY" || schedErr.Code == "NOT_OWNER" {
			data = map[string]any{"owner": schedErr.Owner}
		}
		return schedulerResponse(false, data, schedErr.Message, schedErr.Code)
	}
	var vaultErr *vault.Error
	if errors.As(err, &vaultErr) {
		return schedulerResponse(false, nil, vaultErr.Message, vaultErr.Code)
	}
	return schedulerResponse(false, nil, err.Error(), "INTERNAL")
}

func schedulerInputString(p *C.char) string {
	if p == nil {
		return ""
	}
	return C.GoString(p)
}

// SyncterSchedulerStart starts the process-wide scheduler loop.
//
//export SyncterSchedulerStart
func SyncterSchedulerStart(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	var req scheduler.StartRequest
	if err := json.Unmarshal([]byte(schedulerInputString(inputJSON)), &req); err != nil {
		return schedulerResponse(false, nil, "invalid input: "+err.Error(), "INVALID_INPUT")
	}
	svc := getSchedulerSvc()
	res, err := svc.Start(req)
	if err != nil {
		return schedulerFail(err)
	}
	return schedulerResponse(true, res, "", "")
}

// SyncterSchedulerWake nudges the running scheduler loop so policy and pair
// changes reconcile and pending file-change work runs soon.
//
//export SyncterSchedulerWake
func SyncterSchedulerWake(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	if raw := schedulerInputString(inputJSON); raw != "" {
		var req struct{}
		if err := json.Unmarshal([]byte(raw), &req); err != nil {
			return schedulerResponse(false, nil, "invalid input: "+err.Error(), "INVALID_INPUT")
		}
	}
	svc := getSchedulerSvc()
	svc.Wake()
	return schedulerResponse(true, map[string]any{"woken": true}, "", "")
}

// SyncterSchedulerStop stops the loop/active work as an interruption, clears
// the in-memory vault and releases the scheduler lease.
//
//export SyncterSchedulerStop
func SyncterSchedulerStop(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	var req struct {
		Reason string `json:"reason"`
	}
	if err := json.Unmarshal([]byte(schedulerInputString(inputJSON)), &req); err != nil {
		return schedulerResponse(false, nil, "invalid input: "+err.Error(), "INVALID_INPUT")
	}
	schedulerSvcMu.Lock()
	svc := schedulerSvc
	schedulerSvcMu.Unlock()
	if svc == nil {
		if req.Reason != "quit" && req.Reason != "shutdown" && req.Reason != "background" {
			return schedulerResponse(false, nil, "reason must be quit, shutdown or background", "INVALID_INPUT")
		}
		return schedulerResponse(true, scheduler.StopResult{Stopped: true, Reason: req.Reason}, "", "")
	}
	res, err := svc.Stop(req.Reason)
	if err != nil {
		return schedulerFail(err)
	}
	return schedulerResponse(true, res, "", "")
}

// SyncterSchedulerRunOnce performs one worker/app-open evaluation.
//
//export SyncterSchedulerRunOnce
func SyncterSchedulerRunOnce(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	var req scheduler.RunOnceRequest
	if err := json.Unmarshal([]byte(schedulerInputString(inputJSON)), &req); err != nil {
		return schedulerResponse(false, nil, "invalid input: "+err.Error(), "INVALID_INPUT")
	}
	svc := getSchedulerSvc()
	res, err := svc.RunOnce(req)
	if err != nil {
		return schedulerFail(err)
	}
	return schedulerResponse(true, res, "", "")
}

// SyncterSchedulerState returns the UI/menu snapshot without repository I/O.
//
//export SyncterSchedulerState
func SyncterSchedulerState(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	if raw := schedulerInputString(inputJSON); raw != "" {
		var req struct{}
		if err := json.Unmarshal([]byte(raw), &req); err != nil {
			return schedulerResponse(false, nil, "invalid input: "+err.Error(), "INVALID_INPUT")
		}
	}
	svc := getSchedulerSvc()
	return schedulerResponse(true, svc.State(), "", "")
}

// SyncterSchedulerPause pauses one job or every queued/active job.
//
//export SyncterSchedulerPause
func SyncterSchedulerPause(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	var req struct {
		JobID string `json:"jobId"`
		All   bool   `json:"all"`
	}
	if err := json.Unmarshal([]byte(schedulerInputString(inputJSON)), &req); err != nil {
		return schedulerResponse(false, nil, "invalid input: "+err.Error(), "INVALID_INPUT")
	}
	svc := getSchedulerSvc()
	data, err := svc.Pause(req.JobID, req.All)
	if err != nil {
		return schedulerFail(err)
	}
	return schedulerResponse(true, data, "", "")
}

// SyncterSchedulerResume requeues a paused/failed/dead job.
//
//export SyncterSchedulerResume
func SyncterSchedulerResume(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	var req struct {
		JobID string `json:"jobId"`
	}
	if err := json.Unmarshal([]byte(schedulerInputString(inputJSON)), &req); err != nil {
		return schedulerResponse(false, nil, "invalid input: "+err.Error(), "INVALID_INPUT")
	}
	svc := getSchedulerSvc()
	if err := svc.Resume(req.JobID); err != nil {
		return schedulerFail(err)
	}
	return schedulerResponse(true, map[string]any{"resumed": true, "jobId": req.JobID}, "", "")
}

// SyncterSchedulerCancel marks a sync job cancelled or cancels the matching
// active folder-sync/maintenance operation.
//
//export SyncterSchedulerCancel
func SyncterSchedulerCancel(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	var req struct {
		JobID string `json:"jobId"`
	}
	if err := json.Unmarshal([]byte(schedulerInputString(inputJSON)), &req); err != nil {
		return schedulerResponse(false, nil, "invalid input: "+err.Error(), "INVALID_INPUT")
	}
	svc := getSchedulerSvc()
	kind, err := svc.Cancel(req.JobID)
	if err != nil {
		return schedulerFail(err)
	}
	return schedulerResponse(true, map[string]any{"cancelled": true, "jobId": req.JobID, "kind": kind}, "", "")
}

// SyncterSchedulerCancelWaitingCleanup skips the waiting cleanup of one
// repository by one interval. A running cleanup step stops; the health check
// keeps its own time.
//
//export SyncterSchedulerCancelWaitingCleanup
func SyncterSchedulerCancelWaitingCleanup(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	var req struct {
		RepositoryID string `json:"repositoryId"`
	}
	if err := json.Unmarshal([]byte(schedulerInputString(inputJSON)), &req); err != nil {
		return schedulerResponse(false, nil, "invalid input: "+err.Error(), "INVALID_INPUT")
	}
	if err := getSchedulerSvc().CancelWaitingCleanup(req.RepositoryID); err != nil {
		return schedulerFail(err)
	}
	return schedulerResponse(true, map[string]any{"cancelled": true, "repositoryId": req.RepositoryID}, "", "")
}

// SyncterSchedulerSetVault decrypts/validates the vault with its 32-byte key
// and keeps key/data only in memory. The key is never logged.
//
//export SyncterSchedulerSetVault
func SyncterSchedulerSetVault(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	var req struct {
		VaultPath string `json:"vault_path"`
		VaultKey  string `json:"vault_key_b64"`
	}
	if err := json.Unmarshal([]byte(schedulerInputString(inputJSON)), &req); err != nil {
		return schedulerResponse(false, nil, "invalid input: "+err.Error(), "INVALID_INPUT")
	}
	if req.VaultPath == "" {
		return schedulerResponse(false, nil, "vault_path is required", "INVALID_INPUT")
	}
	var key []byte
	if req.VaultKey != "" {
		var err error
		key, err = base64.StdEncoding.DecodeString(req.VaultKey)
		if err != nil {
			return schedulerResponse(false, nil, "vault_key_b64 is not valid base64", "INVALID_INPUT")
		}
		defer func() {
			for i := range key {
				key[i] = 0
			}
		}()
		if len(key) != 32 {
			return schedulerResponse(false, nil, "vault key must be 32 bytes", "INVALID_INPUT")
		}
	}
	svc := getSchedulerSvc()
	if err := svc.SetVault(req.VaultPath, key); err != nil {
		return schedulerFail(err)
	}
	state := svc.State()
	return schedulerResponse(true, map[string]any{
		"vault":     state.Vault,
		"vaultPath": req.VaultPath,
	}, "", "")
}

// SyncterSchedulerClearVault drops the key now, or after a running operation
// finishes.
//
//export SyncterSchedulerClearVault
func SyncterSchedulerClearVault(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	if raw := schedulerInputString(inputJSON); raw != "" {
		var req struct{}
		if err := json.Unmarshal([]byte(raw), &req); err != nil {
			return schedulerResponse(false, nil, "invalid input: "+err.Error(), "INVALID_INPUT")
		}
	}
	svc := getSchedulerSvc()
	cleared, pending := svc.ClearVault()
	return schedulerResponse(true, map[string]any{"cleared": cleared, "pending": pending}, "", "")
}

// SyncterSchedulerAcquireBackupSlot acquires the shared backup slot for a
// manual backup.
//
//export SyncterSchedulerAcquireBackupSlot
func SyncterSchedulerAcquireBackupSlot(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	var req struct {
		JobID  string `json:"jobId"`
		WaitMs int    `json:"wait_ms"`
	}
	if err := json.Unmarshal([]byte(schedulerInputString(inputJSON)), &req); err != nil {
		return schedulerResponse(false, nil, "invalid input: "+err.Error(), "INVALID_INPUT")
	}
	svc := getSchedulerSvc()
	owner, err := svc.AcquireBackupSlot(req.JobID, req.WaitMs)
	if err != nil {
		return schedulerFail(err)
	}
	return schedulerResponse(true, map[string]any{"acquired": true, "owner": owner}, "", "")
}

// SyncterSchedulerReleaseBackupSlot releases the manual backup slot.
//
//export SyncterSchedulerReleaseBackupSlot
func SyncterSchedulerReleaseBackupSlot(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	var req struct {
		JobID string `json:"jobId"`
	}
	if err := json.Unmarshal([]byte(schedulerInputString(inputJSON)), &req); err != nil {
		return schedulerResponse(false, nil, "invalid input: "+err.Error(), "INVALID_INPUT")
	}
	svc := getSchedulerSvc()
	if err := svc.ReleaseBackupSlot(req.JobID); err != nil {
		return schedulerFail(err)
	}
	return schedulerResponse(true, map[string]any{"released": true, "jobId": req.JobID}, "", "")
}

// SyncterSchedulerSetConditions updates battery/network conditions used by
// the next evaluation.
//
//export SyncterSchedulerSetConditions
func SyncterSchedulerSetConditions(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	var req scheduler.ConditionsInput
	if err := json.Unmarshal([]byte(schedulerInputString(inputJSON)), &req); err != nil {
		return schedulerResponse(false, nil, "invalid input: "+err.Error(), "INVALID_INPUT")
	}
	svc := getSchedulerSvc()
	if err := svc.SetConditionsRequest(req); err != nil {
		return schedulerFail(err)
	}
	return schedulerResponse(true, map[string]any{"updated": true}, "", "")
}

// SyncterCancelBackupJob cancels only the engine backup with this job_id.
//
//export SyncterCancelBackupJob
func SyncterCancelBackupJob(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	var req struct {
		JobID string `json:"jobId"`
	}
	if err := json.Unmarshal([]byte(schedulerInputString(inputJSON)), &req); err != nil {
		return schedulerResponse(false, nil, "invalid input: "+err.Error(), "INVALID_INPUT")
	}
	raw := engine.CancelBackupJob(req.JobID)
	return C.CString(raw)
}
