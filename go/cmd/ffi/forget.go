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

const emptyExpirePolicyCode = "EMPTY_POLICY"

// validateExpirePolicy rejects policies that would cause ApplyPolicy to select
// every snapshot for removal. Unknown or absent policy JSON decodes to zero
// values, so this guard runs before the repository is opened.
func validateExpirePolicy(p client_adapter.ExpirePolicy) error {
	if p.Last == 0 &&
		p.Hourly == 0 &&
		p.Daily == 0 &&
		p.Weekly == 0 &&
		p.Monthly == 0 &&
		p.Yearly == 0 {
		return fmt.Errorf("empty retention policy: all keep counts are zero; refusing to forget snapshots")
	}
	return nil
}

//export RcloneForgetSnapshots
func RcloneForgetSnapshots(inputJSON *C.char) *C.char {
	startedAt := time.Now()
	raw := C.GoString(inputJSON)
	ctx := context.Background()

	var req struct {
		SnapshotIDs []string `json:"snapshot_ids"`
		Password    string   `json:"password"`
	}
	if err := json.Unmarshal([]byte(raw), &req); err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("invalid input: %v", err), "INVALID_INPUT")
	}
	if len(req.SnapshotIDs) == 0 {
		return encodeResponse(false, nil, "snapshot_ids is required", "INVALID_INPUT")
	}

	repo, err := initRepo(ctx, req.Password)
	if err != nil {
		return encodeResticError(err, err.Error(), "REPO_ERROR")
	}

	forgotten := make([]string, 0, len(req.SnapshotIDs))
	for _, sID := range req.SnapshotIDs {
		id, err := client_adapter.ParseID(sID)
		if err != nil {
			return encodeResponse(false, nil, fmt.Sprintf("invalid snapshot id %q: %v", sID, err), "INVALID_ID")
		}

		if err := client_adapter.RemoveSnapshot(ctx, repo, id); err != nil {
			return encodeResponse(false, nil, fmt.Sprintf("forget snapshot %s: %v", sID, err), "FORGET_ERROR")
		}

		// Invalidate snapshot cache entry
		snapshotCacheMu.Lock()
		delete(snapshotCache, snapshotCacheEntryKey(currentRepoGeneration(), sID))
		snapshotCacheMu.Unlock()

		forgotten = append(forgotten, sID)
	}

	debugElapsed(startedAt, "RcloneForgetSnapshots", "forgotten=%d", len(forgotten))
	return encodeResponse(true, map[string]interface{}{
		"forgotten": forgotten,
	}, "", "")
}

//export RcloneForgetByPolicy
func RcloneForgetByPolicy(inputJSON *C.char) *C.char {
	startedAt := time.Now()
	raw := C.GoString(inputJSON)
	ctx := context.Background()

	var req struct {
		Password string `json:"password"`
		DryRun   bool   `json:"dry_run"`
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
		} `json:"group_by"`
	}
	if err := json.Unmarshal([]byte(raw), &req); err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("invalid input: %v", err), "INVALID_INPUT")
	}

	policy := client_adapter.ExpirePolicy{
		Last:    req.Policy.Last,
		Hourly:  req.Policy.Hourly,
		Daily:   req.Policy.Daily,
		Weekly:  req.Policy.Weekly,
		Monthly: req.Policy.Monthly,
		Yearly:  req.Policy.Yearly,
	}
	// Refuse to run an empty policy: ApplyPolicy would select every snapshot
	// for removal. This also catches unknown/absent policy JSON, which
	// unmarshals to all zero values.
	if err := validateExpirePolicy(policy); err != nil {
		return encodeResponse(false, nil, err.Error(), emptyExpirePolicyCode)
	}

	repo, err := initRepo(ctx, req.Password)
	if err != nil {
		return encodeResticError(err, err.Error(), "REPO_ERROR")
	}

	// Load all snapshots
	var snapshots client_adapter.Snapshots
	err = client_adapter.ForAllSnapshots(ctx, repo, nil, func(id client_adapter.ID, sn *client_adapter.Snapshot, loadErr error) error {
		if loadErr != nil {
			return nil // skip broken snapshots
		}
		snapshots = append(snapshots, sn)
		return nil
	})
	if err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("list snapshots: %v", err), "LIST_ERROR")
	}

	// Group snapshots
	groupBy := client_adapter.SnapshotGroupByOptions{
		Host: req.GroupBy.Host,
		Path: req.GroupBy.Path,
		Tag:  req.GroupBy.Tag,
	}
	groups, _, err := client_adapter.GroupSnapshots(snapshots, groupBy)
	if err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("group snapshots: %v", err), "GROUP_ERROR")
	}

	type groupResult struct {
		GroupKey string   `json:"group_key"`
		Keep     []string `json:"keep"`
		Remove   []string `json:"remove"`
	}

	var results []groupResult
	var allRemoved []string

	for key, group := range groups {
		keep, remove, _ := client_adapter.ApplyPolicy(group, policy)

		keepIDs := make([]string, len(keep))
		for i, sn := range keep {
			keepIDs[i] = sn.ID().String()
		}
		removeIDs := make([]string, len(remove))
		for i, sn := range remove {
			removeIDs[i] = sn.ID().String()
		}

		if !req.DryRun {
			for _, sn := range remove {
				if err := client_adapter.RemoveSnapshot(ctx, repo, *sn.ID()); err != nil {
					return encodeResponse(false, nil, fmt.Sprintf("forget %s: %v", sn.ID().String(), err), "FORGET_ERROR")
				}
				// Invalidate cache
				snapshotCacheMu.Lock()
				delete(snapshotCache, snapshotCacheEntryKey(currentRepoGeneration(), sn.ID().String()))
				snapshotCacheMu.Unlock()
			}
		}

		allRemoved = append(allRemoved, removeIDs...)
		results = append(results, groupResult{
			GroupKey: key,
			Keep:     keepIDs,
			Remove:   removeIDs,
		})
	}

	debugElapsed(startedAt, "RcloneForgetByPolicy", "groups=%d removed=%d dry_run=%v", len(groups), len(allRemoved), req.DryRun)
	return encodeResponse(true, map[string]interface{}{
		"groups":  results,
		"removed": allRemoved,
		"dry_run": req.DryRun,
	}, "", "")
}
