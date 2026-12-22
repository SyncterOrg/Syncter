package main

import (
	"os"
	"os/signal"
	"syscall"

	"charm.land/lipgloss/v2"
	"github.com/SyncterOrg/Syncter/go/internal/engine"
)

// cancelOnInterrupt makes the first Ctrl-C (or SIGTERM) stop the running
// engine operation cleanly: it releases the repository lock and fails with
// CANCELLED (exit 130). A second one exits at once. Call the returned func
// when the command is done.
func cancelOnInterrupt() func() {
	sig := make(chan os.Signal, 1)
	signal.Notify(sig, os.Interrupt, syscall.SIGTERM)
	done := make(chan struct{})
	go func() {
		select {
		case <-sig:
		case <-done:
			return
		}
		engine.CancelOperation("")
		lipgloss.Fprintln(os.Stderr, dimStyle.Render("Stopping… press Ctrl-C again to quit now."))
		select {
		case <-sig:
			engine.RunAtExit()
			os.Exit(130)
		case <-done:
		}
	}()
	return func() {
		signal.Stop(sig)
		close(done)
	}
}
