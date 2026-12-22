package adapter

import (
	"context"
	"io"
	"runtime"
	"strings"
	"sync"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/crash"
	"github.com/rclone/rclone/fs"
)

// objectCacheLimit bounds the remembered objects (a few hundred bytes each).
// Data packs have their own cache, so a restore or prune reading thousands of
// packs cannot push out the index, snapshot and lock files.
const objectCacheLimit = 8192

// objectCache remembers objects this adapter listed, uploaded or looked up,
// so reading or deleting them again skips the metadata request rclone's
// NewObject costs (a HEAD on S3, a lookup on Drive and OneDrive): ~130 ms per
// file on R2, ~500 ms on OneDrive.
//
// Only object handles are kept, never listings. Repository files are
// immutable and content-addressed, so a remembered object cannot go stale;
// one deleted by another device fails on GET exactly as the HEAD would.
type objectCache struct {
	mu      sync.Mutex
	objects map[string]fs.Object
}

func cacheKey(p string) string { return strings.TrimPrefix(p, "/") }

func (c *objectCache) get(p string) fs.Object {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.objects[cacheKey(p)]
}

func (c *objectCache) put(obj fs.Object) {
	if obj == nil {
		return
	}
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.objects == nil || len(c.objects) >= objectCacheLimit {
		c.objects = make(map[string]fs.Object)
	}
	c.objects[cacheKey(obj.Remote())] = obj
}

func (c *objectCache) forget(p string) {
	c.mu.Lock()
	defer c.mu.Unlock()
	delete(c.objects, cacheKey(p))
}

// Ranges at least parallelReadMin long are fetched in pieces,
// parallelReadAhead at a time. One stream from cold object storage is slow
// (R2: ~0.9 MB/s for a pack nobody read recently; 4-8 ranges reach ~3 MB/s),
// and restoring a folder or opening a large file usually needs only a few
// packs, so restic's per-pack parallelism does not help there.
const (
	parallelReadMin      = 2 << 20
	parallelReadMinChunk = 1 << 20
	parallelReadMaxChunk = 4 << 20
)

// parallelChunkSize spreads length over the read-ahead window, in 1-4 MiB
// pieces (smaller pieces would spend more time on request overhead).
func parallelChunkSize(length int64, ahead int) int64 {
	return max(parallelReadMinChunk, min(parallelReadMaxChunk, length/int64(ahead)))
}

// parallelReadAhead is the number of chunks buffered per read. Phones keep
// less in memory: restore runs up to 10 reads at once.
func parallelReadAhead() int {
	if runtime.GOOS == "android" || runtime.GOOS == "ios" {
		return 2
	}
	return 4
}

type rangeChunk struct {
	data []byte
	err  error
	done chan struct{}
}

// parallelRangeReader returns obj[offset, offset+length) in order while
// fetching up to ahead chunks concurrently. Close cancels outstanding
// requests.
type parallelRangeReader struct {
	chunks []*rangeChunk
	next   int
	buf    []byte
	slots  chan struct{}
	cancel context.CancelFunc
}

func openParallel(ctx context.Context, obj fs.Object, offset, length int64, chunkSize int64, ahead int) io.ReadCloser {
	ctx, cancel := context.WithCancel(ctx)
	count := int((length + chunkSize - 1) / chunkSize)
	r := &parallelRangeReader{
		chunks: make([]*rangeChunk, count),
		slots:  make(chan struct{}, ahead),
		cancel: cancel,
	}
	for i := range r.chunks {
		r.chunks[i] = &rangeChunk{done: make(chan struct{})}
	}
	go func() {
		for i, chunk := range r.chunks {
			select {
			case r.slots <- struct{}{}:
			case <-ctx.Done():
				for _, rest := range r.chunks[i:] {
					rest.err = ctx.Err()
					close(rest.done)
				}
				return
			}
			start := offset + int64(i)*chunkSize
			end := min(start+chunkSize, offset+length) - 1
			go func(chunk *rangeChunk, start, end int64) {
				defer close(chunk.done)
				defer crash.Catch("storage read", &chunk.err)
				started := time.Now()
				defer func() { traceOp("range", obj.Remote(), started) }()
				rc, err := obj.Open(ctx, &fs.RangeOption{Start: start, End: end})
				if err != nil {
					chunk.err = err
					return
				}
				defer rc.Close()
				chunk.data, chunk.err = io.ReadAll(io.LimitReader(rc, end-start+1))
				if chunk.err == nil && int64(len(chunk.data)) != end-start+1 {
					chunk.err = io.ErrUnexpectedEOF
				}
			}(chunk, start, end)
		}
	}()
	return r
}

func (r *parallelRangeReader) Read(p []byte) (int, error) {
	for len(r.buf) == 0 {
		if r.next >= len(r.chunks) {
			return 0, io.EOF
		}
		chunk := r.chunks[r.next]
		<-chunk.done
		if chunk.err != nil {
			return 0, chunk.err
		}
		r.buf, chunk.data = chunk.data, nil
		r.next++
		<-r.slots // the chunk left the read-ahead window
	}
	n := copy(p, r.buf)
	r.buf = r.buf[n:]
	return n, nil
}

func (r *parallelRangeReader) Close() error {
	r.cancel()
	return nil
}
