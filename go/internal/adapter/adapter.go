package adapter

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"io"
	"math/rand/v2"
	"net"
	"net/url"
	"os"
	"path"
	"strings"
	"sync"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/debuglog"
	"github.com/SyncterOrg/Syncter/go/internal/rclone"
	"github.com/rclone/rclone/fs"
	"github.com/rclone/rclone/fs/hash"
	"github.com/rclone/rclone/fs/operations"
	"github.com/rclone/rclone/fs/walk"
)

// RESTAdapter maps restic's REST-style backend operations (GET/POST/DELETE on
// /{type}/{name}) onto an rclone filesystem.
//
// Every method takes the caller's context, so cancelling an operation (or
// losing a repository lock) aborts in-flight transfers. Listings are never
// cached: restic's correctness (prune, lock conflict detection, incremental
// index loads) depends on seeing files written by other devices. Object
// handles from listings and uploads are cached (see objectCache).
type RESTAdapter struct {
	rfs *rclone.RcloneFS

	// knownDirs holds directories known to exist, so SaveBlob does not spend
	// a Mkdir round trip on every upload.
	knownDirs sync.Map

	objects objectCache
	// packs holds data pack objects this adapter read or listed: a file's
	// blobs often lie in two or three separate ranges of one pack, and each
	// range is a separate read.
	packs objectCache
}

// NewRESTAdapter creates a REST protocol adapter over rclone fs
func NewRESTAdapter(rfs *rclone.RcloneFS) *RESTAdapter {
	return &RESTAdapter{rfs: rfs}
}

// IsNotFound reports whether err means that the object or directory does not
// exist. rclone backends return the fs.ErrorObjectNotFound/ErrorDirNotFound
// sentinels; the string checks cover backends that surface provider errors.
//
// It must never be true when the storage could not be asked: callers read
// "not found" as an empty folder, and a clean-up would delete everything.
func IsNotFound(err error) bool {
	if err == nil || IsUnreachable(err) {
		return false
	}
	if errors.Is(err, fs.ErrorObjectNotFound) || errors.Is(err, fs.ErrorDirNotFound) {
		return true
	}
	if errors.Is(err, os.ErrNotExist) {
		return true
	}
	// Reads and deletes of cached objects skip the HEAD that would have
	// reported fs.ErrorObjectNotFound, so they see the provider's own words:
	// S3 "NoSuchKey", OneDrive "itemNotFound", Dropbox/Box/B2 "not_found".
	// A bare "no such" is not one of them: "no such host" is a network error.
	s := strings.ToLower(err.Error())
	for _, marker := range []string{"not found", "not_found", "notfound", "no such file", "nosuchkey", "does not exist"} {
		if strings.Contains(s, marker) {
			return true
		}
	}
	return false
}

// IsUnreachable reports errors of the connection: the storage gave no answer,
// or the sign-in to it failed. Some of their texts contain "not found" (an
// OAuth client, a Windows network path).
func IsUnreachable(err error) bool {
	var (
		dnsErr *net.DNSError
		opErr  *net.OpError
		urlErr *url.Error
	)
	if errors.As(err, &dnsErr) || errors.As(err, &opErr) || errors.As(err, &urlErr) || isNetworkPathError(err) {
		return true
	}
	s := strings.ToLower(err.Error())
	for _, marker := range []string{
		"no such host", "network path", "network name", "connection lost", "connection reset", "connection refused",
		"oauth2:", "fetch token",
	} {
		if strings.Contains(s, marker) {
			return true
		}
	}
	return false
}

// op returns the context for one operation (the caller's cancellation plus
// the filesystem's rclone configuration). It fails fast when ctx is already
// done, because not every rclone backend checks the context (local disk I/O
// does not).
func (a *RESTAdapter) op(ctx context.Context) (context.Context, error) {
	if ctx != nil {
		if err := ctx.Err(); err != nil {
			return nil, err
		}
	}
	return a.rfs.OpContext(ctx), nil
}

// cache returns the object cache for files of blobType.
func (a *RESTAdapter) cache(blobType string) *objectCache {
	if strings.HasPrefix(blobType, "data") {
		return &a.packs
	}
	return &a.objects
}

// object returns the object at p (a file of blobType), from the cache when
// this adapter listed, uploaded or read it before, and from the backend (one
// metadata request) otherwise.
func (a *RESTAdapter) object(ctx context.Context, blobType, p string) (fs.Object, error) {
	cache := a.cache(blobType)
	if obj := cache.get(p); obj != nil {
		return obj, nil
	}
	started := time.Now()
	obj, err := a.rfs.NewObject(ctx, p)
	traceOp("head", p, started)
	if err == nil {
		cache.put(obj)
	}
	return obj, err
}

// gone reports whether p, a remembered object whose read just failed, no
// longer exists, and forgets it. restic retries a failed read for minutes
// unless the error says not-found, and a provider's own wording for a GET of
// a deleted file may not (a lock released between listing and reading it
// stalled OneDrive clean-ups for ~95 s). NewObject reports it as
// fs.ErrorObjectNotFound on every backend.
func (a *RESTAdapter) gone(ctx context.Context, blobType, p string) bool {
	cache := a.cache(blobType)
	cache.forget(p)
	started := time.Now()
	obj, err := a.rfs.NewObject(ctx, p)
	traceOp("head", p, started)
	if err == nil {
		cache.put(obj) // a fresh handle for restic's retry
	}
	return IsNotFound(err)
}

// traceOp logs one storage request and its duration when diagnostic logging
// is on (tool/perf/engine_bench.py --debug sums these per user action).
func traceOp(op, p string, start time.Time) {
	if debuglog.Enabled() {
		debuglog.Printf("[storage-op] %s %s %dms", op, p, time.Since(start).Milliseconds())
	}
}

// ============================================================================
// CORE REST OPERATIONS
// ============================================================================

// GetConfig retrieves the repository configuration blob
// Maps to: GET /config
func (a *RESTAdapter) GetConfig(ctx context.Context, basePath string) ([]byte, error) {
	return a.GetBlob(ctx, basePath, "config", "")
}

// SaveConfig saves the repository configuration
// Maps to: POST /config?create=true
func (a *RESTAdapter) SaveConfig(ctx context.Context, basePath string, configData []byte) error {
	return a.SaveBlob(ctx, basePath, "config", "", bytes.NewReader(configData))
}

// GetBlob retrieves a complete blob
// Maps to: GET /{type}/{name}
func (a *RESTAdapter) GetBlob(ctx context.Context, basePath, blobType, name string) ([]byte, error) {
	rc, err := a.OpenBlob(ctx, basePath, blobType, name)
	if err != nil {
		return nil, err
	}
	defer rc.Close()

	data, err := io.ReadAll(rc)
	if err != nil {
		return nil, fmt.Errorf("failed to read blob %s: %w", path.Join(basePath, blobType, name), err)
	}
	return data, nil
}

// OpenBlob opens a blob for reading as a stream
// Maps to: GET /{type}/{name}
func (a *RESTAdapter) OpenBlob(ctx context.Context, basePath, blobType, name string) (io.ReadCloser, error) {
	return a.GetBlobRange(ctx, basePath, blobType, name, 0, 0)
}

// GetBlobRange opens length bytes of a blob starting at offset. As in
// restic's backend.Load, length <= 0 reads to the end of the blob.
// Maps to: GET /{type}/{name} with Range header
func (a *RESTAdapter) GetBlobRange(ctx context.Context, basePath, blobType, name string, offset, length int64) (io.ReadCloser, error) {
	blobPath := path.Join(basePath, blobType, name)
	ctx, err := a.op(ctx)
	if err != nil {
		return nil, err
	}

	cached := a.cache(blobType).get(blobPath) != nil
	obj, err := a.object(ctx, blobType, blobPath)
	if err != nil {
		if IsNotFound(err) {
			return nil, fmt.Errorf("blob not found: %s: %w", blobPath, err)
		}
		return nil, fmt.Errorf("failed to get blob %s: %w", blobPath, err)
	}
	if length <= 0 && obj.Size() > offset {
		length = obj.Size() - offset
	}
	if length >= parallelReadMin && !rclone.SessionBased(a.rfs.Type()) {
		traceOp("get-parallel", blobPath, time.Now())
		ahead := parallelReadAhead()
		return openParallel(ctx, obj, offset, length, parallelChunkSize(length, ahead), ahead), nil
	}

	// rclone requires every backend to honour RangeOption. There is
	// deliberately no "download everything and skip" fallback: it hid real
	// errors and turned a transient failure into a full pack download.
	var opts []fs.OpenOption
	if offset > 0 || length > 0 {
		end := int64(-1) // to EOF
		if length > 0 {
			end = offset + length - 1
		}
		opts = append(opts, &fs.RangeOption{Start: offset, End: end})
	}
	started := time.Now()
	rc, err := obj.Open(ctx, opts...)
	traceOp("get", blobPath, started)
	if err != nil {
		if cached && IsNotFound(err) {
			a.cache(blobType).forget(blobPath)
		} else if cached && a.gone(ctx, blobType, blobPath) {
			return nil, fmt.Errorf("blob not found: %s: %w (%v)", blobPath, fs.ErrorObjectNotFound, err)
		}
		return nil, fmt.Errorf("failed to open blob %s: %w", blobPath, err)
	}
	if length > 0 {
		return &limitedReadCloser{Reader: io.LimitReader(rc, length), Closer: rc}, nil
	}
	return rc, nil
}

// SaveBlob saves a blob to rclone filesystem. Files that every device reads
// on opening the repository (index, snapshot, key, lock, config) must never
// be visible half written: one such file makes every later backup fail. On
// storage that shows uploads in progress they get a temporary name first, in
// the form restic uses and ignores itself.
// Maps to: POST /{type}/{name}?create=true
func (a *RESTAdapter) SaveBlob(ctx context.Context, basePath, blobType, name string, data io.Reader) error {
	blobPath := path.Join(basePath, blobType, name)
	ctx, err := a.op(ctx)
	if err != nil {
		return err
	}
	a.ensureDir(ctx, path.Dir(blobPath))

	// Pass the real size when it is known: some rclone backends reject
	// unknown-size uploads, and others pick slower streaming code paths.
	// restic hands us a backend.RewindReader, which reports its Length.
	size := int64(-1)
	switch r := data.(type) {
	case interface{ Length() int64 }:
		size = r.Length()
	case *bytes.Reader:
		size = int64(r.Len())
	}

	isPack := strings.HasPrefix(blobType, "data")
	features := a.rfs.Features()
	viaTemp := !isPack && features.PartialUploads && features.Move != nil

	// Use the full path relative to the FS root (not just the base name).
	// path.Join("/", "key", "abc") = "/key/abc"; strip the leading slash
	// so rclone stores the file at <root>/key/abc, not at <root>/abc.
	finalName := strings.TrimPrefix(blobPath, "/")
	uploadName := finalName
	if viaTemp {
		uploadName = tempName(finalName)
	}
	srcInfo := &fileInfo{name: uploadName, size: size, modTime: time.Now()}
	started := time.Now()
	obj, err := a.rfs.Put(ctx, data, srcInfo)
	traceOp("put", blobPath, started)
	if err == nil && size >= 0 && obj.Size() >= 0 && obj.Size() != size {
		err = fmt.Errorf("the storage kept %d of %d bytes", obj.Size(), size)
	}
	if err == nil {
		err = a.syncLocalFile(uploadName)
	}
	if err == nil && viaTemp {
		started = time.Now()
		var moved fs.Object
		moved, err = features.Move(ctx, obj, finalName)
		traceOp("rename", blobPath, started)
		if err == nil {
			obj = moved
			err = a.syncLocalDir(path.Dir(finalName))
		}
	}
	if err != nil {
		if viaTemp && obj != nil {
			cleanup, cancel := context.WithTimeout(context.WithoutCancel(ctx), 10*time.Second)
			_ = obj.Remove(cleanup)
			cancel()
		}
		return fmt.Errorf("failed to save blob %s: %w", blobPath, err)
	}
	// Locks, index and snapshot files are read or deleted again soon; packs
	// are not, and there can be many of them.
	if !isPack {
		a.objects.put(obj)
	}
	return nil
}

// tempMarker is part of every temporary upload name, as in restic's own local
// storage. No repository file has it in its name.
const tempMarker = "-tmp-"

func tempName(name string) string {
	return fmt.Sprintf("%s%s%08x", name, tempMarker, rand.Uint32())
}

func isTempName(name string) bool { return strings.Contains(name, tempMarker) }

// EnsureDir creates dir unless this adapter knows it exists (see ensureDir).
func (a *RESTAdapter) EnsureDir(ctx context.Context, dir string) {
	if ctx, err := a.op(ctx); err == nil {
		a.ensureDir(ctx, dir)
	}
}

// ensureDir creates dir once per adapter. Errors are deliberately ignored:
// most backends create parent directories on Put, and Put reports real
// failures.
func (a *RESTAdapter) ensureDir(ctx context.Context, dir string) {
	if dir == "" || dir == "." || dir == "/" {
		return
	}
	if _, ok := a.knownDirs.Load(dir); ok {
		return
	}
	started := time.Now()
	err := a.rfs.Mkdir(ctx, dir)
	traceOp("mkdir", dir, started)
	if err == nil || strings.Contains(err.Error(), "exists") {
		a.knownDirs.Store(dir, struct{}{})
	}
}

// DeleteBlob removes a blob from rclone filesystem. Deleting a blob that does
// not exist succeeds; any other failure is returned so callers (for example
// lock release or prune) do not assume a file is gone when it is not.
// Maps to: DELETE /{type}/{name}
func (a *RESTAdapter) DeleteBlob(ctx context.Context, basePath, blobType, name string) error {
	blobPath := path.Join(basePath, blobType, name)
	ctx, err := a.op(ctx)
	if err != nil {
		return err
	}

	obj, err := a.object(ctx, blobType, blobPath)
	if err != nil {
		if IsNotFound(err) {
			return nil
		}
		return fmt.Errorf("failed to delete blob %s: %w", blobPath, err)
	}
	a.cache(blobType).forget(blobPath)
	started := time.Now()
	err = obj.Remove(ctx)
	traceOp("delete", blobPath, started)
	if err != nil && !IsNotFound(err) {
		return fmt.Errorf("failed to delete blob %s: %w", blobPath, err)
	}
	return nil
}

// StatBlob returns information about a blob. Only name and size are filled
// in: reading the modification time costs an extra request per object on
// some backends (e.g. S3), and restic does not use it.
func (a *RESTAdapter) StatBlob(ctx context.Context, basePath, blobType, name string) (*fileInfo, error) {
	blobPath := path.Join(basePath, blobType, name)
	ctx, err := a.op(ctx)
	if err != nil {
		return nil, err
	}
	obj, err := a.object(ctx, blobType, blobPath)
	if err != nil {
		return nil, fmt.Errorf("stat failed: %w", err)
	}
	return &fileInfo{name: obj.Remote(), size: obj.Size()}, nil
}

// list lists dir. rclone's local storage answers "not found" for every folder
// it cannot look at and an empty list for one it may not read. A folder that
// looks empty is therefore opened once more to learn why.
func (a *RESTAdapter) list(ctx context.Context, dir string) (fs.DirEntries, error) {
	entries, err := a.rfs.List(ctx, dir)
	if len(entries) == 0 && (err == nil || IsNotFound(err)) {
		if localErr := a.checkLocalDir(dir); localErr != nil {
			return nil, localErr
		}
	}
	return entries, err
}

// ListBlobsWithInfo lists all blobs (names and sizes) in a directory. A
// missing directory is reported as empty.
func (a *RESTAdapter) ListBlobsWithInfo(ctx context.Context, basePath, blobType string) ([]*fileInfo, error) {
	listPath := path.Join(basePath, blobType)
	ctx, err := a.op(ctx)
	if err != nil {
		return nil, err
	}
	started := time.Now()
	entries, err := a.list(ctx, listPath)
	traceOp("list", listPath, started)
	if err != nil {
		if IsNotFound(err) {
			return nil, nil
		}
		return nil, fmt.Errorf("failed to list blobs in %s: %w", listPath, err)
	}

	blobs := make([]*fileInfo, 0, len(entries))
	for _, entry := range entries {
		if obj, ok := entry.(fs.Object); ok && !isTempName(obj.Remote()) {
			// Do not call obj.ModTime: it costs a HEAD request per object on
			// some backends, and restic only needs name and size.
			blobs = append(blobs, &fileInfo{name: path.Base(obj.Remote()), size: obj.Size()})
			a.cache(blobType).put(obj)
		}
	}
	return blobs, nil
}

// ListBlobsRecursive lists every object below dir at any depth (names and
// sizes). It uses the backend's recursive listing (one paginated request on
// S3, B2, GCS, Drive, ...) where available and walks directories otherwise.
// A missing directory is reported as empty.
func (a *RESTAdapter) ListBlobsRecursive(ctx context.Context, basePath, dir string) ([]*fileInfo, error) {
	listPath := path.Join(basePath, dir)
	ctx, err := a.op(ctx)
	if err != nil {
		return nil, err
	}
	var (
		mu    sync.Mutex
		blobs []*fileInfo
	)
	started := time.Now()
	defer traceOp("listr", listPath, started)
	if root, ok := a.rfs.LocalPath(listPath); ok {
		return listLocalTree(ctx, root)
	}
	err = walk.ListR(ctx, a.rfs.Fs, listPath, true, -1, walk.ListObjects, func(entries fs.DirEntries) error {
		mu.Lock()
		defer mu.Unlock()
		for _, entry := range entries {
			if obj, ok := entry.(fs.Object); ok {
				blobs = append(blobs, &fileInfo{name: path.Base(obj.Remote()), size: obj.Size()})
			}
		}
		return nil
	})
	if err != nil {
		if IsNotFound(err) {
			// The answer can also mean a folder below dir that was removed
			// during the listing. Only a missing dir itself is empty.
			if entries, topErr := a.list(ctx, listPath); len(entries) == 0 && (topErr == nil || IsNotFound(topErr)) {
				return nil, nil
			}
			return nil, fmt.Errorf("failed to list blobs below %s: the folder changed: %v", listPath, err)
		}
		return nil, fmt.Errorf("failed to list blobs below %s: %w", listPath, err)
	}
	return blobs, nil
}

// ListEntries returns the names of the files and directories directly inside
// dir. A missing directory is reported as empty.
func (a *RESTAdapter) ListEntries(ctx context.Context, basePath, dir string) (files, dirs []string, err error) {
	ctx, err = a.op(ctx)
	if err != nil {
		return nil, nil, err
	}
	entries, err := a.list(ctx, path.Join(basePath, dir))
	if err != nil {
		if IsNotFound(err) {
			return nil, nil, nil
		}
		return nil, nil, err
	}
	for _, entry := range entries {
		name := path.Base(entry.Remote())
		switch entry.(type) {
		case fs.Directory:
			dirs = append(dirs, name)
		case fs.Object:
			files = append(files, name)
		}
	}
	return files, dirs, nil
}

// MoveBlob moves a blob, server-side where the backend supports it and by
// copy+delete otherwise. A missing source counts as already moved, which
// makes interrupted migrations resumable.
func (a *RESTAdapter) MoveBlob(ctx context.Context, basePath, srcDir, srcName, dstDir, dstName string) error {
	srcPath := path.Join(basePath, srcDir, srcName)
	dstPath := strings.TrimPrefix(path.Join(basePath, dstDir, dstName), "/")
	ctx, err := a.op(ctx)
	if err != nil {
		return err
	}
	a.cache(srcDir).forget(srcPath)
	src, err := a.rfs.NewObject(ctx, srcPath)
	if err != nil {
		if IsNotFound(err) {
			return nil
		}
		return fmt.Errorf("move %s: %w", srcPath, err)
	}
	a.ensureDir(ctx, path.Dir(dstPath))
	dst, err := a.rfs.NewObject(ctx, dstPath)
	if err != nil {
		if !IsNotFound(err) {
			return fmt.Errorf("move %s: %w", srcPath, err)
		}
		dst = nil
	}
	if _, err := operations.Move(ctx, a.rfs.Fs, dst, dstPath, src); err != nil {
		return fmt.Errorf("move %s to %s: %w", srcPath, dstPath, err)
	}
	return nil
}

// RemoveDir removes an empty directory. Missing directories and backends
// without real directories are not an error.
func (a *RESTAdapter) RemoveDir(ctx context.Context, basePath, dir string) error {
	ctx, err := a.op(ctx)
	if err != nil {
		return err
	}
	if err := a.rfs.Rmdir(ctx, path.Join(basePath, dir)); err != nil && !IsNotFound(err) {
		return err
	}
	a.knownDirs.Delete(path.Join(basePath, dir))
	return nil
}

// ListBlobs lists all blobs in a directory (names only)
func (a *RESTAdapter) ListBlobs(ctx context.Context, basePath, blobType string) ([]string, error) {
	infos, err := a.ListBlobsWithInfo(ctx, basePath, blobType)
	if err != nil {
		return nil, err
	}
	names := make([]string, 0, len(infos))
	for _, info := range infos {
		names = append(names, info.name)
	}
	return names, nil
}

// CreateRepository creates the directories of restic's standard repository
// layout. restic itself does not need them (Save creates directories on
// demand); this exists for tooling and tests.
func (a *RESTAdapter) CreateRepository(ctx context.Context, basePath string) error {
	dirs := []string{
		path.Join(basePath, "data"),
		path.Join(basePath, "snapshots"),
		path.Join(basePath, "index"),
		path.Join(basePath, "locks"),
		path.Join(basePath, "keys"),
	}
	ctx, err := a.op(ctx)
	if err != nil {
		return err
	}
	for _, dir := range dirs {
		if err := a.rfs.Mkdir(ctx, dir); err != nil && !strings.Contains(err.Error(), "exists") {
			return fmt.Errorf("failed to create directory %s: %w", dir, err)
		}
		a.knownDirs.Store(dir, struct{}{})
	}
	return nil
}

// ============================================================================
// HELPER TYPES
// ============================================================================

type limitedReadCloser struct {
	io.Reader
	io.Closer
}

// BlobInfo is the name and size of a listed blob.
type BlobInfo = *fileInfo

// fileInfo implements fs.ObjectInfo for uploading
type fileInfo struct {
	name    string
	size    int64
	modTime time.Time
}

func (f *fileInfo) Name() string                                    { return f.name }
func (f *fileInfo) Size() int64                                     { return f.size }
func (f *fileInfo) ModTime(context.Context) time.Time               { return f.modTime }
func (f *fileInfo) IsDir() bool                                     { return false }
func (f *fileInfo) ID() string                                      { return "" }
func (f *fileInfo) Remote() string                                  { return f.name }
func (f *fileInfo) Hash(context.Context, hash.Type) (string, error) { return "", nil }
func (f *fileInfo) Storable() bool                                  { return true }
func (f *fileInfo) String() string                                  { return f.name }
func (f *fileInfo) Fs() fs.Info                                     { return nil }
