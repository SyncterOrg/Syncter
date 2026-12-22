//go:build js && wasm

package main

import (
	"github.com/SyncterOrg/Syncter/go/internal/ignore"
)

// detectIgnoreFilesFromJSON checks uploaded relative file paths for
// .gitignore/.stignore/.syncterignore presence (the wasm method
// "detectIgnoreFiles"), and the exclude patterns in "patterns".
func detectIgnoreFilesFromJSON(payload string) string {
	files, err := ignore.ParseDetectFilesRequest([]byte(payload))
	if err != nil {
		return encodeResponseJSON(false, nil, err.Error(), "INVALID_INPUT")
	}
	problems, err := ignore.CheckPatternsRequest([]byte(payload))
	if err != nil {
		return encodeResponseJSON(false, nil, err.Error(), "INVALID_INPUT")
	}
	result := ignore.DetectFiles(files)
	result.InvalidPatterns = problems
	return encodeResponseJSON(true, result, "", "")
}
