package adapter

import (
	"bytes"
	"context"
	"fmt"
	"io"
	"os"
	"path"
	"strings"
	"sync"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/rclone"
	"github.com/hashicorp/golang-lru/v2/expirable"
	"github.com/rclone/rclone/fs"
	"github.com/rclone/rclone/fs/hash"
)

var (
	// globalDirCache stores directory listings.
	// Key is the backend identity plus the full path. Value is the list of fileInfos.
	// We use expirable LRU to ensure stale data eventually leaves.
	globalDirCache *expirable.LRU[string, []*fileInfo]
	cacheOnce      sync.Once
)

func getDirCache() *expirable.LRU[string, []*fileInfo] {
	cacheOnce.Do(func() {
		// 1000 directories, each entry expires in 10 minutes
		globalDirCache = expirable.NewLRU[string, []*fileInfo](1000, nil, 10*time.Minute)
	})
	return globalDirCache
}

type RESTAdapter struct {
	rfs *rclone.RcloneFS
	ctx context.Context
}

// NewRESTAdapter creates a REST protocol adapter over rclone fs
func NewRESTAdapter(rfs *rclone.RcloneFS) *RESTAdapter {
	return &RESTAdapter{
		rfs: rfs,
		ctx: rfs.Context(),
	}
}

func (a *RESTAdapter) dirCacheKey(listPath string) string {
	return fmt.Sprintf("%s|%s", a.rfs.FullPath(), path.Clean(listPath))
}

func (a *RESTAdapter) invalidateDirCache(listPath string) {
	getDirCache().Remove(a.dirCacheKey(listPath))
}

// ============================================================================
// CORE REST OPERATIONS
// ============================================================================

// GetConfig retrieves the repository configuration blob
// Maps to: GET /config
func (a *RESTAdapter) GetConfig(basePath string) ([]byte, error) {
	return a.GetBlob(basePath, "config", "")
}

// SaveConfig saves the repository configuration
// Maps to: POST /config?create=true
func (a *RESTAdapter) SaveConfig(basePath string, configData []byte) error {
	return a.SaveBlob(basePath, "config", "",
		io.NopCloser(bytes.NewReader(configData)))
}

// GetBlob retrieves a complete blob
// Maps to: GET /{type}/{name}
func (a *RESTAdapter) GetBlob(basePath, blobType, name string) ([]byte, error) {
	blobPath := path.Join(basePath, blobType, name)
	fmt.Fprintf(os.Stderr, "[DEBUG GetBlob] blobPath=%q\n", blobPath)

	// Get object from rclone fs
	obj, err := a.rfs.NewObject(a.ctx, blobPath)
	if err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG GetBlob] NewObject ERROR: %v\n", err)
		if strings.Contains(err.Error(), "not found") ||
			strings.Contains(err.Error(), "no such") {
			return nil, fmt.Errorf("blob not found: %w", err)
		}
		return nil, fmt.Errorf("failed to get blob %s: %w", blobPath, err)
	}

	// Open and read
	reader, err := obj.Open(a.ctx)
	if err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG GetBlob] Open ERROR: %v\n", err)
		return nil, fmt.Errorf("failed to open blob %s: %w", blobPath, err)
	}
	defer reader.Close()

	data, err := io.ReadAll(reader)
	if err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG GetBlob] ReadAll ERROR: %v\n", err)
		return nil, fmt.Errorf("failed to read blob %s: %w", blobPath, err)
	}
	fmt.Fprintf(os.Stderr, "[DEBUG GetBlob] OK: blobPath=%q bytes=%d\n", blobPath, len(data))

	return data, nil
}

// OpenBlob opens a blob for reading as a stream
// Maps to: GET /{type}/{name}
func (a *RESTAdapter) OpenBlob(basePath, blobType, name string) (io.ReadCloser, error) {
	blobPath := path.Join(basePath, blobType, name)
	fmt.Fprintf(os.Stderr, "[DEBUG OpenBlob] blobPath=%q\n", blobPath)

	obj, err := a.rfs.NewObject(a.ctx, blobPath)
	if err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG OpenBlob] NewObject ERROR: %v\n", err)
		if strings.Contains(err.Error(), "not found") ||
			strings.Contains(err.Error(), "no such") {
			return nil, fmt.Errorf("blob not found: %s", blobPath)
		}
		return nil, fmt.Errorf("failed to get blob %s: %w", blobPath, err)
	}
	fmt.Fprintf(os.Stderr, "[DEBUG OpenBlob] OK: %q size=%d\n", blobPath, obj.Size())

	return obj.Open(a.ctx)
}

// GetBlobRange retrieves a partial blob (with byte range)
// Maps to: GET /{type}/{name} with Range header
func (a *RESTAdapter) GetBlobRange(basePath, blobType, name string,
	offset, length int64) (io.ReadCloser, error) {

	blobPath := path.Join(basePath, blobType, name)
	fmt.Fprintf(os.Stderr, "[DEBUG GetBlobRange] blobPath=%q offset=%d length=%d\n", blobPath, offset, length)

	obj, err := a.rfs.NewObject(a.ctx, blobPath)
	if err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG GetBlobRange] NewObject ERROR: %v\n", err)
		return nil, fmt.Errorf("blob not found: %w", err)
	}

	// Try range-aware open if backend supports it
	reader, err := obj.Open(a.ctx, &fs.RangeOption{
		Start: offset,
		End:   offset + length - 1,
	})

	if err != nil {
		// Fallback: open full and skip to offset
		reader, err = obj.Open(a.ctx)
		if err != nil {
			return nil, fmt.Errorf("failed to open blob: %w", err)
		}

		// Skip to offset
		_, err = io.CopyN(io.Discard, reader, offset)
		if err != nil && err != io.EOF {
			reader.Close()
			return nil, fmt.Errorf("failed to seek to offset: %w", err)
		}

		// Wrap in simple limited reader
		return &limitedReader{
			reader: reader,
			limit:  length,
		}, nil
	}

	return reader, nil
}

// SaveBlob saves a blob to rclone filesystem
// Maps to: POST /{type}/{name}?create=true
func (a *RESTAdapter) SaveBlob(basePath, blobType, name string,
	data io.Reader) error {

	blobPath := path.Join(basePath, blobType, name)
	fmt.Fprintf(os.Stderr, "[DEBUG SaveBlob] basePath=%q type=%q name=%q blobPath=%q\n", basePath, blobType, name, blobPath)

	// Ensure directory exists
	dirPath := path.Dir(blobPath)
	if err := a.rfs.Mkdir(a.ctx, dirPath); err != nil {
		// Ignore "exists" errors
		if !strings.Contains(err.Error(), "exists") {
			// Just log, don't fail, rclone might handle auto-creation
			// return fmt.Errorf("failed to create directory %s: %w", dirPath, err)
		}
	}

	// Wrap data for size detection (required by fs.Put)
	// In strict rclone usage, we need an ObjectInfo.
	// For streaming uploads without size, we might need a Rcat equivalent or pass nil if allowed.
	// We'll use a simple wrapper that returns -1 for unknown size if needed,
	// or try to cast if it's a bytes.Reader.

	var size int64 = -1
	if bReader, ok := data.(*bytes.Reader); ok {
		size = int64(bReader.Len())
	}
	fmt.Fprintf(os.Stderr, "[DEBUG SaveBlob] size=%d (known=%v)\n", size, size >= 0)

	srcInfo := &fileInfo{
		// Use the full path relative to FS root (not just the base name).
		// path.Join("/", "key", "abc") = "/key/abc"; strip leading slash so
		// rclone's Put stores the file at <root>/key/abc, not at <root>/abc.
		name:    strings.TrimPrefix(blobPath, "/"),
		size:    size,
		modTime: time.Now(),
	}
	fmt.Fprintf(os.Stderr, "[DEBUG SaveBlob] srcInfo.Remote()=%q size=%d\n", srcInfo.Remote(), size)

	// Put object (this uploads to cloud provider)
	_, err := a.rfs.Put(a.ctx, data, srcInfo)
	if err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG SaveBlob] Put ERROR: %v\n", err)
		return fmt.Errorf("failed to save blob %s: %w", blobPath, err)
	}
	a.invalidateDirCache(path.Join(basePath, blobType))
	fmt.Fprintf(os.Stderr, "[DEBUG SaveBlob] OK: %q\n", blobPath)

	return nil
}

// DeleteBlob removes a blob from rclone filesystem
// Maps to: DELETE /{type}/{name}
func (a *RESTAdapter) DeleteBlob(basePath, blobType, name string) error {
	blobPath := path.Join(basePath, blobType, name)
	fmt.Fprintf(os.Stderr, "[DEBUG DeleteBlob] blobPath=%q\n", blobPath)

	obj, err := a.rfs.NewObject(a.ctx, blobPath)
	if err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG DeleteBlob] not found, skipping: %v\n", err)
		// Blob already doesn't exist - no error
		return nil
	}

	if err := obj.Remove(a.ctx); err != nil {
		// If already deleted, that's fine
		if strings.Contains(err.Error(), "not found") {
			fmt.Fprintf(os.Stderr, "[DEBUG DeleteBlob] already gone: %q\n", blobPath)
			return nil
		}
		fmt.Fprintf(os.Stderr, "[DEBUG DeleteBlob] Remove ERROR: %v\n", err)
		return fmt.Errorf("failed to delete blob %s: %w", blobPath, err)
	}
	a.invalidateDirCache(path.Join(basePath, blobType))
	fmt.Fprintf(os.Stderr, "[DEBUG DeleteBlob] OK: %q\n", blobPath)

	return nil
}

// StatBlob returns information about a blob
func (a *RESTAdapter) StatBlob(basePath, blobType, name string) (*fileInfo, error) {
	blobPath := path.Join(basePath, blobType, name)
	fmt.Fprintf(os.Stderr, "[DEBUG StatBlob] blobPath=%q\n", blobPath)
	obj, err := a.rfs.NewObject(a.ctx, blobPath)
	if err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG StatBlob] ERROR: %v\n", err)
		return nil, fmt.Errorf("stat failed: %w", err)
	}
	fmt.Fprintf(os.Stderr, "[DEBUG StatBlob] OK: remote=%q size=%d\n", obj.Remote(), obj.Size())
	return &fileInfo{
		name:    obj.Remote(),
		size:    obj.Size(),
		modTime: obj.ModTime(a.ctx),
	}, nil
}

// ListBlobsWithInfo lists all blobs with metadata.
func (a *RESTAdapter) ListBlobsWithInfo(basePath, blobType string) ([]*fileInfo, error) {
	listPath := path.Join(basePath, blobType)
	cacheKey := a.dirCacheKey(listPath)
	fmt.Fprintf(os.Stderr, "[DEBUG ListBlobsWithInfo] listPath=%q\n", listPath)

	// 1. Check Cache
	cache := getDirCache()
	if cached, ok := cache.Get(cacheKey); ok {
		fmt.Fprintf(os.Stderr, "[DEBUG ListBlobsWithInfo] CACHE HIT: %q (%d entries)\n", listPath, len(cached))
		return cached, nil
	}

	var blobs []*fileInfo

	// 2. Perform List
	lister, err := a.rfs.List(a.ctx, listPath)
	if err != nil {
		// Treat a missing directory as empty — not an error.
		if strings.Contains(err.Error(), "not found") ||
			strings.Contains(err.Error(), "no such") ||
			strings.Contains(err.Error(), "directory not found") {
			fmt.Fprintf(os.Stderr, "[DEBUG ListBlobsWithInfo] dir not found, returning empty: %v\n", err)
			return blobs, nil
		}
		fmt.Fprintf(os.Stderr, "[DEBUG ListBlobsWithInfo] List ERROR: %v\n", err)
		return nil, fmt.Errorf("failed to list blobs in %s: %w", listPath, err)
	}

	for _, entry := range lister {
		if obj, ok := entry.(fs.Object); ok {
			blobs = append(blobs, &fileInfo{
				name:    path.Base(obj.Remote()),
				size:    obj.Size(),
				modTime: obj.ModTime(a.ctx),
			})
		}
	}

	// 3. Memory Cap Check (Estimate ~200 bytes per fileInfo)
	memCapMB := rclone.BrowseCacheMemoryCap()
	estimatedBytes := int64(len(blobs)) * 200
	if memCapMB > 0 && estimatedBytes > int64(memCapMB)*1024*1024 {
		fmt.Fprintf(os.Stderr, "[WARNING ListBlobsWithInfo] Memory limit exceeded (%d > %dMB). Skipping cache for %s\n",
			estimatedBytes, memCapMB, listPath)
	} else {
		// Cache it
		cache.Add(cacheKey, blobs)
	}

	fmt.Fprintf(os.Stderr, "[DEBUG ListBlobsWithInfo] OK: listPath=%q count=%d\n", listPath, len(blobs))
	return blobs, nil
}

// ListBlobs lists all blobs in a directory (names only)
func (a *RESTAdapter) ListBlobs(basePath, blobType string) ([]string, error) {
	infos, err := a.ListBlobsWithInfo(basePath, blobType)
	if err != nil {
		return nil, err
	}
	var names []string
	for _, info := range infos {
		names = append(names, info.name)
	}
	return names, nil
}

// CreateRepository initializes repository directory structure.
// Directory names MUST match FileType.String() (singular) since all backend
// operations derive the path from t.String(): "key", "lock", "snapshot", etc.
func (a *RESTAdapter) CreateRepository(basePath string) error {
	dirs := []string{
		path.Join(basePath, "data"),     // PackFile
		path.Join(basePath, "snapshot"), // SnapshotFile
		path.Join(basePath, "index"),    // IndexFile
		path.Join(basePath, "lock"),     // LockFile
		path.Join(basePath, "key"),      // KeyFile
	}
	fmt.Fprintf(os.Stderr, "[DEBUG CreateRepository] basePath=%q dirs=%v\n", basePath, dirs)

	for _, dir := range dirs {
		if err := a.rfs.Mkdir(a.ctx, dir); err != nil {
			if !strings.Contains(err.Error(), "exists") {
				fmt.Fprintf(os.Stderr, "[DEBUG CreateRepository] mkdir %q ERROR: %v\n", dir, err)
				return fmt.Errorf("failed to create directory %s: %w", dir, err)
			}
			fmt.Fprintf(os.Stderr, "[DEBUG CreateRepository] mkdir %q already exists\n", dir)
		} else {
			fmt.Fprintf(os.Stderr, "[DEBUG CreateRepository] mkdir %q OK\n", dir)
		}
		a.invalidateDirCache(dir)
	}

	fmt.Fprintf(os.Stderr, "[DEBUG CreateRepository] all dirs ready\n")
	return nil
}

// ============================================================================
// HELPER TYPES
// ============================================================================

// limitedReader wraps a reader to limit bytes read
type limitedReader struct {
	reader io.ReadCloser
	limit  int64
}

func (lr *limitedReader) Read(p []byte) (int, error) {
	if lr.limit <= 0 {
		return 0, io.EOF
	}

	if int64(len(p)) > lr.limit {
		p = p[:lr.limit]
	}

	n, err := lr.reader.Read(p)
	lr.limit -= int64(n)
	return n, err
}

func (lr *limitedReader) Close() error {
	return lr.reader.Close()
}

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
