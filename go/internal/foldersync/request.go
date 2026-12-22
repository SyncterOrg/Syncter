package foldersync

import (
	"context"
	"encoding/json"
	"errors"
	"math"
	"os"
	"path/filepath"
	"strconv"
	"strings"

	"github.com/SyncterOrg/Syncter/go/internal/session"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	"github.com/SyncterOrg/Syncter/go/internal/vault"
)

// vaultLockedMessage is the app's VAULT_LOCKED text.
const vaultLockedMessage = "Unlock the vault to create the folder-sync encryption key."

// endpoint is one side of a pair, decoded like SyncEndpoint.fromJson: kind
// is "remote" only when the JSON says so, anything else is "local", and
// missing strings are "".
type endpoint struct {
	Kind         string `json:"kind"`
	ConnectionID string `json:"connectionId"`
	RemoteName   string `json:"remoteName"`
	Path         string `json:"path"`
	LocalPath    string `json:"localPath"`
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
		path := strings.TrimSpace(ep.LocalPath)
		if path == "" {
			path = strings.TrimSpace(ep.Path)
		}
		if path == "" {
			return nil, &Error{
				Code:    "EMPTY_SOURCE_PATH",
				Message: "A local sync folder is missing.",
			}
		}
		return map[string]any{"remote": "", "path": path}, nil
	}

	remote := strings.TrimSpace(ep.RemoteName)
	connectionID := strings.TrimSpace(ep.ConnectionID)
	if connectionID != "" {
		connection, err := r.Store.Connection(connectionID)
		if err != nil {
			if errors.Is(err, store.ErrNotFound) {
				return nil, &Error{
					Code:    "CONNECTION_NOT_FOUND",
					Message: "Backend connection " + connectionID + " was not found.",
				}
			}
			return nil, err
		}
		remote = connection.ID
		if _, ok := registered[remote]; !ok {
			registered[remote] = struct{}{}
			config, err := session.ConfigMap(connection.RcloneConfig)
			if err != nil {
				return nil, &Error{
					Code:    "INVALID_CONNECTION",
					Message: "The backend connection has invalid rclone config.",
				}
			}
			config, err = session.FreshConfig(ctx, r.Store, config, false, func(raw string) error {
				return r.Store.UpdateConnectionRcloneConfig(connection.ID, raw)
			})
			if err != nil {
				return nil, err
			}
			if err := r.registerRemote(remote, config); err != nil {
				return nil, engineError("CONNECTION_REGISTER_FAILED", err)
			}
		}
	}
	if remote == "" {
		return nil, &Error{
			Code:    "REMOTE_NOT_CONFIGURED",
			Message: "A remote sync endpoint is missing its connection.",
		}
	}
	return map[string]any{"remote": remote, "path": strings.TrimSpace(ep.Path)}, nil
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
	basePath := strings.TrimSpace(stringField(base, "path"))
	if baseRemote == "" {
		return nil, &Error{
			Code:    "ENCRYPTION_REQUIRES_REMOTE",
			Message: "Encrypted sync requires a remote backend connection.",
		}
	}
	if r.Vault == nil {
		return nil, &Error{Code: "VAULT_LOCKED", Message: vaultLockedMessage}
	}
	keyName := "folder_sync_crypt_key::" + pair.ID
	key := ""
	if value, ok := r.Vault.Setting(keyName); ok {
		key = strings.TrimSpace(toString(value))
	}
	if key == "" {
		if !r.Vault.Unlocked() {
			return nil, &Error{Code: "VAULT_LOCKED", Message: vaultLockedMessage}
		}
		key = vault.GenerateBackupKey()
		if err := r.Vault.SetSetting(keyName, key); err != nil {
			return nil, err
		}
	}

	cryptRemote := "syncter_" + sanitizeID(pair.ID) + "_" + strconv.Itoa(index) + "_crypt"
	remoteSpec := baseRemote + ":"
	if basePath != "" {
		remoteSpec += basePath
	}
	if err := r.registerRemote(cryptRemote, map[string]string{
		"type":                      "crypt",
		"remote":                    remoteSpec,
		"password":                  key,
		"filename_encryption":       "standard",
		"directory_name_encryption": "true",
		"filename_encoding":         "base64",
		"suffix":                    "none",
	}); err != nil {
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
	return &Error{Code: fallback, Message: err.Error()}
}
