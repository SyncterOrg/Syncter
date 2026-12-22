package engine

import "github.com/rclone/rclone/lib/atexit"

// rclone's lib/atexit installs its own SIGINT/SIGTERM handler the first time
// an operation registers an at-exit function, and that handler leaves the
// process with os.Exit(130) on the first signal. It would beat Syncter's
// graceful cancel in the CLI, the daemon and the desktop app's engine library,
// so the engine claims the signal registration as soon as it loads: rclone
// keeps its cleanup functions and never handles signals itself.
func init() {
	atexit.IgnoreSignals()
}

// RunAtExit runs the at-exit functions rclone registered (partial-upload
// cleanup and friends). rclone's own handler is disabled above, so Syncter's
// exit paths call this on a normal shutdown and after its own cancel.
func RunAtExit() {
	atexit.Run()
}
