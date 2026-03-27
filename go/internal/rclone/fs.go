package rclone

import (
	"context"
	"fmt"
	"os"
	"time"

	"github.com/rclone/rclone/fs"

	// Must import all backends to register them
	_ "github.com/rclone/rclone/backend/all"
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

	fmt.Fprintf(os.Stderr, "[DEBUG NewRcloneFS] remoteName=%q path=%q fsPath=%q\n", remoteName, path, fsPath)

	// Keep directory traversal optimized without exposing legacy tuning names.
	newCtx, ci := fs.AddConfig(ctx)
	ci.UseListR = true
	ctx = newCtx

	fsInstance, err := fs.NewFs(ctx, fsPath)
	if err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG NewRcloneFS] fs.NewFs ERROR: %v\n", err)
		return nil, fmt.Errorf("failed to create fs from remote %s:%s: %w",
			remoteName, path, err)
	}
	fmt.Fprintf(os.Stderr, "[DEBUG NewRcloneFS] fs.NewFs OK: %s\n", fsInstance.String())
	fmt.Fprintf(os.Stderr, "[DEBUG NewRcloneFS] elapsed=%dms remoteName=%q path=%q\n", time.Since(startedAt).Milliseconds(), remoteName, path)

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

// FullPath returns the full remote path
func (rfs *RcloneFS) FullPath() string {
	return rfs.remote + ":" + rfs.path
}
