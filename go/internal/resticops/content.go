package resticops

import (
	"context"
	"errors"
	"fmt"
	"sort"
	"strings"
	"sync"

	"github.com/SyncterOrg/Syncter/go/internal/crash"
	"github.com/restic/restic/pkg/client_adapter"
)

// contentWindowBytes is how much of a file ReadFileContent holds per window;
// two windows are in flight. Holding a whole file meant a 2 GB video needed
// 2 GB of memory and wrote nothing until its last byte arrived.
const contentWindowBytes = 16 << 20

// ReadFileContent passes the content of a file (its data blob IDs, in
// order) to write, in order. Blobs load in parallel, one request per part of
// a pack, one window at a time with the next window already loading.
func ReadFileContent(ctx context.Context, repo *client_adapter.Repository, contentIDs []client_adapter.ID, write func([]byte) error) error {
	bounds := []int{0}
	var size uint
	for i, id := range contentIDs {
		if candidates := repo.LookupBlob(client_adapter.BlobHandle{Type: client_adapter.DataBlob, ID: id}); len(candidates) > 0 {
			size += candidates[0].PlaintextLength()
		}
		if size >= contentWindowBytes || i == len(contentIDs)-1 {
			bounds = append(bounds, i+1)
			size = 0
		}
	}

	ctx, cancel := context.WithCancel(ctx)
	defer cancel()
	type window struct {
		chunks [][]byte
		err    error
	}
	load := func(lo, hi int) chan window {
		done := make(chan window, 1)
		go func() {
			var w window
			defer func() { done <- w }()
			defer crash.Catch("backup read", &w.err)
			w.chunks, w.err = loadBlobs(ctx, repo, contentIDs[lo:hi])
		}()
		return done
	}

	var pending []chan window
	next := 0
	for ; next < len(bounds)-1 && len(pending) < 2; next++ {
		pending = append(pending, load(bounds[next], bounds[next+1]))
	}
	for len(pending) > 0 {
		w := <-pending[0]
		pending = pending[1:]
		if w.err != nil {
			return w.err
		}
		if next < len(bounds)-1 {
			pending = append(pending, load(bounds[next], bounds[next+1]))
			next++
		}
		for _, chunk := range w.chunks {
			if err := write(chunk); err != nil {
				return err
			}
		}
	}
	return nil
}

// errNotInIndex means the loaded index does not list the data.
var errNotInIndex = errors.New("not found in index")

// indexReloadMu serialises index reloads of kept-open repositories.
var indexReloadMu sync.Mutex

// WithIndexReload runs fn. A kept-open repository has the index it read when
// it opened, so a backup made since then can leave a tree or blob missing from
// it. Such a miss reloads the index once and runs fn again; it never loops.
func WithIndexReload(ctx context.Context, repo *client_adapter.Repository, fn func() error) error {
	err := fn()
	if !IndexOutdated(err) {
		return err
	}
	if reloadIndex(ctx, repo) != nil {
		return err
	}
	return fn()
}

func reloadIndex(ctx context.Context, repo *client_adapter.Repository) error {
	indexReloadMu.Lock()
	defer indexReloadMu.Unlock()
	return repo.LoadIndex(ctx, nil)
}

// Diff compares two versions, also when one was made after repo was opened.
func Diff(ctx context.Context, repo *client_adapter.Repository, from, to *client_adapter.Snapshot) (changes []client_adapter.DiffChange, stats client_adapter.DiffStats, err error) {
	err = WithIndexReload(ctx, repo, func() (err error) {
		changes, stats, err = client_adapter.ComputeDiff(ctx, repo, from, to)
		return err
	})
	return changes, stats, err
}

// IndexOutdated reports whether err can come from an index that is older than
// the version being read: another device or connection added the version, or
// cleaned up, since the index was loaded. Reading the index again then helps.
// restic has no error values for its own messages.
func IndexOutdated(err error) bool {
	if err == nil {
		return false
	}
	if errors.Is(err, errNotInIndex) {
		return true
	}
	for _, text := range []string{"not found in repository", "not found in pack", "Unknown blob"} {
		if strings.Contains(err.Error(), text) {
			return true
		}
	}
	return false
}

// packReadGap is restic's maxUnusedRange: it reads a pack's requested blobs
// in parts split where they are more than this far apart, one part after
// another. A file's blobs often lie in two or three parts of one pack (other
// files were written in between), and on OneDrive each part costs 1-2 s.
const packReadGap = 1 << 20

// loadBlobs loads data blobs, each part of a pack in one request, all parts
// in parallel, and returns them in the order of ids.
func loadBlobs(ctx context.Context, repo *client_adapter.Repository, ids []client_adapter.ID) ([][]byte, error) {
	// A file can contain the same blob more than once (zero-filled regions,
	// repeated data). Request it once: restic rejects duplicate requests as
	// "overlapping blobs in pack".
	positions := make(map[client_adapter.ID][]int, len(ids))
	byPack := make(map[client_adapter.ID][]*client_adapter.PackedBlob)
	for index, id := range ids {
		if _, seen := positions[id]; !seen {
			candidates := repo.LookupBlob(client_adapter.BlobHandle{Type: client_adapter.DataBlob, ID: id})
			if len(candidates) == 0 {
				return nil, fmt.Errorf("load blob %s: %w", id, errNotInIndex)
			}
			blob, ok := candidates[0].(*client_adapter.PackedBlob)
			if !ok {
				return nil, fmt.Errorf("load blob %s: unexpected index entry %T", id, candidates[0])
			}
			byPack[blob.PackID()] = append(byPack[blob.PackID()], blob)
		}
		positions[id] = append(positions[id], index)
	}

	var parts []packPart
	for pack, blobs := range byPack {
		parts = append(parts, splitPackParts(pack, blobs)...)
	}

	results := make([][]byte, len(ids))
	var (
		wg       sync.WaitGroup
		errMu    sync.Mutex
		firstErr error
	)
	setErr := func(err error) {
		errMu.Lock()
		if firstErr == nil {
			firstErr = err
		}
		errMu.Unlock()
	}
	conns := int(repo.Connections())
	if conns < 1 {
		conns = 8
	}
	sem := make(chan struct{}, conns)
	for _, p := range parts {
		wg.Add(1)
		go func(p packPart) {
			defer wg.Done()
			sem <- struct{}{}
			defer func() { <-sem }()
			var err error
			defer func() {
				if err != nil {
					setErr(err)
				}
			}()
			defer crash.Catch("backup read", &err)
			err = repo.LoadBlobsFromPack(ctx, p.pack, p.blobs, func(handle client_adapter.BlobHandle, buf []byte, err error) error {
				if err != nil {
					return fmt.Errorf("load blob %s: %w", handle.ID, err)
				}
				indexes := positions[handle.ID]
				if len(indexes) == 0 {
					return fmt.Errorf("unexpected blob callback for %s", handle.ID)
				}
				data := append([]byte(nil), buf...) // buf is reused after the callback
				for _, index := range indexes {
					results[index] = data
				}
				return nil
			})
		}(p)
	}
	wg.Wait()
	if firstErr != nil {
		return nil, firstErr
	}
	for i, data := range results {
		if data == nil {
			return nil, fmt.Errorf("missing blob data for %s", ids[i])
		}
	}
	return results, nil
}

// packPart is blobs of one pack that restic reads in a single request.
type packPart struct {
	pack  client_adapter.ID
	blobs []client_adapter.BlobHandle
}

// splitPackParts groups the requested blobs of one pack the way restic's
// streamPack splits its reads: a new part where the next blob starts more
// than packReadGap after the previous one ends.
func splitPackParts(pack client_adapter.ID, blobs []*client_adapter.PackedBlob) []packPart {
	sort.Slice(blobs, func(i, j int) bool { return blobs[i].Blob.Offset < blobs[j].Blob.Offset })
	var parts []packPart
	first := 0
	for i := 1; i <= len(blobs); i++ {
		if i < len(blobs) && blobs[i].Blob.Offset <= blobs[i-1].Blob.Offset+blobs[i-1].Blob.Length+packReadGap {
			continue
		}
		p := packPart{pack: pack}
		for _, b := range blobs[first:i] {
			p.blobs = append(p.blobs, b.Handle())
		}
		parts = append(parts, p)
		first = i
	}
	return parts
}
