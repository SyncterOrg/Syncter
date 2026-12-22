package scheduler

import (
	"context"
	"encoding/json"
	"path/filepath"
	"strings"

	"github.com/SyncterOrg/Syncter/go/internal/engine"
	"github.com/SyncterOrg/Syncter/go/internal/ignore"
	"github.com/SyncterOrg/Syncter/go/internal/resticops"
	"github.com/SyncterOrg/Syncter/go/internal/session"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	"github.com/SyncterOrg/Syncter/go/internal/vault"
)

// EngineBackup backs repo up through the engine, resolving the repository's
// own target so the UI's current connection is never changed or reused.
func EngineBackup(st *store.Store, v *vault.Vault) BackupFunc {
	jobBackup := EngineBackupJob(st, v)
	return func(ctx context.Context, repo store.Repository, sources []string) (BackupResult, error) {
		return jobBackup(ctx, store.SyncJob{}, repo, sources)
	}
}

// EngineBackupJob is EngineBackup carrying the sync job id into the engine's
// backup request for job-scoped cancel and progress ownership.
func EngineBackupJob(st *store.Store, v *vault.Vault) BackupJobFunc {
	return func(ctx context.Context, job store.SyncJob, repo store.Repository, sources []string) (BackupResult, error) {
		r, err := session.Target(ctx, st, v, repo)
		if err != nil {
			return BackupResult{}, err
		}
		req := r.Target()
		req["sources"] = sources
		req["tags"] = []string{}
		req["exclude_patterns"] = []string{}
		req["exclude_paths"] = excludeBackupLocation(repo)
		req["exclude_rules"] = ignore.ParseRules(repo.ExcludeJSON)
		req["skip_if_unchanged"] = true
		req["dry_run"] = false
		if job.ID != "" {
			req["job_id"] = job.ID
		}
		compression := strings.TrimSpace(repo.DefaultCompression)
		if compression == "" {
			compression = "auto"
		}
		req["compression"] = compression

		resp := engine.RcloneBackupAdvancedContext(ctx, session.MustJSON(req))
		engine.RecordBackupRunStatus(repo.ID, resp)
		data, err := session.ParseEnvelope(resp)
		if err != nil {
			return BackupResult{}, err
		}
		var out struct {
			SnapshotID      string                  `json:"snapshot_id"`
			SnapshotSkipped bool                    `json:"snapshot_skipped"`
			FilesNew        float64                 `json:"files_new"`
			FilesChanged    float64                 `json:"files_changed"`
			DataAdded       float64                 `json:"data_added"`
			SkippedCount    int                     `json:"skipped_count"`
			Skipped         []resticops.SourceIssue `json:"skipped"`
			EmptySources    []string                `json:"empty_sources"`
			IgnoreProblems  []ignore.Problem        `json:"ignore_problems"`
			// The engine sends the count only when it capped the list.
			IgnoreProblemsCount int `json:"ignore_problems_count"`
		}
		if err := json.Unmarshal(data, &out); err != nil {
			return BackupResult{}, err
		}
		return BackupResult{
			SnapshotID:          out.SnapshotID,
			Skipped:             out.SnapshotSkipped,
			FilesNew:            int(out.FilesNew),
			FilesChanged:        int(out.FilesChanged),
			DataAdded:           int64(out.DataAdded),
			SkippedCount:        out.SkippedCount,
			SkippedFiles:        out.Skipped,
			EmptySources:        out.EmptySources,
			IgnoreProblems:      out.IgnoreProblems,
			IgnoreProblemsCount: out.IgnoreProblemsCount,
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
	// Slash form on every platform: the stored exclude path
	// reads the same everywhere, like a .gitignore line, and the matcher
	// accepts both separators on Windows.
	return []string{filepath.ToSlash(filepath.Clean(path))}
}
