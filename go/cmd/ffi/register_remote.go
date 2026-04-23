//go:build !js

package main

import "C"

import (
	"encoding/json"

	fsconfig "github.com/rclone/rclone/fs/config"
)

type registerRemoteInput struct {
	RemoteName string            `json:"remoteName"`
	Config     map[string]string `json:"config"`
}

// RcloneRegisterRemote writes an rclone remote config to disk, deriving all
// key-value pairs from the caller-supplied JSON map.
//
// Input JSON  : {"remoteName":"gdrive_abc","config":{"type":"drive","token":"...",...}}
// Output JSON : standard Response{success, error}
//
//export RcloneRegisterRemote
func RcloneRegisterRemote(inputJSON *C.char) *C.char {
	raw := C.GoString(inputJSON)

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

	for key, value := range input.Config {
		if err := fsconfig.SetValueAndSave(input.RemoteName, key, value); err != nil {
			return encodeResponse(false, nil,
				"failed to write config key '"+key+"': "+err.Error(), "CONFIG_ERROR")
		}
	}

	return encodeResponse(true, map[string]string{
		"remote": input.RemoteName,
	}, "", "")
}
