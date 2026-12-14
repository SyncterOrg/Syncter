//go:build !js

package engine

import (
	"encoding/json"
	"fmt"
	"strings"

	"github.com/SyncterOrg/Syncter/go/internal/opcancel"
	"github.com/restic/restic/pkg/client_adapter"
)

type repairSnapshotsRequest struct {
	repoTarget
	Password    string   `json:"password"`
	SnapshotIDs []string `json:"snapshot_ids"`
	DryRun      bool     `json:"dry_run"`
	Forget      bool     `json:"forget"`
	Confirm     bool     `json:"confirm"`
}

func ResticRepairSnapshots(inputJSON string) (out string) {
	if inputJSON == "" {
		return encodeResponse(false, nil, "request JSON is required", "INVALID_INPUT")
	}
	var req repairSnapshotsRequest
	if err := json.Unmarshal([]byte(inputJSON), &req); err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("invalid repair request: %v", err), "INVALID_INPUT")
	}
	if req.Forget && !req.Confirm {
		return encodeResponse(false, nil, "forget requires confirm", "CONFIRM_REQUIRED")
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

	ids := make([]client_adapter.ID, 0, len(req.SnapshotIDs))
	if len(req.SnapshotIDs) == 0 {
		if err := client_adapter.ForAllSnapshots(ctx, repo, nil, func(id client_adapter.ID, _ *client_adapter.Snapshot, err error) error {
			if err == nil {
				ids = append(ids, id)
			}
			return nil
		}); err != nil {
			return encodeResticError(err, fmt.Sprintf("Failed to list snapshots: %v", err), "SNAPSHOT_LIST_ERROR")
		}
	} else {
		for _, raw := range req.SnapshotIDs {
			id, err := client_adapter.ParseID(strings.TrimSpace(raw))
			if err != nil {
				return encodeResponse(false, nil, fmt.Sprintf("invalid snapshot id %q", raw), "INVALID_ID")
			}
			ids = append(ids, id)
		}
	}

	results, err := client_adapter.RepairSnapshots(ctx, repo, ids, req.DryRun, req.Forget)
	if err != nil {
		return encodeResticError(err, fmt.Sprintf("Snapshot repair failed: %v", err), "REPAIR_ERROR")
	}
	if !req.DryRun {
		if err := repo.LoadIndex(ctx, nil); err != nil {
			return encodeResticError(err, fmt.Sprintf("Repair completed but index reload failed: %v", err), "REPAIR_RELOAD_ERROR")
		}
	}
	return encodeResponse(true, map[string]interface{}{
		"results": results,
		"dry_run": req.DryRun,
		"forget":  req.Forget,
	}, "", "")
}
