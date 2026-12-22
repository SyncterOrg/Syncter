//go:build !js

package engine

import (
	"context"
	"encoding/json"
	"fmt"

	"github.com/SyncterOrg/Syncter/go/internal/opcancel"
)

// ============================================================================
// BACKUP EXPORTS
// ============================================================================

func RcloneBackup(sourcePath string, password string) string {
	request := backupRequest{
		Sources:  []string{sourcePath},
		Password: password,
	}
	return runBackup(context.Background(), request)
}

func RcloneBackupAdvanced(inputJSON string) string {
	return RcloneBackupAdvancedContext(context.Background(), inputJSON)
}

// RcloneBackupAdvancedContext is RcloneBackupAdvanced for Go callers: ending
// ctx cancels the backup, with no window where a cancel can be missed.
func RcloneBackupAdvancedContext(ctx context.Context, inputJSON string) string {
	var request backupRequest
	if err := json.Unmarshal([]byte(inputJSON), &request); err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("invalid backup request: %v", err), "INVALID_INPUT")
	}
	return runBackup(ctx, request)
}

// RcloneCancelBackup stops the running backup and releases its repository
// lock. The data already uploaded is written and indexed first, so running
// the same backup again reuses it.
func RcloneCancelBackup() string {
	if opcancel.Cancel(opcancel.Backup) == 0 {
		return encodeResponse(false, nil, "no backup is running", "NOT_RUNNING")
	}
	return encodeResponse(true, map[string]bool{"cancelled": true}, "", "")
}

func RcloneGetBackupProgress() string {
	return encodeResponse(true, snapshotBackupProgress(), "", "")
}

// CancelBackupJob stops only the running backup registered under jobID. It
// leaves any other backup operation untouched.
func CancelBackupJob(jobID string) string {
	if jobID == "" {
		return encodeResponse(false, nil, "job_id is required", "INVALID_INPUT")
	}
	if opcancel.CancelOwner(opcancel.Backup, jobID) == 0 {
		return encodeResponse(false, nil, "no backup is running for this job", "NOT_RUNNING")
	}
	return encodeResponse(true, map[string]bool{"cancelled": true}, "", "")
}
