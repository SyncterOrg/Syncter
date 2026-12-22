package adapter

import (
	"context"
	"errors"
	"io"
	"io/fs"
	"os"
	"path/filepath"
	"runtime"
	"syscall"
)

// checkLocalDir returns the reason why dir cannot be read, or nil when it can
// be, does not exist, or is not on a local disk.
func (a *RESTAdapter) checkLocalDir(dir string) error {
	name, ok := a.rfs.LocalPath(dir)
	if !ok {
		return nil
	}
	f, err := os.Open(name)
	if err == nil {
		_, err = f.Readdirnames(1)
		_ = f.Close()
	}
	if err == nil || errors.Is(err, io.EOF) || IsNotFound(err) {
		return nil
	}
	return err
}

// listLocalTree lists every file below root. A missing root is empty; a
// folder that cannot be read is an error, never an empty folder.
func listLocalTree(ctx context.Context, root string) ([]*fileInfo, error) {
	// data may be a link to another disk.
	resolved, err := filepath.EvalSymlinks(root)
	if err != nil {
		if IsNotFound(err) {
			return nil, nil
		}
		return nil, err
	}
	var blobs []*fileInfo
	err = filepath.WalkDir(resolved, func(_ string, entry fs.DirEntry, err error) error {
		if err != nil {
			return err
		}
		if ctx.Err() != nil {
			return ctx.Err()
		}
		if !entry.Type().IsRegular() || isTempName(entry.Name()) {
			return nil
		}
		info, err := entry.Info()
		if err != nil {
			if IsNotFound(err) {
				return nil // deleted since the folder was read
			}
			return err
		}
		blobs = append(blobs, &fileInfo{name: entry.Name(), size: info.Size()})
		return nil
	})
	if err != nil {
		return nil, err
	}
	return blobs, nil
}

// syncLocalFile makes sure that a file on a local disk survives a power cut
// or a pulled USB drive, as restic's own local storage does. rclone does not.
func (a *RESTAdapter) syncLocalFile(name string) error {
	p, ok := a.rfs.LocalPath(name)
	if !ok {
		return nil
	}
	f, err := os.OpenFile(p, os.O_RDWR, 0)
	if err != nil {
		return err
	}
	return errors.Join(ignoreNoSync(f.Sync()), f.Close())
}

// syncLocalDir does the same for a rename in dir. Windows cannot sync folders.
func (a *RESTAdapter) syncLocalDir(dir string) error {
	p, ok := a.rfs.LocalPath(dir)
	if !ok || runtime.GOOS == "windows" {
		return nil
	}
	d, err := os.Open(p)
	if err != nil {
		return err
	}
	return errors.Join(ignoreNoSync(d.Sync()), d.Close())
}

// ignoreNoSync drops the errors of file systems without sync (network shares,
// ExFAT on some macOS versions).
func ignoreNoSync(err error) error {
	if errors.Is(err, errors.ErrUnsupported) || errors.Is(err, syscall.EINVAL) || errors.Is(err, syscall.ENOTTY) {
		return nil
	}
	return err
}
