package main

import "C"

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"sort"
	"strings"
	"sync"
	"time"

	"github.com/restic/restic/pkg/client_adapter"
)

// extractedFileMu guards extractedFileCache.
var extractedFileMu sync.Mutex

// extractedFileCache maps "snapshotID:filePath" → local temp path.
// If the file still exists on disk, we return it immediately.
var extractedFileCache = map[string]string{}

// snapshotCacheMu guards snapshotCache.
var snapshotCacheMu sync.RWMutex

// snapshotCache maps snapshotID → loaded *Snapshot to avoid repeated network fetches.
var snapshotCache = map[string]*client_adapter.Snapshot{}

// treeCacheMu guards treeCache.
var treeCacheMu sync.RWMutex

// treeCache maps tree ID hex → loaded *Tree to avoid repeated network fetches.
var treeCache = map[client_adapter.ID]*client_adapter.Tree{}

// ============================================================================
// EXTRACT PROGRESS STATE
// ============================================================================

// extractProgressMu guards extractProgressState.
var extractProgressMu sync.Mutex

// extractProgressState holds the current extract/restore progress for polling.
var extractProgressState = struct {
	Active        bool   `json:"active"`
	FilesFinished uint64 `json:"files_finished"`
	FilesTotal    uint64 `json:"files_total"`
	BytesWritten  uint64 `json:"bytes_written"`
	BytesTotal    uint64 `json:"bytes_total"`
}{}

func resetExtractProgress() {
	extractProgressMu.Lock()
	extractProgressState.Active = false
	extractProgressState.FilesFinished = 0
	extractProgressState.FilesTotal = 0
	extractProgressState.BytesWritten = 0
	extractProgressState.BytesTotal = 0
	extractProgressMu.Unlock()
}

func updateExtractProgress(filesFinished, filesTotal, bytesWritten, bytesTotal uint64) {
	extractProgressMu.Lock()
	extractProgressState.Active = true
	extractProgressState.FilesFinished = filesFinished
	extractProgressState.FilesTotal = filesTotal
	extractProgressState.BytesWritten = bytesWritten
	extractProgressState.BytesTotal = bytesTotal
	extractProgressMu.Unlock()
}

// extractProgressPrinter implements client_adapter.RestoreProgressPrinter
// and feeds progress to the global extractProgressState for polling.
type extractProgressPrinter struct{}

func (p *extractProgressPrinter) Update(state client_adapter.RestoreState, _ time.Duration) {
	updateExtractProgress(state.FilesFinished, state.FilesTotal, state.AllBytesWritten, state.AllBytesTotal)
}
func (p *extractProgressPrinter) Error(_ string, err error) error { return err }
func (p *extractProgressPrinter) CompleteItem(_ client_adapter.RestoreItemAction, _ string, _ uint64) {
}
func (p *extractProgressPrinter) Finish(state client_adapter.RestoreState, _ time.Duration) {
	updateExtractProgress(state.FilesFinished, state.FilesTotal, state.AllBytesWritten, state.AllBytesTotal)
	extractProgressMu.Lock()
	extractProgressState.Active = false
	extractProgressMu.Unlock()
}

// progress.Printer methods (embedded in RestoreProgressPrinter)
func (p *extractProgressPrinter) NewCounter(_ string) *client_adapter.ProgressCounter { return nil }
func (p *extractProgressPrinter) NewCounterTerminalOnly(_ string) *client_adapter.ProgressCounter {
	return nil
}
func (p *extractProgressPrinter) E(_ string, _ ...interface{})  {}
func (p *extractProgressPrinter) S(_ string, _ ...interface{})  {}
func (p *extractProgressPrinter) PT(_ string, _ ...interface{}) {}
func (p *extractProgressPrinter) P(_ string, _ ...interface{})  {}
func (p *extractProgressPrinter) V(_ string, _ ...interface{})  {}
func (p *extractProgressPrinter) VV(_ string, _ ...interface{}) {}

// lookupExtractedFile returns a cached local path if the file was previously
// extracted and still exists on disk.
func lookupExtractedFile(snapshotID, filePath string) (string, bool) {
	key := snapshotID + ":" + filePath
	extractedFileMu.Lock()
	p, ok := extractedFileCache[key]
	extractedFileMu.Unlock()
	if !ok {
		return "", false
	}
	if _, err := os.Stat(p); err != nil {
		// File was cleaned up — remove stale entry.
		extractedFileMu.Lock()
		delete(extractedFileCache, key)
		extractedFileMu.Unlock()
		return "", false
	}
	return p, true
}

// storeExtractedFile records a successfully extracted file path.
func storeExtractedFile(snapshotID, filePath, localPath string) {
	key := snapshotID + ":" + filePath
	extractedFileMu.Lock()
	extractedFileCache[key] = localPath
	extractedFileMu.Unlock()
}

func debugElapsed(start time.Time, label string, format string, args ...interface{}) {
	detail := ""
	if format != "" {
		detail = fmt.Sprintf(" "+format, args...)
	}
	fmt.Fprintf(
		os.Stderr,
		"[DEBUG %s] elapsed=%dms%s\n",
		label,
		time.Since(start).Milliseconds(),
		detail,
	)
}

// repoStatsResult holds computed repository statistics.
type repoStatsResult struct {
	// TotalSize: sum of all pack file sizes on disk (deduplicated storage used).
	TotalSize uint64
	// TotalFileCount: number of files in the latest snapshot.
	TotalFileCount uint64
	// TotalBlobCount: number of pack files in the repository.
	TotalBlobCount uint64
	// SnapshotsCount: total number of snapshots.
	SnapshotsCount int
	// TotalUncompressedSize: cumulative DataAdded across all snapshots (approximate pre-dedup total).
	TotalUncompressedSize uint64
	// CompressionSpaceSaving: percentage saved by compression (0 if not applicable).
	CompressionSpaceSaving float64
	// CompressionRatio: ratio of uncompressed to compressed (0 if not applicable).
	CompressionRatio float64
}

// computeRepoStats calculates repository statistics efficiently:
//   - pack file list for storage size (fast — no decryption)
//   - snapshot list for count (fast)
//   - latest snapshot Summary for file count (one snapshot load)
func computeRepoStats(ctx context.Context, repo *client_adapter.Repository) (*repoStatsResult, error) {
	repoStateMu.RLock()
	backendRef := currentRcloneBackend
	repoStateMu.RUnlock()

	if backendRef == nil {
		return nil, fmt.Errorf("no backend connected")
	}

	stats := &repoStatsResult{}

	// 1. Sum pack file sizes → deduplicated storage actually used on disk.
	if err := backendRef.List(ctx, client_adapter.PackFile, func(fi client_adapter.FileInfo) error {
		stats.TotalSize += uint64(fi.Size)
		stats.TotalBlobCount++
		return nil
	}); err != nil {
		return nil, fmt.Errorf("list pack files: %w", err)
	}

	// 2. Collect all snapshot IDs.
	snapshotIDs := make([]client_adapter.ID, 0, 32)
	if err := backendRef.List(ctx, client_adapter.SnapshotFile, func(fi client_adapter.FileInfo) error {
		id, err := client_adapter.ParseID(fi.Name)
		if err == nil {
			snapshotIDs = append(snapshotIDs, id)
		}
		return nil
	}); err != nil {
		return nil, fmt.Errorf("list snapshots: %w", err)
	}
	stats.SnapshotsCount = len(snapshotIDs)

	// 3. Load snapshots in parallel to find the latest and sum DataAdded.
	type snResult struct {
		sn  *client_adapter.Snapshot
		err error
	}
	snResults := make([]snResult, len(snapshotIDs))
	var wg sync.WaitGroup
	sem := make(chan struct{}, 4)

	for i, id := range snapshotIDs {
		wg.Add(1)
		go func(idx int, snID client_adapter.ID) {
			defer wg.Done()
			sem <- struct{}{}
			defer func() { <-sem }()
			sn, err := client_adapter.LoadSnapshot(ctx, repo, snID)
			snResults[idx] = snResult{sn: sn, err: err}
		}(i, id)
	}
	wg.Wait()

	var latestSn *client_adapter.Snapshot
	for _, r := range snResults {
		if r.err != nil || r.sn == nil {
			continue
		}
		if r.sn.Summary != nil {
			stats.TotalUncompressedSize += r.sn.Summary.DataAdded
		}
		if latestSn == nil || r.sn.Time.After(latestSn.Time) {
			latestSn = r.sn
		}
	}

	// 4. Use latest snapshot Summary for file count.
	if latestSn != nil && latestSn.Summary != nil {
		stats.TotalFileCount = uint64(latestSn.Summary.TotalFilesProcessed)
	}

	// 5. Derive compression metrics if we have enough data.
	if stats.TotalUncompressedSize > 0 && stats.TotalSize > 0 {
		stats.CompressionRatio = float64(stats.TotalUncompressedSize) / float64(stats.TotalSize)
		if stats.TotalUncompressedSize > stats.TotalSize {
			stats.CompressionSpaceSaving = (1 - float64(stats.TotalSize)/float64(stats.TotalUncompressedSize)) * 100
		}
	}

	return stats, nil
}

func initRepo(ctx context.Context, pwd string) (*client_adapter.Repository, error) {
	return initRepoWithOptions(ctx, pwd, client_adapter.Options{})
}

func initRepoWithCompression(ctx context.Context, pwd, compression string) (*client_adapter.Repository, error) {
	mode, err := client_adapter.ParseCompressionMode(compression)
	if err != nil {
		return nil, err
	}

	return initRepoWithOptions(ctx, pwd, client_adapter.Options{Compression: mode})
}

func initRepoWithOptions(ctx context.Context, pwd string, opts client_adapter.Options) (*client_adapter.Repository, error) {
	startedAt := time.Now()
	repoStateMu.RLock()
	backendRef := currentRcloneBackend
	cachedRepoRef := cachedRepo
	cachedRepoPwdRef := cachedRepoPwd
	cachedRepoCompressionRef := cachedRepoCompression
	repoStateMu.RUnlock()

	fmt.Fprintf(os.Stderr, "[DEBUG initRepo] called: pwd_len=%d, has_backend=%v, cached=%v\n", len(pwd), backendRef != nil, cachedRepoRef != nil)
	if backendRef == nil {
		fmt.Fprintf(os.Stderr, "[DEBUG initRepo] ERROR: no backend connected\n")
		return nil, fmt.Errorf("no backend connected")
	}

	compressionKey := opts.Compression.String()
	if cachedRepoRef != nil && cachedRepoPwdRef == pwd && cachedRepoCompressionRef == compressionKey {
		fmt.Fprintf(os.Stderr, "[DEBUG initRepo] returning cached repo\n")
		debugElapsed(startedAt, "initRepo", "cached=true compression=%q", compressionKey)
		return cachedRepoRef, nil
	}

	// Read cached key hint for fast re-open.
	keyHint := ""
	repoStateMu.RLock()
	keyHint = cachedKeyHint
	repoStateMu.RUnlock()

	fmt.Fprintf(os.Stderr, "[DEBUG initRepo] backend remote=%q basePath=%q\n",
		backendRef.Remote(), backendRef.BasePath())

	repo, err := client_adapter.NewRepository(backendRef, opts)
	if err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG initRepo] NewRepository ERROR: %v\n", err)
		return nil, fmt.Errorf("failed to create repo: %w", err)
	}
	fmt.Fprintf(os.Stderr, "[DEBUG initRepo] NewRepository: OK\n")
	debugElapsed(startedAt, "initRepo.NewRepository", "compression=%q", compressionKey)

	// If we have a key hint from a previous successful open, skip the
	// expensive key-listing step and go straight to SearchKey with the hint.
	if keyHint != "" {
		fmt.Fprintf(os.Stderr, "[DEBUG initRepo] trying fast path with keyHint=%q\n", keyHint[:8])
		searchKeyStartedAt := time.Now()
		if err := repo.SearchKey(ctx, pwd, 1, keyHint); err == nil {
			fmt.Fprintf(os.Stderr, "[DEBUG initRepo] SearchKey (hint) OK\n")
			debugElapsed(searchKeyStartedAt, "initRepo.SearchKey", "hint=true")
			goto indexLoad
		}
		fmt.Fprintf(os.Stderr, "[DEBUG initRepo] SearchKey (hint) failed, falling back\n")
	}

	{
		keyListStartedAt := time.Now()
		keyCount := 0
		if err := backendRef.List(ctx, client_adapter.KeyFile, func(_ client_adapter.FileInfo) error {
			keyCount++
			return nil
		}); err != nil {
			fmt.Fprintf(os.Stderr, "[DEBUG initRepo] key file list ERROR: %v\n", err)
			return nil, fmt.Errorf("failed to inspect repository keys: %w", err)
		}
		fmt.Fprintf(os.Stderr, "[DEBUG initRepo] key file count=%d\n", keyCount)
		debugElapsed(keyListStartedAt, "initRepo.ListKeys", "count=%d", keyCount)
		if keyCount == 0 {
			return nil, fmt.Errorf("%w: no key files found — run Setup → Create first", errRepositoryNotInitialized)
		}

		searchKeyStartedAt := time.Now()
		if err := repo.SearchKey(ctx, pwd, 10, ""); err != nil {
			fmt.Fprintf(os.Stderr, "[DEBUG initRepo] SearchKey ERROR: %v\n", err)
			return nil, fmt.Errorf("invalid password: %w", err)
		}
		fmt.Fprintf(os.Stderr, "[DEBUG initRepo] SearchKey: OK (password accepted)\n")
		debugElapsed(searchKeyStartedAt, "initRepo.SearchKey", "hint=false")
	}

indexLoad:

	loadIndexStartedAt := time.Now()
	if err := repo.LoadIndex(ctx, nil); err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG initRepo] LoadIndex ERROR: %v\n", err)
		return nil, fmt.Errorf("failed to load index: %w", err)
	}
	fmt.Fprintf(os.Stderr, "[DEBUG initRepo] LoadIndex: OK\n")
	debugElapsed(loadIndexStartedAt, "initRepo.LoadIndex", "")

	// Store the resolved key ID so subsequent opens can skip key listing.
	newKeyHint := client_adapter.RepositoryKeyID(repo).String()

	repoStateMu.Lock()
	cachedRepo = repo
	cachedRepoPwd = pwd
	cachedRepoCompression = compressionKey
	cachedKeyHint = newKeyHint
	repoStateMu.Unlock()
	debugElapsed(startedAt, "initRepo", "cached=false compression=%q keyHint=%q", compressionKey, newKeyHint[:8])
	return repo, nil
}

func snapshotSummaryData(snapshotID string, sn *client_adapter.Snapshot) map[string]interface{} {
	return map[string]interface{}{
		"id":       snapshotID,
		"time":     sn.Time.Format("2006-01-02T15:04:05Z07:00"),
		"paths":    sn.Paths,
		"hostname": sn.Hostname,
		"username": sn.Username,
		"tags":     sn.Tags,
	}
}

func loadSnapshotSummaries(
	ctx context.Context,
	repo *client_adapter.Repository,
	snapshotIDs []string,
) ([]map[string]interface{}, error) {
	startedAt := time.Now()

	type indexedSummary struct {
		index int
		data  map[string]interface{}
	}

	var mu sync.Mutex
	collected := make([]indexedSummary, 0, len(snapshotIDs))
	var wg sync.WaitGroup
	sem := make(chan struct{}, 4)
	skipped := 0

	for i, snapshotID := range snapshotIDs {
		wg.Add(1)
		go func(idx int, id string) {
			defer wg.Done()
			sem <- struct{}{}
			defer func() { <-sem }()

			parsedID, err := client_adapter.ParseID(id)
			if err != nil {
				fmt.Fprintf(os.Stderr, "[DEBUG loadSnapshotSummaries] skip snapshot=%q parse_error=%v\n", id, err)
				mu.Lock()
				skipped++
				mu.Unlock()
				return
			}

			snapshot, err := client_adapter.LoadSnapshot(ctx, repo, parsedID)
			if err != nil {
				fmt.Fprintf(os.Stderr, "[DEBUG loadSnapshotSummaries] skip snapshot=%q load_error=%v\n", id, err)
				mu.Lock()
				skipped++
				mu.Unlock()
				return
			}

			mu.Lock()
			collected = append(collected, indexedSummary{index: idx, data: snapshotSummaryData(id, snapshot)})
			mu.Unlock()
		}(i, snapshotID)
	}
	wg.Wait()

	sort.Slice(collected, func(i, j int) bool {
		return collected[i].index < collected[j].index
	})

	summaries := make([]map[string]interface{}, 0, len(collected))
	for _, c := range collected {
		summaries = append(summaries, c.data)
	}

	debugElapsed(
		startedAt,
		"loadSnapshotSummaries",
		"requested=%d returned=%d skipped=%d",
		len(snapshotIDs),
		len(summaries),
		skipped,
	)
	return summaries, nil
}

func normalizeBrowsePath(absPath string) string {
	trimmed := strings.TrimSpace(absPath)
	if trimmed == "" || trimmed == "/" {
		return "/"
	}

	parts := splitPath(trimmed)
	if len(parts) == 0 {
		return "/"
	}

	return "/" + strings.Join(parts, "/")
}

func getOrLoadSnapshot(
	ctx context.Context,
	repo *client_adapter.Repository,
	snapshotID string,
	parsedID client_adapter.ID,
) (*client_adapter.Snapshot, error) {
	// Check cache first.
	snapshotCacheMu.RLock()
	if sn, ok := snapshotCache[snapshotID]; ok {
		snapshotCacheMu.RUnlock()
		fmt.Fprintf(os.Stderr, "[DEBUG loadSnapshot] cache hit snapshot=%s\n", snapshotID)
		return sn, nil
	}
	snapshotCacheMu.RUnlock()

	startedAt := time.Now()
	snapshot, err := client_adapter.LoadSnapshot(ctx, repo, parsedID)
	if err != nil {
		return nil, err
	}
	debugElapsed(startedAt, "loadSnapshot", "snapshot=%s", snapshotID)

	snapshotCacheMu.Lock()
	snapshotCache[snapshotID] = snapshot
	snapshotCacheMu.Unlock()
	return snapshot, nil
}

// cachedLoadTree loads a tree by ID, returning a cached copy if available.
func cachedLoadTree(ctx context.Context, repo *client_adapter.Repository, id client_adapter.ID) (*client_adapter.Tree, error) {
	treeCacheMu.RLock()
	if t, ok := treeCache[id]; ok {
		treeCacheMu.RUnlock()
		return t, nil
	}
	treeCacheMu.RUnlock()

	t, err := client_adapter.LoadTree(ctx, repo, id)
	if err != nil {
		return nil, err
	}

	treeCacheMu.Lock()
	treeCache[id] = t
	treeCacheMu.Unlock()
	return t, nil
}

func loadTreeAtPath(
	ctx context.Context,
	repo *client_adapter.Repository,
	snapshotID string,
	treeID *client_adapter.ID,
	absPath string,
) (*client_adapter.Tree, error) {
	startedAt := time.Now()
	normalizedPath := normalizeBrowsePath(absPath)
	current, err := cachedLoadTree(ctx, repo, *treeID)
	if err != nil {
		return nil, err
	}

	if normalizedPath == "/" {
		debugElapsed(startedAt, "loadTreeAtPath", "snapshot=%s path=%q depth=%d", snapshotID, normalizedPath, 0)
		return current, nil
	}

	parts := splitPath(normalizedPath)

	for _, part := range parts {
		var next *client_adapter.ID
		for _, n := range current.Nodes {
			if n.Name == part && n.Type == "dir" && n.Subtree != nil {
				next = n.Subtree
				break
			}
		}
		if next == nil {
			return nil, fmt.Errorf("directory %q not found", part)
		}

		current, err = cachedLoadTree(ctx, repo, *next)
		if err != nil {
			return nil, err
		}
	}

	debugElapsed(startedAt, "loadTreeAtPath", "snapshot=%s path=%q depth=%d", snapshotID, normalizedPath, len(parts))
	return current, nil
}

type snapshotBrowserEntry struct {
	Name  string `json:"name"`
	Type  string `json:"type"`
	Size  uint64 `json:"size"`
	Mtime string `json:"mtime"`
}

func entriesForTree(tree *client_adapter.Tree) []snapshotBrowserEntry {
	if tree == nil || len(tree.Nodes) == 0 {
		return []snapshotBrowserEntry{}
	}

	entries := make([]snapshotBrowserEntry, 0, len(tree.Nodes))
	for _, n := range tree.Nodes {
		entryType := "file"
		if n.Type == "dir" {
			entryType = "dir"
		}
		entries = append(entries, snapshotBrowserEntry{
			Name:  n.Name,
			Type:  entryType,
			Size:  n.Size,
			Mtime: n.ModTime.Format(time.RFC3339),
		})
	}
	return entries
}

// walkSnapshotTree loads the entire snapshot tree rooted at treeID in
// parallel using StreamTrees and populates result with path → entries.
// Only node metadata is read — file content blobs are never loaded.
func walkSnapshotTree(
	ctx context.Context,
	repo *client_adapter.Repository,
	treeID client_adapter.ID,
	currentPath string,
	result map[string][]snapshotBrowserEntry,
) {
	// pathMap tracks treeID → directory path so the process callback
	// (called from worker goroutines) can determine each tree's path.
	var pathMu sync.Mutex
	pathMap := map[client_adapter.ID]string{treeID: currentPath}

	// resultMu guards the shared result map.
	var resultMu sync.Mutex

	// seen tracks already-processed trees (dedup identical subtrees).
	seen := client_adapter.NewIDSet()

	err := client_adapter.StreamTrees(
		ctx,
		repo,
		[]client_adapter.ID{treeID},
		nil, // no progress counter
		func(id client_adapter.ID) bool {
			// skip runs single-threaded; dedup here.
			if seen.Has(id) {
				return true
			}
			seen.Insert(id)
			return false
		},
		func(id client_adapter.ID, loadErr error, nodes client_adapter.TreeNodeIterator) error {
			if loadErr != nil {
				fmt.Fprintf(os.Stderr, "[DEBUG walkSnapshotTree] skip tree=%s err=%v\n", id.Str(), loadErr)
				// consume the iterator
				if nodes != nil {
					for range nodes {
					}
				}
				return nil
			}

			pathMu.Lock()
			thisPath := pathMap[id]
			pathMu.Unlock()

			entries := make([]snapshotBrowserEntry, 0, 64)

			for item := range nodes {
				if item.Error != nil {
					return item.Error
				}
				n := item.Node
				if n == nil {
					continue
				}

				entryType := "file"
				if n.Type == "dir" {
					entryType = "dir"
				}
				entries = append(entries, snapshotBrowserEntry{
					Name:  n.Name,
					Type:  entryType,
					Size:  n.Size,
					Mtime: n.ModTime.Format(time.RFC3339),
				})

				// Register child directory paths so the workers can
				// look them up when StreamTrees processes them.
				if n.Type == "dir" && n.Subtree != nil {
					var childPath string
					if thisPath == "/" {
						childPath = "/" + n.Name
					} else {
						childPath = thisPath + "/" + n.Name
					}
					pathMu.Lock()
					pathMap[*n.Subtree] = childPath
					pathMu.Unlock()
				}
			}

			// Sort: directories first, then by name (case-insensitive).
			sort.SliceStable(entries, func(i, j int) bool {
				if entries[i].Type != entries[j].Type {
					return entries[i].Type == "dir"
				}
				return strings.ToLower(entries[i].Name) < strings.ToLower(entries[j].Name)
			})

			resultMu.Lock()
			result[thisPath] = entries
			resultMu.Unlock()
			return nil
		},
	)

	if err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG walkSnapshotTree] StreamTrees error: %v\n", err)
	}
}

func splitPath(p string) []string {
	var parts []string
	for _, seg := range splitOn(p, '/') {
		if seg != "" {
			parts = append(parts, seg)
		}
	}
	return parts
}

func splitOn(s string, sep byte) []string {
	var out []string
	start := 0
	for i := 0; i < len(s); i++ {
		if s[i] == sep {
			out = append(out, s[start:i])
			start = i + 1
		}
	}
	out = append(out, s[start:])
	return out
}

func lastSlash(s string) int {
	for i := len(s) - 1; i >= 0; i-- {
		if s[i] == '/' {
			return i
		}
	}
	return -1
}

func max(a, b int) int {
	if a > b {
		return a
	}
	return b
}

func isRemoteAuthExpiredError(err error) bool {
	if err == nil {
		return false
	}

	msg := strings.ToLower(err.Error())
	return strings.Contains(msg, "invalid_grant") ||
		strings.Contains(msg, "token expired") ||
		strings.Contains(msg, "couldn't fetch token") ||
		strings.Contains(msg, "could not fetch token") ||
		strings.Contains(msg, "config reconnect")
}

func remoteAuthExpiredMessage(remoteName string) string {
	remoteName = strings.TrimSpace(remoteName)
	if remoteName == "" || remoteName == "local" {
		return "cloud authentication expired; reconnect the cloud account and try again"
	}
	return fmt.Sprintf(
		"cloud authentication expired for remote %q; reconnect the cloud account and try again",
		remoteName,
	)
}

func resticErrorMetadata(err error, preferredCode string) (string, int) {
	switch {
	case err == nil:
		return preferredCode, client_adapter.ResticExitSuccess
	case isRemoteAuthExpiredError(err):
		return "REMOTE_AUTH_EXPIRED", client_adapter.ResticExitFailure
	case errors.Is(err, errRepositoryNotInitialized):
		if preferredCode == "" {
			preferredCode = "NOT_INITIALIZED"
		}
		return preferredCode, client_adapter.ResticExitRepositoryDoesNotExist
	case client_adapter.IsNoRepository(err):
		if preferredCode == "" {
			preferredCode = "REPOSITORY_DOES_NOT_EXIST"
		}
		return preferredCode, client_adapter.ResticExitRepositoryDoesNotExist
	case client_adapter.IsAlreadyLocked(err):
		if preferredCode == "" {
			preferredCode = "REPOSITORY_LOCKED"
		}
		return preferredCode, client_adapter.ResticExitRepositoryLocked
	case client_adapter.IsNoKeyFound(err):
		if preferredCode == "" || preferredCode == "AUTH_ERROR" || preferredCode == "REPO_ERROR" {
			preferredCode = "WRONG_PASSWORD"
		}
		return preferredCode, client_adapter.ResticExitWrongPassword
	case client_adapter.IsCanceled(err):
		if preferredCode == "" {
			preferredCode = "INTERRUPTED"
		}
		return preferredCode, client_adapter.ResticExitInterrupted
	default:
		if preferredCode == "" {
			preferredCode = "COMMAND_FAILED"
		}
		return preferredCode, client_adapter.ResticExitFailure
	}
}

func encodeResticError(err error, errMsg, code string) *C.char {
	resolvedCode, exitCode := resticErrorMetadata(err, code)
	return encodeResponseWithExitCode(false, nil, errMsg, resolvedCode, exitCode)
}

func encodeResponse(success bool, data interface{}, errMsg, code string) *C.char {
	exitCode := client_adapter.ResticExitFailure
	if success {
		exitCode = client_adapter.ResticExitSuccess
	}
	return encodeResponseWithExitCode(success, data, errMsg, code, exitCode)
}

func encodeResponseWithExitCode(success bool, data interface{}, errMsg, code string, exitCode int) *C.char {
	resp := map[string]interface{}{
		"success":   success,
		"exit_code": exitCode,
	}

	if data != nil {
		resp["data"] = data
	}

	if errMsg != "" {
		resp["error"] = errMsg
	}

	if code != "" {
		resp["code"] = code
	}

	jsonBytes, _ := json.Marshal(resp)
	return C.CString(string(jsonBytes))
}
