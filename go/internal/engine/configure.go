//go:build !js

package engine

import (
	"encoding/json"
	"fmt"
	"os"
	"strings"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/crash"
	"github.com/SyncterOrg/Syncter/go/internal/debuglog"
	"github.com/SyncterOrg/Syncter/go/internal/resticops"
)

// SyncterConfigure applies process-wide settings. Call it once at startup,
// before connecting a repository:
//
//	{"data_dir": "/…/org.syncter.app", "phone_copy_dir": "/…/phone_copy", "cache_dir": "/…/caches/restic", "temp_dir": "/…/tmp", "device_name": "Pixel 8", "debug_logging": false}
//
// data_dir is the app's own data folder: the vault, the database and the state
// of folder syncs are there. Without it the engine takes the desktop default,
// which an app on a phone may not write. phone_copy_dir is the folder the
// phone's own backup includes (see phone_copy.go); a computer has none.
// cache_dir enables restic's local cache
// for remote repositories (index, snapshots and tree packs are then not
// downloaded on every open); an empty string disables it. Temporary files go
// into a folder of our own below temp_dir. device_name is what a phone calls
// itself; it goes into the host name of its versions (see deviceHostname).
// Omitted fields are left unchanged. It also removes files opened from backups
// more than a day ago, and temporary files that a crash left.
func SyncterConfigure(inputJSON string) string {
	var req struct {
		DataDir      string  `json:"data_dir"`
		PhoneCopyDir string  `json:"phone_copy_dir"`
		CacheDir     *string `json:"cache_dir"`
		TempDir      *string `json:"temp_dir"`
		DeviceName   *string `json:"device_name"`
		DebugLogging *bool   `json:"debug_logging"`
	}
	if inputJSON == "" {
		return encodeResponse(false, nil, "request JSON is required", "INVALID_INPUT")
	}
	if err := json.Unmarshal([]byte(inputJSON), &req); err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("invalid configuration: %v", err), "INVALID_INPUT")
	}
	if req.DebugLogging != nil {
		debuglog.Enable(*req.DebugLogging)
	}
	if req.DataDir != "" {
		if err := os.Setenv("SYNCTER_DATA_DIR", req.DataDir); err != nil {
			return encodeResponse(false, nil, fmt.Sprintf("set data directory: %v", err), "INVALID_INPUT")
		}
	}
	if req.PhoneCopyDir != "" {
		phoneCopyMu.Lock()
		phoneCopyDir = req.PhoneCopyDir
		phoneCopyMu.Unlock()
		if err := restorePhoneCopy(); err != nil {
			debuglog.Printf("phone copy not used: %v", err) // the phone starts as a new one
		}
	}
	if req.CacheDir != nil {
		dir := strings.TrimSpace(*req.CacheDir)
		if dir != "" {
			if err := os.MkdirAll(dir, 0o700); err != nil {
				return encodeResponse(false, nil, fmt.Sprintf("create cache directory: %v", err), "INVALID_INPUT")
			}
		}
		resticops.SetCacheDir(dir)
	}
	if req.TempDir != nil {
		if dir := strings.TrimSpace(*req.TempDir); dir != "" {
			if err := useTempDir(dir); err != nil {
				return encodeResponse(false, nil, fmt.Sprintf("create temp directory: %v", err), "INVALID_INPUT")
			}
		}
	}
	if req.DeviceName != nil {
		configuredLabelMu.Lock()
		configuredLabel = strings.TrimSpace(*req.DeviceName)
		configuredLabelMu.Unlock()
	}
	go func() {
		defer crash.Guard("old files")
		removeOldDecrypted(time.Now())
		removeLeftovers(TempDir(), resticops.CacheDir(), time.Now())
	}()
	return encodeResponse(true, map[string]interface{}{"debug_logging": debuglog.Enabled()}, "", "")
}
