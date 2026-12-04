//go:build !js

package main

import (
	"C"
	"context"
	"encoding/json"
	"fmt"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/debuglog"
	"github.com/restic/restic/pkg/client_adapter"
)

// ============================================================================
// SNAPSHOT EXPORTS
// ============================================================================

//export RcloneListSnapshots
func RcloneListSnapshots() *C.char {
	startedAt := time.Now()
	debuglog.Printf("[DEBUG RcloneListSnapshots] has_backend=%v", currentRcloneBackend != nil)
	if currentRcloneBackend == nil {
		debuglog.Printf("[DEBUG RcloneListSnapshots] ERROR: no backend connected")
		return encodeResponse(false, nil,
			"no backend connected", "NOT_CONNECTED")
	}

	ctx := context.Background()
	snapshots, err := currentRcloneBackend.ListSnapshots(ctx)
	if err != nil {
		debuglog.Printf("[DEBUG RcloneListSnapshots] ListSnapshots ERROR: %v", err)
		return encodeResticError(err,
			fmt.Sprintf("failed to list snapshots: %v", err), "LIST_ERROR")
	}
	debuglog.Printf("[DEBUG RcloneListSnapshots] OK: count=%d", len(snapshots))
	debugElapsed(startedAt, "RcloneListSnapshots", "count=%d", len(snapshots))

	return encodeResponse(true, snapshots, "", "")
}

//export RclonePrepareRepository
func RclonePrepareRepository(password *C.char) *C.char {
	startedAt := time.Now()
	pwd := C.GoString(password)
	ctx := context.Background()

	if _, err := initRepo(ctx, pwd); err != nil {
		debuglog.Printf("[DEBUG RclonePrepareRepository] initRepo ERROR: %v", err)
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
	debuglog.Printf("[DEBUG RcloneGetSnapshot] id=%q has_backend=%v", id, currentRcloneBackend != nil)
	if currentRcloneBackend == nil {
		debuglog.Printf("[DEBUG RcloneGetSnapshot] ERROR: no backend connected")
		return encodeResponse(false, nil,
			"no backend connected", "NOT_CONNECTED")
	}

	ctx := context.Background()
	initRepoStartedAt := time.Now()
	repo, err := initRepo(ctx, pwd)
	if err != nil {
		debuglog.Printf("[DEBUG RcloneGetSnapshot] initRepo ERROR: %v", err)
		return encodeResticError(err,
			fmt.Sprintf("failed to open repo: %v", err), "REPO_ERROR")
	}
	debugElapsed(initRepoStartedAt, "RcloneGetSnapshot.initRepo", "snapshot=%q", id)

	parsedID, err := client_adapter.ParseID(id)
	if err != nil {
		debuglog.Printf("[DEBUG RcloneGetSnapshot] ParseID ERROR: %v", err)
		return encodeResponse(false, nil,
			fmt.Sprintf("invalid snapshot ID: %v", err), "INVALID_ID")
	}

	sn, err := getOrLoadSnapshot(ctx, repo, id, parsedID)
	if err != nil {
		debuglog.Printf("[DEBUG RcloneGetSnapshot] LoadSnapshot ERROR: %v", err)
		return encodeResponse(false, nil,
			fmt.Sprintf("failed to load snapshot: %v", err), "LOAD_ERROR")
	}
	debuglog.Printf("[DEBUG RcloneGetSnapshot] OK: id=%q time=%v", id, sn.Time)
	debugElapsed(startedAt, "RcloneGetSnapshot", "snapshot=%q", id)

	return encodeResponse(true, snapshotSummaryData(id, sn), "", "")
}

//export RcloneGetSnapshotSummariesBatch
func RcloneGetSnapshotSummariesBatch(inputJSON *C.char) *C.char {
	startedAt := time.Now()
	var request struct {
		repoTarget
		SnapshotIDs []string `json:"snapshotIDs"`
		Password    string   `json:"password"`
	}
	if err := json.Unmarshal([]byte(C.GoString(inputJSON)), &request); err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("invalid snapshot batch request: %v", err), "INVALID_INPUT")
	}

	ctx := context.Background()
	ctx = request.repoTarget.context(ctx)
	repo, err := initRepo(ctx, request.Password)
	if err != nil {
		debuglog.Printf("[DEBUG RcloneGetSnapshotSummariesBatch] initRepo ERROR: %v", err)
		return encodeResticError(err, fmt.Sprintf("failed to open repo: %v", err), "REPO_ERROR")
	}

	summaries, err := loadSnapshotSummaries(ctx, repo, request.SnapshotIDs)
	if err != nil {
		debuglog.Printf("[DEBUG RcloneGetSnapshotSummariesBatch] load ERROR: %v", err)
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
