//go:build js && wasm

package main

import (
	"context"
	"encoding/json"
	"fmt"
	"strings"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/opcancel"
	"github.com/SyncterOrg/Syncter/go/internal/resticops"
	"github.com/restic/restic/pkg/client_adapter"
)

func diffSnapshotsFromJSON(payload string) (out string) {
	startedAt := time.Now()
	var req struct {
		SnapshotID1 string `json:"snapshotId1"`
		SnapshotID2 string `json:"snapshotId2"`
		Password    string `json:"password"`
	}
	if err := json.Unmarshal([]byte(payload), &req); err != nil {
		return encodeResponseJSON(false, nil, fmt.Sprintf("invalid diff request: %v", err), "INVALID_INPUT")
	}
	if strings.TrimSpace(req.SnapshotID1) == "" || strings.TrimSpace(req.SnapshotID2) == "" {
		return encodeResponseJSON(false, nil, "snapshotId1 and snapshotId2 are required", "INVALID_INPUT")
	}

	ctx := context.Background()
	ctx, done := cancellable(ctx, opcancel.Diff)
	defer func() { out = done(out) }()
	repo, err := initRepo(ctx, req.Password)
	if err != nil {
		return encodeResticErrorJSON(err, err.Error(), "REPO_ERROR")
	}

	id1, err := client_adapter.ParseID(req.SnapshotID1)
	if err != nil {
		return encodeResponseJSON(false, nil, fmt.Sprintf("invalid snapshotId1: %v", err), "INVALID_ID")
	}
	id2, err := client_adapter.ParseID(req.SnapshotID2)
	if err != nil {
		return encodeResponseJSON(false, nil, fmt.Sprintf("invalid snapshotId2: %v", err), "INVALID_ID")
	}

	snapshot1, err := getOrLoadSnapshot(ctx, repo, req.SnapshotID1, id1)
	if err != nil {
		return encodeResponseJSON(false, nil, fmt.Sprintf("load snapshot 1: %v", err), "LOAD_ERROR")
	}
	snapshot2, err := getOrLoadSnapshot(ctx, repo, req.SnapshotID2, id2)
	if err != nil {
		return encodeResponseJSON(false, nil, fmt.Sprintf("load snapshot 2: %v", err), "LOAD_ERROR")
	}

	changes, stats, err := client_adapter.ComputeDiff(ctx, repo, snapshot1, snapshot2)
	if err != nil {
		return encodeResponseJSON(false, nil, fmt.Sprintf("diff failed: %v", err), "DIFF_ERROR")
	}

	debugElapsed(startedAt, "wasm.diffSnapshots", "sn1=%s sn2=%s changes=%d", req.SnapshotID1[:8], req.SnapshotID2[:8], len(changes))
	return encodeResponseJSON(true, map[string]interface{}{
		"changes": changes,
		"stats":   stats,
	}, "", "")
}

func forgetSnapshotsFromJSON(payload string) (out string) {
	startedAt := time.Now()
	var req struct {
		SnapshotIDs []string `json:"snapshotIds"`
		Password    string   `json:"password"`
	}
	if err := json.Unmarshal([]byte(payload), &req); err != nil {
		return encodeResponseJSON(false, nil, fmt.Sprintf("invalid forget request: %v", err), "INVALID_INPUT")
	}
	if len(req.SnapshotIDs) == 0 {
		return encodeResponseJSON(false, nil, "snapshotIds is required", "INVALID_INPUT")
	}

	ctx := context.Background()
	ctx, done := cancellable(ctx, opcancel.Forget)
	defer func() { out = done(out) }()
	repo, err := initRepo(ctx, req.Password)
	if err != nil {
		return encodeResticErrorJSON(err, err.Error(), "REPO_ERROR")
	}
	forgotten, err := resticops.ForgetSnapshots(ctx, repo, req.SnapshotIDs)
	if len(forgotten) > 0 {
		invalidateConnectedRepositoryState()
	}
	if err != nil {
		// With what was removed before it stopped.
		code, exitCode := resticops.ErrorMetadata(err, resticops.Code(err, "FORGET_ERROR"))
		return encodeResponseWithExitCodeJSON(false, map[string]interface{}{"forgotten": forgotten}, err.Error(), code, exitCode)
	}
	debugElapsed(startedAt, "wasm.forgetSnapshots", "forgotten=%d", len(forgotten))
	return encodeResponseJSON(true, map[string]interface{}{"forgotten": forgotten}, "", "")
}

func forgetByPolicyFromJSON(payload string) (out string) {
	startedAt := time.Now()
	var req struct {
		Password string `json:"password"`
		DryRun   bool   `json:"dryRun"`
		Policy   struct {
			Last    int `json:"last"`
			Hourly  int `json:"hourly"`
			Daily   int `json:"daily"`
			Weekly  int `json:"weekly"`
			Monthly int `json:"monthly"`
			Yearly  int `json:"yearly"`
		} `json:"policy"`
		GroupBy struct {
			Host bool `json:"host"`
			Path bool `json:"path"`
			Tag  bool `json:"tag"`
		} `json:"groupBy"`
		// Filter limits the rule to versions of one host with these paths.
		Filter *resticops.ForgetFilter `json:"filter"`
	}
	if err := json.Unmarshal([]byte(payload), &req); err != nil {
		return encodeResponseJSON(false, nil, fmt.Sprintf("invalid retention request: %v", err), "INVALID_INPUT")
	}
	policy := client_adapter.ExpirePolicy{
		Last:    req.Policy.Last,
		Hourly:  req.Policy.Hourly,
		Daily:   req.Policy.Daily,
		Weekly:  req.Policy.Weekly,
		Monthly: req.Policy.Monthly,
		Yearly:  req.Policy.Yearly,
	}
	// Refuse an empty policy before opening the repository.
	if err := resticops.ValidateExpirePolicy(policy); err != nil {
		return encodeResponseJSON(false, nil, err.Error(), resticops.Code(err, "EMPTY_POLICY"))
	}

	ctx := context.Background()
	ctx, done := cancellable(ctx, opcancel.Forget)
	defer func() { out = done(out) }()
	repo, err := initRepo(ctx, req.Password)
	if err != nil {
		return encodeResticErrorJSON(err, err.Error(), "REPO_ERROR")
	}
	result, err := resticops.ForgetByPolicyFor(ctx, repo, policy, client_adapter.SnapshotGroupByOptions{
		Host: req.GroupBy.Host,
		Path: req.GroupBy.Path,
		Tag:  req.GroupBy.Tag,
	}, req.Filter, req.DryRun)
	if !req.DryRun && len(result.Removed) > 0 {
		invalidateConnectedRepositoryState()
	}
	if err != nil {
		// With what was removed before it stopped.
		code, exitCode := resticops.ErrorMetadata(err, resticops.Code(err, "FORGET_ERROR"))
		return encodeResponseWithExitCodeJSON(false, result, err.Error(), code, exitCode)
	}
	debugElapsed(startedAt, "wasm.forgetByPolicy", "groups=%d removed=%d dry_run=%v", len(result.Groups), len(result.Removed), req.DryRun)
	return encodeResponseJSON(true, result, "", "")
}

func rewriteSnapshotFromJSON(payload string) (out string) {
	startedAt := time.Now()
	var req struct {
		SnapshotID   string   `json:"snapshotId"`
		ExcludePaths []string `json:"excludePaths"`
		Password     string   `json:"password"`
	}
	if err := json.Unmarshal([]byte(payload), &req); err != nil {
		return encodeResponseJSON(false, nil, fmt.Sprintf("invalid rewrite request: %v", err), "INVALID_INPUT")
	}
	if strings.TrimSpace(req.SnapshotID) == "" {
		return encodeResponseJSON(false, nil, "snapshotId is required", "INVALID_INPUT")
	}
	if len(req.ExcludePaths) == 0 {
		return encodeResponseJSON(false, nil, "excludePaths is required", "INVALID_INPUT")
	}

	ctx := context.Background()
	ctx, done := cancellable(ctx, opcancel.Rewrite)
	defer func() { out = done(out) }()
	repo, err := initRepo(ctx, req.Password)
	if err != nil {
		return encodeResticErrorJSON(err, err.Error(), "REPO_ERROR")
	}
	result, err := resticops.Rewrite(ctx, repo, req.SnapshotID, req.ExcludePaths,
		func(ctx context.Context, id client_adapter.ID) (*client_adapter.Snapshot, error) {
			return getOrLoadSnapshot(ctx, repo, id.String(), id)
		})
	if err != nil {
		return encodeResticErrorJSON(err, err.Error(), resticops.Code(err, "REWRITE_ERROR"))
	}
	invalidateConnectedRepositoryState()
	debugElapsed(startedAt, "wasm.rewriteSnapshot", "new=%s excluded=%d fileCount=%d fileSize=%d", result.NewSnapshotID, len(req.ExcludePaths), result.FileCount, result.FileSize)
	return encodeResponseJSON(true, map[string]interface{}{
		"new_snapshot_id": result.NewSnapshotID,
		"excluded_paths":  result.ExcludedPaths,
		"snapshot_size": map[string]interface{}{
			"file_count": result.FileCount,
			"file_size":  result.FileSize,
		},
	}, "", "")
}

func pruneFromJSON(payload string) (out string) {
	startedAt := time.Now()
	// Serves both "prune" and "pruneAdvanced"; the advanced fields are
	// optional.
	var req struct {
		Password            string `json:"password"`
		UnusedPercent       string `json:"unusedPercent"`
		DryRun              bool   `json:"dryRun"`
		RepackCacheableOnly bool   `json:"repackCacheableOnly"`
		RepackUncompressed  bool   `json:"repackUncompressed"`
		MaxRepackBytes      uint64 `json:"maxRepackBytes"`
		SmallPackBytes      uint64 `json:"smallPackBytes"`
	}
	if err := json.Unmarshal([]byte(payload), &req); err != nil {
		return encodeResponseJSON(false, nil, fmt.Sprintf("invalid prune request: %v", err), "INVALID_INPUT")
	}
	ops := resticops.PruneRequest{
		UnusedPercent:       req.UnusedPercent,
		DryRun:              req.DryRun,
		RepackCacheableOnly: req.RepackCacheableOnly,
		RepackUncompressed:  req.RepackUncompressed,
		MaxRepackBytes:      req.MaxRepackBytes,
		SmallPackBytes:      req.SmallPackBytes,
	}
	if err := ops.Validate(); err != nil {
		return encodeResponseJSON(false, nil, err.Error(), resticops.Code(err, "INVALID_INPUT"))
	}

	ctx := context.Background()
	ctx, done := cancellable(ctx, opcancel.Prune)
	defer func() { out = done(out) }()
	repo, err := initRepo(ctx, req.Password)
	if err != nil {
		return encodeResticErrorJSON(err, fmt.Sprintf("Failed to open repository: %v", err), "REPO_OPEN_ERROR")
	}
	result, err := resticops.Prune(ctx, repo, ops)
	if err != nil {
		return encodeResticErrorJSON(err, err.Error(), resticops.Code(err, "PRUNE_EXEC_ERROR"))
	}
	if !req.DryRun {
		invalidateConnectedRepositoryState()
	}
	debugElapsed(startedAt, "wasm.prune", "unused_percent=%.2f", result.UnusedPercent)
	return encodeResponseJSON(true, result, "", "")
}
