//go:build !js

package main

import (
	"C"
	"encoding/json"
	"fmt"
)

// ============================================================================
// BACKUP EXPORTS
// ============================================================================

//export RcloneBackup
func RcloneBackup(sourcePath *C.char, password *C.char) *C.char {
	request := backupRequest{
		Sources:  []string{C.GoString(sourcePath)},
		Password: C.GoString(password),
	}
	return runBackup(request)
}

//export RcloneBackupAdvanced
func RcloneBackupAdvanced(inputJSON *C.char) *C.char {
	var request backupRequest
	if err := json.Unmarshal([]byte(C.GoString(inputJSON)), &request); err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("invalid backup request: %v", err), "INVALID_INPUT")
	}
	return runBackup(request)
}

//export RcloneGetBackupProgress
func RcloneGetBackupProgress() *C.char {
	return encodeResponse(true, snapshotBackupProgress(), "", "")
}
