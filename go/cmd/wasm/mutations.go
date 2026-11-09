//go:build js && wasm

package main

import (
	"context"
	"encoding/json"
	"fmt"
	"math"
	"strings"
	"time"

	"github.com/restic/restic/pkg/client_adapter"
)

func diffSnapshotsFromJSON(payload string) string {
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

func forgetSnapshotsFromJSON(payload string) string {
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
	repo, err := initRepo(ctx, req.Password)
	if err != nil {
		return encodeResticErrorJSON(err, err.Error(), "REPO_ERROR")
	}

	forgotten := make([]string, 0, len(req.SnapshotIDs))
	for _, snapshotID := range req.SnapshotIDs {
		parsedID, err := client_adapter.ParseID(snapshotID)
		if err != nil {
			return encodeResponseJSON(false, nil, fmt.Sprintf("invalid snapshot id %q: %v", snapshotID, err), "INVALID_ID")
		}
		if err := client_adapter.RemoveSnapshot(ctx, repo, parsedID); err != nil {
			return encodeResponseJSON(false, nil, fmt.Sprintf("forget snapshot %s: %v", snapshotID, err), "FORGET_ERROR")
		}
		forgotten = append(forgotten, snapshotID)
	}

	invalidateConnectedRepositoryState()
	debugElapsed(startedAt, "wasm.forgetSnapshots", "forgotten=%d", len(forgotten))
	return encodeResponseJSON(true, map[string]interface{}{"forgotten": forgotten}, "", "")
}

func forgetByPolicyFromJSON(payload string) string {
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
	// Unknown or absent policy JSON decodes to zero values. ApplyPolicy would
	// then select every snapshot for removal, so refuse before opening the repo.
	if policy.Last == 0 && policy.Hourly == 0 && policy.Daily == 0 &&
		policy.Weekly == 0 && policy.Monthly == 0 && policy.Yearly == 0 {
		return encodeResponseJSON(false, nil, "empty retention policy: all keep counts are zero; refusing to forget snapshots", "EMPTY_POLICY")
	}

	ctx := context.Background()
	repo, err := initRepo(ctx, req.Password)
	if err != nil {
		return encodeResticErrorJSON(err, err.Error(), "REPO_ERROR")
	}

	var snapshots client_adapter.Snapshots
	err = client_adapter.ForAllSnapshots(ctx, repo, nil, func(_ client_adapter.ID, snapshot *client_adapter.Snapshot, loadErr error) error {
		if loadErr != nil {
			return nil
		}
		snapshots = append(snapshots, snapshot)
		return nil
	})
	if err != nil {
		return encodeResponseJSON(false, nil, fmt.Sprintf("list snapshots: %v", err), "LIST_ERROR")
	}

	groups, _, err := client_adapter.GroupSnapshots(snapshots, client_adapter.SnapshotGroupByOptions{
		Host: req.GroupBy.Host,
		Path: req.GroupBy.Path,
		Tag:  req.GroupBy.Tag,
	})
	if err != nil {
		return encodeResponseJSON(false, nil, fmt.Sprintf("group snapshots: %v", err), "GROUP_ERROR")
	}

	type groupResult struct {
		GroupKey string   `json:"group_key"`
		Keep     []string `json:"keep"`
		Remove   []string `json:"remove"`
	}

	results := make([]groupResult, 0, len(groups))
	allRemoved := make([]string, 0)
	for key, group := range groups {
		keep, remove, _ := client_adapter.ApplyPolicy(group, policy)
		keepIDs := make([]string, len(keep))
		for index, snapshot := range keep {
			keepIDs[index] = snapshot.ID().String()
		}
		removeIDs := make([]string, len(remove))
		for index, snapshot := range remove {
			removeIDs[index] = snapshot.ID().String()
		}

		if !req.DryRun {
			for _, snapshot := range remove {
				if err := client_adapter.RemoveSnapshot(ctx, repo, *snapshot.ID()); err != nil {
					return encodeResponseJSON(false, nil, fmt.Sprintf("forget %s: %v", snapshot.ID().String(), err), "FORGET_ERROR")
				}
			}
		}

		allRemoved = append(allRemoved, removeIDs...)
		results = append(results, groupResult{GroupKey: key, Keep: keepIDs, Remove: removeIDs})
	}

	if !req.DryRun {
		invalidateConnectedRepositoryState()
	}
	debugElapsed(startedAt, "wasm.forgetByPolicy", "groups=%d removed=%d dry_run=%v", len(groups), len(allRemoved), req.DryRun)
	return encodeResponseJSON(true, map[string]interface{}{
		"groups":  results,
		"removed": allRemoved,
		"dry_run": req.DryRun,
	}, "", "")
}

func rewriteSnapshotFromJSON(payload string) string {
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
	repo, err := initRepo(ctx, req.Password)
	if err != nil {
		return encodeResticErrorJSON(err, err.Error(), "REPO_ERROR")
	}

	parsedID, err := client_adapter.ParseID(req.SnapshotID)
	if err != nil {
		return encodeResponseJSON(false, nil, fmt.Sprintf("invalid snapshotId: %v", err), "INVALID_ID")
	}
	snapshot, err := getOrLoadSnapshot(ctx, repo, req.SnapshotID, parsedID)
	if err != nil {
		return encodeResponseJSON(false, nil, fmt.Sprintf("load snapshot: %v", err), "LOAD_ERROR")
	}

	newID, size, err := client_adapter.RewriteSnapshot(ctx, repo, snapshot, req.ExcludePaths)
	if err != nil {
		return encodeResponseJSON(false, nil, fmt.Sprintf("rewrite failed: %v", err), "REWRITE_ERROR")
	}

	invalidateConnectedRepositoryState()
	debugElapsed(startedAt, "wasm.rewriteSnapshot", "old=%s new=%s excluded=%d fileCount=%d fileSize=%d", req.SnapshotID[:8], newID.String()[:8], len(req.ExcludePaths), size.FileCount, size.FileSize)
	return encodeResponseJSON(true, map[string]interface{}{
		"new_snapshot_id": newID.String(),
		"excluded_paths":  req.ExcludePaths,
		"snapshot_size": map[string]interface{}{
			"file_count": size.FileCount,
			"file_size":  size.FileSize,
		},
	}, "", "")
}

func pruneFromJSON(payload string) string {
	startedAt := time.Now()
	var req struct {
		Password      string `json:"password"`
		UnusedPercent string `json:"unusedPercent"`
	}
	if err := json.Unmarshal([]byte(payload), &req); err != nil {
		return encodeResponseJSON(false, nil, fmt.Sprintf("invalid prune request: %v", err), "INVALID_INPUT")
	}

	ctx := context.Background()
	repo, err := initRepo(ctx, req.Password)
	if err != nil {
		return encodeResticErrorJSON(err, fmt.Sprintf("Failed to open repository: %v", err), "REPO_OPEN_ERROR")
	}

	unusedPercent := 5.0
	if trimmed := strings.TrimSpace(strings.TrimSuffix(req.UnusedPercent, "%")); trimmed != "" {
		if _, err := fmt.Sscanf(trimmed, "%f", &unusedPercent); err != nil {
			return encodeResponseJSON(false, nil, fmt.Sprintf("invalid prune percentage: %v", err), "INVALID_INPUT")
		}
	}

	opts := client_adapter.PruneOptions{MaxRepackBytes: math.MaxUint64}
	opts.MaxUnusedBytes = func(used uint64) uint64 {
		return uint64(float64(used) * unusedPercent / 100.0)
	}
	printer := client_adapter.NewNoopPrinter()

	plan, err := client_adapter.PlanPrune(ctx, opts, repo, func(ctx context.Context, repo client_adapter.RepositoryInterface, usedBlobs client_adapter.FindBlobSet) error {
		var snapshots []client_adapter.ID
		err := repo.List(ctx, client_adapter.ResticFileType(client_adapter.SnapshotFile), func(id client_adapter.ID, _ int64) error {
			snapshots = append(snapshots, id)
			return nil
		})
		if err != nil {
			return err
		}

		var treeIDs []client_adapter.ID
		for _, snapshotID := range snapshots {
			snapshot, err := client_adapter.LoadSnapshot(ctx, repo, snapshotID)
			if err != nil {
				return err
			}
			if snapshot.Tree != nil {
				treeIDs = append(treeIDs, *snapshot.Tree)
			}
		}

		tempBlobs := make(client_adapter.BlobSet)
		if err := client_adapter.FindUsedBlobs(ctx, repo, treeIDs, tempBlobs, nil); err != nil {
			return err
		}
		for id := range tempBlobs {
			usedBlobs.Insert(id)
		}
		return nil
	}, printer)
	if err != nil {
		return encodeResticErrorJSON(err, fmt.Sprintf("Prune plan failed: %v", err), "PRUNE_PLAN_ERROR")
	}

	if err := plan.Execute(ctx, printer); err != nil {
		return encodeResticErrorJSON(err, fmt.Sprintf("Prune execute failed: %v", err), "PRUNE_EXEC_ERROR")
	}

	invalidateConnectedRepositoryState()
	debugElapsed(startedAt, "wasm.prune", "unused_percent=%.2f", unusedPercent)
	return encodeResponseJSON(true, nil, "Prune completed successfully", "")
}
