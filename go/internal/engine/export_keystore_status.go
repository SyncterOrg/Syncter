//go:build !js

package engine

import (
	"encoding/json"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/keystore"
)

// RecordBackupRunStatus writes a finished backup run into the backup's settings
// entry as its last status: time, size and result. The entry must exist and this
// device must own it; otherwise nothing changes. A failed write is dropped here,
// so it never changes the run's own answer. Offline, the write waits as a
// pending change. envelope is the run's response, as the backup export returns it.
func RecordBackupRunStatus(backupID, envelope string) {
	if backupID == "" {
		return
	}
	var env struct {
		Success bool   `json:"success"`
		Code    string `json:"code"`
		Data    struct {
			Size int64 `json:"size"`
		} `json:"data"`
	}
	if err := json.Unmarshal([]byte(envelope), &env); err != nil {
		return
	}
	var result string
	switch {
	case env.Code == "BACKUP_BUSY":
		// Another backup held the repository: this one never ran.
		return
	case env.Code == "CANCELLED":
		result = "cancelled"
	case env.Code == "INCOMPLETE_SOURCE_DATA":
		result = "warnings"
	case env.Success:
		result = "ok"
	default:
		result = "failed"
	}
	_ = keyStore().RecordLastStatus(backupID, keystore.LastStatus{
		At:     time.Now().UnixMilli(),
		Size:   env.Data.Size,
		Result: result,
	})
}
