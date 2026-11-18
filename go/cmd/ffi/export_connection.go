//go:build !js

package main

import (
	"C"
	"context"
	"fmt"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/backend"
	"github.com/SyncterOrg/Syncter/go/internal/debuglog"
	"github.com/SyncterOrg/Syncter/go/internal/resticops"
	"github.com/restic/restic/pkg/client_adapter"
)

// ============================================================================
// RCLONE BACKEND EXPORTS — Connection Lifecycle
// ============================================================================

//export RcloneConnect
func RcloneConnect(remoteName *C.char, path *C.char) *C.char {
	startedAt := time.Now()
	ctx := context.Background()

	rName := C.GoString(remoteName)
	rPath := C.GoString(path)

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

	// Store for subsequent calls; invalidate repo cache (new backend = new index)
	repoStateMu.Lock()
	currentRcloneBackend = b
	currentBackendRemote = effectiveRemote
	currentBackendPath = rPath
	repoGeneration++
	cachedRepo = nil
	cachedRepoPwd = ""
	cachedRepoCompression = ""
	cachedKeyHint = ""
	repoStateMu.Unlock()

	// Clear snapshot/tree/extract caches — they belong to the old backend.
	snapshotCacheMu.Lock()
	snapshotCache = map[snapshotCacheKey]*client_adapter.Snapshot{}
	snapshotCacheMu.Unlock()
	treeCacheMu.Lock()
	treeCache = map[treeCacheKey]*client_adapter.Tree{}
	treeCacheMu.Unlock()
	extractedFileMu.Lock()
	extractedFileCache = map[string]string{}
	extractedFileMu.Unlock()
	debuglog.Printf("[DEBUG RcloneConnect] OK: backend set, remote=%q path=%q", effectiveRemote, rPath)
	debugElapsed(startedAt, "RcloneConnect", "remote=%q path=%q reused=false", effectiveRemote, rPath)

	return encodeResponse(true, map[string]string{
		"status": "connected",
		"remote": effectiveRemote,
		"path":   rPath,
	}, "", "")
}

//export RcloneDisconnect
func RcloneDisconnect() *C.char {
	debuglog.Printf("[DEBUG RcloneDisconnect] was_connected=%v", currentRcloneBackend != nil)
	repoStateMu.Lock()
	currentRcloneBackend = nil
	currentBackendRemote = ""
	currentBackendPath = ""
	repoGeneration++
	cachedRepo = nil
	cachedRepoPwd = ""
	cachedRepoCompression = ""
	cachedKeyHint = ""
	repoStateMu.Unlock()

	// Clear snapshot/tree/extract caches — they belong to the old backend.
	snapshotCacheMu.Lock()
	snapshotCache = map[snapshotCacheKey]*client_adapter.Snapshot{}
	snapshotCacheMu.Unlock()
	treeCacheMu.Lock()
	treeCache = map[treeCacheKey]*client_adapter.Tree{}
	treeCacheMu.Unlock()
	extractedFileMu.Lock()
	extractedFileCache = map[string]string{}
	extractedFileMu.Unlock()

	debuglog.Printf("[DEBUG RcloneDisconnect] backend cleared")
	return encodeResponse(true, nil, "", "")
}

//export RcloneInit
func RcloneInit(remoteName *C.char, path *C.char, password *C.char) *C.char {
	rName := C.GoString(remoteName)
	rPath := C.GoString(path)
	pwd := C.GoString(password)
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
		return encodeResticError(err, fmt.Sprintf("init failed: %v", err), "INIT_ERROR")
	}
	debuglog.Printf("[DEBUG RcloneInit] InitRepository OK: id=%s", repo.Config().ID)

	repoStateMu.Lock()
	currentRcloneBackend = b
	currentBackendRemote = rName
	currentBackendPath = rPath
	repoGeneration++
	cachedRepo = nil
	cachedRepoPwd = ""
	cachedRepoCompression = ""
	cachedKeyHint = ""
	repoStateMu.Unlock()

	snapshotCacheMu.Lock()
	snapshotCache = map[snapshotCacheKey]*client_adapter.Snapshot{}
	snapshotCacheMu.Unlock()
	treeCacheMu.Lock()
	treeCache = map[treeCacheKey]*client_adapter.Tree{}
	treeCacheMu.Unlock()

	return encodeResponse(true, map[string]string{
		"message": "repository initialized",
		"id":      repo.Config().ID,
	}, "", "")
}
