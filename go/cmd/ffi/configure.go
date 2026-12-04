//go:build !js

package main

import (
	"C"
	"context"
	"encoding/json"
	"fmt"
	"os"
	"strings"
	"sync"

	"github.com/SyncterOrg/Syncter/go/internal/backend"
	"github.com/SyncterOrg/Syncter/go/internal/debuglog"
	"github.com/SyncterOrg/Syncter/go/internal/resticops"
)

// SyncterConfigure applies process-wide settings. Call it once at startup,
// before connecting a repository:
//
//	{"cache_dir": "/…/caches/restic", "temp_dir": "/…/tmp", "debug_logging": false}
//
// cache_dir enables restic's local cache for remote repositories (index,
// snapshots and tree packs are then not downloaded on every open); an empty
// string disables it. Omitted fields are left unchanged.
//
//export SyncterConfigure
func SyncterConfigure(inputJSON *C.char) *C.char {
	var req struct {
		CacheDir     *string `json:"cache_dir"`
		TempDir      *string `json:"temp_dir"`
		DebugLogging *bool   `json:"debug_logging"`
	}
	if inputJSON == nil {
		return encodeResponse(false, nil, "request JSON is required", "INVALID_INPUT")
	}
	if err := json.Unmarshal([]byte(C.GoString(inputJSON)), &req); err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("invalid configuration: %v", err), "INVALID_INPUT")
	}
	if req.DebugLogging != nil {
		debuglog.Enable(*req.DebugLogging)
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

//export ResticRepositoryLayout
func ResticRepositoryLayout() *C.char {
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
//
//export ResticUpgradeRepositoryLayout
func ResticUpgradeRepositoryLayout(inputJSON *C.char) *C.char {
	var req struct {
		Password string `json:"password"`
		Confirm  bool   `json:"confirm"`
	}
	if inputJSON == nil {
		return encodeResponse(false, nil, "request JSON is required", "INVALID_INPUT")
	}
	if err := json.Unmarshal([]byte(C.GoString(inputJSON)), &req); err != nil {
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

	ctx := context.Background()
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

//export ResticUpgradeRepositoryLayoutProgress
func ResticUpgradeRepositoryLayoutProgress() *C.char {
	layoutUpgrade.mu.Lock()
	defer layoutUpgrade.mu.Unlock()
	return encodeResponse(true, map[string]interface{}{
		"active": layoutUpgrade.active,
		"total":  layoutUpgrade.progress.Total,
		"moved":  layoutUpgrade.progress.Moved,
	}, "", "")
}
