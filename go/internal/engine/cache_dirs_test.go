//go:build !js

package engine

import (
	"os"
	"path/filepath"
)

// Tests never write to this computer's own cache or data folder.
func init() {
	deviceHostname = os.Hostname
	root := filepath.Join(os.TempDir(), "syncter-engine-test-decrypted")
	decryptedRoot = func() string { return root }
}
