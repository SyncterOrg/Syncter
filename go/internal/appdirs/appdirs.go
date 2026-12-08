// Package appdirs locates the Syncter desktop app's local data directories.
package appdirs

import (
	"os"
	"path/filepath"
	"runtime"
)

// AppID is the application identifier used in platform data paths.
const AppID = "org.syncter.app"

// DataDir returns the directory where the Syncter desktop app stores its
// local data.
//
// The SYNCTER_DATA_DIR environment variable, when non-empty, wins. Otherwise
// the platform convention is used: the macOS container or Application
// Support directory, the XDG data home on Linux and other unix systems, and
// the Roaming AppData directory on Windows.
func DataDir() string {
	if v := os.Getenv("SYNCTER_DATA_DIR"); v != "" {
		return v
	}
	home, _ := os.UserHomeDir()
	switch runtime.GOOS {
	case "darwin":
		candidates := []string{
			filepath.Join(home, "Library/Containers", AppID, "Data/Library/Application Support", AppID),
			filepath.Join(home, "Library/Application Support", AppID),
		}
		for _, candidate := range candidates {
			if fi, err := os.Stat(candidate); err == nil && fi.IsDir() {
				return candidate
			}
		}
		return candidates[0]
	case "windows":
		return filepath.Join(os.Getenv("APPDATA"), "Syncter", "Syncter")
	default:
		base := os.Getenv("XDG_DATA_HOME")
		if base == "" {
			base = filepath.Join(home, ".local/share")
		}
		return filepath.Join(base, AppID)
	}
}

// DatabasePath returns the path of the Syncter SQLite database.
func DatabasePath() string { return filepath.Join(DataDir(), "syncter.sqlite") }

// VaultPath returns the path of the encrypted vault file.
func VaultPath() string { return filepath.Join(DataDir(), "syncter-vault.json") }

// ControlPath returns the path of the control file.
func ControlPath() string { return filepath.Join(DataDir(), "control.json") }

// CacheDir returns the directory for cached data.
func CacheDir() string {
	if dir, err := os.UserCacheDir(); err == nil {
		return filepath.Join(dir, "syncter")
	}
	return filepath.Join(os.TempDir(), "syncter-cache")
}
