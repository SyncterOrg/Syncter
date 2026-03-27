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
	"time"

	"github.com/restic/restic/pkg/client_adapter"
)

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

	fmt.Fprintf(os.Stderr, "[DEBUG initRepo] backend remote=%q basePath=%q\n",
		backendRef.Remote(), backendRef.BasePath())

	repo, err := client_adapter.NewRepository(backendRef, opts)
	if err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG initRepo] NewRepository ERROR: %v\n", err)
		return nil, fmt.Errorf("failed to create repo: %w", err)
	}
	fmt.Fprintf(os.Stderr, "[DEBUG initRepo] NewRepository: OK\n")
	debugElapsed(startedAt, "initRepo.NewRepository", "compression=%q", compressionKey)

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
	debugElapsed(searchKeyStartedAt, "initRepo.SearchKey", "")

	loadIndexStartedAt := time.Now()
	if err := repo.LoadIndex(ctx, nil); err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG initRepo] LoadIndex ERROR: %v\n", err)
		return nil, fmt.Errorf("failed to load index: %w", err)
	}
	fmt.Fprintf(os.Stderr, "[DEBUG initRepo] LoadIndex: OK\n")
	debugElapsed(loadIndexStartedAt, "initRepo.LoadIndex", "")

	repoStateMu.Lock()
	cachedRepo = repo
	cachedRepoPwd = pwd
	cachedRepoCompression = compressionKey
	repoStateMu.Unlock()
	debugElapsed(startedAt, "initRepo", "cached=false compression=%q", compressionKey)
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
	summaries := make([]map[string]interface{}, 0, len(snapshotIDs))
	skipped := 0

	for _, snapshotID := range snapshotIDs {
		parsedID, err := client_adapter.ParseID(snapshotID)
		if err != nil {
			skipped++
			fmt.Fprintf(os.Stderr, "[DEBUG loadSnapshotSummaries] skip snapshot=%q parse_error=%v\n", snapshotID, err)
			continue
		}

		snapshot, err := client_adapter.LoadSnapshot(ctx, repo, parsedID)
		if err != nil {
			skipped++
			fmt.Fprintf(os.Stderr, "[DEBUG loadSnapshotSummaries] skip snapshot=%q load_error=%v\n", snapshotID, err)
			continue
		}

		summaries = append(summaries, snapshotSummaryData(snapshotID, snapshot))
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
	startedAt := time.Now()
	snapshot, err := client_adapter.LoadSnapshot(ctx, repo, parsedID)
	if err != nil {
		return nil, err
	}
	debugElapsed(startedAt, "loadSnapshot", "snapshot=%s", snapshotID)
	return snapshot, nil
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
	current, err := client_adapter.LoadTree(ctx, repo, *treeID)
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

		current, err = client_adapter.LoadTree(ctx, repo, *next)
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
