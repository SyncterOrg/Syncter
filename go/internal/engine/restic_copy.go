//go:build !js

package engine

import (
	"context"
	"encoding/json"
	"fmt"
	"runtime"
	"slices"
	"sort"
	"strings"
	"sync"

	"github.com/SyncterOrg/Syncter/go/internal/backend"
	"github.com/SyncterOrg/Syncter/go/internal/debuglog"
	"github.com/SyncterOrg/Syncter/go/internal/opcancel"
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
	// UnreadableCount is how many versions of the source were not looked at
	// because their own file is damaged.
	UnreadableCount int `json:"unreadable_count"`
}

var copyProgressMu sync.Mutex
var copyProgress = struct {
	Active bool
	Stats  client_adapter.CopyStats
}{}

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
	// The index is loaded by the caller once the repository is locked.
	return resticops.OpenRepository(ctx, be, password, resticops.OpenOptions{SkipIndex: true, Logf: debuglog.Printf})
}

func runResticCopy(ctx context.Context, req *resticCopyRequest) (*resticCopyResponse, error) {
	if !beginCopy() {
		return nil, fmt.Errorf("another snapshot copy is already running")
	}
	defer endCopy()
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
	// either lock cancels the copy. Each index is loaded under its lock: the
	// copy skips blobs the destination index already lists, and an older one
	// could still list blobs that a prune removed in the meantime.
	type copyLock struct {
		name string
		repo *client_adapter.Repository
		take func(context.Context, *client_adapter.Repository) (func(), context.Context, error)
	}
	locks := []copyLock{
		{copyLockName(req.SourceRemote, req.SourcePath), src, resticops.LockForRead},
		{copyLockName(req.DestinationRemote, req.DestinationPath), dst, resticops.LockForBackup},
	}
	sort.Slice(locks, func(i, j int) bool { return locks[i].name < locks[j].name })
	for _, lock := range locks {
		unlock, lockCtx, err := lock.take(ctx, lock.repo)
		if err != nil {
			return nil, fmt.Errorf("%s: %w", lock.name, err)
		}
		defer unlock()
		ctx = lockCtx
	}

	response := &resticCopyResponse{Copied: []client_adapter.CopiedSnapshot{}, Skipped: []string{}}
	there := client_adapter.NewCopyIndex(nil)
	if _, err := forReadableSnapshots(ctx, dst, func(sn *client_adapter.Snapshot) error {
		there.Add(sn)
		return nil
	}); err != nil {
		return nil, fmt.Errorf("list destination snapshots: %w", err)
	}

	var ids []client_adapter.ID
	pick := func(sn *client_adapter.Snapshot) error {
		if there.Find(sn) != nil {
			response.Skipped = append(response.Skipped, sn.ID().String())
			return nil
		}
		ids = append(ids, *sn.ID())
		return nil
	}
	if len(req.SnapshotIDs) > 0 {
		for _, raw := range req.SnapshotIDs {
			id, err := client_adapter.ParseID(strings.TrimSpace(raw))
			if err != nil {
				return nil, fmt.Errorf("invalid snapshot id %q: %w", raw, err)
			}
			sn, err := client_adapter.LoadSnapshot(ctx, src, id)
			if err != nil {
				return nil, fmt.Errorf("load source snapshot %s: %w", id.Str(), err)
			}
			_ = pick(sn)
		}
	} else {
		response.UnreadableCount, err = forReadableSnapshots(ctx, src, func(sn *client_adapter.Snapshot) error {
			if !req.wants(sn) {
				return nil
			}
			return pick(sn)
		})
		if err != nil {
			return nil, fmt.Errorf("list source snapshots: %w", err)
		}
	}

	response.Copied, response.Stats, err = client_adapter.CopySnapshotsWithProgress(ctx, src, dst, ids, setCopyProgress)
	return response, err
}

// forReadableSnapshots calls fn for every version and returns how many could
// not be loaded because their own file is damaged. When the storage cannot be
// read it fails: a shorter list would look as if versions were gone.
func forReadableSnapshots(ctx context.Context, repo *client_adapter.Repository, fn func(*client_adapter.Snapshot) error) (unreadable int, err error) {
	err = client_adapter.ForAllSnapshots(ctx, repo, nil, func(_ client_adapter.ID, sn *client_adapter.Snapshot, err error) error {
		if client_adapter.IsInvalidData(err) {
			unreadable++
			return nil
		}
		if err != nil {
			return err
		}
		return fn(sn)
	})
	return unreadable, err
}

// wants reports whether sn matches the host, path and tags of the request.
func (req *resticCopyRequest) wants(sn *client_adapter.Snapshot) bool {
	if req.Host != "" && sn.Hostname != req.Host {
		return false
	}
	if req.Path != "" && !slices.ContainsFunc(sn.Paths, func(p string) bool {
		return p == req.Path || strings.HasPrefix(p, strings.TrimSuffix(req.Path, "/")+"/")
	}) {
		return false
	}
	return sn.HasTags(req.Tags)
}

func ResticCopyCancel() string {
	if opcancel.Cancel(opcancel.Copy) == 0 {
		return encodeResponse(false, nil, "no copy is running", "NOT_RUNNING")
	}
	return encodeResponse(true, map[string]bool{"cancelled": true}, "", "")
}

func ResticCopyProgress() string {
	copyProgressMu.Lock()
	defer copyProgressMu.Unlock()
	return encodeResponse(true, map[string]interface{}{
		"active": copyProgress.Active,
		"stats":  copyProgress.Stats,
	}, "", "")
}

func ResticCopy(inputJSON string) (out string) {
	if inputJSON == "" {
		return encodeResponse(false, nil, "request JSON is required", "INVALID_INPUT")
	}
	var req resticCopyRequest
	if err := json.Unmarshal([]byte(inputJSON), &req); err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("invalid copy request: %v", err), "INVALID_INPUT")
	}
	ctx, done := operation(opcancel.Copy)
	defer func() { out = done(out) }()
	response, err := runResticCopy(ctx, &req)
	if err != nil {
		var data interface{}
		if response != nil {
			data = response // the versions copied before it stopped
		}
		code, exitCode := resticErrorMetadata(err, resticops.Code(err, "COPY_FAILED"))
		return encodeResponseWithExitCode(false, data, err.Error(), code, exitCode)
	}
	return encodeResponse(true, response, "", "")
}
