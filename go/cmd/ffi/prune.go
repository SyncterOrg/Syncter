//go:build !js

package main

import (
	"C"
	"context"
	"encoding/json"
	"fmt"
	"math"
	"strconv"
	"strings"

	"github.com/restic/restic/pkg/client_adapter"
)

const defaultPruneUnusedPercent = 5.0

type pruneRequest struct {
	Password            string `json:"password"`
	UnusedPercent       string `json:"unused_percent"`
	DryRun              bool   `json:"dry_run"`
	RepackCacheableOnly bool   `json:"repack_cacheable_only"`
	RepackUncompressed  bool   `json:"repack_uncompressed"`
	MaxRepackBytes      uint64 `json:"max_repack_bytes"`
	SmallPackBytes      uint64 `json:"small_pack_bytes"`
}

// parsePrunePercent accepts a bare number or a percentage string (for example
// "5" or "5%"). An empty value falls back to the historical 5% default.
func parsePrunePercent(raw string) (float64, error) {
	value := strings.TrimSpace(raw)
	if value == "" {
		return defaultPruneUnusedPercent, nil
	}
	value = strings.TrimSpace(strings.TrimSuffix(value, "%"))
	percent, err := strconv.ParseFloat(value, 64)
	if err != nil ||
		math.IsNaN(percent) ||
		math.IsInf(percent, 0) ||
		percent < 0 ||
		percent > 100 {
		return 0, fmt.Errorf("invalid unused percent %q: expected a number between 0 and 100", raw)
	}
	return percent, nil
}

func validatePruneRequest(req pruneRequest) error {
	if _, err := parsePrunePercent(req.UnusedPercent); err != nil {
		return err
	}
	if req.RepackCacheableOnly && req.RepackUncompressed {
		return fmt.Errorf("repack_cacheable_only and repack_uncompressed are mutually exclusive")
	}
	return nil
}

//export ResticPrune
func ResticPrune(password *C.char, unusedPercent *C.char) *C.char {
	return runPrune(pruneRequest{
		Password:      C.GoString(password),
		UnusedPercent: C.GoString(unusedPercent),
	})
}

//export ResticPruneAdvanced
func ResticPruneAdvanced(inputJSON *C.char) *C.char {
	if inputJSON == nil {
		return encodeResponse(false, nil, "request JSON is required", "INVALID_INPUT")
	}
	var req pruneRequest
	if err := json.Unmarshal([]byte(C.GoString(inputJSON)), &req); err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("invalid prune request: %v", err), "INVALID_INPUT")
	}
	return runPrune(req)
}

func runPrune(req pruneRequest) *C.char {
	if err := validatePruneRequest(req); err != nil {
		code := "INVALID_PERCENT"
		if strings.Contains(err.Error(), "mutually exclusive") {
			code = "INVALID_OPTIONS"
		}
		return encodeResponse(false, nil, err.Error(), code)
	}
	pVal, _ := parsePrunePercent(req.UnusedPercent)

	ctx := context.Background()
	repo, err := initRepo(ctx, req.Password)
	if err != nil {
		return encodeResticError(err, fmt.Sprintf("Failed to open repository: %v", err), "REPO_OPEN_ERROR")
	}

	maxRepack := req.MaxRepackBytes
	if maxRepack == 0 {
		maxRepack = math.MaxUint64
	}
	opts := client_adapter.PruneOptions{
		DryRun:              req.DryRun,
		MaxRepackBytes:      maxRepack,
		SmallPackBytes:      req.SmallPackBytes,
		RepackCacheableOnly: req.RepackCacheableOnly,
		RepackUncompressed:  req.RepackUncompressed,
		MaxUnusedBytes: func(used uint64) uint64 {
			return uint64(float64(used) * pVal / 100.0)
		},
	}

	printer := client_adapter.NewNoopPrinter()
	plan, err := client_adapter.PlanPrune(ctx, opts, repo, func(ctx context.Context, repo client_adapter.RepositoryInterface, usedBlobs client_adapter.FindBlobSet) error {
		var snapshots []client_adapter.ID
		if err := repo.List(ctx, client_adapter.ResticFileType(client_adapter.SnapshotFile), func(id client_adapter.ID, size int64) error {
			snapshots = append(snapshots, id)
			return nil
		}); err != nil {
			return err
		}

		var treeIDs []client_adapter.ID
		for _, snapID := range snapshots {
			sn, err := client_adapter.LoadSnapshot(ctx, repo, snapID)
			if err != nil {
				return err
			}
			if sn.Tree != nil {
				treeIDs = append(treeIDs, *sn.Tree)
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
		return encodeResticError(err, fmt.Sprintf("Prune plan failed: %v", err), "PRUNE_PLAN_ERROR")
	}

	if err := plan.Execute(ctx, printer); err != nil {
		return encodeResticError(err, fmt.Sprintf("Prune execute failed: %v", err), "PRUNE_EXEC_ERROR")
	}

	return encodeResponse(true, map[string]interface{}{
		"dry_run":               req.DryRun,
		"unused_percent":        pVal,
		"repack_cacheable_only": req.RepackCacheableOnly,
		"repack_uncompressed":   req.RepackUncompressed,
		"small_pack_bytes":      req.SmallPackBytes,
	}, "", "")
}
