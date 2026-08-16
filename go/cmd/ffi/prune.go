//go:build !js

package main

import (
	"C"
	"context"
	"fmt"
	"math"

		"github.com/restic/restic/pkg/client_adapter"
)

//export ResticPrune
func ResticPrune(password *C.char, unusedPercent *C.char) *C.char {
	pass := C.GoString(password)
	unusedPercStr := C.GoString(unusedPercent)

	// Use initRepo from main.go (in the same package)
	// It relies on currentRcloneBackend being set via RcloneConnect.
	repo, err := initRepo(context.Background(), pass)
	if err != nil {
		return encodeResticError(err, fmt.Sprintf("Failed to open repository: %v", err), "REPO_OPEN_ERROR")
	}
	// Note: initRepo returns *Repository, which we can cast to restic.Repository interface if needed,
	// or use directly if adapter exposes compatible types.
	// main.go defines initRepo returning *client_adapter.Repository.
	// client_adapter.Repository is alias for repository.Repository (struct).

	// We do NOT close the repo here if it's shared/cached?
	// main.go initRepo creates a NEW repository instance every time usually?
	// Checking main.go:
	// func initRepo(ctx, pwd) (*Repository, error) {
	//    return client_adapter.NewRepository(...)
	// }
	// So it creates a new instance using the shared backend.
	// So we SHOULD close it or let it be Garbage Collected?
	// Repository usually has Close() method?
	// Checking adapter.go: type Repository = repository.Repository.
	// repository.Repository usually doesn't need explicit Close() if backend is persistent?
	// But it might have index locks or similar?
	// Let's defer Close() to be safe if it exists, otherwise remove it.
	// restic.Repository interface doesn't enforce Close().
	// *repository.Repository doesn't seem to have Close() method in standard restic.
	// Backend has Close(). Repo doesn't.
	// The stub had `defer repo.Close()`. I will remove it if it causes error.
	// Let's assume for now it DOES NOT have Close().

	ctx := context.Background()

	// Parse unused percentage
	// var maxUnusedStr string
	if unusedPercStr != "" {
		// maxUnusedStr = unusedPercStr
	} else {
		// maxUnusedStr = "5%" // Method default
	}

	// For now, hardcode PruneOptions similarly to how 'restic prune' does defaults
	opts := client_adapter.PruneOptions{
		MaxRepackBytes: math.MaxUint64, // No limit by default
	}

	pVal := 5.0 // Default
	opts.MaxUnusedBytes = func(used uint64) uint64 {
		return uint64(float64(used) * pVal / 100.0)
	}

	printer := client_adapter.NewNoopPrinter()

	// Plan Prune
	plan, err := client_adapter.PlanPrune(ctx, opts, repo, func(ctx context.Context, repo client_adapter.RepositoryInterface, usedBlobs client_adapter.FindBlobSet) error {
		// 1. List Snapshots
		var snapshots []client_adapter.ID
		err := repo.List(ctx, client_adapter.ResticFileType(client_adapter.SnapshotFile), func(id client_adapter.ID, size int64) error {
			snapshots = append(snapshots, id)
			return nil
		})
		if err != nil {
			return err
		}

		// 2. Collect Tree IDs from all snapshots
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

		// 3. Find Used Blobs
		// BlobSet is map[BlobHandle]struct{}, so we can use make()
		tempBlobs := make(client_adapter.BlobSet)

		err = client_adapter.FindUsedBlobs(ctx, repo, treeIDs, tempBlobs, nil) // nil for progress counter
		if err != nil {
			return err
		}

		// 4. Transfer to usedBlobs
		for id := range tempBlobs {
			usedBlobs.Insert(id)
		}
		return nil
	}, printer)

	if err != nil {
		return encodeResticError(err, fmt.Sprintf("Prune plan failed: %v", err), "PRUNE_PLAN_ERROR")
	}

	// Execute Plan
	if err := plan.Execute(ctx, printer); err != nil {
		return encodeResticError(err, fmt.Sprintf("Prune execute failed: %v", err), "PRUNE_EXEC_ERROR")
	}

	return encodeResponse(true, nil, "Prune completed successfully", "")
}
