package foldersync

import (
	"context"
	"encoding/json"
	"errors"
	"math"
	"os"
	"path/filepath"
	"strings"

	"github.com/SyncterOrg/Syncter/go/internal/engine"
	"github.com/SyncterOrg/Syncter/go/internal/locations"
	"github.com/SyncterOrg/Syncter/go/internal/session"
	"github.com/SyncterOrg/Syncter/go/internal/store"
)

// endpoint is one side of a pair, decoded like SyncEndpoint.fromJson: kind
// is "remote" only when the JSON says so, anything else is "local", and
// missing strings are "". A remote side has RemoteName and Path, a local one
// LocalPath.
type endpoint struct {
	Kind       string `json:"kind"`
	RemoteName string `json:"remoteName"`
	Path       string `json:"path"`
	LocalPath  string `json:"localPath"`
}

// decodeEndpoints decodes a stored sources/destinations JSON array.
func decodeEndpoints(raw json.RawMessage) ([]endpoint, error) {
	text := strings.TrimSpace(string(raw))
	if text == "" || text == "null" {
		return []endpoint{}, nil
	}
	var list []endpoint
	if err := json.Unmarshal([]byte(text), &list); err != nil {
		return nil, err
	}
	if list == nil {
		return []endpoint{}, nil
	}
	for i := range list {
		if list[i].Kind != "remote" {
			list[i].Kind = "local"
		}
	}
	return list, nil
}

// buildRequest ports FolderSyncRunner._buildRequest. Every failure here is
// returned before any database write, as in the app.
func (r *Runner) buildRequest(
	ctx context.Context,
	pair store.SyncPair,
	runID, mode string,
	sources, destinations []endpoint,
	opts Options,
) (map[string]any, error) {
	registered := map[string]struct{}{}

	encodedSources := make([]map[string]any, 0, len(sources))
	for _, ep := range sources {
		encoded, err := r.encodeEndpoint(ctx, ep, registered)
		if err != nil {
			return nil, err
		}
		encodedSources = append(encodedSources, encoded)
	}
	encodedDestinations := make([]map[string]any, 0, len(destinations))
	for index, ep := range destinations {
		encoded, err := r.encodeDestination(ctx, pair, ep, index, registered)
		if err != nil {
			return nil, err
		}
		encodedDestinations = append(encodedDestinations, encoded)
	}

	twoWay := mode == "twoWay"
	filters := json.RawMessage(pair.Filters)
	if len(strings.TrimSpace(string(filters))) == 0 {
		filters = json.RawMessage("[]")
	}
	// Stored rule JSON may be empty, null or malformed after a bad write;
	// send a valid object for those cases so the engine request stays valid.
	excludeRules := json.RawMessage("{}")
	if trimmed := strings.TrimSpace(string(pair.ExcludeJSON)); trimmed != "" && trimmed != "null" && json.Valid([]byte(trimmed)) {
		excludeRules = json.RawMessage(trimmed)
	}
	maxDelete := pair.MaxDeleteCount
	if twoWay {
		maxDelete = int(math.Round(pair.MaxDeletePercent))
	}
	trashPath, trashRetentionDays := "", 0
	if pair.TrashEnabled {
		trashPath = pair.TrashPath
		trashRetentionDays = pair.TrashRetentionDays
	}

	stateDir := filepath.Join(r.workDir(), "guard", sanitizeID(pair.ID))
	if err := os.MkdirAll(stateDir, 0o700); err != nil {
		return nil, err
	}
	request := map[string]any{
		"stateDir":            stateDir,
		"runId":               runID,
		"mode":                mode,
		"sources":             encodedSources,
		"destinations":        encodedDestinations,
		"dryRun":              opts.DryRun,
		"allowEmptySide":      opts.AllowEmptySide,
		"filters":             filters,
		"exclude_rules":       excludeRules,
		"includeSourceFolder": !twoWay && pair.IncludeSourceFolder,
		"maxDelete":           maxDelete,
		"conflictSuffix":      pair.ConflictSuffix,
		"trashPath":           trashPath,
		"trashRetentionDays":  trashRetentionDays,
	}
	if twoWay {
		workdir := filepath.Join(r.workDir(), pair.ID)
		if err := os.MkdirAll(workdir, 0o700); err != nil {
			return nil, err
		}
		resyncMode := opts.ResyncMode
		if resyncMode == "" {
			resyncMode = "newer"
		}
		if !opts.Resync {
			resyncMode = "none"
		}
		request["resync"] = opts.Resync
		request["resyncMode"] = resyncMode
		request["conflictResolve"] = conflictResolve(pair.ConflictPolicy)
		request["conflictLoser"] = "num"
		request["workdir"] = workdir
		request["resilient"] = true
		request["recover"] = true
		request["maxLockSeconds"] = 120
	}
	return request, nil
}

// encodeEndpoint ports FolderSyncRunner._encodeEndpoint.
func (r *Runner) encodeEndpoint(
	ctx context.Context,
	ep endpoint,
	registered map[string]struct{},
) (map[string]any, error) {
	if ep.Kind == "local" {
		// Not trimmed: a folder name may start or end with a space.
		if strings.TrimSpace(ep.LocalPath) == "" {
			return nil, &Error{
				Code:    "EMPTY_SOURCE_PATH",
				Message: "A local sync folder is missing.",
			}
		}
		return map[string]any{"remote": "", "path": ep.LocalPath}, nil
	}

	remote, err := r.connectionRemote(ctx, ep, registered)
	if err != nil {
		return nil, err
	}
	return map[string]any{"remote": remote, "path": ep.Path}, nil
}

// connectionRemote registers the storage of a remote endpoint and returns its
// rclone remote. A connection of the app has a row under that name. A folder kept
// in Files may have none: its connection is known from its login only.
func (r *Runner) connectionRemote(ctx context.Context, ep endpoint, registered map[string]struct{}) (string, error) {
	remote := strings.TrimSpace(ep.RemoteName)
	if remote == "" {
		return "", &Error{
			Code:    "REMOTE_NOT_CONFIGURED",
			Message: "A remote sync endpoint is missing its connection.",
		}
	}
	connection, err := r.Store.Connection(remote)
	if errors.Is(err, store.ErrNotFound) {
		return r.loginRemote(remote)
	}
	if err != nil {
		return "", err
	}
	if _, ok := registered[connection.ID]; ok {
		return connection.ID, nil
	}
	registered[connection.ID] = struct{}{}
	config, err := session.ConfigMap(connection.RcloneConfig)
	if err != nil {
		return "", &Error{
			Code:    "INVALID_CONNECTION",
			Message: "The backend connection has invalid rclone config.",
		}
	}
	if err := r.registerRow(connection.ID, config); err != nil {
		return "", engineError("CONNECTION_REGISTER_FAILED", err)
	}
	return connection.ID, nil
}

// loginRemote registers remote from its login.
func (r *Runner) loginRemote(remote string) (string, error) {
	name, err := engine.StoredLoginRemote(r.Vault, remote, locations.ConnectionToken(remote), false)
	if err == nil {
		return name, nil
	}
	var ae *engine.AccessError
	if errors.As(err, &ae) && ae.Code == "LOGIN_NOT_FOUND" {
		return "", &Error{
			Code:    "CONNECTION_NOT_FOUND",
			Message: "Backend connection " + remote + " was not found.",
		}
	}
	return "", engineError("CONNECTION_REGISTER_FAILED", err)
}

// encodeDestination ports FolderSyncRunner._encodeDestination: the base
// endpoint, then the crypt remote wrapping it for an encrypted destination.
func (r *Runner) encodeDestination(
	ctx context.Context,
	pair store.SyncPair,
	ep endpoint,
	index int,
	registered map[string]struct{},
) (map[string]any, error) {
	base, err := r.encodeEndpoint(ctx, ep, registered)
	if err != nil {
		return nil, err
	}
	encryption := strings.ToLower(strings.TrimSpace(pair.EncryptionMode))
	if encryption == "none" {
		return base, nil
	}
	if encryption != "required" && encryption != "crypt" {
		return nil, &Error{
			Code:    "UNKNOWN_ENCRYPTION_MODE",
			Message: `Unknown encryption mode "` + pair.EncryptionMode + `".`,
		}
	}

	baseRemote := strings.TrimSpace(stringField(base, "remote"))
	basePath := stringField(base, "path")
	if baseRemote == "" {
		return nil, &Error{
			Code:    "ENCRYPTION_REQUIRES_REMOTE",
			Message: "Encrypted sync requires a remote backend connection.",
		}
	}
	cryptRemote, err := engine.PairCryptRemote(r.Vault, pair.ID, index, baseRemote, basePath, pair.LastRunID == "")
	if err != nil {
		return nil, engineError("ENCRYPTION_SETUP_FAILED", err)
	}
	return map[string]any{"remote": cryptRemote, "path": ""}, nil
}

// conflictResolve maps the pair's conflict policy to the engine's
// conflictResolve value.
func conflictResolve(policy string) string {
	switch strings.ToLower(strings.TrimSpace(policy)) {
	case "newer":
		return "newer"
	case "source":
		return "path1"
	case "destination", "dest":
		return "path2"
	default:
		return "none"
	}
}

// sanitizeID replaces every character outside [A-Za-z0-9_] with "_", like the
// Dart runner's RegExp('[^A-Za-z0-9_]') replacement.
func sanitizeID(id string) string {
	return strings.Map(func(r rune) rune {
		switch {
		case r >= 'a' && r <= 'z', r >= 'A' && r <= 'Z', r >= '0' && r <= '9', r == '_':
			return r
		default:
			return '_'
		}
	}, id)
}

// stringField reads a string value from an encoded endpoint map.
func stringField(m map[string]any, key string) string {
	value, _ := m[key].(string)
	return value
}

// engineError maps a failed engine call to an Error carrying the engine's
// own code when it has one.
func engineError(fallback string, err error) *Error {
	var engineErr *session.EngineError
	if errors.As(err, &engineErr) && engineErr.Code != "" {
		return &Error{Code: engineErr.Code, Message: engineErr.Message}
	}
	var accessErr *engine.AccessError
	if errors.As(err, &accessErr) {
		return &Error{Code: accessErr.Code, Message: accessErr.Message}
	}
	return &Error{Code: fallback, Message: err.Error()}
}
