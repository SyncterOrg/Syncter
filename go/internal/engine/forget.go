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

func forgetSnapshotCacheEntries(ids []string) {
	generation := currentRepoGeneration()
	snapshotCacheMu.Lock()
	for _, id := range ids {
		delete(snapshotCache, snapshotCacheEntryKey(generation, id))
	}
	snapshotCacheMu.Unlock()
}

func RcloneForgetSnapshots(inputJSON string) (out string) {
	startedAt := time.Now()
	var req struct {
		repoTarget
		SnapshotIDs []string `json:"snapshot_ids"`
		Password    string   `json:"password"`
		JobID       string   `json:"job_id"`
	}
	if err := json.Unmarshal([]byte(inputJSON), &req); err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("invalid input: %v", err), "INVALID_INPUT")
	}
	if len(req.SnapshotIDs) == 0 {
		return encodeResponse(false, nil, "snapshot_ids is required", "INVALID_INPUT")
	}

	ctx, done := operationOwned(opcancel.Forget, req.JobID)
	defer func() { out = done(out) }()
	ctx = req.repoTarget.context(ctx)
	repo, err := initRepo(ctx, req.Password)
	if err != nil {
		return encodeResticError(err, err.Error(), "REPO_ERROR")
	}
	beginResticOperation()
	defer endResticOperation()

	forgotten, err := resticops.ForgetSnapshots(ctx, repo, req.SnapshotIDs)
	forgetSnapshotCacheEntries(forgotten)
	if err != nil {
		// With what was removed before it stopped.
		code, exitCode := resticErrorMetadata(err, resticops.Code(err, "FORGET_ERROR"))
		return encodeResponseWithExitCode(false, map[string]interface{}{"forgotten": forgotten}, err.Error(), code, exitCode)
	}
	debugElapsed(startedAt, "RcloneForgetSnapshots", "forgotten=%d", len(forgotten))
	return encodeResponse(true, map[string]interface{}{"forgotten": forgotten}, "", "")
}

func RcloneForgetByPolicy(inputJSON string) (out string) {
	startedAt := time.Now()
	var req struct {
		repoTarget
		Password string `json:"password"`
		DryRun   bool   `json:"dry_run"`
		JobID    string `json:"job_id"`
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
		// Filter limits the rule to versions of one host with these paths, or to
		// the versions with these IDs.
		Filter *resticops.ForgetFilter `json:"filter"`
	}
	if err := json.Unmarshal([]byte(inputJSON), &req); err != nil {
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
	// Refuse an empty policy before opening the repository.
	if err := resticops.ValidateExpirePolicy(policy); err != nil {
		return encodeResponse(false, nil, err.Error(), resticops.Code(err, "EMPTY_POLICY"))
	}

	ctx, done := operationOwned(opcancel.Forget, req.JobID)
	defer func() { out = done(out) }()
	ctx = req.repoTarget.context(ctx)
	repo, err := initRepo(ctx, req.Password)
	if err != nil {
		return encodeResticError(err, err.Error(), "REPO_ERROR")
	}
	beginResticOperation()
	defer endResticOperation()

	result, err := resticops.ForgetByPolicyFor(ctx, repo, policy, client_adapter.SnapshotGroupByOptions{
		Host: req.GroupBy.Host,
		Path: req.GroupBy.Path,
		Tag:  req.GroupBy.Tag,
	}, req.Filter, req.DryRun)
	if !req.DryRun {
		forgetSnapshotCacheEntries(result.Removed)
	}
	if err != nil {
		// With what was removed before it stopped.
		code, exitCode := resticErrorMetadata(err, resticops.Code(err, "FORGET_ERROR"))
		return encodeResponseWithExitCode(false, result, err.Error(), code, exitCode)
	}
	debugElapsed(startedAt, "RcloneForgetByPolicy", "groups=%d removed=%d dry_run=%v", len(result.Groups), len(result.Removed), req.DryRun)
	return encodeResponse(true, result, "", "")
}
