//go:build !js

package main

import "C"

import (
	"encoding/json"
	"errors"
	"sync"

	"github.com/SyncterOrg/Syncter/go/internal/instance"
)

var appLockMu sync.Mutex

// appLockRelease is kept, never called: if the closure became unreachable,
// the lock file's finalizer would close it and drop the lock.
var appLockRelease func()

func appLockResponse(err error, code string) *C.char {
	body := map[string]any{"success": err == nil, "exit_code": 0}
	if err != nil {
		body["exit_code"] = 1
		body["error"] = err.Error()
		body["code"] = code
	}
	b, mErr := json.Marshal(body)
	if mErr != nil {
		b = []byte(`{"success":false,"exit_code":1,"error":"response marshal failed","code":"INTERNAL"}`)
	}
	return C.CString(string(b))
}

// SyncterHoldAppLock takes the process-lifetime app lock so the CLI can tell
// the desktop app is running. It is idempotent; the lock is never released
// because the OS drops it when the process exits.
//
//export SyncterHoldAppLock
func SyncterHoldAppLock(inputJSON *C.char) *C.char {
	var req struct {
		DataDir string `json:"data_dir"`
	}
	if err := json.Unmarshal([]byte(C.GoString(inputJSON)), &req); err != nil {
		return appLockResponse(err, "INVALID_INPUT")
	}
	if req.DataDir == "" {
		return appLockResponse(errors.New("data_dir is empty"), "INVALID_INPUT")
	}

	appLockMu.Lock()
	defer appLockMu.Unlock()
	if appLockRelease != nil {
		return appLockResponse(nil, "")
	}
	release, err := instance.Acquire(req.DataDir)
	if err != nil {
		if errors.Is(err, instance.ErrHeld) {
			return appLockResponse(err, "LOCK_HELD")
		}
		return appLockResponse(err, "LOCK_ERROR")
	}
	appLockRelease = release
	return appLockResponse(nil, "")
}
