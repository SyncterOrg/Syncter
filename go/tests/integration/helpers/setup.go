package helpers

import (
	"fmt"
	"os"
	"sync"
	"testing"

	"github.com/rclone/rclone/fs/config"
)

var configOnce sync.Once

// InitTestRcloneConfig ensures a unique temp rclone config is used for each
// test session, so tests never interact with the user's real rclone config.
func InitTestRcloneConfig() {
	configOnce.Do(func() {
		configDir, err := os.MkdirTemp("", "syncter-rclone-config-*")
		if err != nil {
			panic(fmt.Sprintf("failed to create temp rclone config dir: %v", err))
		}
		os.Setenv("RCLONE_CONFIG", configDir+"/rclone.conf")
		os.Setenv("RCLONE_CONFIG_DIR", configDir)
	})
}

// ConfigureAndCleanup configures a rclone remote and schedules cleanup when
// the test finishes.
func ConfigureAndCleanup(t testing.TB, remoteName string, cfg map[string]string) {
	t.Helper()
	InitTestRcloneConfig()
	ConfigureRemoteFromMap(t, remoteName, cfg)
	t.Cleanup(func() { RemoveRemote(t, remoteName) })
}

// SaveConfig saves the current rclone config to disk.
func SaveConfig(_ testing.TB) {
	config.SaveConfig()
}
