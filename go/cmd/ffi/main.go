package main

import (
	"C"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"sync"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/backend"

	// Public Adapter Import
	"github.com/restic/restic/pkg/client_adapter"
)

// Global state for current backend
var (
	currentRcloneBackend *backend.RcloneBackend
	// Cached initialized repository — avoids repeated SearchKey + LoadIndex
	// on every RcloneListDir / RcloneExtractFile call.
	cachedRepo    *client_adapter.Repository
	cachedRepoPwd string

	errRepositoryNotInitialized = errors.New("repository not initialized")

	backupProgressMu sync.RWMutex
	backupProgress   = newIdleBackupProgress()
)

type backupProgressState struct {
	MessageType      string    `json:"message_type"`
	Running          bool      `json:"running"`
	Phase            string    `json:"phase,omitempty"`
	SecondsElapsed   uint64    `json:"seconds_elapsed"`
	SecondsRemaining uint64    `json:"seconds_remaining"`
	PercentDone      float64   `json:"percent_done"`
	TotalFiles       uint64    `json:"total_files"`
	FilesDone        uint64    `json:"files_done"`
	TotalBytes       uint64    `json:"total_bytes"`
	BytesDone        uint64    `json:"bytes_done"`
	StartedAt        time.Time `json:"-"`
}

type backupRequest struct {
	Sources              []string `json:"sources"`
	Password             string   `json:"password"`
	Tags                 []string `json:"tags"`
	IncludePatterns      []string `json:"include_patterns"`
	ExcludePatterns      []string `json:"exclude_patterns"`
	ExcludePaths         []string `json:"exclude_paths"`
	ExcludeIfPresent     []string `json:"exclude_if_present"`
	SkipIfUnchanged      bool     `json:"skip_if_unchanged"`
	DryRun               bool     `json:"dry_run"`
	OneFileSystem        bool     `json:"one_file_system"`
	CaseInsensitiveMatch bool     `json:"case_insensitive_match"`
	ExcludeLargerThan    string   `json:"exclude_larger_than"`
}

func newIdleBackupProgress() backupProgressState {
	return backupProgressState{MessageType: "status"}
}

func beginBackupProgress(phase string) {
	backupProgressMu.Lock()
	defer backupProgressMu.Unlock()
	backupProgress = backupProgressState{
		MessageType: "status",
		Running:     true,
		Phase:       phase,
		StartedAt:   time.Now(),
	}
	refreshBackupProgressLocked()
}

func mutateBackupProgress(update func(*backupProgressState)) {
	backupProgressMu.Lock()
	defer backupProgressMu.Unlock()
	update(&backupProgress)
	refreshBackupProgressLocked()
}

func finishBackupProgress(phase string, percentOverride *float64) {
	backupProgressMu.Lock()
	defer backupProgressMu.Unlock()
	backupProgress.Running = false
	backupProgress.Phase = phase
	refreshBackupProgressLocked()
	if percentOverride != nil {
		backupProgress.PercentDone = *percentOverride
	}
	if !backupProgress.Running {
		backupProgress.SecondsRemaining = 0
	}
}

func snapshotBackupProgress() backupProgressState {
	backupProgressMu.RLock()
	defer backupProgressMu.RUnlock()
	progress := backupProgress
	if !progress.StartedAt.IsZero() {
		progress.SecondsElapsed = uint64(time.Since(progress.StartedAt).Seconds())
	}
	if !progress.Running {
		progress.SecondsRemaining = 0
	}
	return progress
}

func refreshBackupProgressLocked() {
	if backupProgress.StartedAt.IsZero() {
		backupProgress.PercentDone = 0
		backupProgress.SecondsElapsed = 0
		backupProgress.SecondsRemaining = 0
		return
	}

	backupProgress.SecondsElapsed = uint64(time.Since(backupProgress.StartedAt).Seconds())

	var percent float64
	if backupProgress.TotalBytes > 0 {
		percent = float64(backupProgress.BytesDone) / float64(backupProgress.TotalBytes)
	} else if backupProgress.TotalFiles > 0 {
		percent = float64(backupProgress.FilesDone) / float64(backupProgress.TotalFiles)
	}
	if percent < 0 {
		percent = 0
	}
	if percent > 1 {
		percent = 1
	}
	backupProgress.PercentDone = percent

	if !backupProgress.Running || percent <= 0 || percent >= 1 {
		backupProgress.SecondsRemaining = 0
		return
	}

	backupProgress.SecondsRemaining = uint64(
		(float64(backupProgress.SecondsElapsed) * (1 - percent)) / percent,
	)
}

func scanBackupSources(targets []string, selectByName client_adapter.SelectByNameFunc, selectByInfo client_adapter.SelectFunc) (uint64, uint64) {
	fsys := client_adapter.NewLocalFS()
	scanner := client_adapter.NewScanner(fsys)
	scanner.SelectByName = selectByName
	scanner.Select = selectByInfo
	scanner.Error = func(item string, err error) error {
		fmt.Fprintf(os.Stderr, "[DEBUG RcloneBackup] scan warning: path=%q err=%v\n", item, err)
		return nil
	}

	var totalFiles uint64
	var totalBytes uint64
	scanner.Result = func(_ string, stats client_adapter.ScanStats) {
		totalFiles = uint64(stats.Files)
		totalBytes = stats.Bytes
	}

	if err := scanner.Scan(context.Background(), targets); err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG RcloneBackup] scan ERROR: %v\n", err)
	}

	return totalFiles, totalBytes
}

func trimUniqueStrings(values []string) []string {
	seen := make(map[string]struct{}, len(values))
	out := make([]string, 0, len(values))
	for _, raw := range values {
		value := strings.TrimSpace(raw)
		if value == "" {
			continue
		}
		if _, ok := seen[value]; ok {
			continue
		}
		seen[value] = struct{}{}
		out = append(out, value)
	}
	return out
}

func normalizePaths(values []string) ([]string, error) {
	paths := trimUniqueStrings(values)
	out := make([]string, 0, len(paths))
	for _, value := range paths {
		absPath, err := filepath.Abs(value)
		if err != nil {
			return nil, err
		}
		out = append(out, filepath.Clean(absPath))
	}
	return out, nil
}

func combineSelectByNames(selectors []client_adapter.SelectByNameFunc) client_adapter.SelectByNameFunc {
	return func(item string) bool {
		for _, selector := range selectors {
			if selector == nil {
				continue
			}
			if !selector(item) {
				return false
			}
		}
		return true
	}
}

func makeExcludePathRejector(paths []string) client_adapter.RejectByNameFunc {
	normalized := make([]string, 0, len(paths))
	for _, path := range paths {
		normalized = append(normalized, filepath.Clean(path))
	}

	return func(item string) bool {
		candidate := filepath.Clean(item)
		for _, excluded := range normalized {
			if candidate == excluded {
				return true
			}
			if strings.HasPrefix(candidate, excluded+string(os.PathSeparator)) {
				return true
			}
		}
		return false
	}
}

func buildBackupFilters(req backupRequest, targets []string) (client_adapter.SelectByNameFunc, client_adapter.SelectFunc, []string, error) {
	selectByNameParts := make([]client_adapter.SelectByNameFunc, 0, 2)
	rejectByNameFuncs := make([]client_adapter.RejectByNameFunc, 0)
	rejectFuncs := make([]client_adapter.RejectFunc, 0)
	warnings := make([]string, 0)

	warnf := func(msg string, args ...interface{}) {
		warning := fmt.Sprintf(msg, args...)
		warnings = append(warnings, warning)
		fmt.Fprintf(os.Stderr, "[DEBUG RcloneBackup] filter warning: %s\n", warning)
	}

	includePatterns := trimUniqueStrings(req.IncludePatterns)
	if len(includePatterns) > 0 {
		includeFuncs := make([]client_adapter.IncludeByNameFunc, 0, 1)
		if req.CaseInsensitiveMatch {
			includeFuncs = append(includeFuncs, client_adapter.IncludeByInsensitivePattern(includePatterns, warnf))
		} else {
			includeFuncs = append(includeFuncs, client_adapter.IncludeByPattern(includePatterns, warnf))
		}
		selectByNameParts = append(selectByNameParts, client_adapter.CombineIncludeByNames(includeFuncs))
	}

	excludePatterns := trimUniqueStrings(req.ExcludePatterns)
	if len(excludePatterns) > 0 {
		if req.CaseInsensitiveMatch {
			rejectByNameFuncs = append(rejectByNameFuncs, client_adapter.RejectByInsensitivePattern(excludePatterns, warnf))
		} else {
			rejectByNameFuncs = append(rejectByNameFuncs, client_adapter.RejectByPattern(excludePatterns, warnf))
		}
	}

	excludePaths, err := normalizePaths(req.ExcludePaths)
	if err != nil {
		return nil, nil, warnings, err
	}
	if len(excludePaths) > 0 {
		rejectByNameFuncs = append(rejectByNameFuncs, makeExcludePathRejector(excludePaths))
	}

	if len(rejectByNameFuncs) > 0 {
		selectByNameParts = append(selectByNameParts, client_adapter.CombineRejectByNames(rejectByNameFuncs))
	}

	localFS := client_adapter.NewLocalFS()
	if req.OneFileSystem {
		rejectByDevice, err := client_adapter.RejectByDevice(targets, localFS)
		if err != nil {
			return nil, nil, warnings, err
		}
		rejectFuncs = append(rejectFuncs, rejectByDevice)
	}

	if strings.TrimSpace(req.ExcludeLargerThan) != "" {
		maxSize, err := client_adapter.ParseBytes(strings.TrimSpace(req.ExcludeLargerThan))
		if err != nil {
			return nil, nil, warnings, err
		}
		rejectBySize, err := client_adapter.RejectBySize(maxSize)
		if err != nil {
			return nil, nil, warnings, err
		}
		rejectFuncs = append(rejectFuncs, rejectBySize)
	}

	for _, spec := range trimUniqueStrings(req.ExcludeIfPresent) {
		rejectIfPresent, err := client_adapter.RejectIfPresent(spec, warnf)
		if err != nil {
			return nil, nil, warnings, err
		}
		rejectFuncs = append(rejectFuncs, rejectIfPresent)
	}

	selectByName := combineSelectByNames(selectByNameParts)
	selectByInfo := client_adapter.CombineRejects(rejectFuncs)
	return selectByName, selectByInfo, warnings, nil
}

func runBackup(req backupRequest) *C.char {
	ctx := context.Background()
	beginBackupProgress("starting")

	targets, err := normalizePaths(req.Sources)
	if err != nil {
		finishBackupProgress("failed", nil)
		return encodeResponse(false, nil, fmt.Sprintf("invalid source path: %v", err), "INVALID_PATH")
	}
	if len(targets) == 0 {
		finishBackupProgress("failed", nil)
		return encodeResponse(false, nil, "at least one source path is required", "INVALID_INPUT")
	}

	for _, target := range targets {
		fi, statErr := os.Stat(target)
		if statErr != nil {
			finishBackupProgress("failed", nil)
			if os.IsNotExist(statErr) {
				return encodeResponse(false, nil, fmt.Sprintf("source path not found: %s", target), "INVALID_PATH")
			}
			return encodeResponse(false, nil, fmt.Sprintf("cannot access source path %s: %v", target, statErr), "INVALID_PATH")
		}
		fmt.Fprintf(os.Stderr, "[DEBUG RcloneBackup] source stat OK: path=%q isDir=%v size=%d\n", target, fi.IsDir(), fi.Size())
	}

	repo, err := initRepo(ctx, req.Password)
	if err != nil {
		finishBackupProgress("failed", nil)
		return encodeResticError(err, err.Error(), "REPO_ERROR")
	}

	if req.DryRun {
		client_adapter.SetRepositoryDryRun(repo)
	}

	selectByName, selectByInfo, filterWarnings, err := buildBackupFilters(req, targets)
	if err != nil {
		finishBackupProgress("failed", nil)
		return encodeResponse(false, nil, fmt.Sprintf("invalid backup filters: %v", err), "INVALID_FILTERS")
	}

	mutateBackupProgress(func(progress *backupProgressState) {
		progress.Phase = "scanning"
	})
	totalFiles, totalBytes := scanBackupSources(targets, selectByName, selectByInfo)
	mutateBackupProgress(func(progress *backupProgressState) {
		progress.Phase = "archiving"
		progress.TotalFiles = totalFiles
		progress.TotalBytes = totalBytes
	})

	arch := client_adapter.NewArchiver(repo, client_adapter.NewLocalFS(), client_adapter.ArchiverOptions{})
	arch.SelectByName = selectByName
	arch.Select = selectByInfo

	var (
		warningMu      sync.Mutex
		backupWarnings = append([]string(nil), filterWarnings...)
	)
	arch.Error = func(file string, err error) error {
		warning := err.Error()
		if file != "" {
			warning = fmt.Sprintf("%s: %v", file, err)
		}
		fmt.Fprintf(os.Stderr, "[DEBUG RcloneBackup] archiver warning: %s\n", warning)
		warningMu.Lock()
		backupWarnings = append(backupWarnings, warning)
		warningMu.Unlock()
		return nil
	}
	arch.CompleteItem = func(item string, previous, current *client_adapter.Node, s client_adapter.ItemStats, d time.Duration) {
		if current == nil || current.Type != "file" {
			return
		}
		mutateBackupProgress(func(progress *backupProgressState) {
			progress.Phase = "archiving"
			progress.FilesDone++
			progress.BytesDone += current.Size
		})
	}

	var parentSnapshot *client_adapter.Snapshot
	if req.SkipIfUnchanged {
		parentSnapshot, err = client_adapter.FindLatestSnapshot(ctx, repo, targets, trimUniqueStrings(req.Tags))
		if err != nil && !strings.Contains(err.Error(), "no snapshot found") {
			finishBackupProgress("failed", nil)
			return encodeResticError(err, fmt.Sprintf("failed to find parent snapshot: %v", err), "BACKUP_ERROR")
		}
	}

	snapshotDone := make(chan struct{})
	go func() {
		select {
		case <-snapshotDone:
		case <-time.After(30 * time.Second):
			buf := make([]byte, 1<<20)
			n := runtime.Stack(buf, true)
			fmt.Fprintf(os.Stderr, "[DEBUG RcloneBackup] TIMEOUT – goroutine dump:\n%s\n", buf[:n])
		}
	}()

	sn, id, _, err := arch.Snapshot(ctx, targets, client_adapter.SnapshotOptions{
		Time:            time.Now(),
		Tags:            trimUniqueStrings(req.Tags),
		Excludes:        trimUniqueStrings(req.ExcludePatterns),
		ParentSnapshot:  parentSnapshot,
		SkipIfUnchanged: req.SkipIfUnchanged,
	})
	close(snapshotDone)
	if err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG RcloneBackup] Snapshot ERROR: %v\n", err)
		finishBackupProgress("failed", nil)
		return encodeResticError(err, fmt.Sprintf("backup failed: %v", err), "BACKUP_ERROR")
	}

	backupData := map[string]interface{}{
		"snapshot_id":       id.String(),
		"size":              0,
		"files":             0,
		"dry_run":           req.DryRun,
		"skip_if_unchanged": req.SkipIfUnchanged,
		"tags":              trimUniqueStrings(req.Tags),
		"sources":           targets,
	}

	if sn == nil {
		backupData["snapshot_id"] = ""
		backupData["snapshot_skipped"] = true
		backupData["message"] = "No changes detected, snapshot creation skipped."
		percentDone := 1.0
		finishBackupProgress("done", &percentDone)
		return encodeResponse(true, backupData, "", "")
	}

	backupData["snapshot_skipped"] = false
	if sn.Summary != nil {
		backupData["size"] = sn.Summary.TotalBytesProcessed
		backupData["files"] = sn.Summary.TotalFilesProcessed
		mutateBackupProgress(func(progress *backupProgressState) {
			progress.TotalFiles = uint64(sn.Summary.TotalFilesProcessed)
			progress.TotalBytes = sn.Summary.TotalBytesProcessed
			progress.FilesDone = uint64(sn.Summary.TotalFilesProcessed)
			progress.BytesDone = sn.Summary.TotalBytesProcessed
		})
	}

	warningMu.Lock()
	hadWarnings := len(backupWarnings) > 0
	warnings := append([]string(nil), backupWarnings...)
	warningMu.Unlock()
	if hadWarnings {
		percentDone := 1.0
		finishBackupProgress("warning", &percentDone)
		backupData["warnings"] = warnings
		return encodeResponseWithExitCode(false, backupData, fmt.Sprintf("backup completed with warnings: %s", warnings[0]), "INCOMPLETE_SOURCE_DATA", client_adapter.ResticExitIncompleteSourceData)
	}

	percentDone := 1.0
	finishBackupProgress("done", &percentDone)
	return encodeResponse(true, backupData, "", "")
}

// Helper to initialize repository
func initRepo(ctx context.Context, pwd string) (*client_adapter.Repository, error) {
	fmt.Fprintf(os.Stderr, "[DEBUG initRepo] called: pwd_len=%d, has_backend=%v, cached=%v\n", len(pwd), currentRcloneBackend != nil, cachedRepo != nil)
	if currentRcloneBackend == nil {
		fmt.Fprintf(os.Stderr, "[DEBUG initRepo] ERROR: no backend connected\n")
		return nil, fmt.Errorf("no backend connected")
	}

	// Fast path: reuse cached repo (skips SearchKey + LoadIndex each time)
	if cachedRepo != nil && cachedRepoPwd == pwd {
		fmt.Fprintf(os.Stderr, "[DEBUG initRepo] returning cached repo\n")
		return cachedRepo, nil
	}

	fmt.Fprintf(os.Stderr, "[DEBUG initRepo] backend remote=%q basePath=%q\n",
		currentRcloneBackend.Remote(), currentRcloneBackend.BasePath())

	repo, err := client_adapter.NewRepository(currentRcloneBackend, client_adapter.Options{})
	if err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG initRepo] NewRepository ERROR: %v\n", err)
		return nil, fmt.Errorf("failed to create repo: %w", err)
	}
	fmt.Fprintf(os.Stderr, "[DEBUG initRepo] NewRepository: OK\n")

	// Pre-check: count key files before SearchKey so we can give a clear error
	// when the repo was never initialized (as opposed to a wrong password).
	keyCount := 0
	if err := currentRcloneBackend.List(ctx, client_adapter.KeyFile, func(_ client_adapter.FileInfo) error {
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

	cachedRepo = repo
	cachedRepoPwd = pwd
	return repo, nil
}

// ============================================================================
// RCLONE BACKEND EXPORTS
// ============================================================================

//export RcloneConnect
func RcloneConnect(remoteName *C.char, path *C.char) *C.char {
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

	// Initialize backend
	b, err := backend.NewRcloneBackend(ctx, effectiveRemote, rPath)
	if err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG RcloneConnect] NewRcloneBackend ERROR: %v\n", err)
		return encodeResponse(false, nil,
			fmt.Sprintf("failed to connect: %v", err), "RCLONE_ERROR")
	}

	// Store for subsequent calls; invalidate repo cache (new backend = new index)
	currentRcloneBackend = b
	cachedRepo = nil
	cachedRepoPwd = ""
	fmt.Fprintf(os.Stderr, "[DEBUG RcloneConnect] OK: backend set, remote=%q path=%q\n", effectiveRemote, rPath)

	return encodeResponse(true, map[string]string{
		"status": "connected",
		"remote": effectiveRemote,
		"path":   rPath,
	}, "", "")
}

//export RcloneListSnapshots
func RcloneListSnapshots() *C.char {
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

	return encodeResponse(true, snapshots, "", "")
}

//export RcloneGetSnapshot
func RcloneGetSnapshot(snapshotID *C.char, password *C.char) *C.char {
	id := C.GoString(snapshotID)
	pwd := C.GoString(password)
	fmt.Fprintf(os.Stderr, "[DEBUG RcloneGetSnapshot] id=%q has_backend=%v\n", id, currentRcloneBackend != nil)
	if currentRcloneBackend == nil {
		fmt.Fprintf(os.Stderr, "[DEBUG RcloneGetSnapshot] ERROR: no backend connected\n")
		return encodeResponse(false, nil,
			"no backend connected", "NOT_CONNECTED")
	}

	ctx := context.Background()
	repo, err := initRepo(ctx, pwd)
	if err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG RcloneGetSnapshot] initRepo ERROR: %v\n", err)
		return encodeResticError(err,
			fmt.Sprintf("failed to open repo: %v", err), "REPO_ERROR")
	}

	parsedID, err := client_adapter.ParseID(id)
	if err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG RcloneGetSnapshot] ParseID ERROR: %v\n", err)
		return encodeResponse(false, nil,
			fmt.Sprintf("invalid snapshot ID: %v", err), "INVALID_ID")
	}

	sn, err := client_adapter.LoadSnapshot(ctx, repo, parsedID)
	if err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG RcloneGetSnapshot] LoadSnapshot ERROR: %v\n", err)
		return encodeResponse(false, nil,
			fmt.Sprintf("failed to load snapshot: %v", err), "LOAD_ERROR")
	}
	fmt.Fprintf(os.Stderr, "[DEBUG RcloneGetSnapshot] OK: id=%q time=%v\n", id, sn.Time)

	return encodeResponse(true, map[string]interface{}{
		"id":       id,
		"time":     sn.Time.Format("2006-01-02T15:04:05Z07:00"),
		"paths":    sn.Paths,
		"hostname": sn.Hostname,
		"username": sn.Username,
		"tags":     sn.Tags,
	}, "", "")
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

	sn, err := client_adapter.LoadSnapshot(ctx, repo, id)
	if err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG RcloneRestore] LoadSnapshot ERROR: %v\n", err)
		return encodeResponse(false, nil, fmt.Sprintf("failed to load snapshot: %v", err), "LOAD_ERROR")
	}
	fmt.Fprintf(os.Stderr, "[DEBUG RcloneRestore] LoadSnapshot OK\n")

	// 3. Restore
	// v0.18.2 NewRestorer takes Options
	opts := client_adapter.RestoreOptions{
		Sparse: false,
	}
	res := client_adapter.NewRestorer(repo, sn, opts)

	fmt.Fprintf(os.Stderr, "[DEBUG RcloneRestore] starting RestoreTo dest=%q\n", dst)
	// RestoreTo returns (count, err) in v0.18.2
	if _, err := res.RestoreTo(ctx, dst); err != nil {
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
	currentRcloneBackend = nil
	cachedRepo = nil
	cachedRepoPwd = ""
	fmt.Fprintf(os.Stderr, "[DEBUG RcloneDisconnect] backend cleared\n")
	return encodeResponse(true, nil, "", "")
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

	currentRcloneBackend = b

	return encodeResponse(true, map[string]string{
		"message": "repository initialized",
		"id":      repo.Config().ID,
	}, "", "")
}

// Note: ResticCheck is exported from check.go with full implementation.
// The duplicate RcloneCheck that was here has been removed.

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
	sn, err := client_adapter.LoadSnapshot(ctx, repo, parsedID)
	if err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("load snapshot: %v", err), "LOAD_ERROR")
	}

	// Walk tree to the requested directory
	tree, err := loadTreeAtPath(ctx, repo, sn.Tree, dir)
	if err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("list dir: %v", err), "TREE_ERROR")
	}

	type Entry struct {
		Name  string `json:"name"`
		Type  string `json:"type"`
		Size  uint64 `json:"size"`
		Mtime string `json:"mtime"`
	}
	entries := make([]Entry, 0, len(tree.Nodes))
	for _, n := range tree.Nodes {
		t := "file"
		if n.Type == "dir" {
			t = "dir"
		}
		entries = append(entries, Entry{
			Name:  n.Name,
			Type:  t,
			Size:  n.Size,
			Mtime: n.ModTime.Format(time.RFC3339),
		})
	}
	return encodeResponse(true, entries, "", "")
}

// RcloneExtractFile extracts a single file from a snapshot to a temp directory
// and returns its local path so Flutter can open/share it.
//
//export RcloneExtractFile
func RcloneExtractFile(snapshotID *C.char, filePath *C.char, password *C.char) *C.char {
	sID := C.GoString(snapshotID)
	fPath := C.GoString(filePath)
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
	sn, err := client_adapter.LoadSnapshot(ctx, repo, parsedID)
	if err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("load snapshot: %v", err), "LOAD_ERROR")
	}

	// Navigate to parent dir then find the node
	dir := fPath[:max(0, lastSlash(fPath))]
	if dir == "" {
		dir = "/"
	}
	name := fPath[lastSlash(fPath)+1:]

	tree, err := loadTreeAtPath(ctx, repo, sn.Tree, dir)
	if err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("tree: %v", err), "TREE_ERROR")
	}

	var node *client_adapter.Node
	for _, n := range tree.Nodes {
		if n.Name == name {
			node = n
			break
		}
	}
	if node == nil {
		return encodeResponse(false, nil, fmt.Sprintf("file not found: %s", fPath), "NOT_FOUND")
	}
	if node.Type != "file" {
		return encodeResponse(false, nil, "not a file", "NOT_A_FILE")
	}

	// Write to a temp file
	tmpDir, err := os.MkdirTemp("", "restic-preview-*")
	if err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("mktemp: %v", err), "IO_ERROR")
	}
	outPath := tmpDir + "/" + node.Name
	f, err := os.Create(outPath)
	if err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("create: %v", err), "IO_ERROR")
	}
	defer f.Close()

	// Reassemble blobs
	for _, blobID := range node.Content {
		blob, err := repo.LoadBlob(ctx, client_adapter.DataBlob, blobID, nil)
		if err != nil {
			return encodeResponse(false, nil, fmt.Sprintf("load blob %s: %v", blobID, err), "BLOB_ERROR")
		}
		if _, err := f.Write(blob); err != nil {
			return encodeResponse(false, nil, fmt.Sprintf("write: %v", err), "IO_ERROR")
		}
	}
	fmt.Fprintf(os.Stderr, "[DEBUG RcloneExtractFile] OK: %s\n", outPath)
	return encodeResponse(true, map[string]string{"local_path": outPath}, "", "")
}

// loadTreeAtPath navigates the restic tree hierarchy to the given absolute path.
func loadTreeAtPath(ctx context.Context, repo *client_adapter.Repository, treeID *client_adapter.ID, absPath string) (*client_adapter.Tree, error) {
	// Normalise: strip trailing slash, ensure leading slash
	p := absPath
	for len(p) > 1 && p[len(p)-1] == '/' {
		p = p[:len(p)-1]
	}
	if p == "" || p == "/" {
		return client_adapter.LoadTree(ctx, repo, *treeID)
	}

	// Split into components
	parts := splitPath(p)
	current, err := client_adapter.LoadTree(ctx, repo, *treeID)
	if err != nil {
		return nil, err
	}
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
	return current, nil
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

func main() {}
