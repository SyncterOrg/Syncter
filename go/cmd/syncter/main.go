// Command syncter controls Syncter backups from the terminal.
package main

import (
	"errors"
	"fmt"
	"os"

	"charm.land/huh/v2"
	"charm.land/lipgloss/v2"
	"github.com/SyncterOrg/Syncter/go/internal/session"
	"github.com/spf13/pflag"
)

// version is set at build time with -ldflags "-X main.version=...".
var version = "dev"

func main() {
	// rclone packages the engine links register profiling flags on the global
	// pflag set at init; cobra would otherwise show them as syncter flags.
	pflag.CommandLine = pflag.NewFlagSet(os.Args[0], pflag.ContinueOnError)
	session.Warnf = func(format string, args ...any) {
		lipgloss.Fprintln(os.Stderr, dimStyle.Render("Warning: "+fmt.Sprintf(format, args...)))
	}
	if err := newRootCmd().Execute(); err != nil {
		lipgloss.Fprintln(os.Stderr, errorStyle.Render("Error: "+err.Error()))
		os.Exit(exitCodeOf(err))
	}
}

// exitCodeOf maps an execution error to a process exit code: engine errors
// carry their own exit code, Ctrl-C exits 130, everything else exits 1.
func exitCodeOf(err error) int {
	if errors.Is(err, huh.ErrUserAborted) {
		return 130
	}
	var ee *engineError
	if errors.As(err, &ee) && ee.ExitCode > 0 {
		return ee.ExitCode
	}
	return 1
}
