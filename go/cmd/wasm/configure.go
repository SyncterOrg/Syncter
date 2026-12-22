//go:build js && wasm

package main

import (
	"encoding/json"
	"fmt"

	"github.com/SyncterOrg/Syncter/go/internal/debuglog"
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
