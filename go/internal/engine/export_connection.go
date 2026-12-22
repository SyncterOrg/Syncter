//go:build !js

package engine

import (
	"context"
	"fmt"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/backend"
	"github.com/SyncterOrg/Syncter/go/internal/crash"
	"github.com/SyncterOrg/Syncter/go/internal/debuglog"
	"github.com/SyncterOrg/Syncter/go/internal/resticops"
	"github.com/restic/restic/pkg/client_adapter"
)

// ============================================================================
// RCLONE BACKEND EXPORTS — Connection Lifecycle
// ============================================================================

func RcloneConnect(remoteName string, path string) string {
	startedAt := time.Now()
	ctx := context.Background()

	rName := remoteName
	rPath := path

	debuglog.Printf("[DEBUG RcloneConnect] remote=%q path=%q", rName, rPath)

	// Validate inputs - path is always required, remoteName can be empty for local repos
	if rPath == "" {
		debuglog.Printf("[DEBUG RcloneConnect] ERROR: path is empty")
		return encodeResponse(false, nil,
			"path is required", "INVALID_INPUT")
	}

	// For local repos, use "local" as the remote name if empty
	effectiveRemote := rName
	if effectiveRemote == "" {
		effectiveRemote = "local"
	}
	debuglog.Printf("[DEBUG RcloneConnect] effectiveRemote=%q", effectiveRemote)

	repoStateMu.RLock()
	alreadyConnected := currentRcloneBackend != nil &&
		currentBackendRemote == effectiveRemote &&
		currentBackendPath == rPath
	repoStateMu.RUnlock()
	if alreadyConnected {
		debuglog.Printf("[DEBUG RcloneConnect] reusing existing backend")
		debugElapsed(startedAt, "RcloneConnect", "remote=%q path=%q reused=true", effectiveRemote, rPath)
		return encodeResponse(true, map[string]string{
			"status": "connected",
			"remote": effectiveRemote,
			"path":   rPath,
		}, "", "")
	}

	repoStateMu.Lock()
	if parked, ok := takeParkedLocked(repoKey(effectiveRemote, rPath)); ok {
		parkCurrentLocked()
		setCurrentLocked(effectiveRemote, rPath, parked)
		repoStateMu.Unlock()
		clearBrowseCaches()
		debugElapsed(startedAt, "RcloneConnect", "remote=%q path=%q parked=true opened=%v", effectiveRemote, rPath, parked.repo != nil)
		return encodeResponse(true, map[string]string{
			"status": "connected",
			"remote": effectiveRemote,
			"path":   rPath,
		}, "", "")
	}
	repoStateMu.Unlock()

	// Initialize backend
	b, err := backend.NewRcloneBackend(ctx, effectiveRemote, rPath)
	if err != nil {
		debuglog.Printf("[DEBUG RcloneConnect] NewRcloneBackend ERROR: %v", err)
		if isRemoteAuthExpiredError(err) {
			return encodeResponse(false, nil,
				remoteAuthExpiredMessage(effectiveRemote), "REMOTE_AUTH_EXPIRED")
		}
		return encodeResponse(false, nil,
			fmt.Sprintf("failed to connect: %v", err), "RCLONE_ERROR")
	}

	// Store for subsequent calls; the previous repository stays open (parked).
	repoStateMu.Lock()
	parkCurrentLocked()
	setCurrentLocked(effectiveRemote, rPath, parkedRepo{backend: b})
	repoStateMu.Unlock()
	clearBrowseCaches()
	debuglog.Printf("[DEBUG RcloneConnect] OK: backend set, remote=%q path=%q", effectiveRemote, rPath)
	debugElapsed(startedAt, "RcloneConnect", "remote=%q path=%q reused=false", effectiveRemote, rPath)

	return encodeResponse(true, map[string]string{
		"status": "connected",
		"remote": effectiveRemote,
		"path":   rPath,
	}, "", "")
}

func RcloneDisconnect() string {
	debuglog.Printf("[DEBUG RcloneDisconnect] was_connected=%v", currentRcloneBackend != nil)
	// The repository stays open (parked) for the next connect to it.
	repoStateMu.Lock()
	parkCurrentLocked()
	repoStateMu.Unlock()
	clearBrowseCaches()

	debuglog.Printf("[DEBUG RcloneDisconnect] backend parked")
	return encodeResponse(true, nil, "", "")
}

func RcloneInit(remoteName string, path string, password string) string {
	rName := remoteName
	rPath := path
	pwd := password
	ctx := context.Background()

	debuglog.Printf("[DEBUG RcloneInit] remote=%q path=%q pwd_len=%d", rName, rPath, len(pwd))

	// Normalize empty remote name to "local" (consistent with RcloneConnect)
	if rName == "" {
		rName = "local"
	}
	debuglog.Printf("[DEBUG RcloneInit] normalized: remote=%q path=%q pwd_len=%d", rName, rPath, len(pwd))
	// Path is required
	if rPath == "" {
		debuglog.Printf("[DEBUG RcloneInit] ERROR: path empty")
		return encodeResponse(false, nil, "path is required", "INVALID_INPUT")
	}

	// 1. Connect Backend
	b, err := backend.NewRcloneBackend(ctx, rName, rPath)
	if err != nil {
		debuglog.Printf("[DEBUG RcloneInit] NewRcloneBackend ERROR: %v", err)
		if isRemoteAuthExpiredError(err) {
			return encodeResponse(false, nil, remoteAuthExpiredMessage(rName), "REMOTE_AUTH_EXPIRED")
		}
		return encodeResponse(false, nil, fmt.Sprintf("failed to connect: %v", err), "CONNECT_ERROR")
	}
	debuglog.Printf("[DEBUG RcloneInit] backend created OK")

	// 2. Initialize repository
	repo, err := resticops.InitRepository(ctx, b, pwd)
	if err != nil {
		debuglog.Printf("[DEBUG RcloneInit] InitRepository ERROR: %v", err)
		if resticops.IsRepositoryExists(err) {
			return encodeResticError(err, fmt.Sprintf("init failed: %v", err), "REPOSITORY_EXISTS")
		}
		return encodeResticError(err, fmt.Sprintf("init failed: %v", err), "INIT_ERROR")
	}
	debuglog.Printf("[DEBUG RcloneInit] InitRepository OK: id=%s", repo.Config().ID)

	adoptNewRepository(rName, rPath, b, repo, pwd)

	return encodeResponse(true, map[string]string{
		"message": "repository initialized",
		"id":      repo.Config().ID,
	}, "", "")
}

// adoptNewRepository makes a repository RcloneInit just created the current
// connection. The first backup usually follows: it gets this unlocked
// repository (an empty index needs no loading), so it does not list keys,
// decrypt one and read the config again (~3 s on OneDrive), and the folders
// it writes to are created while the user is still on the next screen.
func adoptNewRepository(remote, path string, b *backend.RcloneBackend, repo *client_adapter.Repository, pwd string) {
	resticops.UseCache(repo, b, debuglog.Printf)
	var defaults client_adapter.Options // what InitRepository opened it with
	repoStateMu.Lock()
	parkCurrentLocked()
	removeParkedLocked(repoKey(remote, path))
	setCurrentLocked(remote, path, parkedRepo{
		backend:     b,
		repo:        repo,
		pwd:         pwd,
		compression: defaults.Compression.String(),
		keyHint:     client_adapter.RepositoryKeyID(repo).String(),
	})
	repoStateMu.Unlock()
	clearBrowseCaches()
	go func() {
		defer crash.Guard("backup folders")
		b.PrepareDirectories(context.Background())
	}()
}
