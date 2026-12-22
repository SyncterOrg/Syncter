//go:build !js

package engine

import (
	"os"
	"path/filepath"
	"sync"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/appdirs"
)

// decryptedMaxAge is how long a file taken out of a backup for opening,
// previewing or sharing stays on this device. The next start removes it.
const decryptedMaxAge = 24 * time.Hour

// decryptedRoot is the one folder for such files. Tests replace it.
var decryptedRoot = func() string { return filepath.Join(appdirs.CacheDir(), "decrypted") }

// decryptedFallback is used when decryptedRoot cannot be made: Android has no
// home folder, and the app gives it a temporary one.
func decryptedFallback() string { return filepath.Join(os.TempDir(), "syncter-cache", "decrypted") }

// cleanDecryptedOnce is for the command line tool and the background service:
// only the app calls SyncterConfigure.
var cleanDecryptedOnce sync.Once

// newDecryptedDir makes a folder of its own below <cache>/decrypted for files
// that leave a backup in plain form without a place chosen by the person.
func newDecryptedDir(pattern string) (string, error) {
	cleanDecryptedOnce.Do(func() { removeOldDecrypted(time.Now()) })
	root := decryptedRoot()
	if err := os.MkdirAll(root, 0o700); err != nil {
		root = decryptedFallback()
		if err := os.MkdirAll(root, 0o700); err != nil {
			return "", err
		}
	}
	return os.MkdirTemp(root, pattern)
}

// removeOldDecrypted deletes what earlier runs left in the decrypted folder.
func removeOldDecrypted(now time.Time) {
	for _, root := range []string{decryptedRoot(), decryptedFallback()} {
		entries, err := os.ReadDir(root)
		if err != nil {
			continue
		}
		for _, entry := range entries {
			if info, err := entry.Info(); err == nil && now.Sub(info.ModTime()) > decryptedMaxAge {
				_ = os.RemoveAll(filepath.Join(root, entry.Name()))
			}
		}
	}
}
