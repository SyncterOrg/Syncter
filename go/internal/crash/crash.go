// Package crash keeps a panic in one piece of work from closing the whole app,
// with every other backup and transfer in it. The work fails with
// INTERNAL_ERROR instead, and the rest goes on.
package crash

import (
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"runtime"
	"strings"
)

const (
	Code    = "INTERNAL_ERROR"
	Message = "Syncter had an internal error and stopped this step. Try again. If it comes back, restart Syncter."
)

// Err is the failure of work that a panic stopped.
var Err = errors.New(Message + " (" + Code + ")")

// Catch is deferred by work that reports an error: a panic becomes Err.
func Catch(what string, err *error) {
	if r := recover(); r != nil {
		Log(what, r)
		*err = Err
	}
}

// Guard is deferred by background work that has nobody to report to: a panic
// is logged, and the app goes on without this piece of work.
func Guard(what string) {
	if r := recover(); r != nil {
		Log(what, r)
	}
}

// Log writes where a panic happened. Call it from the deferred function that
// recovered r. The log holds the kind of the panic and the code lines only: its
// value can hold a key, a path or file content.
func Log(what string, r any) {
	fmt.Fprintf(os.Stderr, "[%s] internal error (%T) at %s\n", what, r, place())
}

// place names the code lines that led to the running panic, nearest first.
func place() string {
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
