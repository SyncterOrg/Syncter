//go:build !js

package engine

import (
	"encoding/json"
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
// passwords also read as hidden ones and must not be taken for one. savedRow is
// for a config an earlier version left in the database, where both forms exist
// and only trying tells them apart.
func hidePasswords(config map[string]string, savedRow bool) (map[string]string, error) {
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
		if savedRow {
			if _, err := obscure.Reveal(value); err == nil {
				continue
			}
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

// RcloneRegisterRemote registers an rclone remote from a typed config.
//
// Input JSON  : {"remoteName":"gdrive_abc","config":{"type":"drive","token":"...",...}}
// Output JSON : standard Response{success, error}
func RcloneRegisterRemote(inputJSON string) string {
	var input registerRemoteInput
	if err := json.Unmarshal([]byte(inputJSON), &input); err != nil {
		return encodeResponse(false, nil,
			"invalid JSON: "+err.Error(), "INVALID_INPUT")
	}
	return registerConfig(input.RemoteName, input.Config, false)
}

// RegisterSavedRow registers a remote from the config of a database row that
// names no stored login.
func RegisterSavedRow(remote string, config map[string]string) error {
	return envelopeError(registerConfig(remote, config, true))
}

func registerConfig(remote string, config map[string]string, savedRow bool) string {
	if remote == "" {
		return encodeResponse(false, nil,
			"remoteName is required", "INVALID_INPUT")
	}
	if len(config) == 0 {
		return encodeResponse(false, nil,
			"config map must not be empty", "INVALID_INPUT")
	}
	hidden, err := hidePasswords(config, savedRow)
	if err != nil {
		return encodeResponse(false, nil, err.Error(), "CONFIG_ERROR")
	}
	// The section no longer comes from a login, so the next use of the login
	// registers it again.
	forgetLoginRemote(remote)
	if err := writeRemote(remote, hidden); err != nil {
		return encodeResponse(false, nil, err.Error(), "CONFIG_ERROR")
	}
	return encodeResponse(true, map[string]string{
		"remote": remote,
	}, "", "")
}
