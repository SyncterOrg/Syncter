//go:build !js

package engine

import (
	"encoding/json"
	"fmt"
	"path/filepath"
	"strings"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/debuglog"
	"github.com/SyncterOrg/Syncter/go/internal/opcancel"
	"github.com/SyncterOrg/Syncter/go/internal/resticops"
	"github.com/restic/restic/pkg/client_adapter"
)

// ============================================================================
// RESTORE EXPORTS
// ============================================================================

type restoreRequest struct {
	repoTarget
	SnapshotID    string   `json:"snapshot_id"`
	Destination   string   `json:"destination"`
	Password      string   `json:"password"`
	Overwrite     string   `json:"overwrite"` // always | if-changed | if-newer | never
	DryRun        bool     `json:"dry_run"`
	Delete        bool     `json:"delete"`
	ConfirmDelete bool     `json:"confirm_delete"`
	Sparse        bool     `json:"sparse"`
	IncludePaths  []string `json:"include_paths"`
	// ResumeFile is where a restore that can be paused keeps its plan. Pass
	// the same path to resume it; see restorePlan. Optional.
	ResumeFile string `json:"resume_file"`
}

func RcloneRestore(snapshotID string, destPath string, password string) string {
	return runRestore(restoreRequest{
		SnapshotID:  snapshotID,
		Destination: destPath,
		Password:    password,
		Overwrite:   "always",
	})
}

func RcloneRestoreAdvanced(inputJSON string) string {
	if inputJSON == "" {
		return encodeResponse(false, nil, "request JSON is required", "INVALID_INPUT")
	}
	var req restoreRequest
	if err := json.Unmarshal([]byte(inputJSON), &req); err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("invalid restore request: %v", err), "INVALID_INPUT")
	}
	return runRestore(req)
}

type restoreValidationError struct {
	code    string
	message string
}

func (e *restoreValidationError) Error() string { return e.message }

func validateRestoreRequest(req restoreRequest) error {
	if strings.TrimSpace(req.SnapshotID) == "" || strings.TrimSpace(req.Destination) == "" {
		return &restoreValidationError{"INVALID_INPUT", "snapshot_id and destination are required"}
	}
	if req.Delete {
		if !req.ConfirmDelete {
			return &restoreValidationError{"CONFIRM_DELETE_REQUIRED", "delete requires confirm_delete"}
		}
		cleaned := filepath.Clean(strings.TrimSpace(req.Destination))
		// A Windows drive (C:\) or share (\\server\share) is a root too.
		root := filepath.VolumeName(cleaned) + string(filepath.Separator)
		if cleaned == "." || cleaned == "" || cleaned == root || cleaned == filepath.VolumeName(cleaned) {
			return &restoreValidationError{"UNSAFE_DESTINATION", "refusing to delete files at the filesystem root"}
		}
	}
	switch strings.ToLower(strings.TrimSpace(req.Overwrite)) {
	case "", "always", "if-changed", "if-newer", "never":
	default:
		return &restoreValidationError{"INVALID_OVERWRITE", fmt.Sprintf("invalid overwrite policy %q", req.Overwrite)}
	}
	return nil
}

func restoreValidationCode(err error) string {
	if typed, ok := err.(*restoreValidationError); ok {
		return typed.code
	}
	return "INVALID_INPUT"
}

func runRestore(req restoreRequest) (out string) {
	sID := strings.TrimSpace(req.SnapshotID)
	dst := strings.TrimSpace(req.Destination)
	pwd := req.Password
	ctx, done := operation(opcancel.Restore)
	defer func() { out = done(out) }()
	ctx = req.repoTarget.context(ctx)

	if err := validateRestoreRequest(req); err != nil {
		return encodeResponse(false, nil, err.Error(), restoreValidationCode(err))
	}

	debuglog.Printf("[DEBUG RcloneRestore] snapshotID=%q dest=%q pwd_len=%d has_backend=%v", sID, dst, len(pwd), currentRcloneBackend != nil)

	repo, err := initRepo(ctx, pwd)
	if err != nil {
		return encodeResticError(err, err.Error(), "REPO_ERROR")
	}
	debuglog.Printf("[DEBUG RcloneRestore] initRepo OK")

	id, err := client_adapter.ParseID(sID)
	if err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("invalid snapshot id: %v", err), "INVALID_ID")
	}

	sn, err := getOrLoadSnapshot(ctx, repo, sID, id)
	if err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("failed to load snapshot: %v", err), "LOAD_ERROR")
	}

	overwrite := strings.ToLower(strings.TrimSpace(req.Overwrite))
	if overwrite == "" {
		overwrite = "if-changed"
	}
	opts := client_adapter.RestoreOptions{
		DryRun:   req.DryRun,
		Sparse:   req.Sparse,
		Delete:   req.Delete,
		Progress: client_adapter.NewRestoreProgress(&extractProgressPrinter{}, 250*time.Millisecond),
	}
	switch overwrite {
	case "always":
		opts.Overwrite = 0
	case "if-changed":
		opts.Overwrite = 1
	case "if-newer":
		opts.Overwrite = 2
	case "never":
		opts.Overwrite = 3
	default:
		return encodeResponse(false, nil, fmt.Sprintf("invalid overwrite policy %q", req.Overwrite), "INVALID_OVERWRITE")
	}

	finishPlan := func(restoreOutcome, error) error { return nil }
	if file := strings.TrimSpace(req.ResumeFile); file != "" && !req.DryRun && (overwrite == "if-newer" || overwrite == "never") {
		if finishPlan, err = trackRestorePlan(&opts, file, dst); err != nil {
			return encodeResponse(false, nil, fmt.Sprintf("read restore plan: %v", err), "RESTORE_ERROR")
		}
	}

	resetExtractProgress()
	restoreCompletedFiles.Store(0)
	res := client_adapter.NewRestorer(repo, sn, opts)
	if len(req.IncludePaths) > 0 {
		paths := make([]string, 0, len(req.IncludePaths))
		for _, p := range req.IncludePaths {
			if p = strings.TrimSpace(p); p != "" {
				paths = append(paths, p)
			}
		}
		if len(paths) > 0 {
			res.SelectFilter = resticops.SelectionFilter(paths)
		}
	}

	debuglog.Printf("[DEBUG RcloneRestore] starting RestoreTo dest=%q overwrite=%s dry_run=%v delete=%v", dst, overwrite, req.DryRun, req.Delete)
	outcome, err := runRestorer(ctx, repo, res, dst)
	if planErr := finishPlan(outcome, err); planErr != nil {
		debuglog.Printf("[RcloneRestore] restore plan not updated: %v", planErr)
	}
	if err != nil {
		extractProgressMu.Lock()
		if extractProgressState.FilesFinished > restoreCompletedFiles.Load() {
			restoreCompletedFiles.Store(extractProgressState.FilesFinished)
		}
		extractProgressState.Active = false
		extractProgressMu.Unlock()
		return encodeRestoreError(err, map[string]interface{}{
			"files_written": restoreCompletedFiles.Load(),
			"destination":   dst,
		}, fmt.Sprintf("restore failed: %v", err))
	}
	debuglog.Printf("[DEBUG RcloneRestore] RestoreTo OK: dest=%q failed=%d", dst, outcome.FailedCount)

	return encodeRestored(outcome, map[string]interface{}{
		"status":        "restored",
		"destination":   dst,
		"snapshot_id":   sID,
		"overwrite":     overwrite,
		"dry_run":       req.DryRun,
		"delete":        req.Delete,
		"sparse":        req.Sparse,
		"files_written": outcome.Restored,
	})
}

// encodeRestored is the answer of a restore that ran to its end. Like a
// backup that had to skip files, one with failed files succeeds with a code.
func encodeRestored(outcome restoreOutcome, data map[string]interface{}) string {
	code, message := outcome.AddTo(data)
	if code == "" {
		return encodeResponse(true, data, "", "")
	}
	return encodeResponseWithExitCode(true, data, message, code, client_adapter.ResticExitIncompleteSourceData)
}

// encodeRestoreError is the answer of a restore that stopped.
func encodeRestoreError(err error, data map[string]interface{}, message string) string {
	preferred := resticops.WriteErrorCode(err, resticops.Code(err, "RESTORE_ERROR"), "RESTORE_PERMISSION_DENIED")
	code, exitCode := resticErrorMetadata(err, preferred)
	return encodeResponseWithExitCode(false, data, message, code, exitCode)
}
