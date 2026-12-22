// Package trash moves files and folders to the system trash, so that a delete
// can be undone in the file manager.
package trash

import (
	"context"
	"errors"
	"path/filepath"
)

// ErrUnsupported means this build or system cannot move an item to the trash.
// Callers must refuse the delete rather than remove the item permanently.
var ErrUnsupported = errors.New("moving to the trash is not supported on this system")

// MoveToTrash moves a file or a folder, with its contents, into the system
// trash. It never deletes permanently.
func MoveToTrash(ctx context.Context, path string) error {
	if err := ctx.Err(); err != nil {
		return err
	}
	abs, err := filepath.Abs(path)
	if err != nil {
		return err
	}
	return moveToTrash(abs)
}
