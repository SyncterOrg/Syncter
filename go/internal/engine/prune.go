//go:build !js

package engine

import (
	"encoding/json"
	"fmt"

	"github.com/SyncterOrg/Syncter/go/internal/opcancel"
	"github.com/SyncterOrg/Syncter/go/internal/resticops"
)

type pruneRequest struct {
	repoTarget
	Password            string `json:"password"`
	UnusedPercent       string `json:"unused_percent"`
	DryRun              bool   `json:"dry_run"`
	RepackCacheableOnly bool   `json:"repack_cacheable_only"`
	RepackUncompressed  bool   `json:"repack_uncompressed"`
	MaxRepackBytes      uint64 `json:"max_repack_bytes"`
	SmallPackBytes      uint64 `json:"small_pack_bytes"`
	JobID               string `json:"job_id"`
}

func (r pruneRequest) toOps() resticops.PruneRequest {
	return resticops.PruneRequest{
		UnusedPercent:       r.UnusedPercent,
		DryRun:              r.DryRun,
		RepackCacheableOnly: r.RepackCacheableOnly,
		RepackUncompressed:  r.RepackUncompressed,
		MaxRepackBytes:      r.MaxRepackBytes,
		SmallPackBytes:      r.SmallPackBytes,
	}
}

func ResticPrune(password string, unusedPercent string) string {
	return runPrune(pruneRequest{
		Password:      password,
		UnusedPercent: unusedPercent,
	})
}

func ResticPruneAdvanced(inputJSON string) string {
	if inputJSON == "" {
		return encodeResponse(false, nil, "request JSON is required", "INVALID_INPUT")
	}
	var req pruneRequest
	if err := json.Unmarshal([]byte(inputJSON), &req); err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("invalid prune request: %v", err), "INVALID_INPUT")
	}
	return runPrune(req)
}

func runPrune(req pruneRequest) (out string) {
	ops := req.toOps()
	// Validate before opening the repository.
	if err := ops.Validate(); err != nil {
		return encodeResponse(false, nil, err.Error(), resticops.Code(err, "INVALID_OPTIONS"))
	}

	ctx, done := operationOwned(opcancel.Prune, req.JobID)
	defer func() { out = done(out) }()
	ctx = req.repoTarget.context(ctx)
	repo, err := initRepo(ctx, req.Password)
	if err != nil {
		return encodeResticError(err, fmt.Sprintf("Failed to open repository: %v", err), "REPO_OPEN_ERROR")
	}
	beginResticOperation()
	defer endResticOperation()

	result, err := resticops.Prune(ctx, repo, ops)
	if err != nil {
		return encodeResticError(err, err.Error(), resticops.Code(err, "PRUNE_EXEC_ERROR"))
	}
	return encodeResponse(true, result, "", "")
}
