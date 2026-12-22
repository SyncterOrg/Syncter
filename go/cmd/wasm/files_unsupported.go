//go:build js && wasm

package main

// filesUnsupportedMethods are the Files exports the web build does not offer: backup
// versions, pins, sync and restore jobs and the name index need a device or a
// backup view the web does not have.
var filesUnsupportedMethods = map[string]bool{
	"filesVersions":         true,
	"filesVersionsCancel":   true,
	"filesVersionsProgress": true,
	"filesPin":              true,
	"filesUnpin":            true,
	"filesPins":             true,
	"filesSetPinLimit":      true,
	"filesIndexOn":          true,
	"filesIndexOff":         true,
	"filesIndexRebuild":     true,
	"filesIndexCancel":      true,
	"filesIndexPlaces":      true,
	"filesSearch":           true,
	"filesForget":           true,
	"transfersAddSync":      true,
	"transfersAddRestore":   true,
	"locationsBackupToken":  true,
	"locationsLiveItem":     true,
}

// filesUnsupported answers a Files export the web build does not have.
func filesUnsupported() string {
	return encodeResponseJSON(false, nil, "This feature is not available in the web app.", "UNSUPPORTED_PLATFORM")
}
