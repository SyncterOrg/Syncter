//go:build !js

package main

import (
	"C"
	"context"
	"encoding/json"
	"fmt"
	"strings"
	"sync"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/backend"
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

func openCopyRepository(ctx context.Context, remote, path, password string) (*client_adapter.Repository, error) {
	be, err := backend.NewRcloneBackend(ctx, strings.TrimSpace(remote), strings.TrimSpace(path))
	if err != nil {
		return nil, fmt.Errorf("open backend: %w", err)
	}
	repo, err := client_adapter.NewRepository(be, client_adapter.Options{})
	if err != nil {
		return nil, fmt.Errorf("open repository: %w", err)
	}
	if err := repo.SearchKey(ctx, password, 10, ""); err != nil {
		return nil, fmt.Errorf("unlock repository: %w", err)
	}
	if err := repo.LoadIndex(ctx, nil); err != nil {
		return nil, fmt.Errorf("load repository index: %w", err)
	}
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
	if req.SourcePath == req.DestinationPath &&
		strings.TrimSpace(req.SourceRemote) == strings.TrimSpace(req.DestinationRemote) {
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

	// Always lock the destination first. Two copies in opposite directions can
	// otherwise deadlock while each holds its source and waits for its dest.
	unlockDst, dstCtx, err := client_adapter.NewExclusiveLock(ctx, dst, time.Second, nil)
	if err != nil {
		return nil, fmt.Errorf("lock destination repository: %w", err)
	}
	defer unlockDst()
	unlockSrc, _, err := client_adapter.NewSharedLock(ctx, src, time.Second, nil)
	if err != nil {
		return nil, fmt.Errorf("lock source repository: %w", err)
	}
	defer unlockSrc()
	ctx = dstCtx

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
