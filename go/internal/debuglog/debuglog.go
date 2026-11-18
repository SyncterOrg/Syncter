// Package debuglog is Syncter's opt-in diagnostic logging. It is off by
// default: on iOS and Android stderr ends up in the system log, so tracing
// every operation (including repository locations and remote names) would
// cost performance and leak user data into device logs. Debug builds turn it
// on with Enable.
package debuglog

import (
	"fmt"
	"os"
	"sync/atomic"
	"time"
)

var enabled atomic.Bool

func init() {
	if os.Getenv("SYNCTER_DEBUG") == "1" {
		enabled.Store(true)
	}
}

// Enable turns diagnostic logging on or off.
func Enable(on bool) { enabled.Store(on) }

// Enabled reports whether diagnostic logging is on.
func Enabled() bool { return enabled.Load() }

// Printf writes a diagnostic line to stderr when logging is enabled.
func Printf(format string, args ...any) {
	if !enabled.Load() {
		return
	}
	msg := fmt.Sprintf(format, args...)
	if len(msg) == 0 || msg[len(msg)-1] != '\n' {
		msg += "\n"
	}
	_, _ = os.Stderr.WriteString(msg)
}

// Elapsed logs how long the operation started at start took.
func Elapsed(start time.Time, label, format string, args ...any) {
	if !enabled.Load() {
		return
	}
	detail := ""
	if format != "" {
		detail = " " + fmt.Sprintf(format, args...)
	}
	Printf("[DEBUG %s] elapsed=%dms%s", label, time.Since(start).Milliseconds(), detail)
}
