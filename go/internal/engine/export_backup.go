//go:build !js

package engine

import (
	"context"
	"encoding/json"
	"fmt"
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
// lock. Restic saves its index every few minutes during a backup, so running
// the same backup again reuses the data already uploaded.
func RcloneCancelBackup() string {
	backupCancelMu.Lock()
	cancel := backupCancel
	backupCancelMu.Unlock()
	if cancel == nil {
		return encodeResponse(false, nil, "no backup is running", "NOT_RUNNING")
	}
	cancel()
	return encodeResponse(true, map[string]bool{"cancelled": true}, "", "")
}

func RcloneGetBackupProgress() string {
	return encodeResponse(true, snapshotBackupProgress(), "", "")
}
