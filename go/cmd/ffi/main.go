//go:build !js

package main

import (
	"C"
	"context"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/backend"
	"github.com/SyncterOrg/Syncter/go/internal/rclone"

	// Public Adapter Import
	"github.com/restic/restic/pkg/client_adapter"
)

func main() {}

// ============================================================================
// RCLONE BACKEND EXPORTS
// ============================================================================

//export RcloneConnect
func RcloneConnect(remoteName *C.char, path *C.char) *C.char {
	startedAt := time.Now()
	ctx := context.Background()

	rName := C.GoString(remoteName)
	rPath := C.GoString(path)

	fmt.Fprintf(os.Stderr, "[DEBUG RcloneConnect] remote=%q path=%q\n", rName, rPath)

	// Validate inputs - path is always required, remoteName can be empty for local repos
	if rPath == "" {
		fmt.Fprintf(os.Stderr, "[DEBUG RcloneConnect] ERROR: path is empty\n")
		return encodeResponse(false, nil,
			"path is required", "INVALID_INPUT")
	}

	// For local repos, use "local" as the remote name if empty
	effectiveRemote := rName
	if effectiveRemote == "" {
		effectiveRemote = "local"
	}
	fmt.Fprintf(os.Stderr, "[DEBUG RcloneConnect] effectiveRemote=%q\n", effectiveRemote)

	repoStateMu.RLock()
	alreadyConnected := currentRcloneBackend != nil &&
		currentBackendRemote == effectiveRemote &&
		currentBackendPath == rPath
	repoStateMu.RUnlock()
	if alreadyConnected {
		fmt.Fprintf(os.Stderr, "[DEBUG RcloneConnect] reusing existing backend\n")
		debugElapsed(startedAt, "RcloneConnect", "remote=%q path=%q reused=true", effectiveRemote, rPath)
		return encodeResponse(true, map[string]string{
			"status": "connected",
			"remote": effectiveRemote,
			"path":   rPath,
		}, "", "")
	}

	// Initialize backend
	b, err := backend.NewRcloneBackend(ctx, effectiveRemote, rPath)
	if err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG RcloneConnect] NewRcloneBackend ERROR: %v\n", err)
		if isRemoteAuthExpiredError(err) {
			return encodeResponse(false, nil,
				remoteAuthExpiredMessage(effectiveRemote), "REMOTE_AUTH_EXPIRED")
		}
		return encodeResponse(false, nil,
			fmt.Sprintf("failed to connect: %v", err), "RCLONE_ERROR")
	}

	// Store for subsequent calls; invalidate repo cache (new backend = new index)
	repoStateMu.Lock()
	currentRcloneBackend = b
	currentBackendRemote = effectiveRemote
	currentBackendPath = rPath
	repoGeneration++
	cachedRepo = nil
	cachedRepoPwd = ""
	cachedRepoCompression = ""
	cachedKeyHint = ""
	repoStateMu.Unlock()

	// Clear snapshot/tree/extract caches — they belong to the old backend.
	snapshotCacheMu.Lock()
	snapshotCache = map[snapshotCacheKey]*client_adapter.Snapshot{}
	snapshotCacheMu.Unlock()
	treeCacheMu.Lock()
	treeCache = map[treeCacheKey]*client_adapter.Tree{}
	treeCacheMu.Unlock()
	extractedFileMu.Lock()
	extractedFileCache = map[string]string{}
	extractedFileMu.Unlock()
	fmt.Fprintf(os.Stderr, "[DEBUG RcloneConnect] OK: backend set, remote=%q path=%q\n", effectiveRemote, rPath)
	debugElapsed(startedAt, "RcloneConnect", "remote=%q path=%q reused=false", effectiveRemote, rPath)

	return encodeResponse(true, map[string]string{
		"status": "connected",
		"remote": effectiveRemote,
		"path":   rPath,
	}, "", "")
}

//export RcloneListSnapshots
func RcloneListSnapshots() *C.char {
	startedAt := time.Now()
	fmt.Fprintf(os.Stderr, "[DEBUG RcloneListSnapshots] has_backend=%v\n", currentRcloneBackend != nil)
	if currentRcloneBackend == nil {
		fmt.Fprintf(os.Stderr, "[DEBUG RcloneListSnapshots] ERROR: no backend connected\n")
		return encodeResponse(false, nil,
			"no backend connected", "NOT_CONNECTED")
	}

	ctx := context.Background()
	snapshots, err := currentRcloneBackend.ListSnapshots(ctx)
	if err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG RcloneListSnapshots] ListSnapshots ERROR: %v\n", err)
		return encodeResticError(err,
			fmt.Sprintf("failed to list snapshots: %v", err), "LIST_ERROR")
	}
	fmt.Fprintf(os.Stderr, "[DEBUG RcloneListSnapshots] OK: count=%d\n", len(snapshots))
	debugElapsed(startedAt, "RcloneListSnapshots", "count=%d", len(snapshots))

	return encodeResponse(true, snapshots, "", "")
}

//export RclonePrepareRepository
func RclonePrepareRepository(password *C.char) *C.char {
	startedAt := time.Now()
	pwd := C.GoString(password)
	ctx := context.Background()

	if _, err := initRepo(ctx, pwd); err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG RclonePrepareRepository] initRepo ERROR: %v\n", err)
		return encodeResticError(err, fmt.Sprintf("failed to open repo: %v", err), "REPO_ERROR")
	}

	debugElapsed(startedAt, "RclonePrepareRepository", "")
	return encodeResponse(true, map[string]bool{"prepared": true}, "", "")
}

//export RcloneGetSnapshot
func RcloneGetSnapshot(snapshotID *C.char, password *C.char) *C.char {
	startedAt := time.Now()
	id := C.GoString(snapshotID)
	pwd := C.GoString(password)
	fmt.Fprintf(os.Stderr, "[DEBUG RcloneGetSnapshot] id=%q has_backend=%v\n", id, currentRcloneBackend != nil)
	if currentRcloneBackend == nil {
		fmt.Fprintf(os.Stderr, "[DEBUG RcloneGetSnapshot] ERROR: no backend connected\n")
		return encodeResponse(false, nil,
			"no backend connected", "NOT_CONNECTED")
	}

	ctx := context.Background()
	initRepoStartedAt := time.Now()
	repo, err := initRepo(ctx, pwd)
	if err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG RcloneGetSnapshot] initRepo ERROR: %v\n", err)
		return encodeResticError(err,
			fmt.Sprintf("failed to open repo: %v", err), "REPO_ERROR")
	}
	debugElapsed(initRepoStartedAt, "RcloneGetSnapshot.initRepo", "snapshot=%q", id)

	parsedID, err := client_adapter.ParseID(id)
	if err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG RcloneGetSnapshot] ParseID ERROR: %v\n", err)
		return encodeResponse(false, nil,
			fmt.Sprintf("invalid snapshot ID: %v", err), "INVALID_ID")
	}

	sn, err := getOrLoadSnapshot(ctx, repo, id, parsedID)
	if err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG RcloneGetSnapshot] LoadSnapshot ERROR: %v\n", err)
		return encodeResponse(false, nil,
			fmt.Sprintf("failed to load snapshot: %v", err), "LOAD_ERROR")
	}
	fmt.Fprintf(os.Stderr, "[DEBUG RcloneGetSnapshot] OK: id=%q time=%v\n", id, sn.Time)
	debugElapsed(startedAt, "RcloneGetSnapshot", "snapshot=%q", id)

	return encodeResponse(true, snapshotSummaryData(id, sn), "", "")
}

//export RcloneGetSnapshotSummariesBatch
func RcloneGetSnapshotSummariesBatch(inputJSON *C.char) *C.char {
	startedAt := time.Now()
	var request struct {
		SnapshotIDs []string `json:"snapshotIDs"`
		Password    string   `json:"password"`
	}
	if err := json.Unmarshal([]byte(C.GoString(inputJSON)), &request); err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("invalid snapshot batch request: %v", err), "INVALID_INPUT")
	}

	ctx := context.Background()
	repo, err := initRepo(ctx, request.Password)
	if err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG RcloneGetSnapshotSummariesBatch] initRepo ERROR: %v\n", err)
		return encodeResticError(err, fmt.Sprintf("failed to open repo: %v", err), "REPO_ERROR")
	}

	summaries, err := loadSnapshotSummaries(ctx, repo, request.SnapshotIDs)
	if err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG RcloneGetSnapshotSummariesBatch] load ERROR: %v\n", err)
		return encodeResponse(false, nil, fmt.Sprintf("failed to load snapshots: %v", err), "LOAD_ERROR")
	}

	debugElapsed(
		startedAt,
		"RcloneGetSnapshotSummariesBatch",
		"requested=%d returned=%d",
		len(request.SnapshotIDs),
		len(summaries),
	)
	return encodeResponse(true, summaries, "", "")
}

//export RcloneBackup
func RcloneBackup(sourcePath *C.char, password *C.char) *C.char {
	request := backupRequest{
		Sources:  []string{C.GoString(sourcePath)},
		Password: C.GoString(password),
	}
	return runBackup(request)
}

//export RcloneBackupAdvanced
func RcloneBackupAdvanced(inputJSON *C.char) *C.char {
	var request backupRequest
	if err := json.Unmarshal([]byte(C.GoString(inputJSON)), &request); err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("invalid backup request: %v", err), "INVALID_INPUT")
	}
	return runBackup(request)
}

//export RcloneGetBackupProgress
func RcloneGetBackupProgress() *C.char {
	return encodeResponse(true, snapshotBackupProgress(), "", "")
}

//export RcloneRestore
func RcloneRestore(snapshotID *C.char, destPath *C.char, password *C.char) *C.char {
	sID := C.GoString(snapshotID)
	dst := C.GoString(destPath)
	pwd := C.GoString(password)
	ctx := context.Background()

	fmt.Fprintf(os.Stderr, "[DEBUG RcloneRestore] snapshotID=%q dest=%q pwd_len=%d has_backend=%v\n", sID, dst, len(pwd), currentRcloneBackend != nil)

	// 1. Init Repo
	repo, err := initRepo(ctx, pwd)
	if err != nil {
		return encodeResticError(err, err.Error(), "REPO_ERROR")
	}
	fmt.Fprintf(os.Stderr, "[DEBUG RcloneRestore] initRepo OK\n")

	// 2. Load Snapshot
	id, err := client_adapter.ParseID(sID)
	if err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG RcloneRestore] ParseID ERROR: %v\n", err)
		return encodeResponse(false, nil, fmt.Sprintf("invalid snapshot id: %v", err), "INVALID_ID")
	}
	fmt.Fprintf(os.Stderr, "[DEBUG RcloneRestore] ParseID OK: %s\n", id.String())

	sn, err := getOrLoadSnapshot(ctx, repo, sID, id)
	if err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG RcloneRestore] LoadSnapshot ERROR: %v\n", err)
		return encodeResponse(false, nil, fmt.Sprintf("failed to load snapshot: %v", err), "LOAD_ERROR")
	}
	fmt.Fprintf(os.Stderr, "[DEBUG RcloneRestore] LoadSnapshot OK\n")

	// 3. Restore
	// v0.18.2 NewRestorer takes Options
	opts := client_adapter.RestoreOptions{
		Sparse:   false,
		Progress: client_adapter.NewRestoreProgress(&extractProgressPrinter{}, 250*time.Millisecond),
	}
	resetExtractProgress()
	res := client_adapter.NewRestorer(repo, sn, opts)

	fmt.Fprintf(os.Stderr, "[DEBUG RcloneRestore] starting RestoreTo dest=%q\n", dst)
	// RestoreTo returns (count, err) in v0.18.2
	if _, err := res.RestoreTo(ctx, dst); err != nil {
		extractProgressMu.Lock()
		extractProgressState.Active = false
		extractProgressMu.Unlock()
		fmt.Fprintf(os.Stderr, "[DEBUG RcloneRestore] RestoreTo ERROR: %v\n", err)
		return encodeResticError(err, fmt.Sprintf("restore failed: %v", err), "RESTORE_ERROR")
	}
	fmt.Fprintf(os.Stderr, "[DEBUG RcloneRestore] RestoreTo OK: dest=%q\n", dst)

	return encodeResponse(true, map[string]string{
		"status":      "restored",
		"destination": dst,
		"snapshot_id": sID,
	}, "", "")
}

//export RcloneDisconnect
func RcloneDisconnect() *C.char {
	fmt.Fprintf(os.Stderr, "[DEBUG RcloneDisconnect] was_connected=%v\n", currentRcloneBackend != nil)
	repoStateMu.Lock()
	currentRcloneBackend = nil
	currentBackendRemote = ""
	currentBackendPath = ""
	repoGeneration++
	cachedRepo = nil
	cachedRepoPwd = ""
	cachedRepoCompression = ""
	cachedKeyHint = ""
	repoStateMu.Unlock()

	// Clear snapshot/tree/extract caches — they belong to the old backend.
	snapshotCacheMu.Lock()
	snapshotCache = map[snapshotCacheKey]*client_adapter.Snapshot{}
	snapshotCacheMu.Unlock()
	treeCacheMu.Lock()
	treeCache = map[treeCacheKey]*client_adapter.Tree{}
	treeCacheMu.Unlock()
	extractedFileMu.Lock()
	extractedFileCache = map[string]string{}
	extractedFileMu.Unlock()

	fmt.Fprintf(os.Stderr, "[DEBUG RcloneDisconnect] backend cleared\n")
	return encodeResponse(true, nil, "", "")
}

//export RcloneUpdateOptimizationSettings
func RcloneUpdateOptimizationSettings(inputJSON *C.char) *C.char {
	var settings struct {
		BrowseCacheMemoryCapMB int `json:"browseCacheMemoryCapMB"`
	}
	if err := json.Unmarshal([]byte(C.GoString(inputJSON)), &settings); err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("invalid settings: %v", err), "INVALID_INPUT")
	}

	browseCacheMemoryCapMB := settings.BrowseCacheMemoryCapMB
	rclone.SetBrowseCacheMemoryCap(browseCacheMemoryCapMB)

	fmt.Fprintf(
		os.Stderr,
		"[DEBUG UpdateOptimizationSettings] listingMemory=%dMB\n",
		browseCacheMemoryCapMB,
	)

	return encodeResponse(true, map[string]interface{}{
		"browseCacheMemoryCapMB": browseCacheMemoryCapMB,
	}, "", "")
}

// ============================================================================
// HELPER FUNCTIONS
// ============================================================================

//export RcloneInit
func RcloneInit(remoteName *C.char, path *C.char, password *C.char) *C.char {
	rName := C.GoString(remoteName)
	rPath := C.GoString(path)
	pwd := C.GoString(password)
	ctx := context.Background()

	fmt.Fprintf(os.Stderr, "[DEBUG RcloneInit] remote=%q path=%q pwd_len=%d\n", rName, rPath, len(pwd))

	// Normalize empty remote name to "local" (consistent with RcloneConnect)
	if rName == "" {
		rName = "local"
	}
	fmt.Fprintf(os.Stderr, "[DEBUG RcloneInit] normalized: remote=%q path=%q pwd_len=%d\n", rName, rPath, len(pwd))
	// Path is required
	if rPath == "" {
		fmt.Fprintf(os.Stderr, "[DEBUG RcloneInit] ERROR: path empty\n")
		return encodeResponse(false, nil, "path is required", "INVALID_INPUT")
	}

	// 1. Connect Backend
	b, err := backend.NewRcloneBackend(ctx, rName, rPath)
	if err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG RcloneInit] NewRcloneBackend ERROR: %v\n", err)
		if isRemoteAuthExpiredError(err) {
			return encodeResponse(false, nil, remoteAuthExpiredMessage(rName), "REMOTE_AUTH_EXPIRED")
		}
		return encodeResponse(false, nil, fmt.Sprintf("failed to connect: %v", err), "CONNECT_ERROR")
	}
	fmt.Fprintf(os.Stderr, "[DEBUG RcloneInit] backend created OK\n")

	// 2. Initialize repository
	repo, err := client_adapter.InitRepository(ctx, b, pwd)
	if err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG RcloneInit] InitRepository ERROR: %v\n", err)
		return encodeResticError(err, fmt.Sprintf("init failed: %v", err), "INIT_ERROR")
	}
	fmt.Fprintf(os.Stderr, "[DEBUG RcloneInit] InitRepository OK: id=%s\n", repo.Config().ID)

	repoStateMu.Lock()
	currentRcloneBackend = b
	currentBackendRemote = rName
	currentBackendPath = rPath
	repoGeneration++
	cachedRepo = nil
	cachedRepoPwd = ""
	cachedRepoCompression = ""
	cachedKeyHint = ""
	repoStateMu.Unlock()

	snapshotCacheMu.Lock()
	snapshotCache = map[snapshotCacheKey]*client_adapter.Snapshot{}
	snapshotCacheMu.Unlock()
	treeCacheMu.Lock()
	treeCache = map[treeCacheKey]*client_adapter.Tree{}
	treeCacheMu.Unlock()

	return encodeResponse(true, map[string]string{
		"message": "repository initialized",
		"id":      repo.Config().ID,
	}, "", "")
}

// Note: ResticCheck is exported from check.go with full implementation.
// The duplicate RcloneCheck that was here has been removed.

// ============================================================================
// REPOSITORY STATS EXPORT
// ============================================================================

// RcloneGetRepoStats computes repository-level statistics (restore-size mode):
// total restore size, total file count, total blob count, snapshot count, and
// compression info. The result is DB-cacheable on the Flutter side.
// Input JSON: {password: string}
// Returns: {total_size_bytes, total_file_count, total_blob_count, snapshots_count,
//
//	total_uncompressed_size_bytes, compression_space_saving,
//	compression_ratio}
//
//export RcloneGetRepoStats
func RcloneGetRepoStats(inputJSON *C.char) *C.char {
	startedAt := time.Now()
	raw := C.GoString(inputJSON)
	ctx := context.Background()

	var req struct {
		Password string `json:"password"`
	}
	if err := json.Unmarshal([]byte(raw), &req); err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("invalid input: %v", err), "INVALID_INPUT")
	}

	repo, err := initRepo(ctx, req.Password)
	if err != nil {
		return encodeResticError(err, err.Error(), "REPO_ERROR")
	}

	stats, err := computeRepoStats(ctx, repo)
	if err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("stats failed: %v", err), "STATS_ERROR")
	}

	debugElapsed(startedAt, "RcloneGetRepoStats", "snapshots=%d files=%d size=%d", stats.SnapshotsCount, stats.TotalFileCount, stats.TotalSize)
	return encodeResponse(true, map[string]interface{}{
		"total_size_bytes":              stats.TotalSize,
		"total_file_count":              stats.TotalFileCount,
		"total_blob_count":              stats.TotalBlobCount,
		"snapshots_count":               stats.SnapshotsCount,
		"total_uncompressed_size_bytes": stats.TotalUncompressedSize,
		"compression_space_saving":      stats.CompressionSpaceSaving,
		"compression_ratio":             stats.CompressionRatio,
	}, "", "")
}

// ============================================================================
// SNAPSHOT BROWSER EXPORTS
// ============================================================================

// RcloneListDir lists the entries of a directory inside a snapshot.
// snapshotID: full hex ID; browseDir: absolute path inside snapshot (e.g. "/" or "/home/user");
// password: repo password.
// Returns JSON array of {name, type ("file"|"dir"), size, mtime} under data.
//
//export RcloneListDir
func RcloneListDir(snapshotID *C.char, browseDir *C.char, password *C.char) *C.char {
	startedAt := time.Now()
	sID := C.GoString(snapshotID)
	dir := C.GoString(browseDir)
	pwd := C.GoString(password)
	ctx := context.Background()

	repo, err := initRepo(ctx, pwd)
	if err != nil {
		return encodeResticError(err, err.Error(), "REPO_ERROR")
	}

	parsedID, err := client_adapter.ParseID(sID)
	if err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("invalid id: %v", err), "INVALID_ID")
	}
	sn, err := getOrLoadSnapshot(ctx, repo, sID, parsedID)
	if err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("load snapshot: %v", err), "LOAD_ERROR")
	}

	// Walk tree to the requested directory
	tree, err := loadTreeAtPath(ctx, repo, sID, sn.Tree, dir)
	if err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("list dir: %v", err), "TREE_ERROR")
	}

	requestedTreeID := *sn.Tree
	if normalizedDir := normalizeBrowsePath(dir); normalizedDir != "/" {
		parts := splitPath(normalizedDir)
		currentTreeID := *sn.Tree
		currentTree, loadErr := cachedLoadTree(ctx, repo, currentTreeID)
		if loadErr == nil {
			for _, part := range parts {
				var next *client_adapter.ID
				for _, n := range currentTree.Nodes {
					if n.Name == part && n.Type == "dir" && n.Subtree != nil {
						next = n.Subtree
						break
					}
				}
				if next == nil {
					break
				}
				requestedTreeID = *next
				currentTreeID = *next
				currentTree, loadErr = cachedLoadTree(ctx, repo, currentTreeID)
				if loadErr != nil {
					break
				}
			}
		}
	}
	debugElapsed(startedAt, "RcloneListDir", "snapshot=%q dir=%q entries=%d", sID, dir, len(tree.Nodes))
	return encodeResponse(true, directoryDataForTree(requestedTreeID, tree), "", "")
}

// RcloneExtractFile extracts a single file from a snapshot to a temp directory
// and returns its local path so Flutter can open/share it.

type singleFileExtractResult struct {
	path      string
	blobCount int
}

type selectedPackedBlob struct {
	index int
	blob  client_adapter.PackedBlob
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
		candidates := repo.LookupBlob(client_adapter.DataBlob, blobID)
		if len(candidates) == 0 {
			return nil, fmt.Errorf("load blob %s: not found in index", blobID)
		}
		selected := candidates[0]
		selectedByPack[selected.PackID] = append(selectedByPack[selected.PackID], selectedPackedBlob{
			index: index,
			blob:  selected,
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

//
//export RcloneExtractFile
func RcloneExtractFile(snapshotID *C.char, filePath *C.char, password *C.char) *C.char {
	sID := C.GoString(snapshotID)
	fPath := C.GoString(filePath)
	pwd := C.GoString(password)
	ctx := context.Background()

	// Fast path: return previously extracted file if it still exists on disk.
	if cached, ok := lookupExtractedFile(sID, fPath); ok {
		fmt.Fprintf(os.Stderr, "[DEBUG RcloneExtractFile] cache hit: %s\n", cached)
		return encodeResponse(true, map[string]string{"local_path": cached}, "", "")
	}

	repo, err := initRepo(ctx, pwd)
	if err != nil {
		return encodeResticError(err, err.Error(), "REPO_ERROR")
	}

	parsedID, err := client_adapter.ParseID(sID)
	if err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("invalid id: %v", err), "INVALID_ID")
	}
	sn, err := getOrLoadSnapshot(ctx, repo, sID, parsedID)
	if err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("load snapshot: %v", err), "LOAD_ERROR")
	}

	result, code, err := extractSingleFileToTemp(ctx, repo, sID, sn, fPath, "restic-preview-*", false)
	if err != nil {
		return encodeResponse(false, nil, err.Error(), code)
	}

	fmt.Fprintf(os.Stderr, "[DEBUG RcloneExtractFile] OK: blobs=%d path=%s\n", result.blobCount, result.path)
	return encodeResponse(true, map[string]string{"local_path": result.path}, "", "")
}

// ============================================================================
// RESTORE / EXTRACT WITH PROGRESS
// ============================================================================

//export RcloneExtractFileWithProgress
func RcloneExtractFileWithProgress(inputJSON *C.char) *C.char {
	startedAt := time.Now()
	var req struct {
		SnapshotID   string `json:"snapshot_id"`
		FilePath     string `json:"file_path"`
		Password     string `json:"password"`
		ParentTreeID string `json:"parent_tree_id"`
	}
	if err := json.Unmarshal([]byte(C.GoString(inputJSON)), &req); err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("json: %v", err), "INVALID_INPUT")
	}

	ctx := context.Background()
	sID := req.SnapshotID
	fPath := req.FilePath

	// Fast path: cache hit
	if cached, ok := lookupExtractedFile(sID, fPath); ok {
		setExtractProgressCurrentPath(fPath)
		updateExtractProgress(1, 1, 0, 0)
		setExtractProgressInactive()
		return encodeResponse(true, map[string]string{"local_path": cached}, "", "")
	}

	resetExtractProgress()
	repo, err := initRepo(ctx, req.Password)
	if err != nil {
		setExtractProgressInactive()
		return encodeResticError(err, err.Error(), "REPO_ERROR")
	}

	usedParentTreeHint := false
	if parentTreeIDText := strings.TrimSpace(req.ParentTreeID); parentTreeIDText != "" {
		parentTreeID, parseErr := client_adapter.ParseID(parentTreeIDText)
		if parseErr != nil {
			fmt.Fprintf(os.Stderr, "[DEBUG RcloneExtractFileWithProgress] ignore invalid parent_tree_id=%q err=%v\n", parentTreeIDText, parseErr)
		} else {
			result, code, hintErr := extractSingleFileToTempFromParentTree(
				ctx,
				repo,
				sID,
				fPath,
				parentTreeID,
				"restic-extract-progress-*",
				true,
			)
			if hintErr == nil {
				usedParentTreeHint = true
				debugElapsed(startedAt, "RcloneExtractFileWithProgress", "snapshot=%q file=%q blobs=%d parent_tree_hint=true", sID, fPath, result.blobCount)
				setExtractProgressInactive()
				return encodeResponse(true, map[string]string{"local_path": result.path}, "", "")
			}

			if code != "TREE_ERROR" && code != "NOT_FOUND" && code != "NOT_A_FILE" {
				setExtractProgressInactive()
				return encodeResponse(false, nil, hintErr.Error(), code)
			}

			fmt.Fprintf(os.Stderr, "[DEBUG RcloneExtractFileWithProgress] parent tree hint fallback file=%q code=%s err=%v\n", fPath, code, hintErr)
		}
	}

	parsedID, err := client_adapter.ParseID(sID)
	if err != nil {
		setExtractProgressInactive()
		return encodeResponse(false, nil, fmt.Sprintf("invalid id: %v", err), "INVALID_ID")
	}
	sn, err := getOrLoadSnapshot(ctx, repo, sID, parsedID)
	if err != nil {
		setExtractProgressInactive()
		return encodeResponse(false, nil, fmt.Sprintf("load snapshot: %v", err), "LOAD_ERROR")
	}

	result, code, err := extractSingleFileToTemp(
		ctx,
		repo,
		sID,
		sn,
		fPath,
		"restic-extract-progress-*",
		true,
	)
	if err != nil {
		setExtractProgressInactive()
		return encodeResponse(false, nil, err.Error(), code)
	}

	debugElapsed(startedAt, "RcloneExtractFileWithProgress", "snapshot=%q file=%q blobs=%d parent_tree_hint=%v", sID, fPath, result.blobCount, usedParentTreeHint)
	setExtractProgressInactive()
	return encodeResponse(true, map[string]string{"local_path": result.path}, "", "")
}

//export RcloneGetExtractProgress
func RcloneGetExtractProgress() *C.char {
	extractProgressMu.Lock()
	state := struct {
		Active        bool   `json:"active"`
		FilesFinished uint64 `json:"files_finished"`
		FilesTotal    uint64 `json:"files_total"`
		BytesWritten  uint64 `json:"bytes_written"`
		BytesTotal    uint64 `json:"bytes_total"`
		CurrentPath   string `json:"current_path,omitempty"`
	}{
		Active:        extractProgressState.Active,
		FilesFinished: extractProgressState.FilesFinished,
		FilesTotal:    extractProgressState.FilesTotal,
		BytesWritten:  extractProgressState.BytesWritten,
		BytesTotal:    extractProgressState.BytesTotal,
		CurrentPath:   extractProgressState.CurrentPath,
	}
	extractProgressMu.Unlock()
	return encodeResponse(true, state, "", "")
}

//export RcloneExtractSelection
func RcloneExtractSelection(inputJSON *C.char) *C.char {
	var req struct {
		SnapshotID string   `json:"snapshot_id"`
		Paths      []string `json:"paths"`
		DestPath   string   `json:"dest_path"`
		Password   string   `json:"password"`
	}
	if err := json.Unmarshal([]byte(C.GoString(inputJSON)), &req); err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("json: %v", err), "INVALID_INPUT")
	}

	ctx := context.Background()

	repo, err := initRepo(ctx, req.Password)
	if err != nil {
		return encodeResticError(err, err.Error(), "REPO_ERROR")
	}

	parsedID, err := client_adapter.ParseID(req.SnapshotID)
	if err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("invalid id: %v", err), "INVALID_ID")
	}
	sn, err := getOrLoadSnapshot(ctx, repo, req.SnapshotID, parsedID)
	if err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("load snapshot: %v", err), "LOAD_ERROR")
	}

	selectedSet := make(map[string]bool, len(req.Paths))
	ancestorSet := make(map[string]bool)
	for _, p := range req.Paths {
		clean := strings.TrimPrefix(filepath.Clean(p), "/")
		selectedSet[clean] = true
		dir := filepath.Dir(clean)
		for dir != "." && dir != "" {
			ancestorSet[dir] = true
			dir = filepath.Dir(dir)
		}
	}

	resetExtractProgress()
	prog := client_adapter.NewRestoreProgress(&extractProgressPrinter{}, 250*time.Millisecond)

	res := client_adapter.NewRestorer(repo, sn, client_adapter.RestoreOptions{
		Progress: prog,
	})
	res.SelectFilter = func(item string, isDir bool) (bool, bool) {
		item = strings.TrimPrefix(item, "/")
		if selectedSet[item] {
			return true, isDir
		}
		if isDir && ancestorSet[item] {
			return false, true
		}
		return false, false
	}
	res.Error = func(_ string, err error) error { return err }

	destPath := req.DestPath
	if destPath == "" {
		destPath, err = os.MkdirTemp("", "restic-selection-*")
		if err != nil {
			return encodeResponse(false, nil, fmt.Sprintf("mktemp: %v", err), "IO_ERROR")
		}
	}

	fileCount, err := res.RestoreTo(ctx, destPath)
	if err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("restore: %v", err), "RESTORE_ERROR")
	}

	return encodeResponse(true, map[string]interface{}{
		"dest_path":  destPath,
		"file_count": fileCount,
	}, "", "")
}
