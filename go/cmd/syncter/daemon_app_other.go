//go:build !darwin && !linux && !windows

package main

import "fmt"

// launchAppHidden has no desktop app lookup on this platform.
func launchAppHidden(dataDir string) error {
	return fmt.Errorf("Syncter is not installed; use `syncter daemon --headless` to run without the app")
}
