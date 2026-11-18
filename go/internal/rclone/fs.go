package rclone

import (
	"context"
	"fmt"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/debuglog"
	"github.com/rclone/rclone/fs"
)

// RcloneFS wraps rclone's fs.Fs with context management
type RcloneFS struct {
	fs.Fs  // Embedded interface
	ctx    context.Context
	remote string // "b2backup", "s3backup", etc.
	path   string // "mybucket/restic", "mybucket/path", etc.
}

// NewRcloneFS creates filesystem from rclone remote
func NewRcloneFS(ctx context.Context, remoteName, path string) (*RcloneFS, error) {
	startedAt := time.Now()
	// remoteName example: "b2backup" (configured in rclone config), or "local" / "" for local fs
	// path example: "mybucket/restic-backups" or "/home/user/backups"

	// Build the rclone fs path.
	// For local paths use the inline-config syntax ":local:path" so rclone uses
	// the built-in local backend rather than looking for a remote named "local"
	// in the config file (which would fail with "didn't find section in config").
	var fsPath string
	if remoteName == "" || remoteName == "local" {
		fsPath = ":local:" + path
		remoteName = "local" // normalise for storage
	} else {
		fsPath = remoteName + ":" + path
	}

	debuglog.Printf("[DEBUG NewRcloneFS] remoteName=%q path=%q fsPath=%q", remoteName, path, fsPath)

	// Keep directory traversal optimized without exposing legacy tuning names.
	newCtx, ci := fs.AddConfig(ctx)
	ci.UseListR = true
	ctx = newCtx

	fsInstance, err := fs.NewFs(ctx, fsPath)
	if err != nil {
		debuglog.Printf("[DEBUG NewRcloneFS] fs.NewFs ERROR: %v", err)
		return nil, fmt.Errorf("failed to create fs from remote %s:%s: %w",
			remoteName, path, err)
	}
	debuglog.Printf("[DEBUG NewRcloneFS] fs.NewFs OK: %s", fsInstance.String())
	debuglog.Printf("[DEBUG NewRcloneFS] elapsed=%dms remoteName=%q path=%q", time.Since(startedAt).Milliseconds(), remoteName, path)

	// Step 3: Wrap and return
	return &RcloneFS{
		Fs:     fsInstance,
		ctx:    ctx,
		remote: remoteName,
		path:   path,
	}, nil
}

// Context returns the context associated with this FS
func (rfs *RcloneFS) Context() context.Context {
	return rfs.ctx
}

// OpContext returns a context that is cancelled with ctx but carries this
// filesystem's rclone configuration (set up via fs.AddConfig in NewRcloneFS).
// Use it for every operation so callers can cancel transfers.
func (rfs *RcloneFS) OpContext(ctx context.Context) context.Context {
	if ctx == nil {
		return rfs.ctx
	}
	return fs.CopyConfig(ctx, rfs.ctx)
}

// FullPath returns the full remote path
func (rfs *RcloneFS) FullPath() string {
	return rfs.remote + ":" + rfs.path
}
