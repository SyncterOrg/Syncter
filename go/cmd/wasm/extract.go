//go:build js && wasm

package main

import (
	"bytes"
	"context"
	"encoding/base64"
	"fmt"
	"mime"
	"path/filepath"
	"strings"
	"sync"

	"github.com/restic/restic/pkg/client_adapter"
)

const maxBrowserExtractBytes = 16 << 20

type selectedPackedBlob struct {
	index int
	blob  client_adapter.PackedBlob
}

func loadFileContentByPack(ctx context.Context, repo *client_adapter.Repository, contentIDs []client_adapter.ID) ([][]byte, error) {
	if len(contentIDs) == 0 {
		return nil, nil
	}

	selectedByPack := make(map[client_adapter.ID][]selectedPackedBlob)
	for index, blobID := range contentIDs {
		candidates := repo.LookupBlob(client_adapter.DataBlob, blobID)
		if len(candidates) == 0 {
			return nil, fmt.Errorf("load blob %s: not found in index", blobID)
		}
		selected := candidates[0]
		selectedByPack[selected.PackID] = append(selectedByPack[selected.PackID], selectedPackedBlob{index: index, blob: selected})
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
	connections := int(repo.Connections())
	if connections < 1 {
		connections = 8
	}
	sem := make(chan struct{}, connections)

	for packID, selections := range selectedByPack {
		wg.Add(1)
		go func(packID client_adapter.ID, selections []selectedPackedBlob) {
			defer wg.Done()
			sem <- struct{}{}
			defer func() { <-sem }()

			blobs := make([]client_adapter.Blob, 0, len(selections))
			queueByID := make(map[string][]int, len(selections))
			for _, selection := range selections {
				blobs = append(blobs, selection.blob.Blob)
				key := selection.blob.ID.String()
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

func loadFileParentTree(ctx context.Context, repo *client_adapter.Repository, snapshotID string, treeID *client_adapter.ID, filePath string) (*client_adapter.Tree, error) {
	dir := filePath[:max(0, lastSlash(filePath))]
	if dir == "" {
		dir = "/"
	}
	return loadTreeAtPath(ctx, repo, snapshotID, treeID, dir)
}

func encodeFileDataURL(name string, content []byte) string {
	mimeType := mime.TypeByExtension(strings.ToLower(filepath.Ext(name)))
	if mimeType == "" {
		mimeType = "application/octet-stream"
	}
	return "data:" + mimeType + ";base64," + base64.StdEncoding.EncodeToString(content)
}

func extractSingleFileFromTreeToDataURL(ctx context.Context, repo *client_adapter.Repository, snapshotID string, filePath string, trackProgress bool, tree *client_adapter.Tree) (string, string, error) {
	name := filePath[lastSlash(filePath)+1:]

	var node *client_adapter.Node
	for _, currentNode := range tree.Nodes {
		if currentNode.Name == name {
			node = currentNode
			break
		}
	}
	if node == nil {
		return "", "NOT_FOUND", fmt.Errorf("file not found: %s", filePath)
	}
	if node.Type != "file" {
		return "", "NOT_A_FILE", fmt.Errorf("not a file")
	}
	if node.Size > maxBrowserExtractBytes {
		return "", "FILE_TOO_LARGE", fmt.Errorf("file is too large for browser extraction (%d bytes max)", maxBrowserExtractBytes)
	}

	if trackProgress {
		updateExtractProgress(0, 1, 0, node.Size)
	}

	blobCount := len(node.Content)
	buffer := bytes.NewBuffer(make([]byte, 0, node.Size))
	bytesWritten := uint64(0)
	if blobCount > 0 {
		chunks, err := loadFileContentByPack(ctx, repo, node.Content)
		if err != nil {
			return "", "BLOB_ERROR", err
		}

		for _, chunk := range chunks {
			written, err := buffer.Write(chunk)
			if err != nil {
				return "", "IO_ERROR", fmt.Errorf("buffer write: %w", err)
			}
			bytesWritten += uint64(written)
			if trackProgress {
				updateExtractProgress(0, 1, bytesWritten, node.Size)
			}
		}
	}

	if trackProgress {
		updateExtractProgress(1, 1, bytesWritten, node.Size)
		setExtractProgressInactive()
	}

	dataURL := encodeFileDataURL(node.Name, buffer.Bytes())
	storeBrowserExtractedFile(snapshotID, filePath, dataURL)
	return dataURL, "", nil
}

func extractSingleFileToDataURL(ctx context.Context, repo *client_adapter.Repository, snapshotID string, sn *client_adapter.Snapshot, filePath string, trackProgress bool) (string, string, error) {
	tree, err := loadFileParentTree(ctx, repo, snapshotID, sn.Tree, filePath)
	if err != nil {
		return "", "TREE_ERROR", fmt.Errorf("tree: %w", err)
	}
	return extractSingleFileFromTreeToDataURL(ctx, repo, snapshotID, filePath, trackProgress, tree)
}

func extractSingleFileToDataURLFromParentTree(ctx context.Context, repo *client_adapter.Repository, snapshotID string, filePath string, parentTreeID client_adapter.ID, trackProgress bool) (string, string, error) {
	tree, err := cachedLoadTree(ctx, repo, parentTreeID)
	if err != nil {
		return "", "TREE_ERROR", fmt.Errorf("parent tree: %w", err)
	}
	return extractSingleFileFromTreeToDataURL(ctx, repo, snapshotID, filePath, trackProgress, tree)
}
