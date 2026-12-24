//go:build !js

package engine

import (
	"io/fs"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"sync/atomic"
	"time"
)

// tempFolder holds the temporary files of the engine and of the libraries in
// it. No other program uses this name, so what a crash left in it is ours.
const tempFolder = "syncter-engine"

// leftoverAge is when a temporary file counts as left behind by a crash.
const leftoverAge = 24 * time.Hour

var ownTempDir atomic.Pointer[string]

// TempDir is the folder of the engine's temporary files, or empty before
// SyncterConfigure set one.
func TempDir() string {
	if dir := ownTempDir.Load(); dir != nil {
		return *dir
	}
	return ""
}

// useTempDir makes a folder of our own below parent the one for temporary
// files. The inherited TMPDIR may be outside the app sandbox (macOS apps
// started from a shell) or unset (Android, where Go falls back to
// /data/local/tmp).
func useTempDir(parent string) error {
	dir := filepath.Join(parent, tempFolder)
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return err
	}
	ownTempDir.Store(&dir)
	name := "TMPDIR"
	if runtime.GOOS == "windows" {
		name = "TMP"
	}
	return os.Setenv(name, dir)
}

// removeLeftovers deletes the temporary files of processes that crashed. In
// tempDir that is what rclone copies there before an upload, up to a whole
// file, and restic's pack files. A program started from here inherits the
// folder, so other names stay. In cacheDir it is what restic had not finished
// writing.
func removeLeftovers(tempDir, cacheDir string, now time.Time) {
	entries, _ := os.ReadDir(tempDir)
	for _, entry := range entries {
		path := filepath.Join(tempDir, entry.Name())
		ours := strings.HasPrefix(entry.Name(), "rclone") || strings.HasPrefix(entry.Name(), "restic-")
		if ours && now.Sub(lastChange(path)) > leftoverAge {
			_ = os.RemoveAll(path)
		}
	}
	if cacheDir == "" {
		return
	}
	_ = filepath.WalkDir(cacheDir, func(path string, entry fs.DirEntry, err error) error {
		if err != nil || !entry.Type().IsRegular() || !strings.HasPrefix(entry.Name(), "tmp-") {
			return nil
		}
		if info, err := entry.Info(); err == nil && now.Sub(info.ModTime()) > leftoverAge {
			_ = os.Remove(path)
		}
		return nil
	})
}

// lastChange is the newest change time of path and of everything in it.
func lastChange(path string) (newest time.Time) {
	_ = filepath.WalkDir(path, func(_ string, entry fs.DirEntry, err error) error {
		if err == nil {
			if info, err := entry.Info(); err == nil && info.ModTime().After(newest) {
				newest = info.ModTime()
			}
		}
		return nil
	})
	return newest
}
