//go:build !js

package engine

import (
	"context"
	"encoding/json"
	"fmt"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/debuglog"
	"github.com/SyncterOrg/Syncter/go/internal/resticops"
	"github.com/restic/restic/pkg/client_adapter"
)

// ============================================================================
// SNAPSHOT EXPORTS
// ============================================================================

func RcloneListSnapshots() string {
	startedAt := time.Now()
	connected := connectedBackend()
	debuglog.Printf("[DEBUG RcloneListSnapshots] has_backend=%v", connected != nil)
	if connected == nil {
		debuglog.Printf("[DEBUG RcloneListSnapshots] ERROR: no backend connected")
		return encodeResponse(false, nil,
			"no backend connected", "NOT_CONNECTED")
	}

	ctx := context.Background()
	snapshots, err := connected.ListSnapshots(ctx)
	if err != nil {
		debuglog.Printf("[DEBUG RcloneListSnapshots] ListSnapshots ERROR: %v", err)
		return encodeResticError(err,
			fmt.Sprintf("failed to list snapshots: %v", err), "LIST_ERROR")
	}
	debuglog.Printf("[DEBUG RcloneListSnapshots] OK: count=%d", len(snapshots))
	debugElapsed(startedAt, "RcloneListSnapshots", "count=%d", len(snapshots))

	return encodeResponse(true, snapshots, "", "")
}

func RclonePrepareRepository(password string) string {
	return rclonePrepareRepository(context.Background(), password)
}

// rclonePrepareRepository is RclonePrepareRepository on the repository ctx names.
func rclonePrepareRepository(ctx context.Context, password string) string {
	startedAt := time.Now()
	pwd := password

	if _, err := initRepo(ctx, pwd); err != nil {
		debuglog.Printf("[DEBUG RclonePrepareRepository] initRepo ERROR: %v", err)
		return encodeResticError(err, fmt.Sprintf("failed to open repo: %v", err), "REPO_ERROR")
	}

	debugElapsed(startedAt, "RclonePrepareRepository", "")
	return encodeResponse(true, map[string]bool{"prepared": true}, "", "")
}

func RcloneGetSnapshot(snapshotID string, password string) string {
	connected := connectedBackend() != nil
	debuglog.Printf("[DEBUG RcloneGetSnapshot] id=%q has_backend=%v", snapshotID, connected)
	if !connected {
		debuglog.Printf("[DEBUG RcloneGetSnapshot] ERROR: no backend connected")
		return encodeResponse(false, nil,
			"no backend connected", "NOT_CONNECTED")
	}
	return rcloneGetSnapshot(context.Background(), snapshotID, password)
}

// rcloneGetSnapshot is RcloneGetSnapshot on the repository ctx names (see repoTarget).
// A named repository needs no current connection, so the check stays in RcloneGetSnapshot.
func rcloneGetSnapshot(ctx context.Context, snapshotID string, password string) string {
	startedAt := time.Now()
	id := snapshotID
	pwd := password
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

	return encodeResponse(true, resticops.SnapshotSummary(id, sn), "", "")
}

func RcloneGetSnapshotSummariesBatch(inputJSON string) string {
	startedAt := time.Now()
	var request struct {
		repoTarget
		SnapshotIDs []string `json:"snapshotIDs"`
		Password    string   `json:"password"`
	}
	if err := json.Unmarshal([]byte(inputJSON), &request); err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("invalid snapshot batch request: %v", err), "INVALID_INPUT")
	}

	ctx := context.Background()
	ctx = request.repoTarget.context(ctx)
	repo, err := initRepo(ctx, request.Password)
	if err != nil {
		debuglog.Printf("[DEBUG RcloneGetSnapshotSummariesBatch] initRepo ERROR: %v", err)
		return encodeResticError(err, fmt.Sprintf("failed to open repo: %v", err), "REPO_ERROR")
	}

	summaries, unreadable, err := resticops.SnapshotSummaries(ctx, repo, request.SnapshotIDs)
	if err != nil {
		debuglog.Printf("[DEBUG RcloneGetSnapshotSummariesBatch] load ERROR: %v", err)
		return encodeResticError(err, fmt.Sprintf("failed to load snapshots: %v", err), "LOAD_ERROR")
	}

	debugElapsed(
		startedAt,
		"RcloneGetSnapshotSummariesBatch",
		"requested=%d returned=%d unreadable=%d",
		len(request.SnapshotIDs),
		len(summaries),
		unreadable,
	)
	// The data is a list, so the number of missing versions goes beside it.
	raw, _ := json.Marshal(map[string]interface{}{
		"success": true, "exit_code": client_adapter.ResticExitSuccess, "data": summaries, "unreadable_count": unreadable,
	})
	return string(raw)
}
