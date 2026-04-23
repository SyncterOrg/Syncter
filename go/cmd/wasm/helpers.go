//go:build js && wasm

package main

import (
	"context"
	"fmt"
	"sort"
	"strings"
	"sync"
	"time"

	"github.com/restic/restic/pkg/client_adapter"
)

type repoStatsResult struct {
	TotalSize              uint64
	TotalFileCount         uint64
	TotalBlobCount         uint64
	SnapshotsCount         int
	TotalUncompressedSize  uint64
	CompressionSpaceSaving float64
	CompressionRatio       float64
}

func computeRepoStats(ctx context.Context, repo *client_adapter.Repository) (*repoStatsResult, error) {
	repoStateMu.RLock()
	backendRef := currentRcloneBackend
	repoStateMu.RUnlock()

	if backendRef == nil {
		return nil, fmt.Errorf("no backend connected")
	}

	stats := &repoStatsResult{}
	if err := backendRef.List(ctx, client_adapter.PackFile, func(fi client_adapter.FileInfo) error {
		stats.TotalSize += uint64(fi.Size)
		stats.TotalBlobCount++
		return nil
	}); err != nil {
		return nil, fmt.Errorf("list pack files: %w", err)
	}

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

	type snapshotResult struct {
		sn  *client_adapter.Snapshot
		err error
	}
	results := make([]snapshotResult, len(snapshotIDs))
	var wg sync.WaitGroup
	sem := make(chan struct{}, 4)

	for i, id := range snapshotIDs {
		wg.Add(1)
		go func(index int, snapshotID client_adapter.ID) {
			defer wg.Done()
			sem <- struct{}{}
			defer func() { <-sem }()
			sn, err := client_adapter.LoadSnapshot(ctx, repo, snapshotID)
			results[index] = snapshotResult{sn: sn, err: err}
		}(i, id)
	}
	wg.Wait()

	var latestSnapshot *client_adapter.Snapshot
	for _, result := range results {
		if result.err != nil || result.sn == nil {
			continue
		}
		if result.sn.Summary != nil {
			stats.TotalUncompressedSize += result.sn.Summary.DataAdded
		}
		if latestSnapshot == nil || result.sn.Time.After(latestSnapshot.Time) {
			latestSnapshot = result.sn
		}
	}

	if latestSnapshot != nil && latestSnapshot.Summary != nil {
		stats.TotalFileCount = uint64(latestSnapshot.Summary.TotalFilesProcessed)
	}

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

		repo, err := client_adapter.NewRepository(backendRef, opts)
		if err != nil {
			return nil, fmt.Errorf("failed to create repo: %w", err)
		}

		fastKeyOpened := false
		if keyHint != "" {
			searchKeyStartedAt := time.Now()
			if err := repo.SearchKey(ctx, pwd, 1, keyHint); err == nil {
				debugElapsed(searchKeyStartedAt, "wasm.initRepo.SearchKey", "hint=true")
				fastKeyOpened = true
			}
		}

		if !fastKeyOpened {
			keyCount := 0
			if err := backendRef.List(ctx, client_adapter.KeyFile, func(_ client_adapter.FileInfo) error {
				keyCount++
				return nil
			}); err != nil {
				return nil, fmt.Errorf("failed to inspect repository keys: %w", err)
			}
			if keyCount == 0 {
				return nil, fmt.Errorf("%w: no key files found — run Setup → Create first", errRepositoryNotInitialized)
			}

			searchKeyStartedAt := time.Now()
			if err := repo.SearchKey(ctx, pwd, 10, ""); err != nil {
				return nil, fmt.Errorf("invalid password: %w", err)
			}
			debugElapsed(searchKeyStartedAt, "wasm.initRepo.SearchKey", "hint=false")
		}

		loadIndexStartedAt := time.Now()
		if err := repo.LoadIndex(ctx, nil); err != nil {
			return nil, fmt.Errorf("failed to load index: %w", err)
		}
		debugElapsed(loadIndexStartedAt, "wasm.initRepo.LoadIndex", "")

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

func loadSnapshotSummaries(ctx context.Context, repo *client_adapter.Repository, snapshotIDs []string) ([]map[string]interface{}, error) {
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

type snapshotBrowserEntry struct {
	Name         string `json:"name"`
	Type         string `json:"type"`
	Size         uint64 `json:"size"`
	Mtime        string `json:"mtime"`
	ParentTreeID string `json:"_parent_tree_id,omitempty"`
	SubtreeID    string `json:"_subtree_id,omitempty"`
}

type snapshotBrowserDirectoryData struct {
	TreeID  string                 `json:"tree_id"`
	Entries []snapshotBrowserEntry `json:"entries"`
}

func directoryDataForTree(treeID client_adapter.ID, tree *client_adapter.Tree) snapshotBrowserDirectoryData {
	data := snapshotBrowserDirectoryData{TreeID: treeID.String(), Entries: []snapshotBrowserEntry{}}
	if tree == nil || len(tree.Nodes) == 0 {
		return data
	}

	parentTreeID := treeID.String()
	entries := make([]snapshotBrowserEntry, 0, len(tree.Nodes))
	for _, node := range tree.Nodes {
		entryType := "file"
		if node.Type == "dir" {
			entryType = "dir"
		}

		entry := snapshotBrowserEntry{
			Name:         node.Name,
			Type:         entryType,
			Size:         node.Size,
			Mtime:        node.ModTime.Format(time.RFC3339),
			ParentTreeID: parentTreeID,
		}
		if node.Type == "dir" && node.Subtree != nil {
			entry.SubtreeID = node.Subtree.String()
		}
		entries = append(entries, entry)
	}
	data.Entries = entries
	return data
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
