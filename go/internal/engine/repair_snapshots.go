//go:build !js

package engine

import (
	"encoding/json"
	"fmt"
	"strings"

	"github.com/SyncterOrg/Syncter/go/internal/opcancel"
	"github.com/SyncterOrg/Syncter/go/internal/resticops"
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
	unlock, ctx, err := resticops.Lock(ctx, repo, true)
	if err != nil {
		return encodeResticError(err, err.Error(), resticops.Code(err, "REPO_LOCK_ERROR"))
	}
	defer unlock()

	ids := make([]client_adapter.ID, 0, len(req.SnapshotIDs))
	if len(req.SnapshotIDs) == 0 {
		// Versions that did not load count too: the repair finds out whether
		// their file is damaged or the storage could not be read.
		if err := client_adapter.ForAllSnapshots(ctx, repo, nil, func(id client_adapter.ID, _ *client_adapter.Snapshot, _ error) error {
			ids = append(ids, id)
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
	data := repairSnapshotsData(results, req)
	if err != nil {
		code, exitCode := resticErrorMetadata(err, "REPAIR_ERROR")
		return encodeResponseWithExitCode(false, data, fmt.Sprintf("Snapshot repair failed: %v", err), code, exitCode)
	}
	if !req.DryRun {
		if err := repo.LoadIndex(ctx, nil); err != nil {
			return encodeResticError(err, fmt.Sprintf("Repair completed but index reload failed: %v", err), "REPAIR_RELOAD_ERROR")
		}
	}
	return encodeResponse(true, data, "", "")
}

// repairSnapshotsData is what a repair did, or in a dry run would do.
func repairSnapshotsData(results []client_adapter.RepairedSnapshot, req repairSnapshotsRequest) map[string]interface{} {
	changed, unreadable := 0, 0
	for _, result := range results {
		if result.Unreadable {
			unreadable++
		} else if result.Changed {
			changed++
		}
	}
	return map[string]interface{}{
		"results":          results,
		"changed_count":    changed,
		"unreadable_count": unreadable,
		"dry_run":          req.DryRun,
		"forget":           req.Forget,
	}
}
