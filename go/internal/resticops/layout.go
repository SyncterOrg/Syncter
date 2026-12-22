package resticops

import (
	"context"
	"fmt"

	"github.com/SyncterOrg/Syncter/go/internal/backend"
	"github.com/restic/restic/pkg/client_adapter"
)

// LayoutStatus reports a repository's on-disk layout.
type LayoutStatus struct {
	// Layout is "standard" (readable by the restic CLI) or "legacy".
	Layout string `json:"layout"`
	// UpgradeAvailable is true while legacy files remain.
	UpgradeAvailable bool `json:"upgrade_available"`
}

// RepositoryLayout re-detects and reports the layout of be.
func RepositoryLayout(ctx context.Context, be *backend.RcloneBackend) (LayoutStatus, error) {
	layout, err := be.RefreshLayout(ctx)
	if err != nil {
		return LayoutStatus{}, err
	}
	legacy, err := be.HasLegacyFiles(ctx)
	if err != nil {
		return LayoutStatus{}, err
	}
	return LayoutStatus{Layout: layout.String(), UpgradeAvailable: legacy}, nil
}

// UpgradeLayout moves a legacy Syncter repository to the standard restic
// layout under an exclusive lock, so the restic CLI can open it. It is safe
// to run again after an interruption. Devices on Syncter versions without
// standard-layout support can no longer open the repository afterwards.
func UpgradeLayout(ctx context.Context, be *backend.RcloneBackend, repo *client_adapter.Repository, onProgress func(backend.MigrationProgress)) (backend.MigrationProgress, error) {
	unlock, ctx, err := Lock(ctx, repo, true)
	if err != nil {
		return backend.MigrationProgress{}, err
	}
	defer unlock()

	progress, err := be.MigrateToStandardLayout(ctx, onProgress)
	if err != nil {
		return progress, &Error{Code: "LAYOUT_UPGRADE_ERROR", Err: fmt.Errorf("upgrade repository layout: %w", err)}
	}
	return progress, nil
}
