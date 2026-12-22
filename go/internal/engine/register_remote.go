//go:build !js

package engine

import (
	"fmt"

	fsconfig "github.com/rclone/rclone/fs/config"
)

type registerRemoteInput struct {
	RemoteName string            `json:"remoteName"`
	Config     map[string]string `json:"config"`
}

// writeRemote makes config, with its passwords already hidden, the rclone
// section name. Values of an earlier section that config does not name go, so
// two logins never mix. The config stays in memory: the engine installs no
// config file.
func writeRemote(name string, config map[string]string) error {
	if sameRemoteConfig(name, config) {
		return nil
	}
	// Open connections to this remote were made with the old settings.
	defer renewRemoteConnections(name)

	data := fsconfig.LoadedData()
	for _, key := range data.GetKeyList(name) {
		if _, kept := config[key]; !kept {
			data.DeleteKey(name, key)
		}
	}
	for key, value := range config {
		if err := fsconfig.SetValueAndSave(name, key, value); err != nil {
			return fmt.Errorf("failed to write config key '%s': %w", key, err)
		}
	}
	return nil
}
