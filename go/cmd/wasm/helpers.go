//go:build js && wasm

package main

import (
	"context"
	"fmt"
	"sort"
	"strings"
	"sync"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/backend"
	"github.com/SyncterOrg/Syncter/go/internal/debuglog"
	"github.com/SyncterOrg/Syncter/go/internal/resticops"
	"github.com/restic/restic/pkg/client_adapter"
)

type repoStatsResult = resticops.RepositoryStats

func computeRepoStats(ctx context.Context, repo *client_adapter.Repository) (*repoStatsResult, error) {
	return resticops.Stats(ctx, repo)
}

func initRepo(ctx context.Context, pwd string) (*client_adapter.Repository, error) {
	return initRepoWithOptions(ctx, pwd, client_adapter.Options{})
}

func initRepoWithOptions(ctx context.Context, pwd string, opts client_adapter.Options) (*client_adapter.Repository, error) {
	startedAt := time.Now()
	repoStateMu.RLock()
	backendRef := currentRcloneBackend
	cachedRepoRef := cachedRepo
	cachedRepoPwdRef := cachedRepoPwd
	cachedRepoCompressionRef := cachedRepoCompression
	generation := repoGeneration
	repoStateMu.RUnlock()

	if backendRef == nil {
		return nil, fmt.Errorf("no backend connected")
	}

	compressionKey := opts.Compression.String()
	if cachedRepoRef != nil && cachedRepoPwdRef == pwd && cachedRepoCompressionRef == compressionKey {
		debugElapsed(startedAt, "wasm.initRepo", "cached=true compression=%q", compressionKey)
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

	debugElapsed(startedAt, "wasm.initRepo", "cached=false compression=%q shared=%v", compressionKey, shared)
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
	debugElapsed(startedAt, "wasm.initRepo.open", "hint=%v err=%v", keyHint != "", err)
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

func loadSnapshotSummaries(ctx context.Context, repo *client_adapter.Repository, snapshotIDs []string) ([]map[string]interface{}, error) {
	startedAt := time.Now()

	type indexedSummary struct {
		index int
		data  map[string]interface{}
	}

	var mu sync.Mutex
	collected := make([]indexedSummary, 0, len(snapshotIDs))
	var wg sync.WaitGroup
	// As many as the backend allows: on first load each snapshot is one
	// request to the remote.
	sem := make(chan struct{}, max(4, int(repo.Connections())))
	skipped := 0

	for i, snapshotID := range snapshotIDs {
		wg.Add(1)
		go func(index int, id string) {
			defer wg.Done()
			sem <- struct{}{}
			defer func() { <-sem }()

			parsedID, err := client_adapter.ParseID(id)
			if err != nil {
				mu.Lock()
				skipped++
				mu.Unlock()
				return
			}

			snapshot, err := client_adapter.LoadSnapshot(ctx, repo, parsedID)
			if err != nil {
				mu.Lock()
				skipped++
				mu.Unlock()
				return
			}

			mu.Lock()
			collected = append(collected, indexedSummary{index: index, data: snapshotSummaryData(id, snapshot)})
			mu.Unlock()
		}(i, snapshotID)
	}
	wg.Wait()

	sort.Slice(collected, func(i, j int) bool {
		return collected[i].index < collected[j].index
	})

	summaries := make([]map[string]interface{}, 0, len(collected))
	for _, collectedSummary := range collected {
		summaries = append(summaries, collectedSummary.data)
	}

	debugElapsed(startedAt, "wasm.loadSnapshotSummaries", "requested=%d returned=%d skipped=%d", len(snapshotIDs), len(summaries), skipped)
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

func getOrLoadSnapshot(ctx context.Context, repo *client_adapter.Repository, snapshotID string, parsedID client_adapter.ID) (*client_adapter.Snapshot, error) {
	generation := currentRepoGeneration()
	cacheKey := snapshotCacheEntryKey(generation, snapshotID)

	snapshotCacheMu.RLock()
	if snapshot, ok := snapshotCache[cacheKey]; ok {
		snapshotCacheMu.RUnlock()
		return snapshot, nil
	}
	snapshotCacheMu.RUnlock()

	value, err, _ := snapshotLoadGroup.Do(snapshotLoadSingleflightKey(generation, snapshotID), func() (interface{}, error) {
		snapshotCacheMu.RLock()
		if snapshot, ok := snapshotCache[cacheKey]; ok {
			snapshotCacheMu.RUnlock()
			return snapshot, nil
		}
		snapshotCacheMu.RUnlock()

		snapshot, err := client_adapter.LoadSnapshot(ctx, repo, parsedID)
		if err != nil {
			return nil, err
		}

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

func cachedLoadTree(ctx context.Context, repo *client_adapter.Repository, id client_adapter.ID) (*client_adapter.Tree, error) {
	generation := currentRepoGeneration()
	cacheKey := treeCacheEntryKey(generation, id)

	treeCacheMu.RLock()
	if tree, ok := treeCache[cacheKey]; ok {
		treeCacheMu.RUnlock()
		return tree, nil
	}
	treeCacheMu.RUnlock()

	value, err, _ := treeLoadGroup.Do(treeLoadSingleflightKey(generation, id), func() (interface{}, error) {
		treeCacheMu.RLock()
		if tree, ok := treeCache[cacheKey]; ok {
			treeCacheMu.RUnlock()
			return tree, nil
		}
		treeCacheMu.RUnlock()

		tree, err := client_adapter.LoadTree(ctx, repo, id)
		if err != nil {
			return nil, err
		}

		if currentRepoGeneration() == generation {
			treeCacheMu.Lock()
			treeCache[cacheKey] = tree
			treeCacheMu.Unlock()
		}
		return tree, nil
	})
	if err != nil {
		return nil, err
	}

	return value.(*client_adapter.Tree), nil
}

func loadTreeAtPath(ctx context.Context, repo *client_adapter.Repository, snapshotID string, treeID *client_adapter.ID, absPath string) (*client_adapter.Tree, error) {
	startedAt := time.Now()
	normalizedPath := normalizeBrowsePath(absPath)
	current, err := cachedLoadTree(ctx, repo, *treeID)
	if err != nil {
		return nil, err
	}

	if normalizedPath == "/" {
		debugElapsed(startedAt, "wasm.loadTreeAtPath", "snapshot=%s path=%q depth=%d", snapshotID, normalizedPath, 0)
		return current, nil
	}

	parts := splitPath(normalizedPath)
	for _, part := range parts {
		var next *client_adapter.ID
		for _, node := range current.Nodes {
			if node.Name == part && node.Type == "dir" && node.Subtree != nil {
				next = node.Subtree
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

	debugElapsed(startedAt, "wasm.loadTreeAtPath", "snapshot=%s path=%q depth=%d", snapshotID, normalizedPath, len(parts))
	return current, nil
}

type snapshotBrowserEntry = resticops.BrowserEntry
type snapshotBrowserDirectoryData = resticops.BrowserDirectory

func directoryDataForTree(treeID client_adapter.ID, tree *client_adapter.Tree) snapshotBrowserDirectoryData {
	return resticops.DirectoryForTree(treeID, tree)
}

func splitPath(p string) []string {
	var parts []string
	for _, segment := range splitOn(p, '/') {
		if segment != "" {
			parts = append(parts, segment)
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
