package scheduler

import (
	"context"
	"encoding/json"
	"path/filepath"
	"strings"

	"github.com/SyncterOrg/Syncter/go/internal/engine"
	"github.com/SyncterOrg/Syncter/go/internal/session"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	"github.com/SyncterOrg/Syncter/go/internal/vault"
)

// EngineBackup backs repo up through the engine, connecting with its key from
// v. The engine holds one repository connection per process, so callers must
// not run backups concurrently.
func EngineBackup(st *store.Store, v *vault.Vault) BackupFunc {
	return func(ctx context.Context, repo store.Repository, sources []string) (BackupResult, error) {
		r, err := session.Connect(ctx, st, v, repo)
		if err != nil {
			return BackupResult{}, err
		}
		req := r.Target()
		req["sources"] = sources
		req["tags"] = []string{}
		req["exclude_patterns"] = []string{}
		req["exclude_paths"] = excludeBackupLocation(repo)
		req["skip_if_unchanged"] = true
		req["dry_run"] = false
		compression := strings.TrimSpace(repo.DefaultCompression)
		if compression == "" {
			compression = "auto"
		}
		req["compression"] = compression

		data, err := session.ParseEnvelope(
			engine.RcloneBackupAdvancedContext(ctx, session.MustJSON(req)))
		if err != nil {
			return BackupResult{}, err
		}
		var out struct {
			SnapshotID      string  `json:"snapshot_id"`
			SnapshotSkipped bool    `json:"snapshot_skipped"`
			FilesNew        float64 `json:"files_new"`
			FilesChanged    float64 `json:"files_changed"`
			DataAdded       float64 `json:"data_added"`
		}
		if err := json.Unmarshal(data, &out); err != nil {
			return BackupResult{}, err
		}
		return BackupResult{
			SnapshotID:   out.SnapshotID,
			Skipped:      out.SnapshotSkipped,
			FilesNew:     int(out.FilesNew),
			FilesChanged: int(out.FilesChanged),
			DataAdded:    int64(out.DataAdded),
		}, nil
	}
}

// excludeBackupLocation mirrors Dart excludeBackupLocation in
// frontend/lib/src/features/backup/domain/backup_plan.dart: only a local
// repository's own folder is excluded, so a backup never archives itself.
func excludeBackupLocation(repo store.Repository) []string {
	path := strings.TrimSpace(repo.Path)
	if repo.Type != "local" || path == "" {
		return []string{}
	}
	return []string{filepath.Clean(path)}
}
