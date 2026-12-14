package foldersync

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"path"
	"strings"

	"github.com/SyncterOrg/Syncter/go/internal/engine"
	"github.com/SyncterOrg/Syncter/go/internal/session"
	"github.com/SyncterOrg/Syncter/go/internal/store"
)

// conflictResolver is the engine seam for SyncResolveConflict. The fake
// engine in tests implements it; anything else falls back to the real
// export, so no Engine interface change is needed.
type conflictResolver interface {
	ResolveConflict(request map[string]any) (map[string]any, error)
}

// realConflictResolver is the production seam: the engine export decoded
// through the session envelope, like the other Engine entry points.
type realConflictResolver struct{}

func (realConflictResolver) ResolveConflict(request map[string]any) (map[string]any, error) {
	raw, err := session.ParseEnvelope(engine.SyncResolveConflict(session.MustJSON(request)))
	if err != nil {
		return nil, err
	}
	data := map[string]any{}
	if len(raw) > 0 {
		// A non-object payload carries no data: an empty map.
		_ = json.Unmarshal(raw, &data)
	}
	return data, nil
}

// ResolveConflict promotes the chosen conflict copy to the original path on
// both endpoints and removes the sibling conflict files, then records the
// resolution. It is the port of FolderSyncRunner.resolveConflict.
func (r *Runner) ResolveConflict(ctx context.Context, pairID, conflictID, choice string) error {
	switch choice {
	case "local", "remote", "both":
	default:
		return &Error{
			Code:    "INVALID_CONFLICT_CHOICE",
			Message: "Conflict choice must be local, remote or both.",
		}
	}
	pair, err := r.Store.SyncPair(pairID)
	if err != nil {
		if errors.Is(err, store.ErrNotFound) {
			return &Error{Code: "PAIR_NOT_FOUND", Message: "Sync pair not found."}
		}
		return err
	}
	sources, err := decodeEndpoints(pair.Sources)
	if err != nil {
		return err
	}
	destinations, err := decodeEndpoints(pair.Destinations)
	if err != nil {
		return err
	}
	if len(sources) == 0 || len(destinations) == 0 {
		return &Error{
			Code:    "NO_ENDPOINTS",
			Message: "The pair has no source or destination.",
		}
	}
	conflicts, err := r.Store.SyncConflicts(pair.ID)
	if err != nil {
		return err
	}
	var conflict *store.SyncConflict
	for i := range conflicts {
		if conflicts[i].ID == conflictID {
			conflict = &conflicts[i]
			break
		}
	}
	if conflict == nil {
		return fmt.Errorf("sync conflict %q: %w", conflictID, store.ErrNotFound)
	}

	registered := map[string]struct{}{}
	source, err := r.encodeEndpoint(ctx, sources[0], registered)
	if err != nil {
		return err
	}
	sourcePath := strings.TrimSpace(stringField(source, "path"))
	destination := destinations[0]
	destination.Path = combineDestinationPath(
		destination.Path, sourcePath, pair.IncludeSourceFolder)
	mappedDestination, err := r.encodeDestination(ctx, pair, destination, 0, registered)
	if err != nil {
		return err
	}

	request := map[string]any{
		"source":         source,
		"destination":    mappedDestination,
		"path":           conflict.Path,
		"choice":         choice,
		"conflictSuffix": pair.ConflictSuffix,
	}
	resolver, ok := r.engine().(conflictResolver)
	if !ok {
		resolver = realConflictResolver{}
	}
	if _, err := resolver.ResolveConflict(request); err != nil {
		return engineError("CONFLICT_RESOLVE_FAILED", err)
	}
	// The app stores the choice as the resolution after a successful keep.
	return r.Store.ResolveSyncConflict(conflict.ID, choice)
}

// combineDestinationPath ports FolderSyncRunner._combineDestinationPath:
// rclone paths are posix even on Windows clients.
func combineDestinationPath(destinationPath, sourcePath string, includeSourceFolder bool) string {
	dest := path.Clean(strings.ReplaceAll(strings.TrimSpace(destinationPath), `\`, "/"))
	if dest == "." {
		dest = ""
	}
	if !includeSourceFolder {
		return dest
	}
	base := path.Base(strings.ReplaceAll(sourcePath, `\`, "/"))
	if base == "." || base == "/" {
		return dest
	}
	if dest == "" {
		return base
	}
	return path.Join(dest, base)
}
