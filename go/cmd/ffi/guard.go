//go:build !js

package main

import "C"

import (
	"fmt"
	"os"
	"path/filepath"
	"runtime"
	"strings"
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
// The log holds the kind of the panic and the code lines only: its value can
// hold a key, a path or file content.
func panicReply(r any) string {
	fmt.Fprintf(os.Stderr, "[ffi] internal error (%T) at %s\n", r, panicPlace())
	return `{"success":false,"exit_code":1,"error":"Syncter had an internal error and stopped this step. Try again. If it comes back, restart Syncter.","code":"INTERNAL_ERROR"}`
}

// panicPlace names the code lines that led to the running panic, nearest first.
func panicPlace() string {
	pcs := make([]uintptr, 64)
	frames := runtime.CallersFrames(pcs[:runtime.Callers(1, pcs)])
	var lines []string
	panicking := false
	for {
		f, more := frames.Next()
		switch {
		case f.Function == "runtime.gopanic":
			// Lines before this one belong to the clean-up, not to the cause.
			panicking, lines = true, nil
		case panicking && !strings.HasPrefix(f.Function, "runtime."):
			lines = append(lines, fmt.Sprintf("%s (%s:%d)", f.Function, filepath.Base(f.File), f.Line))
		}
		if !more || len(lines) == 12 {
			return strings.Join(lines, " < ")
		}
	}
}
