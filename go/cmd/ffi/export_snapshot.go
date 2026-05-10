//go:build !js

package main

import (
	"C"
	"context"
	"encoding/json"
	"fmt"
	"os"
	"time"

	"github.com/restic/restic/pkg/client_adapter"
)

// ============================================================================
// SNAPSHOT EXPORTS
// ============================================================================

//export RcloneListSnapshots
func RcloneListSnapshots() *C.char {
	startedAt := time.Now()
	fmt.Fprintf(os.Stderr, "[DEBUG RcloneListSnapshots] has_backend=%v\n", currentRcloneBackend != nil)
	if currentRcloneBackend == nil {
		fmt.Fprintf(os.Stderr, "[DEBUG RcloneListSnapshots] ERROR: no backend connected\n")
		return encodeResponse(false, nil,
			"no backend connected", "NOT_CONNECTED")
	}

	ctx := context.Background()
	snapshots, err := currentRcloneBackend.ListSnapshots(ctx)
	if err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG RcloneListSnapshots] ListSnapshots ERROR: %v\n", err)
		return encodeResticError(err,
			fmt.Sprintf("failed to list snapshots: %v", err), "LIST_ERROR")
	}
	fmt.Fprintf(os.Stderr, "[DEBUG RcloneListSnapshots] OK: count=%d\n", len(snapshots))
	debugElapsed(startedAt, "RcloneListSnapshots", "count=%d", len(snapshots))

	return encodeResponse(true, snapshots, "", "")
}

//export RclonePrepareRepository
func RclonePrepareRepository(password *C.char) *C.char {
	startedAt := time.Now()
	pwd := C.GoString(password)
	ctx := context.Background()

	if _, err := initRepo(ctx, pwd); err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG RclonePrepareRepository] initRepo ERROR: %v\n", err)
		return encodeResticError(err, fmt.Sprintf("failed to open repo: %v", err), "REPO_ERROR")
	}

	debugElapsed(startedAt, "RclonePrepareRepository", "")
	return encodeResponse(true, map[string]bool{"prepared": true}, "", "")
}

//export RcloneGetSnapshot
func RcloneGetSnapshot(snapshotID *C.char, password *C.char) *C.char {
	startedAt := time.Now()
	id := C.GoString(snapshotID)
	pwd := C.GoString(password)
	fmt.Fprintf(os.Stderr, "[DEBUG RcloneGetSnapshot] id=%q has_backend=%v\n", id, currentRcloneBackend != nil)
	if currentRcloneBackend == nil {
		fmt.Fprintf(os.Stderr, "[DEBUG RcloneGetSnapshot] ERROR: no backend connected\n")
		return encodeResponse(false, nil,
			"no backend connected", "NOT_CONNECTED")
	}

	ctx := context.Background()
	initRepoStartedAt := time.Now()
	repo, err := initRepo(ctx, pwd)
	if err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG RcloneGetSnapshot] initRepo ERROR: %v\n", err)
		return encodeResticError(err,
			fmt.Sprintf("failed to open repo: %v", err), "REPO_ERROR")
	}
	debugElapsed(initRepoStartedAt, "RcloneGetSnapshot.initRepo", "snapshot=%q", id)

	parsedID, err := client_adapter.ParseID(id)
	if err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG RcloneGetSnapshot] ParseID ERROR: %v\n", err)
		return encodeResponse(false, nil,
			fmt.Sprintf("invalid snapshot ID: %v", err), "INVALID_ID")
	}

	sn, err := getOrLoadSnapshot(ctx, repo, id, parsedID)
	if err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG RcloneGetSnapshot] LoadSnapshot ERROR: %v\n", err)
		return encodeResponse(false, nil,
			fmt.Sprintf("failed to load snapshot: %v", err), "LOAD_ERROR")
	}
	fmt.Fprintf(os.Stderr, "[DEBUG RcloneGetSnapshot] OK: id=%q time=%v\n", id, sn.Time)
	debugElapsed(startedAt, "RcloneGetSnapshot", "snapshot=%q", id)

	return encodeResponse(true, snapshotSummaryData(id, sn), "", "")
}

//export RcloneGetSnapshotSummariesBatch
func RcloneGetSnapshotSummariesBatch(inputJSON *C.char) *C.char {
	startedAt := time.Now()
	var request struct {
		SnapshotIDs []string `json:"snapshotIDs"`
		Password    string   `json:"password"`
	}
	if err := json.Unmarshal([]byte(C.GoString(inputJSON)), &request); err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("invalid snapshot batch request: %v", err), "INVALID_INPUT")
	}

	ctx := context.Background()
	repo, err := initRepo(ctx, request.Password)
	if err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG RcloneGetSnapshotSummariesBatch] initRepo ERROR: %v\n", err)
		return encodeResticError(err, fmt.Sprintf("failed to open repo: %v", err), "REPO_ERROR")
	}

	summaries, err := loadSnapshotSummaries(ctx, repo, request.SnapshotIDs)
	if err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG RcloneGetSnapshotSummariesBatch] load ERROR: %v\n", err)
		return encodeResponse(false, nil, fmt.Sprintf("failed to load snapshots: %v", err), "LOAD_ERROR")
	}

	debugElapsed(
		startedAt,
		"RcloneGetSnapshotSummariesBatch",
		"requested=%d returned=%d",
		len(request.SnapshotIDs),
		len(summaries),
	)
	return encodeResponse(true, summaries, "", "")
}
