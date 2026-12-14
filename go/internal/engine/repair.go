//go:build !js

package engine

import (
	"encoding/json"
	"fmt"

	"github.com/SyncterOrg/Syncter/go/internal/opcancel"
	"github.com/restic/restic/pkg/client_adapter"
)

type repairIndexRequest struct {
	repoTarget
	Password     string `json:"password"`
	ReadAllPacks bool   `json:"read_all_packs"`
	Confirm      bool   `json:"confirm"`
}

func ResticRepairIndex(inputJSON string) (out string) {
	if inputJSON == "" {
		return encodeResponse(false, nil, "request JSON is required", "INVALID_INPUT")
	}
	var req repairIndexRequest
	if err := json.Unmarshal([]byte(inputJSON), &req); err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("invalid repair request: %v", err), "INVALID_INPUT")
	}
	if !req.Confirm {
		return encodeResponse(false, nil, "repair requires confirm", "CONFIRM_REQUIRED")
	}

	ctx, done := operation(opcancel.Repair)
	defer func() { out = done(out) }()
	ctx = req.repoTarget.context(ctx)
	repo, err := initRepo(ctx, req.Password)
	if err != nil {
		return encodeResticError(err, fmt.Sprintf("Failed to open repository: %v", err), "REPO_OPEN_ERROR")
	}
	beginResticOperation()
	defer endResticOperation()
	unlock, _, err := client_adapter.NewExclusiveLock(ctx, repo, client_adapter.RepositoryLockRetry, nil)
	if err != nil {
		return encodeResticError(err, fmt.Sprintf("Failed to lock repository: %v", err), "REPO_LOCK_ERROR")
	}
	defer unlock()

	if err := client_adapter.RepairRepositoryIndex(ctx, repo, req.ReadAllPacks); err != nil {
		return encodeResticError(err, fmt.Sprintf("Index repair failed: %v", err), "REPAIR_ERROR")
	}
	// RepairIndex clears the in-memory index. Reload it before returning so the
	// cached repository remains usable by later FFI calls.
	if err := repo.LoadIndex(ctx, nil); err != nil {
		return encodeResticError(err, fmt.Sprintf("Index repaired but reload failed: %v", err), "REPAIR_RELOAD_ERROR")
	}
	return encodeResponse(true, map[string]interface{}{
		"read_all_packs": req.ReadAllPacks,
	}, "", "")
}
