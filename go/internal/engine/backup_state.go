//go:build !js

package engine

import (
	"encoding/json"
	"sync"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/backend"
	"github.com/SyncterOrg/Syncter/go/internal/resticops"
	"github.com/restic/restic/pkg/client_adapter"
)

var (
	currentRcloneBackend  *backend.RcloneBackend
	currentBackendRemote  string
	currentBackendPath    string
	repoGeneration        uint64
	cachedRepo            *client_adapter.Repository
	cachedRepoPwd         string
	cachedRepoCompression string
	cachedKeyHint         string
	repoStateMu           sync.RWMutex

	errRepositoryNotInitialized = resticops.ErrRepositoryNotInitialized

	backupMu         sync.Mutex
	backupProgressMu sync.RWMutex
	backupProgress   = newIdleBackupProgress()
)

type BackupProgress struct {
	MessageType      string    `json:"message_type"`
	JobID            string    `json:"job_id"`
	Running          bool      `json:"running"`
	Phase            string    `json:"phase,omitempty"`
	SecondsElapsed   uint64    `json:"seconds_elapsed"`
	SecondsRemaining uint64    `json:"seconds_remaining"`
	PercentDone      float64   `json:"percent_done"`
	TotalFiles       uint64    `json:"total_files"`
	FilesDone        uint64    `json:"files_done"`
	TotalBytes       uint64    `json:"total_bytes"`
	BytesDone        uint64    `json:"bytes_done"`
	StartedAt        time.Time `json:"-"`
}

type backupRequest struct {
	Sources              []string                `json:"sources"`
	Password             string                  `json:"password"`
	Tags                 []string                `json:"tags"`
	IncludePatterns      []string                `json:"include_patterns"`
	ExcludePatterns      []string                `json:"exclude_patterns"`
	ExcludePaths         []string                `json:"exclude_paths"`
	ExcludeIfPresent     []string                `json:"exclude_if_present"`
	SkipIfUnchanged      bool                    `json:"skip_if_unchanged"`
	DryRun               bool                    `json:"dry_run"`
	OneFileSystem        bool                    `json:"one_file_system"`
	CaseInsensitiveMatch bool                    `json:"case_insensitive_match"`
	ExcludeLargerThan    string                  `json:"exclude_larger_than"`
	Compression          string                  `json:"compression"`
	UseFsSnapshot        bool                    `json:"use_fs_snapshot"`
	JobID                string                  `json:"job_id"`
	PreSkipped           []resticops.SourceIssue `json:"pre_skipped"`
	ExcludeRules         json.RawMessage         `json:"exclude_rules"`
	// Remote and Path name the repository this request runs on. A named
	// target uses its own parked connection and never replaces the current
	// app connection.
	Remote string `json:"remote"`
	Path   string `json:"path"`
}

// connectedTo reports whether the request's repository is still usable.
// A named target runs on its own parked connection, so a UI connection switch
// never fails it; an unnamed request uses the current connection.
func (req backupRequest) connectedTo() bool {
	return true
}

func newIdleBackupProgress() BackupProgress {
	return BackupProgress{MessageType: "status"}
}

func beginBackupProgress(phase, jobID string) {
	backupProgressMu.Lock()
	defer backupProgressMu.Unlock()
	backupProgress = BackupProgress{
		MessageType: "status",
		JobID:       jobID,
		Running:     true,
		Phase:       phase,
		StartedAt:   time.Now(),
	}
	refreshBackupProgressLocked()
}

func mutateBackupProgress(update func(*BackupProgress)) {
	backupProgressMu.Lock()
	defer backupProgressMu.Unlock()
	update(&backupProgress)
	refreshBackupProgressLocked()
}

func finishBackupProgress(phase string, percentOverride *float64) {
	backupProgressMu.Lock()
	defer backupProgressMu.Unlock()
	backupProgress.Running = false
	backupProgress.Phase = phase
	refreshBackupProgressLocked()
	if percentOverride != nil {
		backupProgress.PercentDone = *percentOverride
	}
	if !backupProgress.Running {
		backupProgress.SecondsRemaining = 0
	}
}

func snapshotBackupProgress() BackupProgress {
	backupProgressMu.RLock()
	defer backupProgressMu.RUnlock()
	progress := backupProgress
	if !progress.StartedAt.IsZero() {
		progress.SecondsElapsed = uint64(time.Since(progress.StartedAt).Seconds())
	}
	if !progress.Running {
		progress.SecondsRemaining = 0
	}
	return progress
}

func refreshBackupProgressLocked() {
	if backupProgress.StartedAt.IsZero() {
		backupProgress.PercentDone = 0
		backupProgress.SecondsElapsed = 0
		backupProgress.SecondsRemaining = 0
		return
	}

	backupProgress.SecondsElapsed = uint64(time.Since(backupProgress.StartedAt).Seconds())

	var percent float64
	if backupProgress.TotalBytes > 0 {
		percent = float64(backupProgress.BytesDone) / float64(backupProgress.TotalBytes)
	} else if backupProgress.TotalFiles > 0 {
		percent = float64(backupProgress.FilesDone) / float64(backupProgress.TotalFiles)
	}
	if percent < 0 {
		percent = 0
	}
	if percent > 1 {
		percent = 1
	}
	backupProgress.PercentDone = percent

	if !backupProgress.Running || percent <= 0 || percent >= 1 {
		backupProgress.SecondsRemaining = 0
		return
	}

	backupProgress.SecondsRemaining = uint64(
		(float64(backupProgress.SecondsElapsed) * (1 - percent)) / percent,
	)
}

// CurrentBackupProgress returns a lock-protected copy of the engine's backup
// progress for the scheduler and other in-process callers.
func CurrentBackupProgress() BackupProgress { return snapshotBackupProgress() }
