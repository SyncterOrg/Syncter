package locations

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	io_fs "io/fs"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/rclone"
)

// LocalCopyKind is the operation kind a local copy registers under, so the
// app can cancel it.
const LocalCopyKind = "local-copy"

// CacheLimit is the most the Files cache keeps on this device.
const CacheLimit = 1 << 30

// LocalCopy is a file the app can open or preview from this device. Path is
// the file itself for a file on this device, and its cached copy otherwise.
type LocalCopy struct {
	Path   string `json:"path"`
	Size   int64  `json:"size"`
	Cached bool   `json:"cached"`
}

// Cache is the folder of copies made from files on connections. Limit is the
// most it keeps; the least recently used copies go first.
type Cache struct {
	Dir   string
	Limit int64
}

// LocalFile returns a path on this device for a file Location. A file on this
// device is its own path. A file on a connection is copied into the cache once
// for each size and modified time, so a changed file is copied again. With max
// above zero a larger file is refused with TOO_LARGE, so the app can download
// it instead.
func LocalFile(ctx context.Context, cache Cache, r Resolved, max int64) (LocalCopy, error) {
	if err := ctx.Err(); err != nil {
		return LocalCopy{}, cancelled()
	}
	if err := checkFileRead(r); err != nil {
		return LocalCopy{}, err
	}
	info, ok, err := Stat(ctx, r)
	if err != nil {
		return LocalCopy{}, ioError(err)
	}
	if !ok {
		return LocalCopy{}, failf("NOT_FOUND", "the file is not there any more")
	}
	if info.IsDir {
		return LocalCopy{}, failf("INVALID_INPUT", "only a file can be opened")
	}
	if r.Remote == "local" {
		if _, err := os.Stat(r.Path()); errors.Is(err, io_fs.ErrNotExist) {
			return LocalCopy{}, failf("NOT_FOUND", "the file is not there any more")
		}
		return LocalCopy{Path: r.Path(), Size: info.Size}, nil
	}
	if max > 0 && info.Size > max {
		return LocalCopy{}, failf("TOO_LARGE", "this file is too large to open here")
	}

	return cache.take(ctx, r, info, func() (io.ReadCloser, error) { return openFile(ctx, r) })
}

// KeptFile is LocalFile for a file on a connection that has a copy at kept on
// this device. The app gets a second copy from the cache: another app may
// change the file it opens, and the next sync would undo that in the kept one.
func KeptFile(ctx context.Context, cache Cache, r Resolved, kept string) (LocalCopy, error) {
	if err := checkFileRead(r); err != nil {
		return LocalCopy{}, err
	}
	fi, err := os.Stat(kept)
	if err != nil {
		return LocalCopy{}, ioError(err)
	}
	info := Info{Size: fi.Size(), Modified: fi.ModTime()}
	return cache.take(ctx, r, info, func() (io.ReadCloser, error) { return os.Open(kept) })
}

// take returns the cached copy of the file r. It makes the copy from what open
// reads when the cache has none of that size and time.
func (cache Cache) take(ctx context.Context, r Resolved, info Info, open func() (io.ReadCloser, error)) (LocalCopy, error) {
	dir := filepath.Join(cache.Dir, cacheKey(r, info))
	p := filepath.Join(dir, r.Name())
	if fi, err := os.Stat(p); err == nil && fi.Mode().IsRegular() && fi.Size() == info.Size {
		now := time.Now()
		_ = os.Chtimes(p, now, now)
		return LocalCopy{Path: p, Size: info.Size, Cached: true}, nil
	}
	if err := fetch(ctx, open, p); err != nil {
		return LocalCopy{}, err
	}
	cache.trim(p)
	return LocalCopy{Path: p, Size: info.Size}, nil
}

// ReadFile returns the bytes of a file Location, for a device with no file
// system to hold a copy (the web). A file above max, or above CacheLimit when
// max is not set, is refused with TOO_LARGE.
func ReadFile(ctx context.Context, r Resolved, max int64) ([]byte, error) {
	if max <= 0 {
		max = CacheLimit
	}
	if err := ctx.Err(); err != nil {
		return nil, cancelled()
	}
	if err := checkFileRead(r); err != nil {
		return nil, err
	}
	info, ok, err := Stat(ctx, r)
	if err != nil {
		return nil, ioError(err)
	}
	if !ok {
		return nil, failf("NOT_FOUND", "the file is not there any more")
	}
	if info.IsDir {
		return nil, failf("INVALID_INPUT", "only a file can be opened")
	}
	if info.Size > max {
		return nil, failf("TOO_LARGE", "this file is too large to open here")
	}
	rc, err := openFile(ctx, r)
	if err != nil {
		return nil, ctxOr(ctx, err)
	}
	defer rc.Close()
	body, err := io.ReadAll(io.LimitReader(rc, max+1))
	if err != nil {
		return nil, ctxOr(ctx, err)
	}
	if int64(len(body)) > max {
		return nil, failf("TOO_LARGE", "this file is too large to open here")
	}
	return body, nil
}

// checkFileRead refuses what cannot be opened as a file: a backup item (it
// has its own path), a Location root, and anything the capability row denies.
func checkFileRead(r Resolved) error {
	if r.ID.Kind == KindSnap {
		return failf("INVALID_INPUT", "a backup item opens from its backup view")
	}
	if r.ID.Rel == "" {
		return failf("INVALID_INPUT", "a location's root cannot be opened; choose a file inside it")
	}
	return Check(ActionRead, r)
}

// openFile opens a file on a connection for reading.
func openFile(ctx context.Context, r Resolved) (io.ReadCloser, error) {
	dir, base := r.Split()
	rfs, err := rclone.NewRcloneFS(ctx, r.Remote, dir)
	if err != nil {
		return nil, err
	}
	opCtx := rfs.OpContext(ctx)
	obj, err := rfs.Fs.NewObject(opCtx, base)
	if err != nil {
		return nil, err
	}
	return obj.Open(opCtx)
}

// fetch copies what open reads to the file p. The copy is written to a partial
// file first, so an interrupted fetch leaves no file that looks whole. It is
// read-only: an app that opens it then asks for another place to save changes,
// which would be lost here.
func fetch(ctx context.Context, open func() (io.ReadCloser, error), p string) error {
	dir := filepath.Dir(p)
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return ioError(err)
	}
	rc, err := open()
	if err != nil {
		return ctxOr(ctx, err)
	}
	defer rc.Close()
	out, err := os.CreateTemp(dir, ".partial-*")
	if err != nil {
		return ioError(err)
	}
	tmp := out.Name()
	_, err = io.Copy(out, rc)
	if cerr := out.Close(); err == nil {
		err = cerr
	}
	if err == nil {
		err = ctx.Err()
	}
	if err == nil {
		err = os.Chmod(tmp, 0o444)
	}
	if err != nil {
		_ = os.Remove(tmp)
		return ctxOr(ctx, err)
	}
	_ = os.Remove(p) // Windows does not rename over a read-only file
	if err := os.Rename(tmp, p); err != nil {
		_ = os.Remove(tmp)
		return ioError(err)
	}
	return nil
}

// cacheKey names the cache folder of a file: its Location, size and modified
// time. A changed file gets a new key and is copied again.
func cacheKey(r Resolved, info Info) string {
	sum := sha256.Sum256([]byte(fmt.Sprintf("%s\x00%d\x00%d", r.ID.Format(), info.Size, info.Modified.UnixNano())))
	return hex.EncodeToString(sum[:16])
}

// partialLife is how long a partial file without new bytes counts as a copy that
// is still being made. An older one was left by a copy that stopped.
const partialLife = time.Hour

// trim removes the least recently used copies until the cache holds at most
// its limit. keep is the copy just made and is never removed, nor is one that is
// still being made. A copy's modified time is the last time it was used.
func (c Cache) trim(keep string) {
	entries, err := os.ReadDir(c.Dir)
	if err != nil {
		return
	}
	type copyDir struct {
		dir  string
		size int64
		used time.Time
		busy bool
	}
	var all []copyDir
	var total int64
	for _, e := range entries {
		if !e.IsDir() {
			continue
		}
		d := copyDir{dir: filepath.Join(c.Dir, e.Name())}
		files, _ := os.ReadDir(d.dir)
		for _, f := range files {
			fi, err := f.Info()
			if err != nil || !fi.Mode().IsRegular() {
				continue
			}
			if strings.HasPrefix(f.Name(), ".partial-") {
				if time.Since(fi.ModTime()) > partialLife {
					_ = os.Remove(filepath.Join(d.dir, f.Name()))
					continue
				}
				d.busy = true
			}
			d.size += fi.Size()
			if fi.ModTime().After(d.used) {
				d.used = fi.ModTime()
			}
		}
		total += d.size
		all = append(all, d)
	}
	sort.Slice(all, func(a, b int) bool { return all[a].used.Before(all[b].used) })
	keepDir := filepath.Dir(keep)
	for _, d := range all {
		if total <= c.Limit {
			return
		}
		if d.dir == keepDir || d.busy {
			continue
		}
		if os.RemoveAll(d.dir) == nil {
			total -= d.size
		}
	}
}

// cancelled is the error for an operation the person stopped.
func cancelled() error {
	return failf("CANCELLED", "the copy was cancelled")
}

// ctxOr reports a cancelled context as CANCELLED and any other error as an
// I/O error.
func ctxOr(ctx context.Context, err error) error {
	if ctx.Err() != nil {
		return cancelled()
	}
	return ioError(err)
}
