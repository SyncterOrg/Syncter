//go:build !js

package engine

import (
	"fmt"
	"strings"

	"github.com/rclone/rclone/fs"
	fsconfig "github.com/rclone/rclone/fs/config"
	"github.com/rclone/rclone/fs/config/obscure"
)

type registerRemoteInput struct {
	RemoteName string            `json:"remoteName"`
	Config     map[string]string `json:"config"`
}

// hidePasswords returns config with every password option of its backend in
// rclone's hidden form, which rclone expects in its config. A password somebody
// typed is hidden exactly once: the hidden form carries no mark, so many plain
// passwords also read as hidden ones and must not be taken for one.
func hidePasswords(config map[string]string) (map[string]string, error) {
	remoteType := strings.TrimSpace(config["type"])
	remoteInfo, err := fs.Find(remoteType)
	if err != nil {
		return nil, fmt.Errorf("unknown remote type %q", remoteType)
	}
	out := make(map[string]string, len(config))
	for key, value := range config {
		out[key] = value
	}
	for _, option := range remoteInfo.Options {
		value := out[option.Name]
		if !option.IsPassword || value == "" {
			continue
		}
		hidden, err := obscure.Obscure(value)
		if err != nil {
			return nil, fmt.Errorf("failed to obscure config key %q: %w", option.Name, err)
		}
		out[option.Name] = hidden
	}
	return out, nil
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
