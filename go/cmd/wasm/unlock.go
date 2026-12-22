//go:build js && wasm

package main

import (
	"context"
	"encoding/json"
	"fmt"

	"github.com/SyncterOrg/Syncter/go/internal/opcancel"
	"github.com/restic/restic/pkg/client_adapter"
)

// unlockFromJSON removes repository locks from the browser engine. The
// operation registers under opcancel.Unlock so cancelOperation("unlock")
// stops it cleanly between removals.
func unlockFromJSON(payload string) (out string) {
	var req struct {
		Password  string `json:"password"`
		RemoveAll bool   `json:"remove_all"`
		Confirm   bool   `json:"confirm"`
	}
	if err := json.Unmarshal([]byte(payload), &req); err != nil {
		return encodeResponseJSON(false, nil, fmt.Sprintf("invalid unlock request: %v", err), "INVALID_INPUT")
	}
	if req.RemoveAll && !req.Confirm {
		return encodeResponseJSON(false, nil, "remove_all requires confirm", "CONFIRM_REQUIRED")
	}
	if req.RemoveAll && opcancel.Running() {
		return encodeResponseJSON(false, nil, "refusing to remove all locks while a backup, restore or check is running on this device", "BUSY")
	}
	// No time limit: removing many locks one by one from a slow remote can take
	// minutes. The context stays open until cancelled through opcancel.
	ctx := context.Background()
	ctx, done := cancellable(ctx, opcancel.Unlock)
	defer func() { out = done(out) }()
	repo, err := initRepo(ctx, req.Password)
	if err != nil {
		return encodeResticErrorJSON(err, err.Error(), "REPO_OPEN_ERROR")
	}
	var removed uint
	mode := "stale"
	if req.RemoveAll {
		mode = "all"
		removed, err = client_adapter.RemoveAllRepositoryLocks(ctx, repo)
	} else {
		removed, err = client_adapter.RemoveStaleRepositoryLocks(ctx, repo)
	}
	if err != nil {
		return encodeResticErrorJSON(err, fmt.Sprintf("Unlock failed: %v", err), "UNLOCK_ERROR")
	}
	return encodeResponseJSON(true, map[string]interface{}{
		"removed": removed,
		"mode":    mode,
	}, "", "")
}
