//go:build !js

package engine

import (
	"context"
	"encoding/json"
	"fmt"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/opcancel"
	"github.com/SyncterOrg/Syncter/go/internal/resticops"
	"github.com/restic/restic/pkg/client_adapter"
)

func RcloneRewriteSnapshot(inputJSON string) (out string) {
	startedAt := time.Now()
	var req struct {
		repoTarget
		SnapshotID   string   `json:"snapshot_id"`
		ExcludePaths []string `json:"exclude_paths"`
		Password     string   `json:"password"`
	}
	if err := json.Unmarshal([]byte(inputJSON), &req); err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("invalid input: %v", err), "INVALID_INPUT")
	}
	if req.SnapshotID == "" {
		return encodeResponse(false, nil, "snapshot_id is required", "INVALID_INPUT")
	}
	if len(req.ExcludePaths) == 0 {
		return encodeResponse(false, nil, "exclude_paths is required", "INVALID_INPUT")
	}

	ctx, done := operation(opcancel.Rewrite)
	defer func() { out = done(out) }()
	ctx = req.repoTarget.context(ctx)
	repo, err := initRepo(ctx, req.Password)
	if err != nil {
		return encodeResticError(err, err.Error(), "REPO_ERROR")
	}
	beginResticOperation()
	defer endResticOperation()

	result, err := resticops.Rewrite(ctx, repo, req.SnapshotID, req.ExcludePaths,
		func(ctx context.Context, id client_adapter.ID) (*client_adapter.Snapshot, error) {
			return getOrLoadSnapshot(ctx, repo, id.String(), id)
		})
	if err != nil {
		return encodeResticError(err, err.Error(), resticops.Code(err, "REWRITE_ERROR"))
	}
	debugElapsed(startedAt, "RcloneRewriteSnapshot", "new=%s excluded=%d fileCount=%d fileSize=%d",
		result.NewSnapshotID, len(req.ExcludePaths), result.FileCount, result.FileSize)
	return encodeResponse(true, map[string]interface{}{
		"new_snapshot_id": result.NewSnapshotID,
		"excluded_paths":  result.ExcludedPaths,
		"snapshot_size": map[string]interface{}{
			"file_count": result.FileCount,
			"file_size":  result.FileSize,
		},
	}, "", "")
}
