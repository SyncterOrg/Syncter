//go:build !js

package engine

import (
	"github.com/SyncterOrg/Syncter/go/internal/ignore"
)

// DetectIgnoreFiles checks chosen local folders for .gitignore/.stignore/
// .syncterignore presence only (never file contents). The app calls it with
// recursive=false for the top level first, then recursive=true in the
// background. Exclude patterns in "patterns" are checked too: those that
// cannot be read come back in "invalid_patterns".
func DetectIgnoreFiles(inputJSON string) string {
	paths, recursive, err := ignore.ParseDetectLocalRequest([]byte(inputJSON))
	if err != nil {
		return encodeResponse(false, nil, err.Error(), "INVALID_INPUT")
	}
	problems, err := ignore.CheckPatternsRequest([]byte(inputJSON))
	if err != nil {
		return encodeResponse(false, nil, err.Error(), "INVALID_INPUT")
	}
	result := ignore.DetectLocal(paths, recursive)
	result.InvalidPatterns = problems
	return encodeResponse(true, result, "", "")
}
