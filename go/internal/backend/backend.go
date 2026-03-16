package backend

import (
	"context"
	"fmt"
	"hash"
	"io"
	"os"
	"strings"

	"github.com/SyncterOrg/Syncter/go/internal/adapter"
	"github.com/SyncterOrg/Syncter/go/internal/rclone"

	// Import client adapter from fork
	"github.com/restic/restic/pkg/client_adapter"
)

// RcloneBackend manages restic operations via rclone
// It implements client_adapter.Backend interface
type RcloneBackend struct {
	adapter    *adapter.RESTAdapter
	basePath   string
	remoteName string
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
	fmt.Fprintf(os.Stderr, "[DEBUG Backend.Save] type=%q name=%q\n", h.Type.String(), h.Name)
	err := rb.adapter.SaveBlob(rb.basePath, h.Type.String(), h.Name, rd)
	if err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG Backend.Save] ERROR: %v\n", err)
	} else {
		fmt.Fprintf(os.Stderr, "[DEBUG Backend.Save] OK: type=%q name=%q\n", h.Type.String(), h.Name)
	}
	return err
}

func (rb *RcloneBackend) Load(ctx context.Context, h client_adapter.Handle, length int, offset int64, fn func(rd io.Reader) error) error {
	fmt.Fprintf(os.Stderr, "[DEBUG Backend.Load] type=%q name=%q offset=%d length=%d\n", h.Type.String(), h.Name, offset, length)
	rc, err := rb.adapter.GetBlobRange(rb.basePath, h.Type.String(), h.Name, offset, int64(length))
	if err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG Backend.Load] GetBlobRange ERROR: %v\n", err)
		return err
	}
	defer rc.Close()

	return fn(rc)
}

func (rb *RcloneBackend) Stat(ctx context.Context, h client_adapter.Handle) (client_adapter.FileInfo, error) {
	fmt.Fprintf(os.Stderr, "[DEBUG Backend.Stat] type=%q name=%q\n", h.Type.String(), h.Name)
	info, err := rb.adapter.StatBlob(rb.basePath, h.Type.String(), h.Name)
	if err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG Backend.Stat] ERROR: %v\n", err)
		return client_adapter.FileInfo{}, err
	}
	fmt.Fprintf(os.Stderr, "[DEBUG Backend.Stat] OK: name=%q size=%d\n", info.Name(), info.Size())
	return client_adapter.FileInfo{
		Size: info.Size(),
		Name: info.Name(),
	}, nil
}

func (rb *RcloneBackend) List(ctx context.Context, t client_adapter.FileType, fn func(client_adapter.FileInfo) error) error {
	fmt.Fprintf(os.Stderr, "[DEBUG Backend.List] type=%q\n", t.String())
	infos, err := rb.adapter.ListBlobsWithInfo(rb.basePath, t.String())
	if err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG Backend.List] ListBlobsWithInfo ERROR: %v\n", err)
		return err
	}
	fmt.Fprintf(os.Stderr, "[DEBUG Backend.List] type=%q found=%d items\n", t.String(), len(infos))

	for _, info := range infos {
		fi := client_adapter.FileInfo{
			Size: info.Size(),
			Name: info.Name(),
		}
		if ctx.Err() != nil {
			return ctx.Err()
		}
		if err := fn(fi); err != nil {
			return err
		}
	}
	return nil
}

func (rb *RcloneBackend) Remove(ctx context.Context, h client_adapter.Handle) error {
	fmt.Fprintf(os.Stderr, "[DEBUG Backend.Remove] type=%q name=%q\n", h.Type.String(), h.Name)
	err := rb.adapter.DeleteBlob(rb.basePath, h.Type.String(), h.Name)
	if err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG Backend.Remove] ERROR: %v\n", err)
	}
	return err
}

// IsPermanentError returns true if the error is permanent.
func (rb *RcloneBackend) IsPermanentError(err error) bool {
	// For now, assume no errors are permanent to be safe/retry, or implement specific checks.
	return false
}

func (rb *RcloneBackend) IsNotExist(err error) bool {

	if err == nil {
		return false
	}
	// Simple heuristic depending on error string from rclone/fs
	s := err.Error()
	return strings.Contains(s, "not found") || strings.Contains(s, "no such")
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

func (rb *RcloneBackend) Remote() string {
	return rb.remoteName
}

func (rb *RcloneBackend) Adapter() *adapter.RESTAdapter {
	return rb.adapter
}

func (rb *RcloneBackend) BasePath() string {
	return rb.basePath
}

// GetBlobStream retrieves a blob as a stream (io.ReadCloser)
func (rb *RcloneBackend) GetBlobStream(ctx context.Context, typ, name string) (io.ReadCloser, error) {
	return rb.adapter.OpenBlob(rb.basePath, typ, name)
}

// NewRcloneBackend initializes backend from rclone remote
func NewRcloneBackend(ctx context.Context, remoteName, path string) (
	*RcloneBackend, error) {

	fmt.Fprintf(os.Stderr, "[DEBUG NewRcloneBackend] remote=%q path=%q\n", remoteName, path)

	// Step 1: Initialize rclone fs.Fs
	rfs, err := rclone.NewRcloneFS(ctx, remoteName, path)
	if err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG NewRcloneBackend] NewRcloneFS ERROR: %v\n", err)
		return nil, fmt.Errorf("failed to init rclone fs: %w", err)
	}
	fmt.Fprintf(os.Stderr, "[DEBUG NewRcloneBackend] NewRcloneFS OK\n")

	// Step 2: Create REST adapter
	adapter := adapter.NewRESTAdapter(rfs)

	// Step 3: Initialize repository structure (ensure directories exist)
	if err := adapter.CreateRepository("/"); err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG NewRcloneBackend] CreateRepository ERROR: %v\n", err)
		return nil, fmt.Errorf("failed to create repository: %w", err)
	}
	fmt.Fprintf(os.Stderr, "[DEBUG NewRcloneBackend] CreateRepository OK\n")

	return &RcloneBackend{
		adapter:    adapter,
		basePath:   "",
		remoteName: remoteName,
	}, nil
}

// Legacy helpers mapped to interface
func (rb *RcloneBackend) ListSnapshots(ctx context.Context) ([]string, error) {
	// restic stores snapshots via h.Type.String() = "snapshot" (singular)
	return rb.adapter.ListBlobs(rb.basePath, "snapshot")
}

func (rb *RcloneBackend) GetSnapshot(ctx context.Context, snapshotID string) ([]byte, error) {
	return rb.adapter.GetBlob(rb.basePath, "snapshot", snapshotID)
}

func (rb *RcloneBackend) SaveBlob(ctx context.Context, typ, name string, data io.Reader) error {
	return rb.adapter.SaveBlob(rb.basePath, typ, name, data)
}

func (rb *RcloneBackend) DeleteBlob(ctx context.Context, typ, name string) error {
	return rb.adapter.DeleteBlob(rb.basePath, typ, name)
}
