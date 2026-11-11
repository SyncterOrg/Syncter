//go:build !js

package main

import (
	"C"
	"context"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"

	"github.com/restic/restic/pkg/client_adapter"
)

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

func buildSnapshotExcludes(req backupRequest, excludePaths []string) []string {
	excludes := trimUniqueStrings(req.ExcludePatterns)

	for _, path := range excludePaths {
		excludes = append(excludes, "path:"+path)
	}

	for _, spec := range trimUniqueStrings(req.ExcludeIfPresent) {
		excludes = append(excludes, "exclude-if-present:"+spec)
	}

	if req.OneFileSystem {
		excludes = append(excludes, "one-file-system")
	}

	if value := strings.TrimSpace(req.ExcludeLargerThan); value != "" {
		excludes = append(excludes, "exclude-larger-than:"+value)
	}

	if req.CaseInsensitiveMatch && len(req.ExcludePatterns) > 0 {
		excludes = append(excludes, "exclude-patterns-case-insensitive")
	}

	return trimUniqueStrings(excludes)
}

func buildBackupFilters(req backupRequest, targets []string) (client_adapter.SelectByNameFunc, client_adapter.SelectFunc, []string, []string, error) {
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
		return nil, nil, warnings, nil, err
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
			return nil, nil, warnings, nil, err
		}
		rejectFuncs = append(rejectFuncs, rejectByDevice)
	}

	if strings.TrimSpace(req.ExcludeLargerThan) != "" {
		maxSize, err := client_adapter.ParseBytes(strings.TrimSpace(req.ExcludeLargerThan))
		if err != nil {
			return nil, nil, warnings, nil, err
		}
		rejectBySize, err := client_adapter.RejectBySize(maxSize)
		if err != nil {
			return nil, nil, warnings, nil, err
		}
		rejectFuncs = append(rejectFuncs, rejectBySize)
	}

	for _, spec := range trimUniqueStrings(req.ExcludeIfPresent) {
		rejectIfPresent, err := client_adapter.RejectIfPresent(spec, warnf)
		if err != nil {
			return nil, nil, warnings, nil, err
		}
		rejectFuncs = append(rejectFuncs, rejectIfPresent)
	}

	selectByName := combineSelectByNames(selectByNameParts)
	selectByInfo := client_adapter.CombineRejects(rejectFuncs)
	snapshotExcludes := buildSnapshotExcludes(req, excludePaths)
	return selectByName, selectByInfo, warnings, snapshotExcludes, nil
}

func runBackup(req backupRequest) *C.char {
	ctx := context.Background()
	beginBackupProgress("starting")
	snapshotTime := time.Now()
	hostname, hostErr := os.Hostname()
	if hostErr != nil {
		hostname = ""
	}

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

	repo, err := initRepoWithCompression(ctx, req.Password, req.Compression)
	if err != nil {
		finishBackupProgress("failed", nil)
		return encodeResticError(err, err.Error(), "REPO_ERROR")
	}

	if req.DryRun {
		client_adapter.SetRepositoryDryRun(repo)
	}

	selectByName, selectByInfo, filterWarnings, snapshotExcludes, err := buildBackupFilters(req, targets)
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

	backupFS := client_adapter.NewLocalFS()
	cleanupFS := func() {}
	if req.UseFsSnapshot {
		vssFS, cleanup, err := client_adapter.NewLocalVSSFS()
		if err != nil {
			return encodeResponse(false, nil, err.Error(), "VSS_ERROR")
		}
		backupFS = vssFS
		cleanupFS = cleanup
	}
	defer cleanupFS()
	arch := client_adapter.NewArchiver(repo, backupFS, client_adapter.ArchiverOptions{})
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
	arch.CompleteItem = func(item string, action client_adapter.ItemAction, s client_adapter.ItemStats, d time.Duration) {
		switch action {
		case client_adapter.ActionFileNew, client_adapter.ActionFileUnchanged, client_adapter.ActionFileModified:
			mutateBackupProgress(func(progress *backupProgressState) {
				progress.Phase = "archiving"
				progress.FilesDone++
				progress.BytesDone += s.DataSize
			})
		}
	}

	var parentSnapshot *client_adapter.Snapshot
	if req.SkipIfUnchanged {
		parentSnapshot, err = client_adapter.FindLatestSnapshotForBackup(
			ctx,
			repo,
			targets,
			trimUniqueStrings(req.Tags),
			hostname,
			snapshotTime,
		)
		if err != nil {
			finishBackupProgress("failed", nil)
			return encodeResticError(err, fmt.Sprintf("failed to find parent snapshot: %v", err), "BACKUP_ERROR")
		}
	}

	snapshotDone := make(chan struct{})
	go func() {
		ticker := time.NewTicker(30 * time.Second)
		defer ticker.Stop()

		for {
			select {
			case <-snapshotDone:
				return
			case <-ticker.C:
				progress := snapshotBackupProgress()
				fmt.Fprintf(
					os.Stderr,
					"[DEBUG RcloneBackup] still running: elapsed=%ds phase=%q files=%d/%d bytes=%d/%d percent=%.2f\n",
					progress.SecondsElapsed,
					progress.Phase,
					progress.FilesDone,
					progress.TotalFiles,
					progress.BytesDone,
					progress.TotalBytes,
					progress.PercentDone,
				)
			}
		}
	}()

	sn, id, _, err := arch.Snapshot(ctx, targets, client_adapter.SnapshotOptions{
		Time:            snapshotTime,
		BackupStart:     snapshotTime,
		Hostname:        hostname,
		ProgramVersion:  "syncter ffi",
		Tags:            trimUniqueStrings(req.Tags),
		Excludes:        snapshotExcludes,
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
		"snapshot_id":        id.String(),
		"size":               0,
		"files":              0,
		"dry_run":            req.DryRun,
		"skip_if_unchanged":  req.SkipIfUnchanged,
		"tags":               trimUniqueStrings(req.Tags),
		"sources":            targets,
		"effective_excludes": snapshotExcludes,
		"compression":        strings.TrimSpace(req.Compression),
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
		backupData["data_added"] = sn.Summary.DataAdded
		mutateBackupProgress(func(progress *backupProgressState) {
			progress.TotalFiles = uint64(sn.Summary.TotalFilesProcessed)
			progress.TotalBytes = sn.Summary.TotalBytesProcessed
			progress.FilesDone = uint64(sn.Summary.TotalFilesProcessed)
			progress.BytesDone = sn.Summary.TotalBytesProcessed
		})
	}

	// Walk the entire snapshot tree and collect metadata (tree ID + name/type/
	// size/mtime) for every directory. File content blobs are never loaded.
	// The result is a flat map of path → {tree_id, entries} that Flutter stores
	// in SQLite so the browser can navigate any directory instantly without FFI
	// calls and reuse immutable tree payloads across snapshots.
	if sn.Tree != nil {
		treeByPath := make(map[string]snapshotBrowserDirectoryData)
		walkSnapshotTree(ctx, repo, *sn.Tree, "/", treeByPath)
		dirCount := 0
		for _, directoryData := range treeByPath {
			for _, e := range directoryData.Entries {
				if e.Type == "dir" {
					dirCount++
					break
				}
			}
		}
		fmt.Fprintf(os.Stderr, "[DEBUG RcloneBackup] tree walk: paths=%d\n", len(treeByPath))
		backupData["tree_by_path"] = treeByPath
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
