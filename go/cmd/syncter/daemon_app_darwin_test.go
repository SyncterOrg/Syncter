//go:build darwin

package main

import (
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/instance"
)

func makeFakeApp(t *testing.T, bundle string) string {
	t.Helper()
	if err := os.MkdirAll(filepath.Join(bundle, "Contents", "MacOS"), 0o755); err != nil {
		t.Fatalf("make fake app: %v", err)
	}
	info := `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>org.syncter.app</string>
<key>CFBundleExecutable</key><string>Syncter</string>
</dict></plist>
`
	if err := os.WriteFile(filepath.Join(bundle, "Contents", "Info.plist"), []byte(info), 0o644); err != nil {
		t.Fatalf("write Info.plist: %v", err)
	}
	return bundle
}

func writeFakeTool(t *testing.T, dir, name, body string) string {
	t.Helper()
	path := filepath.Join(dir, name)
	if err := os.WriteFile(path, []byte("#!/bin/sh\n"+body+"\n"), 0o755); err != nil {
		t.Fatalf("write fake %s: %v", name, err)
	}
	return path
}

// TestLaunchAppHiddenStartsFakeBundleHidden uses a fake app bundle in a temp
// folder and fake mdfind/open tools, so no real app or Finder window opens.
func TestLaunchAppHiddenStartsFakeBundleHidden(t *testing.T) {
	home := t.TempDir()
	bundle := makeFakeApp(t, filepath.Join(home, "Applications", "Syncter.app"))
	binDir := t.TempDir()
	logPath := filepath.Join(t.TempDir(), "open-args.txt")
	writeFakeTool(t, binDir, "mdfind", "exit 0")
	writeFakeTool(t, binDir, "open", `printf '%s\n' "$@" > "$SYNCTER_TEST_OPEN_LOG"`)
	t.Setenv("HOME", home)
	t.Setenv("PATH", binDir)
	t.Setenv("SYNCTER_TEST_OPEN_LOG", logPath)

	if err := launchAppHidden(t.TempDir()); err != nil {
		t.Fatalf("launchAppHidden: %v", err)
	}
	raw, err := os.ReadFile(logPath)
	if err != nil {
		t.Fatalf("fake open did not run: %v", err)
	}
	want := strings.Join([]string{"-g", "-j", bundle, "--args", "--hidden"}, "\n") + "\n"
	if got := string(raw); got != want {
		t.Fatalf("open args = %q, want %q", got, want)
	}
}

func TestLaunchAppHiddenFindsMdfindBundle(t *testing.T) {
	root := t.TempDir()
	bundle := makeFakeApp(t, filepath.Join(root, "Somewhere", "Syncter.app"))
	binDir := t.TempDir()
	logPath := filepath.Join(t.TempDir(), "open-args.txt")
	writeFakeTool(t, binDir, "mdfind", `printf '%s\n' "$SYNCTER_TEST_MDFIND_PATH"`)
	writeFakeTool(t, binDir, "open", `printf '%s\n' "$@" > "$SYNCTER_TEST_OPEN_LOG"`)
	t.Setenv("HOME", t.TempDir())
	t.Setenv("PATH", binDir)
	t.Setenv("SYNCTER_TEST_MDFIND_PATH", bundle)
	t.Setenv("SYNCTER_TEST_OPEN_LOG", logPath)

	if err := launchAppHidden(t.TempDir()); err != nil {
		t.Fatalf("launchAppHidden: %v", err)
	}
	raw, err := os.ReadFile(logPath)
	if err != nil {
		t.Fatalf("fake open did not run: %v", err)
	}
	if lines := strings.Split(strings.TrimSpace(string(raw)), "\n"); len(lines) < 3 || lines[2] != bundle {
		t.Fatalf("open args = %q, want bundle %q", raw, bundle)
	}
}

func TestLaunchAppHiddenAlreadyRunningCopy(t *testing.T) {
	home := t.TempDir()
	makeFakeApp(t, filepath.Join(home, "Applications", "Syncter.app"))
	binDir := t.TempDir()
	logPath := filepath.Join(t.TempDir(), "open-args.txt")
	writeFakeTool(t, binDir, "mdfind", "exit 0")
	writeFakeTool(t, binDir, "open", `printf '%s\n' "$@" > "$SYNCTER_TEST_OPEN_LOG"`)
	t.Setenv("HOME", home)
	t.Setenv("PATH", binDir)
	t.Setenv("SYNCTER_TEST_OPEN_LOG", logPath)

	dataDir := t.TempDir()
	release, err := instance.Acquire(dataDir)
	if err != nil {
		t.Fatalf("Acquire: %v", err)
	}
	defer release()
	out, err := captureStdout(t, func() error { return launchAppHidden(dataDir) })
	if err != nil {
		t.Fatalf("launchAppHidden: %v", err)
	}
	if got := strings.TrimSpace(out); got != alreadyRunningMenuBar {
		t.Fatalf("already running output = %q, want %q", got, alreadyRunningMenuBar)
	}
	if _, err := os.Stat(logPath); !os.IsNotExist(err) {
		t.Fatalf("open ran while app lock was held (err=%v)", err)
	}
}

func TestLaunchAppHiddenNotInstalledCopy(t *testing.T) {
	if _, err := os.Stat("/Applications/Syncter.app"); err == nil {
		t.Skip("/Applications/Syncter.app exists on this machine")
	}
	binDir := t.TempDir()
	writeFakeTool(t, binDir, "mdfind", "exit 0")
	t.Setenv("HOME", t.TempDir())
	t.Setenv("PATH", binDir)
	err := launchAppHidden(t.TempDir())
	want := "Syncter is not installed; use `syncter daemon --headless` to run without the app"
	if err == nil || err.Error() != want {
		t.Fatalf("launchAppHidden not installed error = %v, want %q", err, want)
	}
}

func TestInstalledAppBundleRejectsIOSLayout(t *testing.T) {
	iosBundle := filepath.Join(t.TempDir(), "Runner.app")
	if err := os.MkdirAll(iosBundle, 0o755); err != nil {
		t.Fatal(err)
	}
	if isMacAppBundle(iosBundle) {
		t.Fatal("isMacAppBundle accepted an iOS bundle without Contents/MacOS")
	}
}
