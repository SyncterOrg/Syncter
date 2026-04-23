//go:build !js

package main

import (
	"C"
	"context"
	"encoding/json"
	"fmt"
	"time"

	"github.com/restic/restic/pkg/client_adapter"
)

//export RcloneRewriteSnapshot
func RcloneRewriteSnapshot(inputJSON *C.char) *C.char {
	startedAt := time.Now()
	raw := C.GoString(inputJSON)
	ctx := context.Background()

	var req struct {
		SnapshotID   string   `json:"snapshot_id"`
		ExcludePaths []string `json:"exclude_paths"`
		Password     string   `json:"password"`
	}
	if err := json.Unmarshal([]byte(raw), &req); err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("invalid input: %v", err), "INVALID_INPUT")
	}
	if req.SnapshotID == "" {
		return encodeResponse(false, nil, "snapshot_id is required", "INVALID_INPUT")
	}
	if len(req.ExcludePaths) == 0 {
		return encodeResponse(false, nil, "exclude_paths is required", "INVALID_INPUT")
	}

	repo, err := initRepo(ctx, req.Password)
	if err != nil {
		return encodeResticError(err, err.Error(), "REPO_ERROR")
	}

	id, err := client_adapter.ParseID(req.SnapshotID)
	if err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("invalid snapshot_id: %v", err), "INVALID_ID")
	}

	sn, err := getOrLoadSnapshot(ctx, repo, req.SnapshotID, id)
	if err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("load snapshot: %v", err), "LOAD_ERROR")
	}

	newID, size, err := client_adapter.RewriteSnapshot(ctx, repo, sn, req.ExcludePaths)
	if err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("rewrite failed: %v", err), "REWRITE_ERROR")
	}

	debugElapsed(startedAt, "RcloneRewriteSnapshot", "old=%s new=%s excluded=%d fileCount=%d fileSize=%d",
		req.SnapshotID[:8], newID.String()[:8], len(req.ExcludePaths), size.FileCount, size.FileSize)

	return encodeResponse(true, map[string]interface{}{
		"new_snapshot_id": newID.String(),
		"excluded_paths":  req.ExcludePaths,
		"snapshot_size": map[string]interface{}{
			"file_count": size.FileCount,
			"file_size":  size.FileSize,
		},
	}, "", "")
}
