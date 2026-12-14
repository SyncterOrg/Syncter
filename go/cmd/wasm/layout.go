//go:build js && wasm

package main

import (
	"context"
	"encoding/json"
	"fmt"

	"github.com/SyncterOrg/Syncter/go/internal/debuglog"
	"github.com/SyncterOrg/Syncter/go/internal/opcancel"
	"github.com/SyncterOrg/Syncter/go/internal/resticops"
)

// configureFromJSON applies {"debugLogging": bool}. The browser has no disk
// for restic's local cache.
func configureFromJSON(payload string) string {
	var req struct {
		DebugLogging *bool `json:"debugLogging"`
	}
	if err := json.Unmarshal([]byte(payload), &req); err != nil {
		return encodeResponseJSON(false, nil, fmt.Sprintf("invalid configuration: %v", err), "INVALID_INPUT")
	}
	if req.DebugLogging != nil {
		debuglog.Enable(*req.DebugLogging)
	}
	return encodeResponseJSON(true, map[string]interface{}{"debug_logging": debuglog.Enabled()}, "", "")
}

func repositoryLayoutJSON() string {
	repoStateMu.RLock()
	be := currentRcloneBackend
	repoStateMu.RUnlock()
	if be == nil {
		return encodeResponseJSON(false, nil, "no backend connected", "NOT_CONNECTED")
	}
	ctx, cancel := operationContext()
	defer cancel()
	status, err := resticops.RepositoryLayout(ctx, be)
	if err != nil {
		return encodeResticErrorJSON(err, fmt.Sprintf("detect repository layout: %v", err), "LAYOUT_ERROR")
	}
	return encodeResponseJSON(true, status, "", "")
}

func upgradeRepositoryLayoutFromJSON(payload string) (out string) {
	var req struct {
		Password string `json:"password"`
		Confirm  bool   `json:"confirm"`
	}
	if err := json.Unmarshal([]byte(payload), &req); err != nil {
		return encodeResponseJSON(false, nil, fmt.Sprintf("invalid request: %v", err), "INVALID_INPUT")
	}
	if !req.Confirm {
		return encodeResponseJSON(false, nil, "upgrading the repository layout requires confirm", "CONFIRM_REQUIRED")
	}
	repoStateMu.RLock()
	be := currentRcloneBackend
	repoStateMu.RUnlock()
	if be == nil {
		return encodeResponseJSON(false, nil, "no backend connected", "NOT_CONNECTED")
	}
	// Not operationContext: moving every pack can outlast its timeout.
	ctx := context.Background()
	ctx, done := cancellable(ctx, opcancel.Layout)
	defer func() { out = done(out) }()
	repo, err := initRepo(ctx, req.Password)
	if err != nil {
		return encodeResticErrorJSON(err, err.Error(), "REPO_ERROR")
	}
	progress, err := resticops.UpgradeLayout(ctx, be, repo, nil)
	if err != nil {
		return encodeResticErrorJSON(err, err.Error(), resticops.Code(err, "LAYOUT_UPGRADE_ERROR"))
	}
	return encodeResponseJSON(true, progress, "", "")
}
