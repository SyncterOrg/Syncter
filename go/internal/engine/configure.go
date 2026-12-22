//go:build !js

package engine

import (
	"context"
	"encoding/json"
	"fmt"
	"os"
	"strings"
	"sync"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/backend"
	"github.com/SyncterOrg/Syncter/go/internal/debuglog"
	"github.com/SyncterOrg/Syncter/go/internal/opcancel"
	"github.com/SyncterOrg/Syncter/go/internal/resticops"
)

// SyncterConfigure applies process-wide settings. Call it once at startup,
// before connecting a repository:
//
//	{"data_dir": "/…/org.syncter.app", "cache_dir": "/…/caches/restic", "temp_dir": "/…/tmp", "device_name": "Pixel 8", "debug_logging": false}
//
// data_dir is the app's own data folder: the vault, the database and the state
// of folder syncs are there. Without it the engine takes the desktop default,
// which an app on a phone may not write. cache_dir enables restic's local cache
// for remote repositories (index, snapshots and tree packs are then not
// downloaded on every open); an empty string disables it. device_name is what a
// phone calls itself; it goes into the host name of its versions (see
// deviceHostname). Omitted fields are left unchanged. It also removes files
// opened from backups more than a day ago.
func SyncterConfigure(inputJSON string) string {
	var req struct {
		DataDir      string  `json:"data_dir"`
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
		// restic writes pack files here before uploading them. The inherited
		// TMPDIR may be outside the app sandbox (macOS apps started from a
		// shell) or unset (Android, where Go falls back to /data/local/tmp).
		if dir := strings.TrimSpace(*req.TempDir); dir != "" {
			if err := os.MkdirAll(dir, 0o700); err != nil {
				return encodeResponse(false, nil, fmt.Sprintf("create temp directory: %v", err), "INVALID_INPUT")
			}
			_ = os.Setenv("TMPDIR", dir)
		}
	}
	if req.DeviceName != nil {
		configuredLabelMu.Lock()
		configuredLabel = strings.TrimSpace(*req.DeviceName)
		configuredLabelMu.Unlock()
	}
	go removeOldDecrypted(time.Now())
	return encodeResponse(true, map[string]interface{}{"debug_logging": debuglog.Enabled()}, "", "")
}

// ============================================================================
// REPOSITORY LAYOUT
// ============================================================================

var layoutUpgrade struct {
	mu       sync.Mutex
	active   bool
	progress backend.MigrationProgress
}

func ResticRepositoryLayout() string {
	repoStateMu.RLock()
	be := currentRcloneBackend
	repoStateMu.RUnlock()
	if be == nil {
		return encodeResponse(false, nil, "no backend connected", "NOT_CONNECTED")
	}
	status, err := resticops.RepositoryLayout(context.Background(), be)
	if err != nil {
		return encodeResticError(err, fmt.Sprintf("detect repository layout: %v", err), "LAYOUT_ERROR")
	}
	return encodeResponse(true, status, "", "")
}

// ResticUpgradeRepositoryLayout moves a legacy Syncter repository to the
// standard restic layout: {"password": "…", "confirm": true}. Devices on
// Syncter versions without standard-layout support can no longer open the
// repository afterwards, hence the explicit confirmation.
func ResticUpgradeRepositoryLayout(inputJSON string) (out string) {
	var req struct {
		Password string `json:"password"`
		Confirm  bool   `json:"confirm"`
	}
	if inputJSON == "" {
		return encodeResponse(false, nil, "request JSON is required", "INVALID_INPUT")
	}
	if err := json.Unmarshal([]byte(inputJSON), &req); err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("invalid request: %v", err), "INVALID_INPUT")
	}
	if !req.Confirm {
		return encodeResponse(false, nil, "upgrading the repository layout requires confirm", "CONFIRM_REQUIRED")
	}
	repoStateMu.RLock()
	be := currentRcloneBackend
	repoStateMu.RUnlock()
	if be == nil {
		return encodeResponse(false, nil, "no backend connected", "NOT_CONNECTED")
	}

	layoutUpgrade.mu.Lock()
	if layoutUpgrade.active {
		layoutUpgrade.mu.Unlock()
		return encodeResponse(false, nil, "a layout upgrade is already running", "ALREADY_RUNNING")
	}
	layoutUpgrade.active = true
	layoutUpgrade.progress = backend.MigrationProgress{}
	layoutUpgrade.mu.Unlock()
	defer func() {
		layoutUpgrade.mu.Lock()
		layoutUpgrade.active = false
		layoutUpgrade.mu.Unlock()
	}()

	ctx, done := operation(opcancel.Layout)
	defer func() { out = done(out) }()
	repo, err := initRepo(ctx, req.Password)
	if err != nil {
		return encodeResticError(err, err.Error(), "REPO_ERROR")
	}
	beginResticOperation()
	defer endResticOperation()

	progress, err := resticops.UpgradeLayout(ctx, be, repo, func(p backend.MigrationProgress) {
		layoutUpgrade.mu.Lock()
		layoutUpgrade.progress = p
		layoutUpgrade.mu.Unlock()
	})
	if err != nil {
		return encodeResticError(err, err.Error(), resticops.Code(err, "LAYOUT_UPGRADE_ERROR"))
	}
	return encodeResponse(true, progress, "", "")
}

func ResticUpgradeRepositoryLayoutProgress() string {
	layoutUpgrade.mu.Lock()
	defer layoutUpgrade.mu.Unlock()
	return encodeResponse(true, map[string]interface{}{
		"active": layoutUpgrade.active,
		"total":  layoutUpgrade.progress.Total,
		"moved":  layoutUpgrade.progress.Moved,
	}, "", "")
}
