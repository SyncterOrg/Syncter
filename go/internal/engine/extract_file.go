//go:build !js

package engine

import (
	"context"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"sync"
	"sync/atomic"

	"github.com/SyncterOrg/Syncter/go/internal/crash"
	"github.com/SyncterOrg/Syncter/go/internal/resticops"
	"github.com/restic/restic/pkg/client_adapter"
)

// RcloneExtractFile extracts a single file from a snapshot to a temp directory
// and returns its local path so Flutter can open/share it.

type singleFileExtractResult struct {
	path      string
	blobCount int
}

func setExtractProgressInactive() {
	extractProgressMu.Lock()
	extractProgressState.Active = false
	extractProgressMu.Unlock()
}

func extractSingleFileToTemp(
	ctx context.Context,
	repo *client_adapter.Repository,
	snapshotID string,
	sn *client_adapter.Snapshot,
	filePath string,
	tmpPrefix string,
	trackProgress bool,
) (singleFileExtractResult, string, error) {
	tree, err := loadFileParentTree(ctx, repo, snapshotID, sn.Tree, filePath)
	if err != nil {
		return singleFileExtractResult{}, "TREE_ERROR", fmt.Errorf("tree: %w", err)
	}

	return extractSingleFileFromTree(ctx, repo, snapshotID, filePath, tmpPrefix, trackProgress, tree)
}

func loadFileParentTree(
	ctx context.Context,
	repo *client_adapter.Repository,
	snapshotID string,
	treeID *client_adapter.ID,
	filePath string,
) (*client_adapter.Tree, error) {
	dir := filePath[:max(0, lastSlash(filePath))]
	if dir == "" {
		dir = "/"
	}

	return loadTreeAtPath(ctx, repo, snapshotID, treeID, dir)
}

// extraction is one file being extracted. A second request for the same
// file waits for it instead of downloading the file again: opening an image
// while its thumbnail was loading downloaded it twice, each at half speed.
type extraction struct {
	done chan struct{}
	// track is set once any caller of this extraction shows its progress.
	track  atomic.Bool
	result singleFileExtractResult
	code   string
	err    error
	// cancelled is set when the caller that runs it was cancelled.
	cancelled bool
}

var (
	extractionsMu sync.Mutex
	extractions   = map[string]*extraction{}
)

func extractSingleFileFromTree(
	ctx context.Context,
	repo *client_adapter.Repository,
	snapshotID string,
	filePath string,
	tmpPrefix string,
	trackProgress bool,
	tree *client_adapter.Tree,
) (singleFileExtractResult, string, error) {
	key := snapshotID + ":" + filePath
	extractionsMu.Lock()
	if running, ok := extractions[key]; ok {
		if trackProgress {
			running.track.Store(true)
		}
		extractionsMu.Unlock()
		select {
		case <-running.done:
			if running.cancelled && ctx.Err() == nil {
				// The other caller gave up, this one did not.
				return extractSingleFileFromTree(ctx, repo, snapshotID, filePath, tmpPrefix, trackProgress, tree)
			}
			return running.result, running.code, running.err
		case <-ctx.Done():
			return singleFileExtractResult{}, "CANCELLED", ctx.Err()
		}
	}
	// One that finished between the caller's cache check and now.
	if cached, ok := lookupExtractedFile(snapshotID, filePath); ok {
		extractionsMu.Unlock()
		return singleFileExtractResult{path: cached}, "", nil
	}
	// A caller that waits gets this failure when a panic stops the extraction.
	e := &extraction{done: make(chan struct{}), code: crash.Code, err: crash.Err}
	e.track.Store(trackProgress)
	extractions[key] = e
	extractionsMu.Unlock()
	defer func() {
		extractionsMu.Lock()
		delete(extractions, key)
		extractionsMu.Unlock()
		close(e.done)
	}()
	e.result, e.code, e.err = writeExtractedFile(ctx, repo, snapshotID, filePath, tmpPrefix, &e.track, tree)
	e.cancelled = e.err != nil && ctx.Err() != nil
	return e.result, e.code, e.err
}

func writeExtractedFile(
	ctx context.Context,
	repo *client_adapter.Repository,
	snapshotID string,
	filePath string,
	tmpPrefix string,
	trackProgress *atomic.Bool,
	tree *client_adapter.Tree,
) (singleFileExtractResult, string, error) {
	name := filePath[lastSlash(filePath)+1:]

	var node *client_adapter.Node
	for _, n := range tree.Nodes {
		if n.Name == name {
			node = n
			break
		}
	}
	if node == nil {
		return singleFileExtractResult{}, "NOT_FOUND", fmt.Errorf("file not found: %s", filePath)
	}
	if node.Type != "file" {
		return singleFileExtractResult{}, "NOT_A_FILE", fmt.Errorf("not a file")
	}
	setExtractProgressCurrentPath(filePath)

	tmpDir, err := newDecryptedDir(tmpPrefix)
	if err != nil {
		return singleFileExtractResult{}, resticops.WriteErrorCode(err, "IO_ERROR", "RESTORE_PERMISSION_DENIED"), fmt.Errorf("mktemp: %w", err)
	}
	complete := false
	defer func() {
		if !complete {
			_ = os.RemoveAll(tmpDir) // half a file in plain form
		}
	}()
	outPath := filepath.Join(tmpDir, filepath.Base(node.Name))
	f, err := os.OpenFile(outPath, os.O_RDWR|os.O_CREATE|os.O_EXCL, 0o600)
	if err != nil {
		return singleFileExtractResult{}, resticops.WriteErrorCode(err, "IO_ERROR", "RESTORE_PERMISSION_DENIED"), fmt.Errorf("create: %w", err)
	}
	defer f.Close()

	if trackProgress.Load() {
		updateExtractProgress(0, 1, 0, node.Size)
	}

	blobCount := len(node.Content)
	bytesWritten := uint64(0)
	var writeErr error
	// A retry after an index reload starts the file again from its first byte.
	err = resticops.WithIndexReload(ctx, repo, func() error {
		if _, err := f.Seek(0, io.SeekStart); err != nil {
			return err
		}
		if err := f.Truncate(0); err != nil {
			return err
		}
		bytesWritten = 0
		writeErr = nil
		return resticops.ReadFileContent(ctx, repo, node.Content, func(chunk []byte) error {
			written, err := f.Write(chunk)
			if err != nil {
				writeErr = fmt.Errorf("write: %w", err)
				return writeErr
			}
			bytesWritten += uint64(written)
			if trackProgress.Load() {
				updateExtractProgress(0, 1, bytesWritten, node.Size)
			}
			return nil
		})
	})
	if writeErr != nil {
		return singleFileExtractResult{}, resticops.WriteErrorCode(writeErr, "IO_ERROR", "RESTORE_PERMISSION_DENIED"), writeErr
	}
	if err != nil {
		return singleFileExtractResult{}, "BLOB_ERROR", err
	}
	// Close first: the last write may fail only now, and it can change the
	// time that tells an edited copy from an untouched one.
	if err := f.Close(); err != nil {
		return singleFileExtractResult{}, resticops.WriteErrorCode(err, "IO_ERROR", "RESTORE_PERMISSION_DENIED"), fmt.Errorf("write: %w", err)
	}
	complete = true

	if trackProgress.Load() {
		updateExtractProgress(1, 1, bytesWritten, node.Size)
	}

	storeExtractedFile(snapshotID, filePath, outPath)
	return singleFileExtractResult{path: outPath, blobCount: blobCount}, "", nil
}

func extractSingleFileToTempFromParentTree(
	ctx context.Context,
	repo *client_adapter.Repository,
	snapshotID string,
	filePath string,
	parentTreeID client_adapter.ID,
	tmpPrefix string,
	trackProgress bool,
) (singleFileExtractResult, string, error) {
	tree, err := cachedLoadTree(ctx, repo, parentTreeID)
	if err != nil {
		return singleFileExtractResult{}, "TREE_ERROR", fmt.Errorf("parent tree: %w", err)
	}

	return extractSingleFileFromTree(ctx, repo, snapshotID, filePath, tmpPrefix, trackProgress, tree)
}
