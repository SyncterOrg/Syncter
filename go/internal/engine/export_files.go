//go:build !js

package engine

import (
	"context"
	"encoding/json"

	"github.com/SyncterOrg/Syncter/go/internal/locations"
)

// ============================================================================
// FILES ACTIONS
// ============================================================================

// FilesNewFolder creates a folder inside a folder Location.
func FilesNewFolder(inputJSON string) string {
	var req struct {
		Parent string `json:"parent"`
		Name   string `json:"name"`
	}
	if err := json.Unmarshal([]byte(inputJSON), &req); err != nil {
		return encodeResponse(false, nil, "invalid JSON: "+err.Error(), "INVALID_INPUT")
	}
	parent, err := resolveLocation(req.Parent)
	if err != nil {
		return locationsFailure(err)
	}
	created, err := locations.NewFolder(context.Background(), engineSources{}, parent, req.Name)
	if err != nil {
		return locationsFailure(err)
	}
	locations.Default.Forget(created.ID)
	return encodeResponse(true, map[string]any{
		"id":        created.ID.Format(),
		"name":      created.Name(),
		"path":      created.ID.Rel,
		"is_folder": true,
	}, "", "")
}

// FilesRename gives an item a new name in its folder.
func FilesRename(inputJSON string) string {
	var req struct {
		ID   string `json:"id"`
		Name string `json:"name"`
	}
	if err := json.Unmarshal([]byte(inputJSON), &req); err != nil {
		return encodeResponse(false, nil, "invalid JSON: "+err.Error(), "INVALID_INPUT")
	}
	target, err := resolveLocation(req.ID)
	if err != nil {
		return locationsFailure(err)
	}
	renamed, err := locations.Rename(context.Background(), engineSources{}, target, req.Name)
	if err != nil {
		return locationsFailure(err)
	}
	locations.Default.Forget(target.ID)
	locations.Default.Forget(renamed.ID)
	return encodeResponse(true, map[string]any{
		"id":   renamed.ID.Format(),
		"name": renamed.Name(),
		"path": renamed.ID.Rel,
	}, "", "")
}

// FilesDelete removes an item: a local item goes to the system Trash, a storage
// item to that storage's own trash or is removed where it has none.
func FilesDelete(inputJSON string) string {
	var req struct {
		ID string `json:"id"`
	}
	if err := json.Unmarshal([]byte(inputJSON), &req); err != nil {
		return encodeResponse(false, nil, "invalid JSON: "+err.Error(), "INVALID_INPUT")
	}
	target, err := resolveLocation(req.ID)
	if err != nil {
		return locationsFailure(err)
	}
	err = locations.Delete(context.Background(), engineSources{}, target)
	locations.Default.Forget(target.ID) // a folder can be gone in part
	if err != nil {
		return locationsFailure(err)
	}
	return encodeResponse(true, nil, "", "")
}
