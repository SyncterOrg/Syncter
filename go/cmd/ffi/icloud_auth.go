package main

import "C"

import (
	"context"
	"encoding/json"
	"fmt"
	"os"
	"strings"
	"sync"

	fsconfig "github.com/rclone/rclone/fs/config"

	// Ensure iclouddrive backend is registered (already pulled in via backend/all).
	_ "github.com/rclone/rclone/backend/iclouddrive"
)

// ─── module-level state for the 2FA handshake ─────────────────────────────────

var icloudMu sync.Mutex

type icloudAuthState struct {
	remoteName string
	// Channel that carries the final completion error (nil = success).
	done chan error
}

var pendingICloudAuth *icloudAuthState

// ─── RcloneICloudAuth ────────────────────────────────────────────────────────

// RcloneICloudAuth begins the iCloud Drive authentication handshake.
//
// Input JSON:
//
//	{
//	  "remoteName": "icloud_abc12345",
//	  "appleID":    "user@icloud.com",
//	  "password":   "your Apple ID password"
//	}
//
// Return shapes:
//
//	{ "success": true,  "data": { "status": "complete",   "remote": "icloud_abc12345" } }
//	{ "success": true,  "data": { "status": "needs_2fa",  "message": "…" } }
//	{ "success": false, "error": "…" }
//
//export RcloneICloudAuth
func RcloneICloudAuth(inputJSON *C.char) *C.char {
	raw := C.GoString(inputJSON)

	var input struct {
		RemoteName string `json:"remoteName"`
		AppleID    string `json:"appleID"`
		Password   string `json:"password"`
	}
	if err := json.Unmarshal([]byte(raw), &input); err != nil {
		return encodeResponse(false, nil, "invalid JSON: "+err.Error(), "INVALID_INPUT")
	}
	if input.RemoteName == "" || input.AppleID == "" || input.Password == "" {
		return encodeResponse(false, nil, "remoteName, appleID and password are required", "INVALID_INPUT")
	}

	icloudMu.Lock()
	if pendingICloudAuth != nil {
		icloudMu.Unlock()
		return encodeResponse(false, nil, "another iCloud auth is already in progress", "BUSY")
	}
	icloudMu.Unlock()

	fmt.Fprintf(os.Stderr, "[DEBUG RcloneICloudAuth] starting remote=%q appleID=%q\n",
		input.RemoteName, input.AppleID)

	// 1. Write static config fields so rclone can create the iclouddrive fs.
	static := map[string]string{
		"type":     "iclouddrive",
		"apple_id": input.AppleID,
		"password": input.Password,
	}
	for k, v := range static {
		if err := fsconfig.SetValueAndSave(input.RemoteName, k, v); err != nil {
			return encodeResponse(false, nil,
				"failed to write config key '"+k+"': "+err.Error(), "CONFIG_ERROR")
		}
	}

	// 2. Attempt to open the iCloud FS. This triggers Apple auth.
	//    rclone iclouddrive stores session cookies in the config file after
	//    successful auth; if 2FA is required it will fail with a recognizable error.
	ctx := context.Background()
	fsPath := input.RemoteName + ":"

	fmt.Fprintf(os.Stderr, "[DEBUG RcloneICloudAuth] calling fs.NewFs path=%q\n", fsPath)
	err := tryNewFs(ctx, fsPath)

	if err == nil {
		// Auth succeeded without 2FA (device already trusted / cookies cached).
		fmt.Fprintf(os.Stderr, "[DEBUG RcloneICloudAuth] auth succeeded without 2FA\n")
		return encodeResponse(true, map[string]string{
			"status": "complete",
			"remote": input.RemoteName,
		}, "", "")
	}

	errStr := err.Error()
	fmt.Fprintf(os.Stderr, "[DEBUG RcloneICloudAuth] fs.NewFs error: %v\n", err)

	if is2FARequired(errStr) {
		// Register pending state so Submit2FA can continue.
		doneCh := make(chan error, 1)
		icloudMu.Lock()
		pendingICloudAuth = &icloudAuthState{
			remoteName: input.RemoteName,
			done:       doneCh,
		}
		icloudMu.Unlock()

		return encodeResponse(true, map[string]interface{}{
			"status":  "needs_2fa",
			"message": "Apple sent a verification code to your trusted device. Enter it below.",
		}, "", "")
	}

	// Real auth error.
	return encodeResponse(false, nil, errStr, "ICLOUD_AUTH_ERROR")
}

// ─── RcloneICloudSubmit2FA ───────────────────────────────────────────────────

// RcloneICloudSubmit2FA submits the 2FA verification code after a
// RcloneICloudAuth call that returned { status: "needs_2fa" }.
//
// Input JSON : { "code": "123456" }
//
//export RcloneICloudSubmit2FA
func RcloneICloudSubmit2FA(inputJSON *C.char) *C.char {
	raw := C.GoString(inputJSON)

	var input struct {
		Code string `json:"code"`
	}
	if err := json.Unmarshal([]byte(raw), &input); err != nil {
		return encodeResponse(false, nil, "invalid JSON: "+err.Error(), "INVALID_INPUT")
	}
	input.Code = strings.TrimSpace(input.Code)
	if input.Code == "" {
		return encodeResponse(false, nil, "code is required", "INVALID_INPUT")
	}

	icloudMu.Lock()
	pending := pendingICloudAuth
	icloudMu.Unlock()

	if pending == nil {
		return encodeResponse(false, nil, "no iCloud auth in progress; call RcloneICloudAuth first", "NOT_STARTED")
	}

	fmt.Fprintf(os.Stderr, "[DEBUG RcloneICloudSubmit2FA] submitting code len=%d remote=%q\n",
		len(input.Code), pending.remoteName)

	// rclone's iclouddrive backend validates 2FA by writing the code into the
	// config and re-opening the FS. We write it to a well-known key and then
	// try fs.NewFs again; the backend reads the code from that key.
	if err := fsconfig.SetValueAndSave(pending.remoteName, "two_factor_code", input.Code); err != nil {
		return encodeResponse(false, nil,
			"failed to store 2FA code: "+err.Error(), "CONFIG_ERROR")
	}

	ctx := context.Background()
	fsPath := pending.remoteName + ":"
	err := tryNewFs(ctx, fsPath)

	icloudMu.Lock()
	pendingICloudAuth = nil
	icloudMu.Unlock()

	if err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG RcloneICloudSubmit2FA] 2FA failed: %v\n", err)
		return encodeResponse(false, nil, "2FA verification failed: "+err.Error(), "ICLOUD_2FA_ERROR")
	}

	fmt.Fprintf(os.Stderr, "[DEBUG RcloneICloudSubmit2FA] 2FA succeeded remote=%q\n", pending.remoteName)
	return encodeResponse(true, map[string]string{
		"status": "complete",
		"remote": pending.remoteName,
	}, "", "")
}

// ─── helpers ─────────────────────────────────────────────────────────────────

// is2FARequired checks if the rclone iclouddrive error indicates a 2FA challenge.
func is2FARequired(errStr string) bool {
	lower := strings.ToLower(errStr)
	return strings.Contains(lower, "two-factor") ||
		strings.Contains(lower, "2fa") ||
		strings.Contains(lower, "verification code") ||
		strings.Contains(lower, "trust") ||
		strings.Contains(lower, "mfa") ||
		strings.Contains(lower, "two_factor") ||
		strings.Contains(lower, "trusttoken")
}
