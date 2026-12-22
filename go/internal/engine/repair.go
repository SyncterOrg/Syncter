//go:build !js

package engine

import (
	"encoding/json"
	"fmt"

	"github.com/SyncterOrg/Syncter/go/internal/opcancel"
	"github.com/SyncterOrg/Syncter/go/internal/resticops"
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
	// A connection of its own, without the index: opening the shared one reads
	// it, and a damaged index is what this repairs.
	repo, err := initDetachedRepoWithoutIndex(ctx, req.Password)
	if err != nil {
		return encodeResticError(err, fmt.Sprintf("Failed to open repository: %v", err), "REPO_OPEN_ERROR")
	}
	beginResticOperation()
	defer endResticOperation()
	unlock, lockedCtx, err := resticops.Lock(ctx, repo, true)
	if err != nil {
		return encodeResticError(err, err.Error(), resticops.Code(err, "REPO_LOCK_ERROR"))
	}
	err = client_adapter.RepairRepositoryIndex(lockedCtx, repo, req.ReadAllPacks)
	unlock()
	if err != nil {
		return encodeResticError(err, fmt.Sprintf("Index repair failed: %v", err), "REPAIR_ERROR")
	}
	// The connection that stays open still has the old index.
	shared, err := initRepo(ctx, req.Password)
	if err == nil {
		err = shared.LoadIndex(ctx, nil)
	}
	if err != nil {
		return encodeResticError(err, fmt.Sprintf("Index repaired but reload failed: %v", err), "REPAIR_RELOAD_ERROR")
	}
	return encodeResponse(true, map[string]interface{}{
		"read_all_packs": req.ReadAllPacks,
	}, "", "")
}
