package main

import (
	"context"
	"os"
	"os/signal"
	"syscall"
	"time"

	"charm.land/lipgloss/v2"
	"github.com/SyncterOrg/Syncter/go/internal/engine"
)

const stoppingText = "Stopping… press Ctrl-C again to quit now."

// cancelOnInterrupt makes the first Ctrl-C (or SIGTERM) stop the running
// engine operation cleanly: it releases the repository lock and fails with
// CANCELLED (exit 130). With nothing running yet, for example while the command
// still connects, it exits at once, before the command changes anything. A
// second one exits at once. Call the returned func when the command is done. It
// returns once nothing here writes to the terminal any more.
func cancelOnInterrupt() func() {
	sig := make(chan os.Signal, 1)
	signal.Notify(sig, os.Interrupt, syscall.SIGTERM)
	done, ended := make(chan struct{}), make(chan struct{})
	go func() {
		defer close(ended)
		select {
		case <-sig:
		case <-done:
			return
		}
		if _, err := parseEnvelope(engine.CancelOperation("")); err != nil {
			exitInterrupted()
		}
		lipgloss.Fprintln(os.Stderr, dimStyle.Render(stoppingText))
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
		<-ended
	}
}

// interruptContext gives work that ends with its context the same rule: the first
// Ctrl-C (or SIGTERM) ends ctx, so the work stops cleanly, and a second one exits
// at once. Call stop when the command is done.
func interruptContext(parent context.Context) (ctx context.Context, stop func()) {
	ctx, cancel := context.WithCancel(parent)
	sig := make(chan os.Signal, 1)
	signal.Notify(sig, os.Interrupt, syscall.SIGTERM)
	done, ended := make(chan struct{}), make(chan struct{})
	go func() {
		defer close(ended)
		select {
		case <-sig:
		case <-done:
			return
		}
		cancel()
		lipgloss.Fprintln(os.Stderr, dimStyle.Render(stoppingText))
		select {
		case <-sig:
			exitInterrupted()
		case <-done:
		}
	}()
	return ctx, func() {
		signal.Stop(sig)
		close(done)
		cancel()
		<-ended
	}
}

// exitInterrupted ends the process as Ctrl-C does in a shell.
func exitInterrupted() {
	engine.RunAtExit()
	os.Exit(130)
}
