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

// heldLocks keeps each release closure, never called: if a closure became
// unreachable, the lock file's finalizer would close it and drop the lock.
var heldLocks = map[string]func(){}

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
func SyncterHoldAppLock(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return holdLock(C.GoString(inputJSON), instance.LockFile)
}

// SyncterHoldSchedulerLock takes the scheduler lock for the rest of the
// process. LOCK_HELD means `syncter daemon` runs scheduled work; the app
// then skips its own schedules and may call again later.
//
//export SyncterHoldSchedulerLock
func SyncterHoldSchedulerLock(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return holdLock(C.GoString(inputJSON), instance.SchedulerLockFile)
}

func holdLock(inputJSON, name string) *C.char {
	var req struct {
		DataDir string `json:"data_dir"`
	}
	if err := json.Unmarshal([]byte(inputJSON), &req); err != nil {
		return appLockResponse(err, "INVALID_INPUT")
	}
	if req.DataDir == "" {
		return appLockResponse(errors.New("data_dir is empty"), "INVALID_INPUT")
	}

	appLockMu.Lock()
	defer appLockMu.Unlock()
	if heldLocks[name] != nil {
		return appLockResponse(nil, "")
	}
	release, err := instance.AcquireFile(req.DataDir, name)
	if err != nil {
		if errors.Is(err, instance.ErrHeld) {
			return appLockResponse(err, "LOCK_HELD")
		}
		return appLockResponse(err, "LOCK_ERROR")
	}
	heldLocks[name] = release
	return appLockResponse(nil, "")
}
