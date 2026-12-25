//go:build !js

package engine

import (
	"encoding/json"
	"fmt"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/opcancel"
	"github.com/SyncterOrg/Syncter/go/internal/resticops"
	"github.com/restic/restic/pkg/client_adapter"
)

func RcloneDiffSnapshots(inputJSON string) (out string) {
	startedAt := time.Now()
	raw := inputJSON
	ctx, done := operation(opcancel.Diff)
	defer func() { out = done(out) }()

	var req struct {
		repoTarget
		SnapshotID1 string `json:"snapshot_id_1"`
		SnapshotID2 string `json:"snapshot_id_2"`
		Password    string `json:"password"`
	}
	if err := json.Unmarshal([]byte(raw), &req); err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("invalid input: %v", err), "INVALID_INPUT")
	}
	ctx = req.repoTarget.context(ctx)
	if req.SnapshotID1 == "" || req.SnapshotID2 == "" {
		return encodeResponse(false, nil, "both snapshot_id_1 and snapshot_id_2 are required", "INVALID_INPUT")
	}

	repo, err := initRepo(ctx, req.Password)
	if err != nil {
		return encodeResticError(err, err.Error(), "REPO_ERROR")
	}

	// Parse and load both snapshots
	id1, err := client_adapter.ParseID(req.SnapshotID1)
	if err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("invalid snapshot_id_1: %v", err), "INVALID_ID")
	}
	id2, err := client_adapter.ParseID(req.SnapshotID2)
	if err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("invalid snapshot_id_2: %v", err), "INVALID_ID")
	}

	sn1, err := getOrLoadSnapshot(ctx, repo, req.SnapshotID1, id1)
	if err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("load snapshot 1: %v", err), "LOAD_ERROR")
	}
	sn2, err := getOrLoadSnapshot(ctx, repo, req.SnapshotID2, id2)
	if err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("load snapshot 2: %v", err), "LOAD_ERROR")
	}

	changes, stats, err := resticops.Diff(ctx, repo, sn1, sn2)
	if err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("diff failed: %v", err), "DIFF_ERROR")
	}

	debugElapsed(startedAt, "RcloneDiffSnapshots", "sn1=%s sn2=%s changes=%d", req.SnapshotID1[:8], req.SnapshotID2[:8], len(changes))
	return encodeResponse(true, map[string]interface{}{
		"changes": changes,
		"stats":   stats,
	}, "", "")
}
