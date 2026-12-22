//go:build !js

package main

import "C"

import (
	"fmt"

	"github.com/SyncterOrg/Syncter/go/internal/crash"
)

// guard is deferred by every export. A panic that left an export would close
// the whole app, with every other backup and transfer in it. guard answers the
// call with INTERNAL_ERROR instead.
func guard(out **C.char) {
	if r := recover(); r != nil {
		*out = C.CString(panicReply(r))
	}
}

// panicReply logs where the engine panicked and returns the reply for the app.
func panicReply(r any) string {
	crash.Log("ffi", r)
	return fmt.Sprintf(`{"success":false,"exit_code":1,"error":%q,"code":%q}`, crash.Message, crash.Code)
}
