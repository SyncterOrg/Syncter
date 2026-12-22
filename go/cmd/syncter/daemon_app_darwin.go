//go:build darwin

package main

import (
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"

	"github.com/SyncterOrg/Syncter/go/internal/appdirs"
	"github.com/SyncterOrg/Syncter/go/internal/instance"
)

// launchAppHidden starts the installed Syncter app hidden in the menu bar and
// lets this CLI process exit; the app's in-process scheduler then owns work.
func launchAppHidden(dataDir string) error {
	bundle := installedAppBundle()
	if bundle == "" {
		return fmt.Errorf("Syncter is not installed; use `syncter daemon --headless` to run without the app")
	}
	if instance.Held(dataDir) {
		fmt.Println(alreadyRunningMenuBar)
		return nil
	}
	cmd := exec.Command("open", appOpenArgs(bundle)...)
	if out, err := cmd.CombinedOutput(); err != nil {
		return fmt.Errorf("start Syncter hidden: %v (%s)", err, strings.TrimSpace(string(out)))
	}
	return nil
}

// installedAppBundle finds the app bundle without side effects: the CLI's own
// bundle first, then LaunchServices' registered app, then the usual install
// folders. It never uses `open -R`, which reveals the app in Finder.
func installedAppBundle() string {
	if exe, err := os.Executable(); err == nil {
		if real, err := filepath.EvalSymlinks(exe); err == nil {
			const marker = ".app/Contents/Helpers/"
			if i := strings.Index(real, marker); i >= 0 {
				candidate := real[:i+len(".app")]
				if isMacAppBundle(candidate) {
					return candidate
				}
			}
		}
	}
	for _, candidate := range mdfindAppPaths(appdirs.AppID) {
		if isMacAppBundle(candidate) {
			return candidate
		}
	}
	if isMacAppBundle("/Applications/Syncter.app") {
		return "/Applications/Syncter.app"
	}
	if home, err := os.UserHomeDir(); err == nil && home != "" {
		if candidate := filepath.Join(home, "Applications", "Syncter.app"); isMacAppBundle(candidate) {
			return candidate
		}
	}
	return ""
}

func mdfindAppPaths(bundleID string) []string {
	query := fmt.Sprintf("kMDItemCFBundleIdentifier == '%s'", bundleID)
	out, err := exec.Command("mdfind", query).Output()
	if err != nil {
		return nil
	}
	var paths []string
	for _, line := range strings.Split(string(out), "\n") {
		if line = strings.TrimSpace(line); line != "" {
			paths = append(paths, line)
		}
	}
	return paths
}

// isMacAppBundle rejects iOS/simulator bundles that share the bundle id.
func isMacAppBundle(path string) bool {
	if path == "" || !strings.HasSuffix(path, ".app") {
		return false
	}
	if fi, err := os.Stat(path); err != nil || !fi.IsDir() {
		return false
	}
	fi, err := os.Stat(filepath.Join(path, "Contents", "MacOS"))
	return err == nil && fi.IsDir()
}

func appOpenArgs(bundle string) []string {
	return []string{"-g", "-j", bundle, "--args", "--hidden"}
}
