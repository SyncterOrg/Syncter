package rclone

import (
	"context"
	"errors"
	"strings"
	"time"

	"github.com/rclone/rclone/fs"
	"github.com/rclone/rclone/fs/object"
	"github.com/rclone/rclone/lib/random"
)

// SameFolder reports whether a and b are one folder reached over two routes: a second
// connection to one storage, a mounted share, an old and a new path. Names and settings
// cannot tell, so it puts a small file into b, looks for it in a and removes it. Call it
// before a move that finds a file in the way: moving a file onto itself deletes it.
func SameFolder(ctx context.Context, a, b fs.Fs) (bool, error) {
	name := ".syncter-same-folder-" + random.String(12)
	marker, err := b.Put(ctx, strings.NewReader(name),
		object.NewStaticObjectInfo(name, time.Now(), int64(len(name)), true, nil, b))
	if err != nil {
		return false, err
	}
	defer func() {
		// Also after a cancel. A folder that keeps every file keeps this one too.
		if err := marker.Remove(context.WithoutCancel(ctx)); err != nil {
			fs.Logf(marker, "could not remove the test file: %v", err)
		}
	}()
	_, err = a.NewObject(ctx, name)
	if errors.Is(err, fs.ErrorObjectNotFound) || errors.Is(err, fs.ErrorDirNotFound) {
		return false, nil
	}
	return err == nil, err
}
