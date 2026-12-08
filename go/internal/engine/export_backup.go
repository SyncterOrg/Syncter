//go:build !js

package engine

import (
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
	return runBackup(request)
}

func RcloneBackupAdvanced(inputJSON string) string {
	var request backupRequest
	if err := json.Unmarshal([]byte(inputJSON), &request); err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("invalid backup request: %v", err), "INVALID_INPUT")
	}
	return runBackup(request)
}

func RcloneGetBackupProgress() string {
	return encodeResponse(true, snapshotBackupProgress(), "", "")
}
