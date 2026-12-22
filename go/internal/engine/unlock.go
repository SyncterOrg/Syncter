//go:build !js

package engine

import (
	"context"
	"encoding/json"
	"fmt"

	"github.com/SyncterOrg/Syncter/go/internal/opcancel"
	"github.com/restic/restic/pkg/client_adapter"
)

type unlockRequest struct {
	repoTarget
	Password  string `json:"password"`
	RemoveAll bool   `json:"remove_all"`
	Confirm   bool   `json:"confirm"`
}

func ResticUnlock(inputJSON string) (out string) {
	if inputJSON == "" {
		return encodeResponse(false, nil, "request JSON is required", "INVALID_INPUT")
	}
	var req unlockRequest
	if err := json.Unmarshal([]byte(inputJSON), &req); err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("invalid unlock request: %v", err), "INVALID_INPUT")
	}
	if req.RemoveAll && !req.Confirm {
		return encodeResponse(false, nil, "remove_all requires confirm", "CONFIRM_REQUIRED")
	}
	if req.RemoveAll && (copyProgressActive() || resticOperationActive() || readersRunning.Load() > 0 || CurrentBackupProgress().Running) {
		return encodeResponse(false, nil, "refusing to remove all locks while a backup, restore, check, repair or copy is running on this device", "BUSY")
	}

	ctx := context.Background()
	ctx, done := operation(opcancel.Unlock)
	defer func() { out = done(out) }()
	ctx = req.repoTarget.context(ctx)
	repo, err := initRepo(ctx, req.Password)
	if err != nil {
		return encodeResticError(err, fmt.Sprintf("Failed to open repository: %v", err), "REPO_OPEN_ERROR")
	}

	var removed uint
	mode := "stale"
	if req.RemoveAll {
		mode = "all"
		removed, err = client_adapter.RemoveAllRepositoryLocks(ctx, repo)
	} else {
		removed, err = client_adapter.RemoveStaleRepositoryLocks(ctx, repo)
	}
	if err != nil {
		return encodeResticError(err, fmt.Sprintf("Unlock failed: %v", err), "UNLOCK_ERROR")
	}
	return encodeResponse(true, map[string]interface{}{
		"removed": removed,
		"mode":    mode,
	}, "", "")
}
