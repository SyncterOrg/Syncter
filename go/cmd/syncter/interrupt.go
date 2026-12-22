package main

import (
	"os"
	"os/signal"
	"syscall"
	"time"

	"charm.land/lipgloss/v2"
	"github.com/SyncterOrg/Syncter/go/internal/engine"
)

// cancelOnInterrupt makes the first Ctrl-C (or SIGTERM) stop the running
// engine operation cleanly: it releases the repository lock and fails with
// CANCELLED (exit 130). With nothing running yet, for example while the command
// still connects, it exits at once, before the command changes anything. A
// second one exits at once. Call the returned func when the command is done.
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
		if _, err := parseEnvelope(engine.CancelOperation("")); err != nil {
			exitInterrupted()
		}
		lipgloss.Fprintln(os.Stderr, dimStyle.Render("Stopping… press Ctrl-C again to quit now."))
		// A command can run several operations. One that starts after the first
		// stopped is stopped too.
		again := time.NewTicker(50 * time.Millisecond)
		defer again.Stop()
		for {
			select {
			case <-sig:
				exitInterrupted()
			case <-again.C:
				engine.CancelOperation("")
			case <-done:
				return
			}
		}
	}()
	return func() {
		signal.Stop(sig)
		close(done)
	}
}

// exitInterrupted ends the process as Ctrl-C does in a shell.
func exitInterrupted() {
	engine.RunAtExit()
	os.Exit(130)
}
