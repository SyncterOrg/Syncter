//go:build windows

package main

import (
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"syscall"

	"github.com/SyncterOrg/Syncter/go/internal/instance"
)

// launchAppHidden starts the installed Syncter app hidden in the notification
// area and exits; the app's in-process scheduler then owns work.
func launchAppHidden(dataDir string) error {
	exe, err := os.Executable()
	if err != nil {
		return fmt.Errorf("Syncter is not installed; use `syncter daemon --headless` to run without the app")
	}
	// The CLI lives in <install>\bin\syncter.exe and the app in
	// <install>\syncter.exe.
	app := filepath.Join(filepath.Dir(exe), "..", "syncter.exe")
	if fi, err := os.Stat(app); err != nil || fi.IsDir() {
		return fmt.Errorf("Syncter is not installed; use `syncter daemon --headless` to run without the app")
	}
	if instance.Held(dataDir) {
		fmt.Println(alreadyRunningNotificationArea)
		return nil
	}
	cmd := exec.Command(app, "--hidden")
	cmd.Stdin = nil
	cmd.Stdout = nil
	cmd.Stderr = nil
	// DETACHED_PROCESS | CREATE_NEW_PROCESS_GROUP: no console window and no
	// tie to the CLI process.
	cmd.SysProcAttr = &syscall.SysProcAttr{CreationFlags: 0x00000008 | 0x00000200}
	if err := cmd.Start(); err != nil {
		return fmt.Errorf("start Syncter hidden: %w", err)
	}
	return cmd.Process.Release()
}
