//go:build !android && !ios

package scheduler

// FileWatchersSupported reports whether this build runs native file-change
// watchers. Phones use the periodic fallback only.
func FileWatchersSupported() bool { return true }

const watchersSupported = true
