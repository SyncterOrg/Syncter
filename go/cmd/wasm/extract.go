//go:build js && wasm

package main

import (
	"archive/zip"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"mime"
	pathpkg "path"
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"syscall/js"

	"github.com/restic/restic/pkg/client_adapter"
)

type selectedPackedBlob struct {
	index  int
	handle client_adapter.BlobHandle
}

type archiveSelection struct {
	archivePath string
	node        *client_adapter.Node
	isDirectory bool
}

func loadFileContentByPack(ctx context.Context, repo *client_adapter.Repository, contentIDs []client_adapter.ID) ([][]byte, error) {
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
		selectedByPack[selected.PackID()] = append(selectedByPack[selected.PackID()], selectedPackedBlob{index: index, handle: selected.Handle()})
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

func loadFileParentTree(ctx context.Context, repo *client_adapter.Repository, snapshotID string, treeID *client_adapter.ID, filePath string) (*client_adapter.Tree, error) {
	dir := filePath[:max(0, lastSlash(filePath))]
	if dir == "" {
		dir = "/"
	}
	return loadTreeAtPath(ctx, repo, snapshotID, treeID, dir)
}

func browserDownloadMimeType(name string) string {
	mimeType := mime.TypeByExtension(strings.ToLower(filepath.Ext(name)))
	if mimeType == "" {
		mimeType = "application/octet-stream"
	}
	return mimeType
}

type browserBlobWriter struct {
	uint8ArrayCtor js.Value
	blobCtor       js.Value
	urlAPI         js.Value
	parts          js.Value
	mimeType       string
}

type browserDirectoryFileWriter struct {
	writable       js.Value
	uint8ArrayCtor js.Value
	closed         bool
}

func newBrowserBlobWriter(mimeType string) (*browserBlobWriter, error) {
	uint8ArrayCtor := js.Global().Get("Uint8Array")
	blobCtor := js.Global().Get("Blob")
	urlAPI := js.Global().Get("URL")
	arrayCtor := js.Global().Get("Array")
	if uint8ArrayCtor.IsUndefined() || blobCtor.IsUndefined() || urlAPI.IsUndefined() || arrayCtor.IsUndefined() {
		return nil, fmt.Errorf("browser blob APIs are not available")
	}

	return &browserBlobWriter{
		uint8ArrayCtor: uint8ArrayCtor,
		blobCtor:       blobCtor,
		urlAPI:         urlAPI,
		parts:          arrayCtor.New(),
		mimeType:       mimeType,
	}, nil
}

func (writer *browserBlobWriter) Write(data []byte) (int, error) {
	if len(data) == 0 {
		return 0, nil
	}

	buffer := writer.uint8ArrayCtor.New(len(data))
	if copied := js.CopyBytesToJS(buffer, data); copied != len(data) {
		return copied, fmt.Errorf("copied %d of %d bytes into browser buffer", copied, len(data))
	}
	writer.parts.Call("push", buffer)
	return len(data), nil
}

func (writer *browserBlobWriter) ObjectURL() (string, error) {
	blob := writer.blobCtor.New(
		writer.parts,
		js.ValueOf(map[string]interface{}{"type": writer.mimeType}),
	)
	url := writer.urlAPI.Call("createObjectURL", blob)
	if url.Type() != js.TypeString {
		return "", fmt.Errorf("browser did not return an object URL")
	}
	return url.String(), nil
}

func newBrowserDirectoryFileWriter(writable js.Value) (*browserDirectoryFileWriter, error) {
	uint8ArrayCtor := js.Global().Get("Uint8Array")
	if uint8ArrayCtor.IsUndefined() || uint8ArrayCtor.IsNull() {
		return nil, fmt.Errorf("browser typed array APIs are not available")
	}
	if writable.IsUndefined() || writable.IsNull() {
		return nil, fmt.Errorf("browser file writer is not available")
	}

	return &browserDirectoryFileWriter{
		writable:       writable,
		uint8ArrayCtor: uint8ArrayCtor,
	}, nil
}

func (writer *browserDirectoryFileWriter) Write(data []byte) (int, error) {
	if len(data) == 0 {
		return 0, nil
	}
	if writer.closed {
		return 0, fmt.Errorf("browser restore writer is closed")
	}

	buffer := writer.uint8ArrayCtor.New(len(data))
	if copied := js.CopyBytesToJS(buffer, data); copied != len(data) {
		return copied, fmt.Errorf("copied %d of %d bytes into browser buffer", copied, len(data))
	}

	if _, err := awaitBrowserUploadPromise(writer.writable.Call("write", buffer)); err != nil {
		return 0, fmt.Errorf("browser file write: %w", err)
	}
	return len(data), nil
}

func (writer *browserDirectoryFileWriter) Close() error {
	if writer.closed {
		return nil
	}
	writer.closed = true
	_, err := awaitBrowserUploadPromise(writer.writable.Call("close"))
	if err != nil {
		return fmt.Errorf("browser file close: %w", err)
	}
	return nil
}

func (writer *browserDirectoryFileWriter) Abort() error {
	if writer.closed {
		return nil
	}
	writer.closed = true
	_, err := awaitBrowserUploadPromise(writer.writable.Call("abort"))
	if err != nil {
		return fmt.Errorf("browser file abort: %w", err)
	}
	return nil
}

func lookupBrowserRestoreDirectoryHandle(token string) (js.Value, error) {
	registry := js.Global().Get("syncterBrowserRestoreDirectories")
	if registry.IsUndefined() || registry.IsNull() {
		return js.Undefined(), fmt.Errorf("browser restore directory bridge is not available")
	}

	handle := registry.Get(strings.TrimSpace(token))
	if handle.IsUndefined() || handle.IsNull() {
		return js.Undefined(), fmt.Errorf("selected restore directory is no longer available; choose it again")
	}
	return handle, nil
}

func normalizeBrowserRestoreRelativePath(value string) (string, error) {
	normalized := strings.ReplaceAll(strings.TrimSpace(value), "\\", "/")
	if normalized == "" {
		return "", nil
	}

	normalized = pathpkg.Clean("/" + normalized)
	if normalized == "/" || normalized == "/." {
		return "", nil
	}
	if normalized == "/.." || strings.HasPrefix(normalized, "/../") {
		return "", fmt.Errorf("restore path must stay inside the selected directory")
	}
	return strings.TrimPrefix(normalized, "/"), nil
}

func ensureBrowserRestoreDirectoryHandle(root js.Value, relativePath string) (js.Value, error) {
	current := root
	normalized, err := normalizeBrowserRestoreRelativePath(relativePath)
	if err != nil {
		return js.Undefined(), err
	}
	if normalized == "" {
		return current, nil
	}

	for _, segment := range strings.Split(normalized, "/") {
		segment = strings.TrimSpace(segment)
		if segment == "" || segment == "." {
			continue
		}
		if segment == ".." {
			return js.Undefined(), fmt.Errorf("restore path must stay inside the selected directory")
		}

		nextDir, err := awaitBrowserUploadPromise(
			current.Call("getDirectoryHandle", segment, js.ValueOf(map[string]interface{}{"create": true})),
		)
		if err != nil {
			return js.Undefined(), fmt.Errorf("open restore directory %q: %w", segment, err)
		}
		current = nextDir
	}

	return current, nil
}

func createBrowserRestoreDirectory(root js.Value, relativePath string) error {
	trimmed := strings.TrimSuffix(strings.TrimSpace(relativePath), "/")
	if trimmed == "" {
		return nil
	}
	_, err := ensureBrowserRestoreDirectoryHandle(root, trimmed)
	return err
}

func openBrowserRestoreFileWriter(root js.Value, relativePath string) (*browserDirectoryFileWriter, error) {
	normalized, err := normalizeBrowserRestoreRelativePath(relativePath)
	if err != nil {
		return nil, err
	}
	if normalized == "" {
		return nil, fmt.Errorf("invalid restore file path")
	}

	dirPath, fileName := pathpkg.Split(normalized)
	if strings.TrimSpace(fileName) == "" {
		return nil, fmt.Errorf("invalid restore file path")
	}

	dirHandle, err := ensureBrowserRestoreDirectoryHandle(root, strings.TrimSuffix(dirPath, "/"))
	if err != nil {
		return nil, err
	}

	fileHandle, err := awaitBrowserUploadPromise(
		dirHandle.Call("getFileHandle", fileName, js.ValueOf(map[string]interface{}{"create": true})),
	)
	if err != nil {
		return nil, fmt.Errorf("open restore file %q: %w", normalized, err)
	}

	writable, err := awaitBrowserUploadPromise(fileHandle.Call("createWritable"))
	if err != nil {
		return nil, fmt.Errorf("open restore file writer %q: %w", normalized, err)
	}

	return newBrowserDirectoryFileWriter(writable)
}

func normalizedSnapshotFilePath(filePath string) string {
	cleaned := filepath.Clean(strings.TrimSpace(filePath))
	if cleaned == "." || cleaned == string(filepath.Separator) {
		return ""
	}
	cleaned = filepath.ToSlash(cleaned)
	if !strings.HasPrefix(cleaned, "/") {
		cleaned = "/" + cleaned
	}
	return cleaned
}

func appendSnapshotArchiveSelections(
	ctx context.Context,
	repo *client_adapter.Repository,
	treeID client_adapter.ID,
	prefix string,
	selections *[]archiveSelection,
	totalBytes *uint64,
	fileCount *uint64,
) error {
	tree, err := cachedLoadTree(ctx, repo, treeID)
	if err != nil {
		return fmt.Errorf("load tree %s: %w", treeID, err)
	}

	nodes := append([]*client_adapter.Node(nil), tree.Nodes...)
	sort.Slice(nodes, func(i, j int) bool {
		return nodes[i].Name < nodes[j].Name
	})

	for _, node := range nodes {
		if node == nil || strings.TrimSpace(node.Name) == "" {
			continue
		}

		archivePath := strings.TrimPrefix(
			pathpkg.Clean(pathpkg.Join("/", prefix, node.Name)),
			"/",
		)

		switch node.Type {
		case "dir":
			*selections = append(*selections, archiveSelection{
				archivePath: archivePath + "/",
				node:        node,
				isDirectory: true,
			})
			if node.Subtree != nil {
				if err := appendSnapshotArchiveSelections(
					ctx,
					repo,
					*node.Subtree,
					archivePath,
					selections,
					totalBytes,
					fileCount,
				); err != nil {
					return err
				}
			}
		case "file":
			*totalBytes += node.Size
			*fileCount++
			*selections = append(*selections, archiveSelection{
				archivePath: archivePath,
				node:        node,
			})
		}
	}

	return nil
}

func snapshotArchiveName(snapshotID string) string {
	trimmed := strings.TrimSpace(snapshotID)
	if len(trimmed) > 12 {
		trimmed = trimmed[:12]
	}
	if trimmed == "" {
		trimmed = "snapshot"
	}
	return fmt.Sprintf("snapshot-%s.zip", trimmed)
}

func loadSnapshotFileNode(ctx context.Context, repo *client_adapter.Repository, snapshotID string, treeID *client_adapter.ID, filePath string) (*client_adapter.Node, error) {
	normalizedPath := normalizedSnapshotFilePath(filePath)
	if normalizedPath == "" {
		return nil, fmt.Errorf("invalid file path: %q", filePath)
	}

	tree, err := loadFileParentTree(ctx, repo, snapshotID, treeID, normalizedPath)
	if err != nil {
		return nil, err
	}

	name := filepath.Base(normalizedPath)
	for _, currentNode := range tree.Nodes {
		if currentNode.Name == name {
			if currentNode.Type != "file" {
				return nil, fmt.Errorf("not a file: %s", normalizedPath)
			}
			return currentNode, nil
		}
	}

	return nil, fmt.Errorf("file not found: %s", normalizedPath)
}

func writeSnapshotNodeContent(
	ctx context.Context,
	repo *client_adapter.Repository,
	node *client_adapter.Node,
	writer io.Writer,
	onChunk func(uint64),
) error {
	if node == nil {
		return fmt.Errorf("missing snapshot node")
	}
	if len(node.Content) == 0 {
		return nil
	}

	chunks, err := loadFileContentByPack(ctx, repo, node.Content)
	if err != nil {
		return err
	}
	for _, chunk := range chunks {
		written, err := writer.Write(chunk)
		if err != nil {
			return fmt.Errorf("content write: %w", err)
		}
		if onChunk != nil {
			onChunk(uint64(written))
		}
	}
	return nil
}

func extractSingleFileFromTreeToObjectURL(ctx context.Context, repo *client_adapter.Repository, snapshotID string, filePath string, trackProgress bool, tree *client_adapter.Tree) (string, string, error) {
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
	setExtractProgressCurrentPath(filePath)

	if trackProgress {
		updateExtractProgress(0, 1, 0, node.Size)
	}

	blobWriter, err := newBrowserBlobWriter(browserDownloadMimeType(node.Name))
	if err != nil {
		return "", "BLOB_ERROR", err
	}

	blobCount := len(node.Content)
	bytesWritten := uint64(0)
	if blobCount > 0 {
		err := writeSnapshotNodeContent(ctx, repo, node, blobWriter, func(delta uint64) {
			bytesWritten += delta
			if trackProgress {
				updateExtractProgress(0, 1, bytesWritten, node.Size)
			}
		})
		if err != nil {
			return "", "BLOB_ERROR", err
		}
	}

	if trackProgress {
		updateExtractProgress(1, 1, bytesWritten, node.Size)
		setExtractProgressInactive()
	}

	objectURL, err := blobWriter.ObjectURL()
	if err != nil {
		return "", "BLOB_ERROR", err
	}

	storeBrowserExtractedFile(snapshotID, filePath, objectURL)
	return objectURL, "", nil
}

func extractSelectionFromJSON(payload string) string {
	var req struct {
		SnapshotID string   `json:"snapshotID"`
		Paths      []string `json:"paths"`
		Password   string   `json:"password"`
	}
	if err := json.Unmarshal([]byte(payload), &req); err != nil {
		return encodeResponseJSON(false, nil, fmt.Sprintf("invalid extract selection request: %v", err), "INVALID_INPUT")
	}
	if strings.TrimSpace(req.SnapshotID) == "" {
		return encodeResponseJSON(false, nil, "snapshotID is required", "INVALID_INPUT")
	}
	if len(req.Paths) == 0 {
		return encodeResponseJSON(false, nil, "paths is required", "INVALID_INPUT")
	}

	ctx := context.Background()
	repo, err := initRepo(ctx, req.Password)
	if err != nil {
		return encodeResticErrorJSON(err, err.Error(), "REPO_ERROR")
	}

	parsedID, err := client_adapter.ParseID(req.SnapshotID)
	if err != nil {
		return encodeResponseJSON(false, nil, fmt.Sprintf("invalid snapshot ID: %v", err), "INVALID_ID")
	}
	snapshot, err := getOrLoadSnapshot(ctx, repo, req.SnapshotID, parsedID)
	if err != nil {
		return encodeResponseJSON(false, nil, fmt.Sprintf("load snapshot: %v", err), "LOAD_ERROR")
	}

	normalizedPaths := make([]string, 0, len(req.Paths))
	seen := map[string]struct{}{}
	for _, rawPath := range req.Paths {
		normalizedPath := normalizedSnapshotFilePath(rawPath)
		if normalizedPath == "" {
			continue
		}
		if _, ok := seen[normalizedPath]; ok {
			continue
		}
		seen[normalizedPath] = struct{}{}
		normalizedPaths = append(normalizedPaths, normalizedPath)
	}
	if len(normalizedPaths) == 0 {
		return encodeResponseJSON(false, nil, "paths must contain at least one file", "INVALID_INPUT")
	}
	sort.Strings(normalizedPaths)

	selectionCacheKey := "__selection__:\n" + strings.Join(normalizedPaths, "\n")
	if cached, ok := lookupBrowserExtractedFile(req.SnapshotID, selectionCacheKey); ok {
		return encodeResponseJSON(true, map[string]interface{}{
			"local_path":   cached,
			"file_count":   len(normalizedPaths),
			"archive_name": "restic-selection.zip",
		}, "", "")
	}

	selections := make([]archiveSelection, 0, len(normalizedPaths))
	totalBytes := uint64(0)
	for _, normalizedPath := range normalizedPaths {
		node, err := loadSnapshotFileNode(ctx, repo, req.SnapshotID, snapshot.Tree, normalizedPath)
		if err != nil {
			return encodeResponseJSON(false, nil, err.Error(), "LOAD_ERROR")
		}
		totalBytes += node.Size
		selections = append(selections, archiveSelection{
			archivePath: strings.TrimPrefix(normalizedPath, "/"),
			node:        node,
		})
	}

	resetExtractProgress()
	updateExtractProgress(0, uint64(len(selections)), 0, totalBytes)

	blobWriter, err := newBrowserBlobWriter("application/zip")
	if err != nil {
		setExtractProgressInactive()
		return encodeResponseJSON(false, nil, fmt.Sprintf("download URL: %v", err), "IO_ERROR")
	}
	archiveWriter := zip.NewWriter(blobWriter)
	bytesWritten := uint64(0)
	filesFinished := uint64(0)
	for _, selection := range selections {
		header := &zip.FileHeader{Name: selection.archivePath, Method: zip.Deflate}
		header.SetModTime(selection.node.ModTime)
		entryWriter, err := archiveWriter.CreateHeader(header)
		if err != nil {
			setExtractProgressInactive()
			return encodeResponseJSON(false, nil, fmt.Sprintf("zip entry: %v", err), "IO_ERROR")
		}
		currentPath := "/" + strings.TrimPrefix(selection.archivePath, "/")
		setExtractProgressCurrentPath(currentPath)

		err = writeSnapshotNodeContent(ctx, repo, selection.node, entryWriter, func(delta uint64) {
			bytesWritten += delta
			setExtractProgressCurrentPath(currentPath)
			updateExtractProgress(filesFinished, uint64(len(selections)), bytesWritten, totalBytes)
		})
		if err != nil {
			setExtractProgressInactive()
			return encodeResponseJSON(false, nil, err.Error(), "BLOB_ERROR")
		}

		filesFinished++
		updateExtractProgress(filesFinished, uint64(len(selections)), bytesWritten, totalBytes)
	}
	if err := archiveWriter.Close(); err != nil {
		setExtractProgressInactive()
		return encodeResponseJSON(false, nil, fmt.Sprintf("zip finalize: %v", err), "IO_ERROR")
	}

	archiveURL, err := blobWriter.ObjectURL()
	if err != nil {
		setExtractProgressInactive()
		return encodeResponseJSON(false, nil, fmt.Sprintf("download URL: %v", err), "IO_ERROR")
	}
	storeBrowserExtractedFile(req.SnapshotID, selectionCacheKey, archiveURL)
	setExtractProgressInactive()

	return encodeResponseJSON(true, map[string]interface{}{
		"local_path":   archiveURL,
		"file_count":   len(selections),
		"archive_name": "restic-selection.zip",
	}, "", "")
}

func extractSnapshotArchiveFromJSON(payload string) string {
	var req struct {
		SnapshotID string `json:"snapshotID"`
		Password   string `json:"password"`
	}
	if err := json.Unmarshal([]byte(payload), &req); err != nil {
		return encodeResponseJSON(false, nil, fmt.Sprintf("invalid snapshot archive request: %v", err), "INVALID_INPUT")
	}
	if strings.TrimSpace(req.SnapshotID) == "" {
		return encodeResponseJSON(false, nil, "snapshotID is required", "INVALID_INPUT")
	}

	ctx := context.Background()
	repo, err := initRepo(ctx, req.Password)
	if err != nil {
		return encodeResticErrorJSON(err, err.Error(), "REPO_ERROR")
	}

	parsedID, err := client_adapter.ParseID(req.SnapshotID)
	if err != nil {
		return encodeResponseJSON(false, nil, fmt.Sprintf("invalid snapshot ID: %v", err), "INVALID_ID")
	}
	snapshot, err := getOrLoadSnapshot(ctx, repo, req.SnapshotID, parsedID)
	if err != nil {
		return encodeResponseJSON(false, nil, fmt.Sprintf("load snapshot: %v", err), "LOAD_ERROR")
	}

	selections := make([]archiveSelection, 0, 64)
	totalBytes := uint64(0)
	fileCount := uint64(0)
	if snapshot.Tree != nil {
		if err := appendSnapshotArchiveSelections(
			ctx,
			repo,
			*snapshot.Tree,
			"",
			&selections,
			&totalBytes,
			&fileCount,
		); err != nil {
			return encodeResponseJSON(false, nil, err.Error(), "LOAD_ERROR")
		}
	}

	resetExtractProgress()
	updateExtractProgress(0, fileCount, 0, totalBytes)

	blobWriter, err := newBrowserBlobWriter("application/zip")
	if err != nil {
		setExtractProgressInactive()
		return encodeResponseJSON(false, nil, fmt.Sprintf("download URL: %v", err), "IO_ERROR")
	}
	archiveWriter := zip.NewWriter(blobWriter)
	bytesWritten := uint64(0)
	filesFinished := uint64(0)
	for _, selection := range selections {
		method := uint16(zip.Deflate)
		if selection.isDirectory {
			method = zip.Store
		}
		header := &zip.FileHeader{Name: selection.archivePath, Method: method}
		header.SetModTime(selection.node.ModTime)
		entryWriter, err := archiveWriter.CreateHeader(header)
		if err != nil {
			setExtractProgressInactive()
			return encodeResponseJSON(false, nil, fmt.Sprintf("zip entry: %v", err), "IO_ERROR")
		}
		if selection.isDirectory {
			continue
		}

		currentPath := "/" + strings.TrimPrefix(selection.archivePath, "/")
		setExtractProgressCurrentPath(currentPath)

		err = writeSnapshotNodeContent(ctx, repo, selection.node, entryWriter, func(delta uint64) {
			bytesWritten += delta
			setExtractProgressCurrentPath(currentPath)
			updateExtractProgress(filesFinished, fileCount, bytesWritten, totalBytes)
		})
		if err != nil {
			setExtractProgressInactive()
			return encodeResponseJSON(false, nil, err.Error(), "BLOB_ERROR")
		}

		filesFinished++
		updateExtractProgress(filesFinished, fileCount, bytesWritten, totalBytes)
	}
	if err := archiveWriter.Close(); err != nil {
		setExtractProgressInactive()
		return encodeResponseJSON(false, nil, fmt.Sprintf("zip finalize: %v", err), "IO_ERROR")
	}

	archiveURL, err := blobWriter.ObjectURL()
	if err != nil {
		setExtractProgressInactive()
		return encodeResponseJSON(false, nil, fmt.Sprintf("download URL: %v", err), "IO_ERROR")
	}
	setExtractProgressInactive()

	return encodeResponseJSON(true, map[string]interface{}{
		"local_path":   archiveURL,
		"file_count":   fileCount,
		"archive_name": snapshotArchiveName(req.SnapshotID),
	}, "", "")
}

func restoreSnapshotToDirectoryFromJSON(payload string) string {
	var req struct {
		SnapshotID           string `json:"snapshotID"`
		Password             string `json:"password"`
		DirectoryHandleToken string `json:"directoryHandleToken"`
		DestinationSubpath   string `json:"destPath"`
	}
	if err := json.Unmarshal([]byte(payload), &req); err != nil {
		return encodeResponseJSON(false, nil, fmt.Sprintf("invalid direct restore request: %v", err), "INVALID_INPUT")
	}
	if strings.TrimSpace(req.SnapshotID) == "" {
		return encodeResponseJSON(false, nil, "snapshotID is required", "INVALID_INPUT")
	}
	if strings.TrimSpace(req.DirectoryHandleToken) == "" {
		return encodeResponseJSON(false, nil, "directoryHandleToken is required", "INVALID_INPUT")
	}

	restorePrefix, err := normalizeBrowserRestoreRelativePath(req.DestinationSubpath)
	if err != nil {
		return encodeResponseJSON(false, nil, err.Error(), "INVALID_INPUT")
	}

	rootHandle, err := lookupBrowserRestoreDirectoryHandle(req.DirectoryHandleToken)
	if err != nil {
		return encodeResponseJSON(false, nil, err.Error(), "IO_ERROR")
	}

	ctx := context.Background()
	repo, err := initRepo(ctx, req.Password)
	if err != nil {
		return encodeResticErrorJSON(err, err.Error(), "REPO_ERROR")
	}

	parsedID, err := client_adapter.ParseID(req.SnapshotID)
	if err != nil {
		return encodeResponseJSON(false, nil, fmt.Sprintf("invalid snapshot ID: %v", err), "INVALID_ID")
	}
	snapshot, err := getOrLoadSnapshot(ctx, repo, req.SnapshotID, parsedID)
	if err != nil {
		return encodeResponseJSON(false, nil, fmt.Sprintf("load snapshot: %v", err), "LOAD_ERROR")
	}

	selections := make([]archiveSelection, 0, 64)
	totalBytes := uint64(0)
	fileCount := uint64(0)
	if snapshot.Tree != nil {
		if err := appendSnapshotArchiveSelections(
			ctx,
			repo,
			*snapshot.Tree,
			"",
			&selections,
			&totalBytes,
			&fileCount,
		); err != nil {
			return encodeResponseJSON(false, nil, err.Error(), "LOAD_ERROR")
		}
	}

	resetExtractProgress()
	updateExtractProgress(0, fileCount, 0, totalBytes)

	bytesWritten := uint64(0)
	filesFinished := uint64(0)
	for _, selection := range selections {
		relativePath := selection.archivePath
		if selection.isDirectory {
			relativePath = strings.TrimSuffix(relativePath, "/")
		}
		if restorePrefix != "" {
			relativePath = pathpkg.Join(restorePrefix, relativePath)
		}

		if selection.isDirectory {
			if err := createBrowserRestoreDirectory(rootHandle, relativePath); err != nil {
				setExtractProgressInactive()
				return encodeResponseJSON(false, nil, fmt.Sprintf("restore directory %q: %v", relativePath, err), "IO_ERROR")
			}
			continue
		}

		fileWriter, err := openBrowserRestoreFileWriter(rootHandle, relativePath)
		if err != nil {
			setExtractProgressInactive()
			return encodeResponseJSON(false, nil, err.Error(), "IO_ERROR")
		}

		currentPath := "/" + strings.TrimPrefix(relativePath, "/")
		setExtractProgressCurrentPath(currentPath)

		writeErr := writeSnapshotNodeContent(ctx, repo, selection.node, fileWriter, func(delta uint64) {
			bytesWritten += delta
			setExtractProgressCurrentPath(currentPath)
			updateExtractProgress(filesFinished, fileCount, bytesWritten, totalBytes)
		})
		if writeErr != nil {
			_ = fileWriter.Abort()
			setExtractProgressInactive()
			return encodeResponseJSON(false, nil, writeErr.Error(), "BLOB_ERROR")
		}
		if err := fileWriter.Close(); err != nil {
			_ = fileWriter.Abort()
			setExtractProgressInactive()
			return encodeResponseJSON(false, nil, err.Error(), "IO_ERROR")
		}

		filesFinished++
		updateExtractProgress(filesFinished, fileCount, bytesWritten, totalBytes)
	}

	setExtractProgressInactive()
	return encodeResponseJSON(true, map[string]interface{}{
		"files_written": filesFinished,
		"bytes_written": bytesWritten,
		"subpath":       restorePrefix,
	}, "", "")
}

func extractSingleFileToObjectURL(ctx context.Context, repo *client_adapter.Repository, snapshotID string, sn *client_adapter.Snapshot, filePath string, trackProgress bool) (string, string, error) {
	tree, err := loadFileParentTree(ctx, repo, snapshotID, sn.Tree, filePath)
	if err != nil {
		return "", "TREE_ERROR", fmt.Errorf("tree: %w", err)
	}
	return extractSingleFileFromTreeToObjectURL(ctx, repo, snapshotID, filePath, trackProgress, tree)
}

func extractSingleFileToObjectURLFromParentTree(ctx context.Context, repo *client_adapter.Repository, snapshotID string, filePath string, parentTreeID client_adapter.ID, trackProgress bool) (string, string, error) {
	tree, err := cachedLoadTree(ctx, repo, parentTreeID)
	if err != nil {
		return "", "TREE_ERROR", fmt.Errorf("parent tree: %w", err)
	}
	return extractSingleFileFromTreeToObjectURL(ctx, repo, snapshotID, filePath, trackProgress, tree)
}
