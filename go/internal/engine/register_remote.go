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

// normalizeConfig obscures backend options marked as passwords before writing
// them to rclone's config, which stays in memory because the engine installs no
// config file. SetValueAndSave intentionally writes values
// verbatim, while rclone backends expect password options to contain values
// produced by obscure.Obscure. Values already in rclone's obscured format are
// preserved so callers can safely pass through persisted configurations.
func normalizeConfig(config map[string]string) (map[string]string, error) {
	remoteType := strings.TrimSpace(config["type"])
	remoteInfo, err := fs.Find(remoteType)
	if err != nil {
		return nil, fmt.Errorf("unknown remote type %q", remoteType)
	}

	passwordOptions := make(map[string]struct{})
	for _, option := range remoteInfo.Options {
		if option.IsPassword {
			passwordOptions[option.Name] = struct{}{}
		}
	}

	normalized := make(map[string]string, len(config))
	for key, value := range config {
		if _, isPassword := passwordOptions[key]; isPassword && value != "" {
			if _, err := obscure.Reveal(value); err != nil {
				value, err = obscure.Obscure(value)
				if err != nil {
					return nil, fmt.Errorf("failed to obscure config key %q: %w", key, err)
				}
			}
		}
		normalized[key] = value
	}
	return normalized, nil
}

// RcloneRegisterRemote writes an rclone remote config to disk, deriving all
// key-value pairs from the caller-supplied JSON map.
//
// Input JSON  : {"remoteName":"gdrive_abc","config":{"type":"drive","token":"...",...}}
// Output JSON : standard Response{success, error}
func RcloneRegisterRemote(inputJSON string) string {
	raw := inputJSON

	var input registerRemoteInput
	if err := json.Unmarshal([]byte(raw), &input); err != nil {
		return encodeResponse(false, nil,
			"invalid JSON: "+err.Error(), "INVALID_INPUT")
	}

	if input.RemoteName == "" {
		return encodeResponse(false, nil,
			"remoteName is required", "INVALID_INPUT")
	}

	if len(input.Config) == 0 {
		return encodeResponse(false, nil,
			"config map must not be empty", "INVALID_INPUT")
	}

	config, err := normalizeConfig(input.Config)
	if err != nil {
		return encodeResponse(false, nil, err.Error(), "CONFIG_ERROR")
	}

	if sameRemoteConfig(input.RemoteName, config) {
		return encodeResponse(true, map[string]string{"remote": input.RemoteName}, "", "")
	}
	dropOldLogin(input.RemoteName, config)
	defer renewRemoteConnections(input.RemoteName)

	for key, value := range config {
		if err := fsconfig.SetValueAndSave(input.RemoteName, key, value); err != nil {
			return encodeResponse(false, nil,
				"failed to write config key '"+key+"': "+err.Error(), "CONFIG_ERROR")
		}
	}

	return encodeResponse(true, map[string]string{
		"remote": input.RemoteName,
	}, "", "")
}
