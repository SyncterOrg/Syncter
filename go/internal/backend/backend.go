package backend

import (
	"context"
	"errors"
	"fmt"
	"hash"
	"io"
	"os"
	"path"
	"strings"
	"sync"
	"syscall"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/adapter"
	"github.com/SyncterOrg/Syncter/go/internal/debuglog"
	"github.com/SyncterOrg/Syncter/go/internal/rclone"
	"github.com/rclone/rclone/fs"
	"github.com/rclone/rclone/fs/fserrors"

	// Import client adapter from fork
	"github.com/restic/restic/pkg/client_adapter"
)

// RcloneBackend implements restic's backend interface on top of rclone. It
// reads and writes both the standard restic repository layout and Syncter's
// legacy layout; see layout.go.
type RcloneBackend struct {
	adapter    *adapter.RESTAdapter
	basePath   string
	remoteName string

	layoutMu    sync.Mutex
	layoutState layoutState
	layoutKnown bool
}

// ===========================================
// client_adapter.Backend Interface Implementation
// ===========================================

func (rb *RcloneBackend) Location() string {
	return rb.remoteName
}

func (rb *RcloneBackend) Connections() uint {
	return 10
}

func (rb *RcloneBackend) Hasher() hash.Hash {
	return nil // Restic handles hashing usually
}

func (rb *RcloneBackend) HasAtomicReplace() bool {
	return false
}

func (rb *RcloneBackend) Close() error {
	return nil
}

func (rb *RcloneBackend) Save(ctx context.Context, h client_adapter.Handle, rd client_adapter.RewindReader) error {
	var (
		state layoutState
		err   error
	)
	if h.Type == client_adapter.LockFile {
		// Locks start every mutating operation: pick up a layout change made
		// by another device (e.g. an upgrade) before writing anything.
		if _, err = rb.RefreshLayout(ctx); err != nil {
			return err
		}
	}
	if state, err = rb.layout(ctx); err != nil {
		return err
	}
	loc := state.locationFor(state.write, h)
	return rb.adapter.SaveBlob(ctx, rb.basePath, loc.dir, loc.name, rd)
}

func (rb *RcloneBackend) Load(ctx context.Context, h client_adapter.Handle, length int, offset int64, fn func(rd io.Reader) error) error {
	state, err := rb.layout(ctx)
	if err != nil {
		return err
	}
	locations := state.readLocations(h)
	for i, loc := range locations {
		rc, err := rb.adapter.GetBlobRange(ctx, rb.basePath, loc.dir, loc.name, offset, int64(length))
		if err != nil {
			if i < len(locations)-1 && adapter.IsNotFound(err) {
				continue
			}
			return err
		}
		defer rc.Close()
		return fn(rc)
	}
	return nil
}

func (rb *RcloneBackend) Stat(ctx context.Context, h client_adapter.Handle) (client_adapter.FileInfo, error) {
	state, err := rb.layout(ctx)
	if err != nil {
		return client_adapter.FileInfo{}, err
	}
	locations := state.readLocations(h)
	for i, loc := range locations {
		info, err := rb.adapter.StatBlob(ctx, rb.basePath, loc.dir, loc.name)
		if err != nil {
			if i < len(locations)-1 && adapter.IsNotFound(err) {
				continue
			}
			return client_adapter.FileInfo{}, err
		}
		return client_adapter.FileInfo{Size: info.Size(), Name: h.Name}, nil
	}
	return client_adapter.FileInfo{}, nil
}

func (rb *RcloneBackend) List(ctx context.Context, t client_adapter.FileType, fn func(client_adapter.FileInfo) error) error {
	state, err := rb.layout(ctx)
	if err != nil {
		return err
	}

	var infos []adapter.BlobInfo
	if t == client_adapter.PackFile {
		// One recursive listing finds standard packs (data/xx/<id>) and
		// legacy packs (data/<id>) alike.
		infos, err = rb.adapter.ListBlobsRecursive(ctx, rb.basePath, "data")
		if err != nil {
			return err
		}
	} else {
		dirs := state.listDirs(t.String())
		for _, dir := range dirs {
			found, err := rb.adapter.ListBlobsWithInfo(ctx, rb.basePath, dir)
			if err != nil {
				return err
			}
			infos = append(infos, found...)
		}
	}

	// A file can exist in both layouts while an upgrade is interrupted.
	seen := make(map[string]struct{}, len(infos))
	for _, info := range infos {
		if ctx.Err() != nil {
			return ctx.Err()
		}
		if _, dup := seen[info.Name()]; dup {
			continue
		}
		seen[info.Name()] = struct{}{}
		if err := fn(client_adapter.FileInfo{Size: info.Size(), Name: info.Name()}); err != nil {
			return err
		}
	}
	return nil
}

// Remove deletes h from every location it may occupy, so no stale copy (for
// example of a lock) survives in the other layout.
func (rb *RcloneBackend) Remove(ctx context.Context, h client_adapter.Handle) error {
	state, err := rb.layout(ctx)
	if err != nil {
		return err
	}
	for _, loc := range state.readLocations(h) {
		if err := rb.adapter.DeleteBlob(ctx, rb.basePath, loc.dir, loc.name); err != nil {
			return err
		}
	}
	return nil
}

// IsPermanentError reports errors that retrying cannot fix. restic's retry
// backend relies on this to avoid retrying, for example, a missing file until
// its retry budget runs out.
func (rb *RcloneBackend) IsPermanentError(err error) bool {
	if err == nil {
		return false
	}
	return rb.IsNotExist(err) || errors.Is(err, context.Canceled) || fserrors.IsNoRetryError(err) || fserrors.IsFatalError(err) ||
		IsReadOnly(err)
}

// IsReadOnly reports that the storage refuses to be written to: a read-only
// disk or share, or a login without the right to write.
func IsReadOnly(err error) bool {
	if err == nil {
		return false
	}
	if errors.Is(err, os.ErrPermission) || errors.Is(err, fs.ErrorPermissionDenied) || errors.Is(err, syscall.EROFS) {
		return true
	}
	s := strings.ToLower(err.Error())
	for _, marker := range []string{"read-only file system", "permission denied", "accessdenied", "access denied"} {
		if strings.Contains(s, marker) {
			return true
		}
	}
	return false
}

func (rb *RcloneBackend) IsNotExist(err error) bool {
	return adapter.IsNotFound(err)
}

func (rb *RcloneBackend) Delete(ctx context.Context) error {
	return fmt.Errorf("Delete() not implemented for safety")
}

func (rb *RcloneBackend) Properties() client_adapter.BackendProperties {
	return client_adapter.BackendProperties{Connections: rb.Connections()}
}

func (rb *RcloneBackend) Warmup(ctx context.Context, h []client_adapter.Handle) ([]client_adapter.Handle, error) {
	return []client_adapter.Handle{}, nil
}

func (rb *RcloneBackend) WarmupWait(ctx context.Context, h []client_adapter.Handle) error {
	return nil
}

// ===========================================
// Custom Helpers
// ===========================================

// ForRepository returns this backend wrapped the way the restic CLI wraps
// every backend: connection limiting plus bounded retries with backoff for
// transient errors. Use it whenever a repository is opened or created;
// without it a single network blip (common on mobile) fails a whole backup.
func (rb *RcloneBackend) ForRepository() client_adapter.Backend {
	return client_adapter.WrapBackend(rb, client_adapter.DefaultBackendRetryWindow, func(msg string, err error, wait time.Duration) {
		if wait >= 0 {
			debuglog.Printf("[backend] %s failed, retrying in %v: %v", msg, wait, err)
		}
	})
}

// PrepareDirectories creates the folders a new repository's first backup
// writes to, in the order it needs them: locks, the data parent, index and
// snapshots. On OneDrive and Google Drive each costs a ~1 s request and rclone
// creates folders one at a time, so creating them during the backup kept its
// uploads waiting ~5 s. Failures are ignored: the backup creates what is
// still missing.
func (rb *RcloneBackend) PrepareDirectories(ctx context.Context) {
	state, err := rb.layout(ctx)
	if err != nil {
		return
	}
	for _, t := range []client_adapter.FileType{client_adapter.LockFile, client_adapter.PackFile, client_adapter.IndexFile, client_adapter.SnapshotFile} {
		dir := state.locationFor(state.write, client_adapter.Handle{Type: t, Name: "00"}).dir
		if t == client_adapter.PackFile {
			dir, _, _ = strings.Cut(dir, "/") // data/00: its parent, data
		}
		if dir != "" {
			rb.adapter.EnsureDir(ctx, path.Join(rb.basePath, dir))
		}
	}
}

func (rb *RcloneBackend) Remote() string {
	return rb.remoteName
}

// IsLocal reports whether the repository lives on the local filesystem.
func (rb *RcloneBackend) IsLocal() bool {
	return rb.remoteName == "" || rb.remoteName == "local"
}

func (rb *RcloneBackend) Adapter() *adapter.RESTAdapter {
	return rb.adapter
}

func (rb *RcloneBackend) BasePath() string {
	return rb.basePath
}

// GetBlobStream retrieves a blob as a stream (io.ReadCloser)
func (rb *RcloneBackend) GetBlobStream(ctx context.Context, typ, name string) (io.ReadCloser, error) {
	return rb.adapter.OpenBlob(ctx, rb.basePath, typ, name)
}

// NewRcloneBackend initializes backend from rclone remote
func NewRcloneBackend(ctx context.Context, remoteName, path string) (
	*RcloneBackend, error) {

	rfs, err := rclone.NewRepositoryFS(ctx, remoteName, path)
	if err != nil {
		return nil, fmt.Errorf("failed to init rclone fs: %w", err)
	}

	// Step 2: Create REST adapter
	adapter := adapter.NewRESTAdapter(rfs)

	return &RcloneBackend{
		adapter:    adapter,
		basePath:   "",
		remoteName: remoteName,
	}, nil
}

// ListSnapshots returns the IDs of all snapshot files, in either layout.
func (rb *RcloneBackend) ListSnapshots(ctx context.Context) ([]string, error) {
	ids := make([]string, 0)
	err := rb.List(ctx, client_adapter.SnapshotFile, func(fi client_adapter.FileInfo) error {
		ids = append(ids, fi.Name)
		return nil
	})
	return ids, err
}

// GetSnapshot returns the raw (encrypted) snapshot file, in either layout.
func (rb *RcloneBackend) GetSnapshot(ctx context.Context, snapshotID string) ([]byte, error) {
	var data []byte
	err := rb.Load(ctx, client_adapter.Handle{Type: client_adapter.SnapshotFile, Name: snapshotID}, 0, 0, func(rd io.Reader) error {
		var err error
		data, err = io.ReadAll(rd)
		return err
	})
	return data, err
}

func (rb *RcloneBackend) SaveBlob(ctx context.Context, typ, name string, data io.Reader) error {
	return rb.adapter.SaveBlob(ctx, rb.basePath, typ, name, data)
}

func (rb *RcloneBackend) DeleteBlob(ctx context.Context, typ, name string) error {
	return rb.adapter.DeleteBlob(ctx, rb.basePath, typ, name)
}
