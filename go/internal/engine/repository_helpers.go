//go:build !js

package engine

import (
	"context"
	"encoding/json"
	"fmt"
	"os"
	"sort"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/backend"
	"github.com/SyncterOrg/Syncter/go/internal/debuglog"
	"github.com/SyncterOrg/Syncter/go/internal/resticops"
	"github.com/restic/restic/pkg/client_adapter"
	"golang.org/x/sync/singleflight"
)

// extractedFileMu guards extractedFileCache.
var extractedFileMu sync.Mutex

// extractedFileCache maps "snapshotID:filePath" → local temp path.
// If the file still exists on disk, we return it immediately.
var extractedFileCache = map[string]string{}

type snapshotCacheKey struct {
	generation uint64
	snapshotID string
}

// snapshotCacheMu guards snapshotCache.
var snapshotCacheMu sync.RWMutex

// snapshotCache maps backend generation + snapshot ID → loaded *Snapshot.
var snapshotCache = map[snapshotCacheKey]*client_adapter.Snapshot{}

// snapshotLoadGroup deduplicates concurrent loads for the same snapshot.
var snapshotLoadGroup singleflight.Group

type treeCacheKey struct {
	generation uint64
	treeID     client_adapter.ID
}

// treeCacheMu guards treeCache.
var treeCacheMu sync.RWMutex

// treeCache maps backend generation + tree ID → loaded *Tree.
var treeCache = map[treeCacheKey]*client_adapter.Tree{}

// treeLoadGroup deduplicates concurrent loads for the same tree.
var treeLoadGroup singleflight.Group

// repoInitGroup deduplicates concurrent cold repo opens.
var repoInitGroup singleflight.Group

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
	CurrentPath   string `json:"current_path,omitempty"`
}{}

func resetExtractProgress() {
	extractProgressMu.Lock()
	extractProgressState.Active = false
	extractProgressState.FilesFinished = 0
	extractProgressState.FilesTotal = 0
	extractProgressState.BytesWritten = 0
	extractProgressState.BytesTotal = 0
	extractProgressState.CurrentPath = ""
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

func setExtractProgressCurrentPath(path string) {
	extractProgressMu.Lock()
	extractProgressState.CurrentPath = strings.TrimSpace(path)
	extractProgressMu.Unlock()
}

// restoreCompletedFiles counts files whose contents were fully written by the
// current restore, so a failed restore can report what it left on disk.
var restoreCompletedFiles atomic.Uint64

// extractProgressPrinter implements client_adapter.RestoreProgressPrinter
// and feeds progress to the global extractProgressState for polling.
type extractProgressPrinter struct{}

func (p *extractProgressPrinter) Update(state client_adapter.RestoreState, _ time.Duration) {
	updateExtractProgress(state.FilesFinished, state.FilesTotal, state.AllBytesWritten, state.AllBytesTotal)
}
func (p *extractProgressPrinter) Error(_ string, err error) error { return err }
func (p *extractProgressPrinter) CompleteItem(action client_adapter.RestoreItemAction, item string, _ uint64) {
	if string(action) == "file restored" || string(action) == "file updated" {
		restoreCompletedFiles.Add(1)
	}
	setExtractProgressCurrentPath(item)
}
func (p *extractProgressPrinter) Finish(state client_adapter.RestoreState, _ time.Duration) {
	updateExtractProgress(state.FilesFinished, state.FilesTotal, state.AllBytesWritten, state.AllBytesTotal)
	extractProgressMu.Lock()
	extractProgressState.Active = false
	extractProgressMu.Unlock()
}

// progress.Printer methods (embedded in RestoreProgressPrinter)
func (p *extractProgressPrinter) NewCounter(_ string) client_adapter.ProgressCounter {
	return client_adapter.NoopCounter
}
func (p *extractProgressPrinter) NewCounterTerminalOnly(_ string) client_adapter.ProgressCounter {
	return client_adapter.NoopCounter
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
	debuglog.Elapsed(start, label, format, args...)
}

func currentRepoGeneration() uint64 {
	repoStateMu.RLock()
	generation := repoGeneration
	repoStateMu.RUnlock()
	return generation
}

func repoInitSingleflightKey(generation uint64, pwd, compression string) string {
	return fmt.Sprintf("%d|%s|%s", generation, pwd, compression)
}

func snapshotCacheEntryKey(generation uint64, snapshotID string) snapshotCacheKey {
	return snapshotCacheKey{generation: generation, snapshotID: snapshotID}
}

func snapshotLoadSingleflightKey(generation uint64, snapshotID string) string {
	return fmt.Sprintf("%d|%s", generation, snapshotID)
}

func treeCacheEntryKey(generation uint64, treeID client_adapter.ID) treeCacheKey {
	return treeCacheKey{generation: generation, treeID: treeID}
}

func treeLoadSingleflightKey(generation uint64, treeID client_adapter.ID) string {
	return fmt.Sprintf("%d|%s", generation, treeID.String())
}

type repoStatsResult = resticops.RepositoryStats

func computeRepoStats(ctx context.Context, repo *client_adapter.Repository) (*repoStatsResult, error) {
	return resticops.Stats(ctx, repo)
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
	if t, other := otherTarget(ctx); other {
		return openTargetRepo(ctx, t, pwd, opts)
	}
	startedAt := time.Now()
	repoStateMu.RLock()
	backendRef := currentRcloneBackend
	cachedRepoRef := cachedRepo
	cachedRepoPwdRef := cachedRepoPwd
	cachedRepoCompressionRef := cachedRepoCompression
	generation := repoGeneration
	repoStateMu.RUnlock()

	debuglog.Printf("[DEBUG initRepo] called: pwd_len=%d, has_backend=%v, cached=%v", len(pwd), backendRef != nil, cachedRepoRef != nil)
	if backendRef == nil {
		debuglog.Printf("[DEBUG initRepo] ERROR: no backend connected")
		return nil, fmt.Errorf("no backend connected")
	}

	compressionKey := opts.Compression.String()
	if cachedRepoRef != nil && cachedRepoPwdRef == pwd && cachedRepoCompressionRef == compressionKey {
		debuglog.Printf("[DEBUG initRepo] returning cached repo")
		debugElapsed(startedAt, "initRepo", "cached=true compression=%q", compressionKey)
		return cachedRepoRef, nil
	}

	value, err, shared := repoInitGroup.Do(repoInitSingleflightKey(generation, pwd, compressionKey), func() (interface{}, error) {
		repoStateMu.RLock()
		backendRef := currentRcloneBackend
		cachedRepoRef := cachedRepo
		cachedRepoPwdRef := cachedRepoPwd
		cachedRepoCompressionRef := cachedRepoCompression
		keyHint := cachedKeyHint
		currentGeneration := repoGeneration
		repoStateMu.RUnlock()

		if currentGeneration != generation {
			return nil, fmt.Errorf("repository connection changed during initialization")
		}
		if backendRef == nil {
			return nil, fmt.Errorf("no backend connected")
		}
		if cachedRepoRef != nil && cachedRepoPwdRef == pwd && cachedRepoCompressionRef == compressionKey {
			return cachedRepoRef, nil
		}

		repo, err := openRepoOnBackend(ctx, backendRef, pwd, opts, keyHint)
		if err != nil {
			return nil, err
		}

		// Store the resolved key ID so subsequent opens can skip key listing.
		newKeyHint := client_adapter.RepositoryKeyID(repo).String()

		repoStateMu.Lock()
		if repoGeneration == generation && currentRcloneBackend == backendRef {
			cachedRepo = repo
			cachedRepoPwd = pwd
			cachedRepoCompression = compressionKey
			cachedKeyHint = newKeyHint
		}
		repoStateMu.Unlock()
		return repo, nil
	})
	if err != nil {
		return nil, err
	}

	debugElapsed(startedAt, "initRepo", "cached=false compression=%q shared=%v", compressionKey, shared)
	return value.(*client_adapter.Repository), nil
}

// openRepoOnBackend unlocks a repository on backendRef (trying keyHint first
// to skip the key-listing loop) and loads its index. It never reads or writes
// the shared repository cache.
func openRepoOnBackend(ctx context.Context, backendRef *backend.RcloneBackend, pwd string, opts client_adapter.Options, keyHint string) (*client_adapter.Repository, error) {
	startedAt := time.Now()
	repo, err := resticops.OpenRepository(ctx, backendRef, pwd, resticops.OpenOptions{
		Repository: opts,
		KeyHint:    keyHint,
		Logf:       debuglog.Printf,
	})
	debugElapsed(startedAt, "initRepo.open", "hint=%v err=%v", keyHint != "", err)
	return repo, err
}

// initDetachedRepoWithCompression opens a private repository instance that is
// never cached or shared. Use it before mutating Repository state that cannot
// be undone, such as SetRepositoryDryRun: on the cached instance that would
// turn every later backup on this connection into a silent no-op, and the dry
// run's pending blobs would leak into the shared in-memory index.
func initDetachedRepoWithCompression(ctx context.Context, pwd, compression string) (*client_adapter.Repository, error) {
	mode, err := client_adapter.ParseCompressionMode(compression)
	if err != nil {
		return nil, err
	}
	repoStateMu.RLock()
	backendRef := currentRcloneBackend
	keyHint := cachedKeyHint
	repoStateMu.RUnlock()
	if backendRef == nil {
		return nil, fmt.Errorf("no backend connected")
	}
	return openRepoOnBackend(ctx, backendRef, pwd, client_adapter.Options{Compression: mode}, keyHint)
}

func snapshotSummaryData(snapshotID string, sn *client_adapter.Snapshot) map[string]interface{} {
	excludes := sn.Excludes
	if excludes == nil {
		excludes = []string{}
	}
	data := map[string]interface{}{
		"id":       snapshotID,
		"time":     sn.Time.Format("2006-01-02T15:04:05Z07:00"),
		"paths":    sn.Paths,
		"hostname": sn.Hostname,
		"username": sn.Username,
		"tags":     sn.Tags,
		"excludes": excludes,
	}
	// Older snapshots carry no summary; omit the keys so the app hides the
	// file count and size instead of showing zero.
	if sn.Summary != nil {
		data["files"] = sn.Summary.TotalFilesProcessed
		data["size"] = sn.Summary.TotalBytesProcessed
	}
	return data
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
	// As many as the backend allows (restic's own snapshot loaders do the
	// same): on first load each snapshot is one request to the remote.
	sem := make(chan struct{}, max(4, int(repo.Connections())))
	skipped := 0

	for i, snapshotID := range snapshotIDs {
		wg.Add(1)
		go func(idx int, id string) {
			defer wg.Done()
			sem <- struct{}{}
			defer func() { <-sem }()

			parsedID, err := client_adapter.ParseID(id)
			if err != nil {
				debuglog.Printf("[DEBUG loadSnapshotSummaries] skip snapshot=%q parse_error=%v", id, err)
				mu.Lock()
				skipped++
				mu.Unlock()
				return
			}

			snapshot, err := client_adapter.LoadSnapshot(ctx, repo, parsedID)
			if err != nil {
				debuglog.Printf("[DEBUG loadSnapshotSummaries] skip snapshot=%q load_error=%v", id, err)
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
	generation := currentRepoGeneration()
	cacheKey := snapshotCacheEntryKey(generation, snapshotID)

	// Check cache first.
	snapshotCacheMu.RLock()
	if sn, ok := snapshotCache[cacheKey]; ok {
		snapshotCacheMu.RUnlock()
		debuglog.Printf("[DEBUG loadSnapshot] cache hit snapshot=%s", snapshotID)
		return sn, nil
	}
	snapshotCacheMu.RUnlock()

	value, err, _ := snapshotLoadGroup.Do(snapshotLoadSingleflightKey(generation, snapshotID), func() (interface{}, error) {
		snapshotCacheMu.RLock()
		if sn, ok := snapshotCache[cacheKey]; ok {
			snapshotCacheMu.RUnlock()
			debuglog.Printf("[DEBUG loadSnapshot] cache hit snapshot=%s", snapshotID)
			return sn, nil
		}
		snapshotCacheMu.RUnlock()

		startedAt := time.Now()
		snapshot, err := client_adapter.LoadSnapshot(ctx, repo, parsedID)
		if err != nil {
			return nil, err
		}
		debugElapsed(startedAt, "loadSnapshot", "snapshot=%s", snapshotID)

		if currentRepoGeneration() == generation {
			snapshotCacheMu.Lock()
			snapshotCache[cacheKey] = snapshot
			snapshotCacheMu.Unlock()
		}
		return snapshot, nil
	})
	if err != nil {
		return nil, err
	}

	return value.(*client_adapter.Snapshot), nil
}

// indexReloadMu serialises index reloads of kept-open repositories.
var indexReloadMu sync.Mutex

// withIndexReload runs fn. A kept-open repository has the index it read when
// it opened, so a backup made since then can leave a tree or blob missing from
// it. Such a miss reloads the index once and runs fn again; it never loops.
func withIndexReload(ctx context.Context, repo *client_adapter.Repository, fn func() error) error {
	err := fn()
	if err == nil || !strings.Contains(err.Error(), "not found in repository") {
		return err
	}
	indexReloadMu.Lock()
	loadErr := repo.LoadIndex(ctx, nil)
	indexReloadMu.Unlock()
	if loadErr != nil {
		return err
	}
	return fn()
}

// cachedLoadTree loads a tree by ID, returning a cached copy if available.
func cachedLoadTree(ctx context.Context, repo *client_adapter.Repository, id client_adapter.ID) (*client_adapter.Tree, error) {
	generation := currentRepoGeneration()
	cacheKey := treeCacheEntryKey(generation, id)

	treeCacheMu.RLock()
	if t, ok := treeCache[cacheKey]; ok {
		treeCacheMu.RUnlock()
		return t, nil
	}
	treeCacheMu.RUnlock()

	value, err, _ := treeLoadGroup.Do(treeLoadSingleflightKey(generation, id), func() (interface{}, error) {
		treeCacheMu.RLock()
		if t, ok := treeCache[cacheKey]; ok {
			treeCacheMu.RUnlock()
			return t, nil
		}
		treeCacheMu.RUnlock()

		if t, ok := diskTree(id); ok {
			return t, nil
		}
		var t *client_adapter.Tree
		treeRepositoryReads.Add(1)
		err := withIndexReload(ctx, repo, func() (err error) {
			t, err = client_adapter.LoadTree(ctx, repo, id)
			return err
		})
		if err != nil {
			return nil, err
		}
		keepDiskTree(id, t)

		if currentRepoGeneration() == generation {
			treeCacheMu.Lock()
			treeCache[cacheKey] = t
			treeCacheMu.Unlock()
		}
		return t, nil
	})
	if err != nil {
		return nil, err
	}

	return value.(*client_adapter.Tree), nil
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

type snapshotBrowserEntry = resticops.BrowserEntry
type snapshotBrowserDirectoryData = resticops.BrowserDirectory

func directoryDataForTree(treeID client_adapter.ID, tree *client_adapter.Tree) snapshotBrowserDirectoryData {
	return resticops.DirectoryForTree(treeID, tree)
}

// walkSnapshotTree loads the entire snapshot tree rooted at treeID in
// parallel and stores path → listing in result. Only node metadata is read.
func walkSnapshotTree(
	ctx context.Context,
	repo *client_adapter.Repository,
	treeID client_adapter.ID,
	currentPath string,
	result map[string]snapshotBrowserDirectoryData,
) {
	walked, err := resticops.WalkSnapshotTree(ctx, repo, treeID, currentPath)
	for path, directory := range walked {
		result[path] = directory
	}
	if err != nil {
		debuglog.Printf("[DEBUG walkSnapshotTree] StreamTrees error: %v", err)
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
	return resticops.IsRemoteAuthExpired(err)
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
	return resticops.ErrorMetadata(err, preferredCode)
}

func encodeResticError(err error, errMsg, code string) string {
	resolvedCode, exitCode := resticErrorMetadata(err, code)
	return encodeResponseWithExitCode(false, nil, errMsg, resolvedCode, exitCode)
}

func encodeResponse(success bool, data interface{}, errMsg, code string) string {
	exitCode := client_adapter.ResticExitFailure
	if success {
		exitCode = client_adapter.ResticExitSuccess
	}
	return encodeResponseWithExitCode(success, data, errMsg, code, exitCode)
}

func encodeResponseWithExitCode(success bool, data interface{}, errMsg, code string, exitCode int) string {
	if !success && hostKeyChanged(errMsg) {
		errMsg, code = hostKeyChangedMessage, "HOST_KEY_CHANGED"
	}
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

	// Callers retry these on their own instead of reporting a failure.
	if !success && resticops.Retryable(code, errMsg) {
		resp["retryable"] = true
	}

	jsonBytes, _ := json.Marshal(resp)
	return string(jsonBytes)
}
