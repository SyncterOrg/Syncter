//go:build !js

package main

import (
	"C"
	"context"
	"encoding/json"
	"fmt"
	"runtime"
	"sort"
	"strings"
	"sync"

	"github.com/SyncterOrg/Syncter/go/internal/backend"
	"github.com/SyncterOrg/Syncter/go/internal/debuglog"
	"github.com/SyncterOrg/Syncter/go/internal/resticops"
	"github.com/restic/restic/pkg/client_adapter"
)

type resticCopyRequest struct {
	SourceRemote        string   `json:"source_remote"`
	SourcePath          string   `json:"source_path"`
	SourcePassword      string   `json:"source_password"`
	DestinationRemote   string   `json:"destination_remote"`
	DestinationPath     string   `json:"destination_path"`
	DestinationPassword string   `json:"destination_password"`
	SnapshotIDs         []string `json:"snapshot_ids"`
	Host                string   `json:"host"`
	Path                string   `json:"path"`
	Tags                []string `json:"tags"`
}

type resticCopyResponse struct {
	Copied  []client_adapter.CopiedSnapshot `json:"copied"`
	Skipped []string                        `json:"skipped"`
	Stats   client_adapter.CopyStats        `json:"stats"`
}

var copyProgressMu sync.Mutex
var copyProgress = struct {
	Active bool
	Stats  client_adapter.CopyStats
}{}
var copyCancelMu sync.Mutex
var copyCancel context.CancelFunc

func setCopyProgress(stats client_adapter.CopyStats) {
	copyProgressMu.Lock()
	defer copyProgressMu.Unlock()
	copyProgress.Stats = stats
}

func beginCopy() bool {
	copyProgressMu.Lock()
	defer copyProgressMu.Unlock()
	if copyProgress.Active {
		return false
	}
	copyProgress = struct {
		Active bool
		Stats  client_adapter.CopyStats
	}{Active: true}
	return true
}

func endCopy() {
	copyProgressMu.Lock()
	defer copyProgressMu.Unlock()
	copyProgress.Active = false
}

func copyProgressActive() bool {
	copyProgressMu.Lock()
	defer copyProgressMu.Unlock()
	return copyProgress.Active
}

func copyLockName(remote, repoPath string) string {
	name := normalizeSyncRemote(remote) + ":" + normalizeSyncPath(repoPath)
	if runtime.GOOS == "darwin" || runtime.GOOS == "windows" {
		name = strings.ToLower(name)
	}
	return name
}

func sameCopyRepository(srcRemote, srcPath, dstRemote, dstPath string) bool {
	return copyLockName(srcRemote, srcPath) == copyLockName(dstRemote, dstPath)
}

func openCopyRepository(ctx context.Context, remote, path, password string) (*client_adapter.Repository, error) {
	be, err := backend.NewRcloneBackend(ctx, strings.TrimSpace(remote), strings.TrimSpace(path))
	if err != nil {
		return nil, fmt.Errorf("open backend: %w", err)
	}
	repo, err := client_adapter.NewRepository(be.ForRepository(), client_adapter.Options{})
	if err != nil {
		return nil, fmt.Errorf("open repository: %w", err)
	}
	if err := repo.SearchKey(ctx, password, 10, ""); err != nil {
		return nil, fmt.Errorf("unlock repository: %w", err)
	}
	resticops.UseCache(repo, be, debuglog.Printf)
	// The index is loaded by the caller once the repository is locked.
	return repo, nil
}

func runResticCopy(req *resticCopyRequest) (*resticCopyResponse, error) {
	if !beginCopy() {
		return nil, fmt.Errorf("another snapshot copy is already running")
	}
	defer endCopy()
	ctx, cancel := context.WithCancel(context.Background())
	copyCancelMu.Lock()
	copyCancel = cancel
	copyCancelMu.Unlock()
	defer func() {
		cancel()
		copyCancelMu.Lock()
		copyCancel = nil
		copyCancelMu.Unlock()
	}()
	if strings.TrimSpace(req.SourcePath) == "" || strings.TrimSpace(req.DestinationPath) == "" {
		return nil, fmt.Errorf("source_path and destination_path are required")
	}
	if sameCopyRepository(
		req.SourceRemote, req.SourcePath,
		req.DestinationRemote, req.DestinationPath,
	) {
		return nil, fmt.Errorf("source and destination repositories must differ")
	}

	src, err := openCopyRepository(ctx, req.SourceRemote, req.SourcePath, req.SourcePassword)
	if err != nil {
		return nil, fmt.Errorf("source: %w", err)
	}
	dst, err := openCopyRepository(ctx, req.DestinationRemote, req.DestinationPath, req.DestinationPassword)
	if err != nil {
		return nil, fmt.Errorf("destination: %w", err)
	}

	// Like `restic copy`, both repositories take non-exclusive locks: that
	// keeps prune/forget from removing data underneath the copy while still
	// allowing backups to either repository. Locks are taken in a stable
	// order, and each lock context derives from the previous one, so losing
	// either lock cancels the copy.
	type copyLock struct {
		name string
		repo *client_adapter.Repository
	}
	locks := []copyLock{
		{name: copyLockName(req.SourceRemote, req.SourcePath), repo: src},
		{name: copyLockName(req.DestinationRemote, req.DestinationPath), repo: dst},
	}
	sort.Slice(locks, func(i, j int) bool { return locks[i].name < locks[j].name })
	for _, lock := range locks {
		unlock, lockCtx, err := client_adapter.NewSharedLock(ctx, lock.repo, client_adapter.RepositoryLockRetry, nil)
		if err != nil {
			return nil, fmt.Errorf("lock repository %s: %w", lock.name, err)
		}
		defer unlock()
		ctx = lockCtx
	}

	// Load the indexes only now: the copy skips blobs the destination index
	// already lists, so an index read before locking could still list blobs
	// that a prune removed in the meantime.
	if err := src.LoadIndex(ctx, nil); err != nil {
		return nil, fmt.Errorf("source: load repository index: %w", err)
	}
	if err := dst.LoadIndex(ctx, nil); err != nil {
		return nil, fmt.Errorf("destination: load repository index: %w", err)
	}

	existing := make(map[string]bool)
	if err := client_adapter.ForAllSnapshots(ctx, dst, nil, func(id client_adapter.ID, sn *client_adapter.Snapshot, err error) error {
		if err != nil {
			return nil
		}
		existing[id.String()] = true
		if sn.Original != nil {
			existing[sn.Original.String()] = true
		}
		return nil
	}); err != nil {
		return nil, fmt.Errorf("list destination snapshots: %w", err)
	}

	var ids []client_adapter.ID
	var skipped []string
	if len(req.SnapshotIDs) > 0 {
		for _, raw := range req.SnapshotIDs {
			id, err := client_adapter.ParseID(strings.TrimSpace(raw))
			if err != nil {
				return nil, fmt.Errorf("invalid snapshot id %q: %w", raw, err)
			}
			if existing[id.String()] {
				skipped = append(skipped, id.String())
				continue
			}
			ids = append(ids, id)
		}
	} else {
		if err := client_adapter.ForAllSnapshots(ctx, src, nil, func(id client_adapter.ID, sn *client_adapter.Snapshot, err error) error {
			if err != nil || sn == nil {
				return nil
			}
			if req.Host != "" && sn.Hostname != req.Host {
				return nil
			}
			if req.Path != "" {
				found := false
				for _, p := range sn.Paths {
					if p == req.Path || strings.HasPrefix(p, strings.TrimSuffix(req.Path, "/")+"/") {
						found = true
						break
					}
				}
				if !found {
					return nil
				}
			}
			for _, wanted := range req.Tags {
				has := false
				for _, tag := range sn.Tags {
					if tag == wanted {
						has = true
						break
					}
				}
				if !has {
					return nil
				}
			}
			if existing[id.String()] {
				skipped = append(skipped, id.String())
				return nil
			}
			ids = append(ids, id)
			return nil
		}); err != nil {
			return nil, fmt.Errorf("list source snapshots: %w", err)
		}
	}

	copied, stats, err := client_adapter.CopySnapshotsWithProgress(ctx, src, dst, ids, setCopyProgress)
	if err != nil {
		return nil, err
	}
	return &resticCopyResponse{Copied: copied, Skipped: skipped, Stats: stats}, nil
}

//export ResticCopyCancel
func ResticCopyCancel() *C.char {
	copyCancelMu.Lock()
	cancel := copyCancel
	copyCancelMu.Unlock()
	if cancel == nil {
		return encodeResponse(false, nil, "no copy is running", "NOT_RUNNING")
	}
	cancel()
	return encodeResponse(true, map[string]bool{"cancelled": true}, "", "")
}

//export ResticCopyProgress
func ResticCopyProgress() *C.char {
	copyProgressMu.Lock()
	defer copyProgressMu.Unlock()
	return encodeResponse(true, map[string]interface{}{
		"active": copyProgress.Active,
		"stats":  copyProgress.Stats,
	}, "", "")
}

//export ResticCopy
func ResticCopy(inputJSON *C.char) *C.char {
	if inputJSON == nil {
		return encodeResponse(false, nil, "request JSON is required", "INVALID_INPUT")
	}
	var req resticCopyRequest
	if err := json.Unmarshal([]byte(C.GoString(inputJSON)), &req); err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("invalid copy request: %v", err), "INVALID_INPUT")
	}
	response, err := runResticCopy(&req)
	if err != nil {
		return encodeResponse(false, nil, err.Error(), "COPY_FAILED")
	}
	return encodeResponse(true, response, "", "")
}
