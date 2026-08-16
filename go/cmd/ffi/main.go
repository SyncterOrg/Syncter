//go:build !js

package main

import (
	"context"
	"fmt"
	"os"
	"path/filepath"
	"sync"

	"github.com/restic/restic/pkg/client_adapter"
)

func main() {}



// RcloneExtractFile extracts a single file from a snapshot to a temp directory
// and returns its local path so Flutter can open/share it.

type singleFileExtractResult struct {
	path      string
	blobCount int
}

type selectedPackedBlob struct {
	index  int
	handle client_adapter.BlobHandle
}

func setExtractProgressInactive() {
	extractProgressMu.Lock()
	extractProgressState.Active = false
	extractProgressMu.Unlock()
}

func loadFileContentByPack(
	ctx context.Context,
	repo *client_adapter.Repository,
	contentIDs []client_adapter.ID,
) ([][]byte, error) {
	if len(contentIDs) == 0 {
		return nil, nil
	}

	selectedByPack := make(map[client_adapter.ID][]selectedPackedBlob)
	for index, blobID := range contentIDs {
		candidates := repo.LookupBlob(client_adapter.BlobHandle{Type: client_adapter.DataBlob, ID: blobID})
		if len(candidates) == 0 {
			return nil, fmt.Errorf("load blob %s: not found in index", blobID)
		}
		selected := candidates[0]
		selectedByPack[selected.PackID()] = append(selectedByPack[selected.PackID()], selectedPackedBlob{
			index:  index,
			handle: selected.Handle(),
		})
	}

	results := make([][]byte, len(contentIDs))
	var firstErr error
	var firstErrMu sync.Mutex
	setFirstErr := func(err error) {
		if err == nil {
			return
		}
		firstErrMu.Lock()
		if firstErr == nil {
			firstErr = err
		}
		firstErrMu.Unlock()
	}

	var wg sync.WaitGroup
	conns := int(repo.Connections())
	if conns < 1 {
		conns = 8
	}
	sem := make(chan struct{}, conns)

	for packID, selections := range selectedByPack {
		wg.Add(1)
		go func(packID client_adapter.ID, selections []selectedPackedBlob) {
			defer wg.Done()
			sem <- struct{}{}
			defer func() { <-sem }()

			blobs := make([]client_adapter.BlobHandle, 0, len(selections))
			queueByID := make(map[string][]int, len(selections))
			for _, selection := range selections {
				blobs = append(blobs, selection.handle)
				key := selection.handle.ID.String()
				queueByID[key] = append(queueByID[key], selection.index)
			}

			err := repo.LoadBlobsFromPack(ctx, packID, blobs, func(handle client_adapter.BlobHandle, buf []byte, err error) error {
				if err != nil {
					wrapped := fmt.Errorf("load blob %s: %w", handle.ID, err)
					setFirstErr(wrapped)
					return wrapped
				}

				key := handle.ID.String()
				positions := queueByID[key]
				if len(positions) == 0 {
					wrapped := fmt.Errorf("unexpected blob callback for %s", handle.ID)
					setFirstErr(wrapped)
					return wrapped
				}

				index := positions[0]
				queueByID[key] = positions[1:]
				results[index] = append([]byte(nil), buf...)
				return nil
			})
			setFirstErr(err)
		}(packID, selections)
	}

	wg.Wait()
	if firstErr != nil {
		return nil, firstErr
	}

	for index, data := range results {
		if data == nil {
			return nil, fmt.Errorf("missing blob data for %s", contentIDs[index])
		}
	}

	return results, nil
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

func extractSingleFileFromTree(
	ctx context.Context,
	repo *client_adapter.Repository,
	snapshotID string,
	filePath string,
	tmpPrefix string,
	trackProgress bool,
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

	tmpDir, err := os.MkdirTemp("", tmpPrefix)
	if err != nil {
		return singleFileExtractResult{}, "IO_ERROR", fmt.Errorf("mktemp: %w", err)
	}
	outPath := filepath.Join(tmpDir, node.Name)
	f, err := os.Create(outPath)
	if err != nil {
		return singleFileExtractResult{}, "IO_ERROR", fmt.Errorf("create: %w", err)
	}
	defer f.Close()

	if trackProgress {
		updateExtractProgress(0, 1, 0, node.Size)
	}

	blobCount := len(node.Content)
	bytesWritten := uint64(0)
	if blobCount > 0 {
		chunks, err := loadFileContentByPack(ctx, repo, node.Content)
		if err != nil {
			return singleFileExtractResult{}, "BLOB_ERROR", err
		}

		for _, chunk := range chunks {
			written, err := f.Write(chunk)
			if err != nil {
				return singleFileExtractResult{}, "IO_ERROR", fmt.Errorf("write: %w", err)
			}
			bytesWritten += uint64(written)
			if trackProgress {
				updateExtractProgress(0, 1, bytesWritten, node.Size)
			}
		}
	}

	if trackProgress {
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


