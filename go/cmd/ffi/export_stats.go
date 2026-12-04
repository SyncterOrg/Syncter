//go:build !js

package main

import (
	"C"
	"context"
	"encoding/json"
	"fmt"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/debuglog"
	"github.com/SyncterOrg/Syncter/go/internal/rclone"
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
//
//export RcloneGetRepoStats
func RcloneGetRepoStats(inputJSON *C.char) *C.char {
	startedAt := time.Now()
	raw := C.GoString(inputJSON)
	ctx := context.Background()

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

//export RcloneUpdateOptimizationSettings
func RcloneUpdateOptimizationSettings(inputJSON *C.char) *C.char {
	var settings struct {
		BrowseCacheMemoryCapMB int `json:"browseCacheMemoryCapMB"`
	}
	if err := json.Unmarshal([]byte(C.GoString(inputJSON)), &settings); err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("invalid settings: %v", err), "INVALID_INPUT")
	}

	browseCacheMemoryCapMB := settings.BrowseCacheMemoryCapMB
	rclone.SetBrowseCacheMemoryCap(browseCacheMemoryCapMB)

	debuglog.Printf(
		"[DEBUG UpdateOptimizationSettings] listingMemory=%dMB\n",
		browseCacheMemoryCapMB,
	)

	return encodeResponse(true, map[string]interface{}{
		"browseCacheMemoryCapMB": browseCacheMemoryCapMB,
	}, "", "")
}
