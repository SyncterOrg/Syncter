//go:build js && wasm

package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"mime"
	pathpkg "path"
	"path/filepath"
	"sort"
	"strings"
	"syscall/js"

	"github.com/SyncterOrg/Syncter/go/internal/adapter"
	"github.com/SyncterOrg/Syncter/go/internal/opcancel"
	"github.com/SyncterOrg/Syncter/go/internal/resticops"
	"github.com/restic/restic/pkg/client_adapter"
)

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
	pending        int // bytes in arrays at the end of parts
	mimeType       string
}

// blobPartBytes is how much of a download stays in arrays. The browser can
// move a Blob to disk, while arrays stay in the memory of the tab, which a ZIP
// of several GB would end.
const blobPartBytes = 16 << 20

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
	if writer.pending += len(data); writer.pending >= blobPartBytes {
		// A Blob made of Blobs refers to them and copies nothing.
		part := writer.blobCtor.New(writer.parts)
		writer.parts = js.Global().Get("Array").New()
		writer.parts.Call("push", part)
		writer.pending = 0
	}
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

// readLocked runs fn under the shared repository lock, with a current index,
// so that no device cleans up data that fn still needs.
func readLocked(ctx context.Context, repo *client_adapter.Repository, fn func(context.Context) error) error {
	unlock, lockedCtx, err := resticops.LockForRead(ctx, repo)
	if err != nil {
		return err
	}
	defer unlock()
	err = fn(lockedCtx)
	if err != nil && lockedCtx.Err() != nil && ctx.Err() == nil {
		return &resticops.Error{Code: "REPO_LOCK_ERROR", Err: errors.New("the lock on the backup was lost; try again")}
	}
	return err
}

func listArchive(ctx context.Context, repo *client_adapter.Repository, sn *client_adapter.Snapshot) (*resticops.Archive, error) {
	return resticops.ListArchive(ctx, sn.Tree, func(ctx context.Context, id client_adapter.ID) (*client_adapter.Tree, error) {
		return cachedLoadTree(ctx, repo, id)
	})
}

// zipToObjectURL writes the archive list returns as a ZIP the browser can
// download.
func zipToObjectURL(ctx context.Context, repo *client_adapter.Repository, list func(context.Context) (*resticops.Archive, error)) (url string, archive *resticops.Archive, files uint64, err error) {
	defer setExtractProgressInactive()
	err = readLocked(ctx, repo, func(ctx context.Context) error {
		if archive, err = list(ctx); err != nil {
			return &resticops.Error{Code: "LOAD_ERROR", Err: err}
		}
		resetExtractProgress()
		updateExtractProgress(0, archive.Files, 0, archive.Bytes)
		blob, err := newBrowserBlobWriter("application/zip")
		if err != nil {
			return &resticops.Error{Code: "IO_ERROR", Err: err}
		}
		files, err = archive.WriteZip(ctx, repo, blob, func(current string, files, bytes uint64) {
			setExtractProgressCurrentPath(current)
			updateExtractProgress(files, archive.Files, bytes, archive.Bytes)
		})
		if err != nil {
			return err
		}
		if url, err = blob.ObjectURL(); err != nil {
			return &resticops.Error{Code: "IO_ERROR", Err: fmt.Errorf("download URL: %w", err)}
		}
		return nil
	})
	return url, archive, files, err
}

// encodeZipError is the answer of a ZIP that was not made.
func encodeZipError(err error, files uint64) string {
	code, exitCode := resticErrorMetadata(err, browserWriteErrorCode(err, resticops.Code(err, "BLOB_ERROR"), "EXPORT_PERMISSION_DENIED"))
	return encodeResponseWithExitCodeJSON(false, map[string]interface{}{"files_written": files}, err.Error(), code, exitCode)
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

	var blobWriter *browserBlobWriter
	bytesWritten := uint64(0)
	// A retry after an index reload starts the file again from its first byte.
	err := resticops.WithIndexReload(ctx, repo, func() (err error) {
		if blobWriter, err = newBrowserBlobWriter(browserDownloadMimeType(node.Name)); err != nil {
			return err
		}
		bytesWritten = 0
		return resticops.WriteNodeContent(ctx, repo, node, blobWriter, func(delta uint64) {
			bytesWritten += delta
			if trackProgress {
				updateExtractProgress(0, 1, bytesWritten, node.Size)
			}
		})
	})
	if err != nil {
		return "", "BLOB_ERROR", err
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

func extractSelectionFromJSON(payload string) (out string) {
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
	ctx, done := cancellable(ctx, opcancel.Extract)
	defer func() { out = done(out) }()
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

	archiveURL, archive, filesWritten, err := zipToObjectURL(ctx, repo, func(ctx context.Context) (*resticops.Archive, error) {
		archive := &resticops.Archive{}
		for _, normalizedPath := range normalizedPaths {
			node, err := loadSnapshotFileNode(ctx, repo, req.SnapshotID, snapshot.Tree, normalizedPath)
			if err != nil {
				return nil, err
			}
			archive.AddFile(strings.TrimPrefix(normalizedPath, "/"), node)
		}
		return archive, nil
	})
	if err != nil {
		return encodeZipError(err, filesWritten)
	}
	storeBrowserExtractedFile(req.SnapshotID, selectionCacheKey, archiveURL)

	return encodeResponseJSON(true, map[string]interface{}{
		"local_path":    archiveURL,
		"file_count":    archive.Files,
		"files_written": filesWritten,
		"archive_name":  "restic-selection.zip",
	}, "", "")
}

func extractSnapshotArchiveFromJSON(payload string) (out string) {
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
	ctx, done := cancellable(ctx, opcancel.Restore)
	defer func() { out = done(out) }()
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

	archiveURL, archive, filesWritten, err := zipToObjectURL(ctx, repo, func(ctx context.Context) (*resticops.Archive, error) {
		return listArchive(ctx, repo, snapshot)
	})
	if err != nil {
		return encodeZipError(err, filesWritten)
	}
	// One link for whole versions: the next one releases it, and so does
	// closing the backup. The browser has its own copy once a download began.
	storeBrowserExtractedFile("", "__archive__", archiveURL)

	return encodeResponseJSON(true, map[string]interface{}{
		"local_path":    archiveURL,
		"file_count":    archive.Files,
		"files_written": filesWritten,
		"skipped_count": archive.Skipped.Count(),
		"skipped":       archive.Skipped.List(),
		"archive_name":  resticops.ArchiveName(req.SnapshotID),
	}, "", "")
}

func browserWriteErrorCode(err error, fallback, permissionCode string) string {
	if err == nil {
		return fallback
	}
	text := strings.ToLower(err.Error())
	switch {
	case strings.Contains(text, "notallowederror"), strings.Contains(text, "not allowed"),
		strings.Contains(text, "permission denied"), strings.Contains(text, "access denied"),
		strings.Contains(text, "securityerror"), strings.Contains(text, "no longer available"):
		return permissionCode
	case strings.Contains(text, "quotaexceeded"), strings.Contains(text, "quota exceeded"),
		strings.Contains(text, "no space"), strings.Contains(text, "disk full"):
		return "DISK_FULL"
	}
	return fallback
}

func restoreSnapshotToDirectoryFromJSON(payload string) (out string) {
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
		return encodeResponseJSON(false, nil, err.Error(), browserWriteErrorCode(err, "IO_ERROR", "RESTORE_PERMISSION_DENIED"))
	}

	ctx := context.Background()
	ctx, done := cancellable(ctx, opcancel.Restore)
	defer func() { out = done(out) }()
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

	var (
		outcome      resticops.RestoreOutcome
		bytesWritten uint64
		skipped      int
	)
	err = readLocked(ctx, repo, func(ctx context.Context) error {
		archive, err := listArchive(ctx, repo, snapshot)
		if err != nil {
			return &resticops.Error{Code: "LOAD_ERROR", Err: err}
		}
		skipped = archive.Skipped.Count()
		resetExtractProgress()
		updateExtractProgress(0, archive.Files, 0, archive.Bytes)
		for _, item := range archive.Items {
			if err := ctx.Err(); err != nil {
				return err
			}
			if item.Node.Type == client_adapter.NodeTypeSymlink {
				skipped++ // a page cannot make links
				continue
			}
			relativePath := strings.TrimSuffix(item.Path, "/")
			if restorePrefix != "" {
				relativePath = pathpkg.Join(restorePrefix, relativePath)
			}
			if item.Node.Type == client_adapter.NodeTypeDir {
				err = createBrowserRestoreDirectory(rootHandle, relativePath)
			} else {
				setExtractProgressCurrentPath("/" + relativePath)
				err = restoreFileToBrowser(ctx, repo, rootHandle, relativePath, item.Node, func(delta uint64) {
					bytesWritten += delta
					updateExtractProgress(outcome.Restored, archive.Files, bytesWritten, archive.Bytes)
				})
				if err == nil {
					outcome.Restored++
					updateExtractProgress(outcome.Restored, archive.Files, bytesWritten, archive.Bytes)
				}
			}
			if err == nil {
				continue
			}
			// One bad file does not stop the others. A full disk or a folder the
			// browser may no longer write to stops all of them, and so does a
			// storage that cannot be reached.
			nameRefused := strings.Contains(strings.ToLower(err.Error()), "name is not allowed")
			allFail := browserWriteErrorCode(err, "", "RESTORE_PERMISSION_DENIED") != "" && !nameRefused
			if allFail || adapter.IsUnreachable(err) || ctx.Err() != nil {
				return err
			}
			outcome.Fail("/"+relativePath, err)
		}
		return nil
	})
	setExtractProgressInactive()
	data := map[string]interface{}{
		"files_written": outcome.Restored,
		"bytes_written": bytesWritten,
		"skipped_count": skipped,
		"subpath":       restorePrefix,
	}
	if err != nil {
		code, exitCode := resticErrorMetadata(err, browserWriteErrorCode(err, resticops.Code(err, "IO_ERROR"), "RESTORE_PERMISSION_DENIED"))
		return encodeResponseWithExitCodeJSON(false, data, err.Error(), code, exitCode)
	}
	if code, message := outcome.AddTo(data); code != "" {
		return encodeResponseWithExitCodeJSON(true, data, message, code, client_adapter.ResticExitIncompleteSourceData)
	}
	return encodeResponseJSON(true, data, "", "")
}

// restoreFileToBrowser writes one file into the folder the person chose. The
// browser keeps the old content until the new one is complete.
func restoreFileToBrowser(ctx context.Context, repo *client_adapter.Repository, root js.Value, relativePath string, node *client_adapter.Node, onChunk func(uint64)) error {
	file, err := openBrowserRestoreFileWriter(root, relativePath)
	if err != nil {
		return err
	}
	if err := resticops.WriteNodeContent(ctx, repo, node, file, onChunk); err != nil {
		_ = file.Abort()
		return err
	}
	return file.Close()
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
