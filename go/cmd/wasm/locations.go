//go:build js && wasm

package main

import (
	"context"
	"encoding/json"
	"errors"
	"strings"

	"github.com/SyncterOrg/Syncter/go/internal/locations"
	"github.com/SyncterOrg/Syncter/go/internal/rclone"
	fsconfig "github.com/rclone/rclone/fs/config"
)

// webSources is the web build's view of places: its rclone connections. The
// web has no folders on a device and no backup view here.
type webSources struct{}

func (webSources) LocalPlaces() map[string]string { return nil }

func (webSources) Remotes() []string {
	var out []string
	for _, name := range fsconfig.FileSections() {
		if name != "" && name != "local" {
			out = append(out, name)
		}
	}
	return out
}

func (webSources) RemoteType(remote string) string { return rclone.RemoteType(remote) }

func (webSources) Repositories() []locations.Repository { return nil }

func (webSources) Pair(string) (string, string, bool) { return "", "", false }

// locationsReadFileFromJSON returns the bytes of a file on a connection, up to
// max_bytes. The web has no copy on a device to point at, so the app opens the
// bytes instead. The call stops when cancelOperation names the local-copy kind.
func locationsReadFileFromJSON(payload string) (out string) {
	var req struct {
		ID       string `json:"id"`
		MaxBytes int64  `json:"max_bytes"`
	}
	if strings.TrimSpace(payload) != "" {
		if err := json.Unmarshal([]byte(payload), &req); err != nil {
			return encodeResponseJSON(false, nil, "invalid JSON: "+err.Error(), "INVALID_INPUT")
		}
	}
	r, err := locations.Resolve(req.ID, webSources{})
	if err != nil {
		return locationsFailureJSON(err)
	}
	ctx, done := cancellable(context.Background(), locations.LocalCopyKind)
	defer func() { out = done(out) }()
	body, err := locations.ReadFile(ctx, r, req.MaxBytes)
	if err != nil {
		return locationsFailureJSON(err)
	}
	return encodeResponseJSON(true, map[string]any{"bytes": body, "size": len(body)}, "", "")
}

func locationsFailureJSON(err error) string {
	var le *locations.Error
	if errors.As(err, &le) {
		return encodeResponseJSON(false, nil, le.Message, le.Code)
	}
	return encodeResponseJSON(false, nil, err.Error(), "LIST_ERROR")
}
