//go:build !js

package engine

import (
	"context"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/debuglog"
	"github.com/SyncterOrg/Syncter/go/internal/opcancel"
	"github.com/SyncterOrg/Syncter/go/internal/resticops"
	"github.com/restic/restic/pkg/client_adapter"
)

func scanBackupSources(ctx context.Context, targets []string, selectByName client_adapter.SelectByNameFunc, selectByInfo client_adapter.SelectFunc) (uint64, uint64) {
	fsys := client_adapter.NewLocalFS()
	scanner := client_adapter.NewScanner(fsys)
	scanner.SelectByName = selectByName
	scanner.Select = selectByInfo
	scanner.Error = func(item string, err error) error {
		debuglog.Printf("[DEBUG RcloneBackup] scan warning: path=%q err=%v", item, err)
		return nil
	}

	var totalFiles uint64
	var totalBytes uint64
	scanner.Result = func(_ string, stats client_adapter.ScanStats) {
		totalFiles = uint64(stats.Files)
		totalBytes = stats.Bytes
	}

	if err := scanner.Scan(ctx, targets); err != nil {
		debuglog.Printf("[DEBUG RcloneBackup] scan ERROR: %v", err)
	}

	return totalFiles, totalBytes
}

// omitKnownTreeEntries drops the entries of directories the app already
// stores: trees the parent snapshot has (stored with an earlier backup) and
// repeats of a tree within this snapshot. Their tree IDs stay, so every path
// still maps to its tree. An unchanged backup of 50k files sent 10.8 MB of
// listings each time, which the app then encoded again only for its
// database to ignore. A tree the app turns out not to have is listed live
// when the user opens that folder.
func omitKnownTreeEntries(ctx context.Context, repo *client_adapter.Repository, parent *client_adapter.Snapshot, treeByPath map[string]snapshotBrowserDirectoryData) {
	known := make(map[string]bool)
	if parent != nil && parent.Tree != nil {
		parentTrees := make(map[string]snapshotBrowserDirectoryData)
		walkSnapshotTree(ctx, repo, *parent.Tree, "/", parentTrees)
		for _, directory := range parentTrees {
			known[directory.TreeID] = true
		}
	}
	paths := make([]string, 0, len(treeByPath))
	for path := range treeByPath {
		paths = append(paths, path)
	}
	sort.Strings(paths) // keep the first occurrence of a repeated tree stable
	for _, path := range paths {
		directory := treeByPath[path]
		if known[directory.TreeID] {
			directory.Entries = nil
			treeByPath[path] = directory
			continue
		}
		known[directory.TreeID] = true
	}
}

// isSourceAncestor reports whether path is a folder above one of the backup
// sources (not a source or anything inside one).
func isSourceAncestor(path string, targets []string) bool {
	path = filepath.Clean(path)
	for _, target := range targets {
		rel, err := filepath.Rel(path, filepath.Clean(target))
		if err == nil && rel != "." && rel != ".." && !strings.HasPrefix(rel, ".."+string(filepath.Separator)) {
			return true
		}
	}
	return false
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

func runBackup(parent context.Context, req backupRequest) string {
	// Only one backup can update the shared repository and progress state.
	if !backupMu.TryLock() {
		return encodeResponse(false, nil, "a backup is already running", "BACKUP_BUSY")
	}
	defer backupMu.Unlock()

	ctx, release := opcancel.Start(parent, opcancel.Backup)
	defer release()
	return runBackupWith(ctx, req)
}

// testBackupFileDone, when set by a test, runs after each file is backed up.
var testBackupFileDone func()

// backupCancelled reports a backup stopped by RcloneCancelBackup or its
// caller's context, as distinct from a failure.
func backupCancelled() string {
	finishBackupProgress("cancelled", nil)
	return encodeResponseWithExitCode(false, nil, "backup cancelled", "CANCELLED", client_adapter.ResticExitInterrupted)
}

func runBackupWith(ctx context.Context, req backupRequest) string {
	// Until the archiver starts, a cancel aborts at once. From then on it stops
	// the archiver gracefully (SnapshotOptions.Stop): what is uploaded gets
	// written and indexed, so running the backup again reuses all of it.
	cancelCtx := ctx
	work, abort := context.WithCancel(context.WithoutCancel(ctx))
	defer abort()
	stopAborting := context.AfterFunc(cancelCtx, abort)
	ctx = work // later the lock's context, which also ends on lock loss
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
		debuglog.Printf("[DEBUG RcloneBackup] source stat OK: path=%q isDir=%v size=%d", target, fi.IsDir(), fi.Size())
	}

	connectionChanged := func() string {
		finishBackupProgress("failed", nil)
		return encodeResponse(false, nil, "the connected repository changed; reconnect and retry", "CONNECTION_CHANGED")
	}
	if !req.connectedTo() {
		return connectionChanged()
	}

	var repo *client_adapter.Repository
	if req.DryRun {
		// SetRepositoryDryRun is irreversible, so never apply it to the
		// cached repository shared with later (real) backups.
		repo, err = initDetachedRepoWithCompression(ctx, req.Password, req.Compression)
		if err == nil {
			client_adapter.SetRepositoryDryRun(repo)
		}
	} else {
		repo, err = initRepoWithCompression(ctx, req.Password, req.Compression)
	}
	if err != nil {
		if cancelCtx.Err() != nil {
			return backupCancelled()
		}
		finishBackupProgress("failed", nil)
		return encodeResticError(err, err.Error(), "REPO_ERROR")
	}
	if !req.connectedTo() { // switched while the repository was opening
		return connectionChanged()
	}
	if !req.DryRun {
		unlock, lockedCtx, err := resticops.LockForBackup(ctx, repo)
		if err != nil {
			if cancelCtx.Err() != nil {
				return backupCancelled()
			}
			finishBackupProgress("failed", nil)
			return encodeResticError(err, err.Error(), resticops.Code(err, "REPO_ERROR"))
		}
		defer unlock()
		ctx = lockedCtx
	}

	backupWarnings := &resticops.Warnings{}
	filters, err := resticops.BuildBackupFilters(backupFilterRequest(req), targets, resticops.BackupFilterEnv{Warnings: backupWarnings})
	selectByName, selectByInfo, snapshotExcludes := filters.SelectByName, filters.Select, filters.SnapshotExcludes
	if err != nil {
		finishBackupProgress("failed", nil)
		return encodeResponse(false, nil, fmt.Sprintf("invalid backup filters: %v", err), "INVALID_FILTERS")
	}

	mutateBackupProgress(func(progress *backupProgressState) {
		progress.Phase = "archiving"
	})
	// Count the files for the progress bar while the archiver already works,
	// as the restic CLI does. Counting first walked every source twice before
	// the first upload.
	scanCtx, stopScan := context.WithCancel(ctx)
	defer stopScan()
	go func() {
		totalFiles, totalBytes := scanBackupSources(scanCtx, targets, selectByName, selectByInfo)
		if scanCtx.Err() != nil {
			return
		}
		mutateBackupProgress(func(progress *backupProgressState) {
			progress.TotalFiles = totalFiles
			progress.TotalBytes = totalBytes
		})
	}()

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

	arch.Error = func(file string, err error) error {
		if isSourceAncestor(file, targets) && strings.Contains(err.Error(), "extended attribute") {
			// restic records the folders above each source (such as the home
			// folder); a sandboxed app may not read their protected
			// attributes (com.apple.macl). Nothing the user chose is missing.
			debuglog.Printf("[DEBUG RcloneBackup] ignored parent folder warning: %s: %v", file, err)
			return nil
		}
		warning := err.Error()
		if file != "" {
			warning = fmt.Sprintf("%s: %v", file, err)
		}
		debuglog.Printf("[DEBUG RcloneBackup] archiver warning: %s", warning)
		backupWarnings.Add(warning)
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
			if testBackupFileDone != nil {
				testBackupFileDone()
			}
		}
	}

	// The parent snapshot lets restic skip reading files whose size and
	// modification time are unchanged, as the restic CLI always does.
	// SkipIfUnchanged only decides whether an unchanged backup still writes a
	// snapshot; looking the parent up only then re-read every file otherwise.
	parentSnapshot, err := client_adapter.FindLatestSnapshotForBackup(
		ctx,
		repo,
		targets,
		trimUniqueStrings(req.Tags),
		hostname,
		snapshotTime,
	)
	if err != nil {
		if cancelCtx.Err() != nil {
			return backupCancelled()
		}
		finishBackupProgress("failed", nil)
		return encodeResticError(err, fmt.Sprintf("failed to find parent snapshot: %v", err), "BACKUP_ERROR")
	}

	if !stopAborting() {
		return backupCancelled()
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
				debuglog.Printf(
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
		Stop:            cancelCtx,
	})
	close(snapshotDone)
	if err != nil && cancelCtx.Err() != nil {
		debuglog.Printf("[DEBUG RcloneBackup] cancelled: %v", err)
		return backupCancelled()
	}
	if err != nil {
		debuglog.Printf("[DEBUG RcloneBackup] Snapshot ERROR: %v", err)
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
		walkStarted := time.Now()
		treeByPath := make(map[string]snapshotBrowserDirectoryData)
		// The snapshot is saved; a late cancel must not cut the file list
		// the app caches for it short.
		walkCtx := context.WithoutCancel(ctx)
		walkSnapshotTree(walkCtx, repo, *sn.Tree, "/", treeByPath)
		omitKnownTreeEntries(walkCtx, repo, parentSnapshot, treeByPath)
		debugElapsed(walkStarted, "RcloneBackup.treeWalk", "paths=%d", len(treeByPath))
		backupData["tree_by_path"] = treeByPath
	}

	warnings := backupWarnings.List()
	hadWarnings := len(warnings) > 0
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

func backupFilterRequest(req backupRequest) resticops.BackupFilterRequest {
	return resticops.BackupFilterRequest{
		IncludePatterns:      req.IncludePatterns,
		ExcludePatterns:      req.ExcludePatterns,
		ExcludePaths:         req.ExcludePaths,
		ExcludeIfPresent:     req.ExcludeIfPresent,
		CaseInsensitiveMatch: req.CaseInsensitiveMatch,
		OneFileSystem:        req.OneFileSystem,
		ExcludeLargerThan:    req.ExcludeLargerThan,
	}
}
