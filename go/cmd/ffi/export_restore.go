//go:build !js

package main

import (
	"C"
	"context"
	"encoding/json"
	"fmt"
	"path/filepath"
	"strings"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/debuglog"
	"github.com/restic/restic/pkg/client_adapter"
)

// ============================================================================
// RESTORE EXPORTS
// ============================================================================

type restoreRequest struct {
	repoTarget
	SnapshotID    string `json:"snapshot_id"`
	Destination   string `json:"destination"`
	Password      string `json:"password"`
	Overwrite     string `json:"overwrite"` // always | if-changed | if-newer | never
	DryRun        bool   `json:"dry_run"`
	Delete        bool   `json:"delete"`
	ConfirmDelete bool   `json:"confirm_delete"`
	Sparse        bool   `json:"sparse"`
}

//export RcloneRestore
func RcloneRestore(snapshotID *C.char, destPath *C.char, password *C.char) *C.char {
	return runRestore(restoreRequest{
		SnapshotID:  C.GoString(snapshotID),
		Destination: C.GoString(destPath),
		Password:    C.GoString(password),
		Overwrite:   "always",
	})
}

//export RcloneRestoreAdvanced
func RcloneRestoreAdvanced(inputJSON *C.char) *C.char {
	if inputJSON == nil {
		return encodeResponse(false, nil, "request JSON is required", "INVALID_INPUT")
	}
	var req restoreRequest
	if err := json.Unmarshal([]byte(C.GoString(inputJSON)), &req); err != nil {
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
		if cleaned == "." || cleaned == string(filepath.Separator) || cleaned == "" {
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

func runRestore(req restoreRequest) *C.char {
	sID := strings.TrimSpace(req.SnapshotID)
	dst := strings.TrimSpace(req.Destination)
	pwd := req.Password
	ctx := context.Background()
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

	resetExtractProgress()
	res := client_adapter.NewRestorer(repo, sn, opts)

	debuglog.Printf("[DEBUG RcloneRestore] starting RestoreTo dest=%q overwrite=%s dry_run=%v delete=%v", dst, overwrite, req.DryRun, req.Delete)
	if _, err := res.RestoreTo(ctx, dst); err != nil {
		extractProgressMu.Lock()
		extractProgressState.Active = false
		extractProgressMu.Unlock()
		return encodeResticError(err, fmt.Sprintf("restore failed: %v", err), "RESTORE_ERROR")
	}
	debuglog.Printf("[DEBUG RcloneRestore] RestoreTo OK: dest=%q", dst)

	return encodeResponse(true, map[string]interface{}{
		"status":      "restored",
		"destination": dst,
		"snapshot_id": sID,
		"overwrite":   overwrite,
		"dry_run":     req.DryRun,
		"delete":      req.Delete,
		"sparse":      req.Sparse,
	}, "", "")
}
