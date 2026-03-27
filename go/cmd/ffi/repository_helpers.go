package main

import "C"

import (
	"container/list"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"sort"
	"strings"
	"sync"

	"github.com/restic/restic/pkg/client_adapter"
)

// Snapshot browse cache tuning. Keep these in one place so cache behavior is
// easy to adjust without touching the LRU implementation.
const (
	browseSnapshotCacheCapacity = 4
	browseTreeCacheCapacity     = 256
)

type browseCacheConfig struct {
	snapshotCapacity int
	treeCapacity     int
}

var snapshotBrowseCacheConfig = browseCacheConfig{
	snapshotCapacity: browseSnapshotCacheCapacity,
	treeCapacity:     browseTreeCacheCapacity,
}

type snapshotCacheEntry struct {
	key      string
	snapshot *client_adapter.Snapshot
}

type treeCacheEntry struct {
	key        string
	snapshotID string
	tree       *client_adapter.Tree
}

type snapshotBrowseLRU struct {
	capacity int
	items    map[string]*list.Element
	order    *list.List
}

func newSnapshotBrowseLRU(capacity int) *snapshotBrowseLRU {
	return &snapshotBrowseLRU{
		capacity: capacity,
		items:    make(map[string]*list.Element, capacity),
		order:    list.New(),
	}
}

func (cache *snapshotBrowseLRU) clear() {
	cache.items = make(map[string]*list.Element, cache.capacity)
	cache.order.Init()
}

func (cache *snapshotBrowseLRU) get(key string) *client_adapter.Snapshot {
	element, ok := cache.items[key]
	if !ok {
		return nil
	}
	cache.order.MoveToFront(element)
	return element.Value.(*snapshotCacheEntry).snapshot
}

func (cache *snapshotBrowseLRU) set(key string, snapshot *client_adapter.Snapshot) {
	if snapshot == nil {
		return
	}
	if element, ok := cache.items[key]; ok {
		entry := element.Value.(*snapshotCacheEntry)
		entry.snapshot = snapshot
		cache.order.MoveToFront(element)
		return
	}

	element := cache.order.PushFront(&snapshotCacheEntry{key: key, snapshot: snapshot})
	cache.items[key] = element
	cache.trim()
}

func (cache *snapshotBrowseLRU) trim() {
	for cache.order.Len() > cache.capacity {
		tail := cache.order.Back()
		if tail == nil {
			return
		}
		cache.order.Remove(tail)
		entry := tail.Value.(*snapshotCacheEntry)
		delete(cache.items, entry.key)
	}
}

type treeBrowseLRU struct {
	capacity int
	items    map[string]*list.Element
	order    *list.List
}

func newTreeBrowseLRU(capacity int) *treeBrowseLRU {
	return &treeBrowseLRU{
		capacity: capacity,
		items:    make(map[string]*list.Element, capacity),
		order:    list.New(),
	}
}

func (cache *treeBrowseLRU) clear() {
	cache.items = make(map[string]*list.Element, cache.capacity)
	cache.order.Init()
}

func (cache *treeBrowseLRU) get(key string) *client_adapter.Tree {
	element, ok := cache.items[key]
	if !ok {
		return nil
	}
	cache.order.MoveToFront(element)
	return element.Value.(*treeCacheEntry).tree
}

func (cache *treeBrowseLRU) set(snapshotID, key string, tree *client_adapter.Tree) {
	if tree == nil {
		return
	}
	if element, ok := cache.items[key]; ok {
		entry := element.Value.(*treeCacheEntry)
		entry.tree = tree
		entry.snapshotID = snapshotID
		cache.order.MoveToFront(element)
		return
	}

	element := cache.order.PushFront(&treeCacheEntry{
		key:        key,
		snapshotID: snapshotID,
		tree:       tree,
	})
	cache.items[key] = element
	cache.trim()
}

func (cache *treeBrowseLRU) trim() {
	for cache.order.Len() > cache.capacity {
		tail := cache.order.Back()
		if tail == nil {
			return
		}
		cache.order.Remove(tail)
		entry := tail.Value.(*treeCacheEntry)
		delete(cache.items, entry.key)
	}
}

func (cache *treeBrowseLRU) removeSnapshot(snapshotID string) {
	for element := cache.order.Front(); element != nil; {
		next := element.Next()
		entry := element.Value.(*treeCacheEntry)
		if entry.snapshotID == snapshotID {
			cache.order.Remove(element)
			delete(cache.items, entry.key)
		}
		element = next
	}
}

var (
	snapshotBrowseCacheMu sync.Mutex
	cachedBrowseSnapshots = newSnapshotBrowseLRU(
		snapshotBrowseCacheConfig.snapshotCapacity,
	)
	cachedBrowseTrees = newTreeBrowseLRU(
		snapshotBrowseCacheConfig.treeCapacity,
	)
)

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
		return cachedRepoRef, nil
	}

	fmt.Fprintf(os.Stderr, "[DEBUG initRepo] backend remote=%q basePath=%q\n",
		backendRef.Remote(), backendRef.BasePath())

	repo, err := client_adapter.NewRepository(backendRef, opts)
	if err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG initRepo] NewRepository ERROR: %v\n", err)
		return nil, fmt.Errorf("failed to create repo: %w", err)
	}
	fmt.Fprintf(os.Stderr, "[DEBUG initRepo] NewRepository: OK\n")

	keyCount := 0
	if err := backendRef.List(ctx, client_adapter.KeyFile, func(_ client_adapter.FileInfo) error {
		keyCount++
		return nil
	}); err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG initRepo] key file list ERROR: %v\n", err)
		return nil, fmt.Errorf("failed to inspect repository keys: %w", err)
	}
	fmt.Fprintf(os.Stderr, "[DEBUG initRepo] key file count=%d\n", keyCount)
	if keyCount == 0 {
		return nil, fmt.Errorf("%w: no key files found — run Setup → Create first", errRepositoryNotInitialized)
	}

	if err := repo.SearchKey(ctx, pwd, 10, ""); err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG initRepo] SearchKey ERROR: %v\n", err)
		return nil, fmt.Errorf("invalid password: %w", err)
	}
	fmt.Fprintf(os.Stderr, "[DEBUG initRepo] SearchKey: OK (password accepted)\n")

	if err := repo.LoadIndex(ctx, nil); err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG initRepo] LoadIndex ERROR: %v\n", err)
		return nil, fmt.Errorf("failed to load index: %w", err)
	}
	fmt.Fprintf(os.Stderr, "[DEBUG initRepo] LoadIndex: OK\n")

	repoStateMu.Lock()
	cachedRepo = repo
	cachedRepoPwd = pwd
	cachedRepoCompression = compressionKey
	repoStateMu.Unlock()
	return repo, nil
}

func clearSnapshotBrowseCache() {
	snapshotBrowseCacheMu.Lock()
	defer snapshotBrowseCacheMu.Unlock()
	cachedBrowseSnapshots.clear()
	cachedBrowseTrees.clear()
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

func cacheKeyForSnapshotPath(snapshotID, absPath string) string {
	return snapshotID + "|" + normalizeBrowsePath(absPath)
}

func getOrLoadSnapshot(
	ctx context.Context,
	repo *client_adapter.Repository,
	snapshotID string,
	parsedID client_adapter.ID,
) (*client_adapter.Snapshot, error) {
	snapshotBrowseCacheMu.Lock()
	if snapshot := cachedBrowseSnapshots.get(snapshotID); snapshot != nil {
		snapshotBrowseCacheMu.Unlock()
		return snapshot, nil
	}
	snapshotBrowseCacheMu.Unlock()

	snapshot, err := client_adapter.LoadSnapshot(ctx, repo, parsedID)
	if err != nil {
		return nil, err
	}

	snapshotBrowseCacheMu.Lock()
	defer snapshotBrowseCacheMu.Unlock()
	cachedBrowseSnapshots.set(snapshotID, snapshot)
	return snapshot, nil
}

func getCachedTree(snapshotID, absPath string) *client_adapter.Tree {
	snapshotBrowseCacheMu.Lock()
	defer snapshotBrowseCacheMu.Unlock()
	return cachedBrowseTrees.get(cacheKeyForSnapshotPath(snapshotID, absPath))
}

func setCachedTree(snapshotID, absPath string, tree *client_adapter.Tree) {
	if tree == nil {
		return
	}
	snapshotBrowseCacheMu.Lock()
	defer snapshotBrowseCacheMu.Unlock()
	cachedBrowseTrees.set(snapshotID, cacheKeyForSnapshotPath(snapshotID, absPath), tree)
}

func cacheTreeChain(snapshotID string, paths []string, trees []*client_adapter.Tree) {
	for index, path := range paths {
		if index >= len(trees) {
			break
		}
		setCachedTree(snapshotID, path, trees[index])
	}
}

func loadTreeAtPath(
	ctx context.Context,
	repo *client_adapter.Repository,
	snapshotID string,
	treeID *client_adapter.ID,
	absPath string,
) (*client_adapter.Tree, error) {
	normalizedPath := normalizeBrowsePath(absPath)
	if cached := getCachedTree(snapshotID, normalizedPath); cached != nil {
		return cached, nil
	}

	rootPath := "/"
	current := getCachedTree(snapshotID, rootPath)
	var err error
	if current == nil {
		current, err = client_adapter.LoadTree(ctx, repo, *treeID)
		if err != nil {
			return nil, err
		}
		setCachedTree(snapshotID, rootPath, current)
	}

	if normalizedPath == rootPath {
		return current, nil
	}

	parts := splitPath(normalizedPath)
	paths := []string{rootPath}
	trees := []*client_adapter.Tree{current}
	currentPath := ""

	for _, part := range parts {
		currentPath += "/" + part
		if cached := getCachedTree(snapshotID, currentPath); cached != nil {
			current = cached
			paths = append(paths, currentPath)
			trees = append(trees, current)
			continue
		}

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

		current, err = client_adapter.LoadTree(ctx, repo, *next)
		if err != nil {
			return nil, err
		}
		paths = append(paths, currentPath)
		trees = append(trees, current)
	}

	cacheTreeChain(snapshotID, paths, trees)
	return current, nil
}

func sortTreeNodes(tree *client_adapter.Tree) {
	if tree == nil || len(tree.Nodes) < 2 {
		return
	}

	sort.SliceStable(tree.Nodes, func(i, j int) bool {
		left := tree.Nodes[i]
		right := tree.Nodes[j]
		if left.Type != right.Type {
			return left.Type == "dir"
		}
		return strings.ToLower(left.Name) < strings.ToLower(right.Name)
	})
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

func resticErrorMetadata(err error, preferredCode string) (string, int) {
	switch {
	case err == nil:
		return preferredCode, client_adapter.ResticExitSuccess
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
