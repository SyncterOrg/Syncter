//go:build linux

package main

import (
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"syscall"

	"github.com/SyncterOrg/Syncter/go/internal/instance"
)

// launchAppHidden starts the installed Syncter app hidden in the tray and lets
// this CLI process exit; the app's in-process scheduler then owns work.
func launchAppHidden(dataDir string) error {
	exe, err := os.Executable()
	if err != nil {
		return fmt.Errorf("Syncter is not installed; use `syncter daemon --headless` to run without the app")
	}
	real, err := filepath.EvalSymlinks(exe)
	if err != nil {
		real = exe
	}
	// The CLI lives in <prefix>/bin/syncter and the app in <prefix>/syncter.
	app := filepath.Join(filepath.Dir(real), "..", "syncter")
	if fi, err := os.Stat(app); err != nil || fi.IsDir() || fi.Mode()&0o111 == 0 {
		return fmt.Errorf("Syncter is not installed; use `syncter daemon --headless` to run without the app")
	}
	if os.Getenv("DISPLAY") == "" && os.Getenv("WAYLAND_DISPLAY") == "" {
		return fmt.Errorf("no display is available; use `syncter daemon --headless` to run without the app")
	}
	if instance.Held(dataDir) {
		fmt.Println(alreadyRunningNotificationArea)
		return nil
	}
	cmd := exec.Command(app, "--hidden")
	cmd.Stdin = nil
	cmd.Stdout = nil
	cmd.Stderr = nil
	cmd.SysProcAttr = &syscall.SysProcAttr{Setsid: true}
	if err := cmd.Start(); err != nil {
		return fmt.Errorf("start Syncter hidden: %w", err)
	}
	return cmd.Process.Release()
}
