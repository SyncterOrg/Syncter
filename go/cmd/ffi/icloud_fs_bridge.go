package main

// icloud_fs_bridge.go — thin wrapper that calls fs.NewFs without creating
// an import cycle.  Kept in its own file so the larger icloud_auth.go can
// stay focused on the FFI surface.

import (
	"context"

	"github.com/rclone/rclone/fs"
)

// tryNewFs wraps fs.NewFs so it can be called from icloud_auth.go without
// that file importing "github.com/rclone/rclone/fs" directly (keeping the
// init sequence tidy).
func tryNewFs(ctx context.Context, fsPath string) error {
	_, err := fs.NewFs(ctx, fsPath)
	return err
}
