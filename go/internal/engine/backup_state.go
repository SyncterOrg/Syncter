//go:build !js

package engine

import (
	"context"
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
	backupCancelMu   sync.Mutex
	backupCancel     context.CancelFunc // set while a backup runs
	backupProgressMu sync.RWMutex
	backupProgress   = newIdleBackupProgress()
)

type backupProgressState struct {
	MessageType      string    `json:"message_type"`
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
	Sources              []string `json:"sources"`
	Password             string   `json:"password"`
	Tags                 []string `json:"tags"`
	IncludePatterns      []string `json:"include_patterns"`
	ExcludePatterns      []string `json:"exclude_patterns"`
	ExcludePaths         []string `json:"exclude_paths"`
	ExcludeIfPresent     []string `json:"exclude_if_present"`
	SkipIfUnchanged      bool     `json:"skip_if_unchanged"`
	DryRun               bool     `json:"dry_run"`
	OneFileSystem        bool     `json:"one_file_system"`
	CaseInsensitiveMatch bool     `json:"case_insensitive_match"`
	ExcludeLargerThan    string   `json:"exclude_larger_than"`
	Compression          string   `json:"compression"`
	UseFsSnapshot        bool     `json:"use_fs_snapshot"`
	// Remote and Path name the repository the caller connected to. When
	// set, the backup refuses to run if another connection replaced it.
	Remote string `json:"remote"`
	Path   string `json:"path"`
}

// connectedTo reports whether the request's repository (if it names one) is
// the connected one.
func (req backupRequest) connectedTo() bool {
	if req.Path == "" {
		return true
	}
	remote := req.Remote
	if remote == "" {
		remote = "local"
	}
	repoStateMu.RLock()
	defer repoStateMu.RUnlock()
	return currentBackendRemote == remote && currentBackendPath == req.Path
}

func newIdleBackupProgress() backupProgressState {
	return backupProgressState{MessageType: "status"}
}

func beginBackupProgress(phase string) {
	backupProgressMu.Lock()
	defer backupProgressMu.Unlock()
	backupProgress = backupProgressState{
		MessageType: "status",
		Running:     true,
		Phase:       phase,
		StartedAt:   time.Now(),
	}
	refreshBackupProgressLocked()
}

func mutateBackupProgress(update func(*backupProgressState)) {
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

func snapshotBackupProgress() backupProgressState {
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
