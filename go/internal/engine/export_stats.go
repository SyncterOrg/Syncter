//go:build !js

package engine

import (
	"encoding/json"
	"fmt"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/opcancel"
)

// ============================================================================
// REPOSITORY STATS EXPORT
// ============================================================================

// RcloneGetRepoStats computes repository-level statistics (restore-size mode):
// total restore size, total file count, total blob count, snapshot count, and
// compression info. The result is DB-cacheable on the Flutter side.
// Input JSON: {password: string}
// Returns: {total_size_bytes, total_file_count, total_blob_count, snapshots_count,
//
//	total_uncompressed_size_bytes, compression_space_saving,
//	compression_ratio}
func RcloneGetRepoStats(inputJSON string) (out string) {
	startedAt := time.Now()
	raw := inputJSON
	ctx, done := operation(opcancel.Stats)
	defer func() { out = done(out) }()

	var req struct {
		repoTarget
		Password string `json:"password"`
	}
	if err := json.Unmarshal([]byte(raw), &req); err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("invalid input: %v", err), "INVALID_INPUT")
	}
	ctx = req.repoTarget.context(ctx)

	repo, err := initRepo(ctx, req.Password)
	if err != nil {
		return encodeResticError(err, err.Error(), "REPO_ERROR")
	}

	stats, err := computeRepoStats(ctx, repo)
	if err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("stats failed: %v", err), "STATS_ERROR")
	}

	debugElapsed(startedAt, "RcloneGetRepoStats", "snapshots=%d files=%d size=%d", stats.SnapshotsCount, stats.TotalFileCount, stats.TotalSize)
	return encodeResponse(true, map[string]interface{}{
		"total_size_bytes":              stats.TotalSize,
		"total_file_count":              stats.TotalFileCount,
		"total_blob_count":              stats.TotalBlobCount,
		"snapshots_count":               stats.SnapshotsCount,
		"total_uncompressed_size_bytes": stats.TotalUncompressedSize,
		"compression_space_saving":      stats.CompressionSpaceSaving,
		"compression_ratio":             stats.CompressionRatio,
	}, "", "")
}
