//go:build !js

package engine

import (
	"context"
	"errors"
	"fmt"
	"maps"
	"path/filepath"
	"slices"
	"sort"
	"strings"
	"sync"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/backend"
	"github.com/SyncterOrg/Syncter/go/internal/crash"
	"github.com/SyncterOrg/Syncter/go/internal/debuglog"
	"github.com/SyncterOrg/Syncter/go/internal/ignore"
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

// maxTreeEntries is how many files and folders one backup answer lists. Their
// JSON takes about 200 bytes each, in this library and again in the app.
const maxTreeEntries = 50_000

// capTreeEntries drops the entries of further folders once limit is reached.
// The app lists such a folder live when the person opens it.
func capTreeEntries(treeByPath map[string]snapshotBrowserDirectoryData, limit int) {
	listed := 0
	for _, path := range slices.Sorted(maps.Keys(treeByPath)) {
		directory := treeByPath[path]
		if listed += len(directory.Entries); listed > limit {
			directory.Entries = nil
			treeByPath[path] = directory
		}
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

// normalizePaths keeps every name as it is: one may end in a space, and the folder of the
// same name without the space is another folder.
func normalizePaths(values []string) ([]string, error) {
	out := make([]string, 0, len(values))
	for _, value := range values {
		if strings.TrimSpace(value) == "" {
			continue
		}
		absPath, err := filepath.Abs(value)
		if err != nil {
			return nil, err
		}
		if !slices.Contains(out, absPath) {
			out = append(out, absPath)
		}
	}
	return out, nil
}

func runBackup(parent context.Context, req backupRequest) (result string) {
	// Only one backup can update the shared repository and progress state.
	if !backupMu.TryLock() {
		return encodeResponse(false, nil, "a backup is already running", "BACKUP_BUSY")
	}
	defer backupMu.Unlock()
	defer func() {
		if r := recover(); r != nil {
			crash.Log("backup", r)
			finishBackupProgress("failed", nil)
			result = encodeResponse(false, nil, crash.Message, crash.Code)
		}
	}()

	ctx, release := opcancel.StartOwned(parent, opcancel.Backup, req.JobID)
	defer release()
	defer persistLoginTokens()
	defer keepLoginsFresh()()
	return runBackupWith(ctx, req)
}

// testBackupFileDone, when set by a test, runs after each file is backed up.
var testBackupFileDone func()

// testBackupAfterSnapshot, when set by a test, runs right after the archiver
// returns, while the root-check goroutine has not stopped yet.
var testBackupAfterSnapshot func()

// backupCancelled reports a backup stopped by RcloneCancelBackup or its
// caller's context, as distinct from a failure.
func backupCancelled() string {
	finishBackupProgress("cancelled", nil)
	return encodeResponseWithExitCode(false, nil, "backup cancelled", "CANCELLED", client_adapter.ResticExitInterrupted)
}

func runBackupWith(ctx context.Context, req backupRequest) string {
	// A named target runs on its own parked connection and never replaces the
	// connection the app screens are using.
	ctx = repoTarget{Remote: req.Remote, Path: req.Path}.context(ctx)
	// Until the archiver starts, a cancel aborts at once. From then on it stops
	// the archiver gracefully (SnapshotOptions.Stop): what is uploaded gets
	// written and indexed, so running the backup again reuses all of it.
	cancelCtx := ctx
	work, abort := context.WithCancel(context.WithoutCancel(ctx))
	defer abort()
	stopAborting := context.AfterFunc(cancelCtx, abort)
	ctx = work // later the lock's context, which also ends on lock loss
	beginBackupProgress("starting", req.JobID)
	snapshotTime := time.Now()
	hostname, hostErr := deviceHostname()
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

	skipped := resticops.NewSkippedList()
	var preSkippedPaths []string
	var preSkippedRootIssues []resticops.SourceIssue
	for _, issue := range req.PreSkipped {
		path := issue.Path
		if strings.TrimSpace(path) == "" {
			continue
		}
		// Never trust a caller's reason string into the user-visible report.
		reason := normalizePreSkippedReason(issue.Reason)
		abs, err := filepath.Abs(path)
		if err != nil {
			continue
		}
		cleaned := filepath.Clean(abs)
		isRoot := false
		inside := false
		for _, target := range targets {
			cleanTarget := filepath.Clean(target)
			if cleaned == cleanTarget {
				isRoot = true
				break
			}
			rel, relErr := filepath.Rel(cleanTarget, cleaned)
			if relErr == nil && rel != "." && rel != ".." &&
				!strings.HasPrefix(rel, ".."+string(filepath.Separator)) {
				inside = true
			}
		}
		if isRoot {
			// A pre-skipped entry equal to a chosen source means the caller
			// could not read that folder at all.
			preSkippedRootIssues = append(preSkippedRootIssues, resticops.SourceIssue{
				Path:   cleaned,
				Reason: reason,
			})
			continue
		}
		if !inside {
			// Callers can only report skipped items inside the chosen sources.
			continue
		}
		skipped.Add(path, reason)
		preSkippedPaths = append(preSkippedPaths, cleaned)
	}

	preflightFS := client_adapter.NewLocalFS()
	preflightIssues := resticops.CheckSourcesReadable(cancelCtx, preflightFS, targets)
	for _, issue := range preSkippedRootIssues {
		duplicate := false
		for _, existing := range preflightIssues {
			if existing.Path == issue.Path {
				duplicate = true
				break
			}
		}
		if !duplicate {
			preflightIssues = append(preflightIssues, issue)
		}
	}
	if len(preflightIssues) > 0 {
		if cancelCtx.Err() != nil {
			return backupCancelled()
		}
		finishBackupProgress("failed", nil)
		return encodeResponse(false, map[string]interface{}{
			"unreadable": preflightIssues,
		}, "cannot read selected sources: "+resticops.DescribeUnreadable(preflightIssues), "SOURCE_UNREADABLE")
	}
	if cancelCtx.Err() != nil {
		return backupCancelled()
	}

	var repo *client_adapter.Repository
	if req.DryRun {
		// SetRepositoryDryRun is irreversible, so never apply it to the
		// cached repository shared with later (real) backups.
		if t, named := otherTarget(ctx); named {
			repo, err = initDetachedTargetRepo(ctx, t, req.Password, req.Compression)
		} else {
			repo, err = initDetachedRepoWithCompression(ctx, req.Password, req.Compression)
		}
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
	if err != nil {
		finishBackupProgress("failed", nil)
		return encodeResponse(false, nil, fmt.Sprintf("invalid backup filters: %v", err), "INVALID_FILTERS")
	}
	selectByName, selectByInfo := filters.SelectByName, filters.Select
	if len(targets) > 1 {
		// All sources excluded is an error of its own, further down.
		for _, target := range targets {
			if !selectByName(target) {
				backupWarnings.Addf("nothing in %s is backed up: an exclude rule covers the whole source", target)
			}
		}
	}
	if len(preSkippedPaths) > 0 {
		// Pre-skipped entries are never backed up; every other item keeps the
		// selection the filters produced.
		reject := resticops.RejectLocalPaths(resticops.TrimUniqueStrings(preSkippedPaths))
		keep := client_adapter.SelectByNameFunc(func(item string) bool { return !reject(item) })
		selectByName = resticops.CombineSelectByNames([]client_adapter.SelectByNameFunc{selectByName, keep})
	}

	preflight, inspectErr := resticops.InspectBackupSources(cancelCtx, preflightFS, targets, selectByName, selectByInfo)
	if inspectErr != nil {
		if cancelCtx.Err() != nil {
			return backupCancelled()
		}
		finishBackupProgress("failed", nil)
		return encodeResponse(false, nil, fmt.Sprintf("inspect sources: %v", inspectErr), "SOURCE_UNREADABLE")
	}
	if len(preflight.Unreadable) > 0 {
		finishBackupProgress("failed", nil)
		return encodeResponse(false, map[string]interface{}{
			"unreadable": preflight.Unreadable,
		}, "cannot read selected sources: "+resticops.DescribeUnreadable(preflight.Unreadable), "SOURCE_UNREADABLE")
	}
	if data, msg, stop := preflight.EmptyStop(targets); stop {
		finishBackupProgress("failed", nil)
		return encodeResponse(false, data, msg, "SOURCE_EMPTY")
	}
	if cancelCtx.Err() != nil {
		return backupCancelled()
	}

	mutateBackupProgress(func(progress *BackupProgress) {
		progress.Phase = "archiving"
	})
	// Count the files for the progress bar while the archiver already works,
	// as the restic CLI does. Counting first walked every source twice before
	// the first upload.
	scanCtx, stopScan := context.WithCancel(ctx)
	defer stopScan()
	go func() {
		defer crash.Guard("backup size")
		totalFiles, totalBytes := scanBackupSources(scanCtx, targets, selectByName, selectByInfo)
		if scanCtx.Err() != nil {
			return
		}
		mutateBackupProgress(func(progress *BackupProgress) {
			progress.TotalFiles = totalFiles
			progress.TotalBytes = totalBytes
		})
	}()

	backupFS := client_adapter.NewLocalFS()
	cleanupFS := func() {}
	if req.UseFsSnapshot {
		vssFS, cleanup, err := client_adapter.NewLocalVSSFS(func(volume string, err error) {
			debuglog.Printf("[RcloneBackup] shadow copy of %s: %v", volume, err)
			backupWarnings.Addf("no Windows shadow copy of %s: files in use may be missing (%v)", volume, err)
		})
		if err != nil {
			finishBackupProgress("failed", nil)
			return encodeResponse(false, nil, err.Error(), "VSS_ERROR")
		}
		backupFS = vssFS
		cleanupFS = cleanup
	}
	defer cleanupFS()
	arch := client_adapter.NewArchiver(repo, backupFS, client_adapter.ArchiverOptions{})
	arch.SelectByName = selectByName
	arch.Select = selectByInfo

	snapCtx, cancelSnap := context.WithCancel(ctx)
	defer cancelSnap()
	var rootMu sync.Mutex
	var rootIssues []resticops.SourceIssue
	seenRoot := map[string]bool{}
	recordRoot := func(issues []resticops.SourceIssue) {
		if len(issues) == 0 {
			return
		}
		rootMu.Lock()
		changed := false
		for _, issue := range issues {
			if issue.Path == "" || seenRoot[issue.Path] {
				continue
			}
			seenRoot[issue.Path] = true
			rootIssues = append(rootIssues, issue)
			changed = true
		}
		rootMu.Unlock()
		if changed {
			cancelSnap()
		}
	}
	var rootCheckMu sync.Mutex
	lastRootCheck := time.Time{}
	checkRoots := func(force bool) {
		rootCheckMu.Lock()
		if !force && time.Since(lastRootCheck) < 250*time.Millisecond {
			rootCheckMu.Unlock()
			return
		}
		lastRootCheck = time.Now()
		rootCheckMu.Unlock()
		issues := resticops.CheckSourcesReadable(context.Background(), preflightFS, targets)
		recordRoot(issues)
	}
	currentRootIssues := func() []resticops.SourceIssue {
		rootMu.Lock()
		defer rootMu.Unlock()
		return append([]resticops.SourceIssue{}, rootIssues...)
	}

	arch.Error = func(file string, err error) error {
		if isSourceAncestor(file, targets) && strings.Contains(err.Error(), "extended attribute") {
			// restic records the folders above each source (such as the home
			// folder); a sandboxed app may not read their protected
			// attributes (com.apple.macl). Nothing the user chose is missing.
			debuglog.Printf("[DEBUG RcloneBackup] ignored parent folder warning: %s: %v", file, err)
			return nil
		}
		checkRoots(true)
		if issues := currentRootIssues(); len(issues) > 0 {
			return resticops.ErrSourceUnreadable
		}
		if issue := resticops.HandleArchiverError(preflightFS, file, err, targets, skipped); issue != nil {
			debuglog.Printf("[DEBUG RcloneBackup] source unreadable: %s: %v", file, err)
			recordRoot([]resticops.SourceIssue{*issue})
			return resticops.ErrSourceUnreadable
		}
		debuglog.Printf("[DEBUG RcloneBackup] skipped file: %s: %v", file, err)
		return nil
	}
	arch.CompleteItem = func(item string, action client_adapter.ItemAction, s client_adapter.ItemStats, d time.Duration) {
		switch action {
		case client_adapter.ActionFileNew, client_adapter.ActionFileUnchanged, client_adapter.ActionFileModified:
			mutateBackupProgress(func(progress *BackupProgress) {
				progress.Phase = "archiving"
				progress.FilesDone++
				progress.BytesDone += s.DataSize
			})
			if testBackupFileDone != nil {
				testBackupFileDone()
			}
			checkRoots(testBackupFileDone != nil)
			if len(currentRootIssues()) > 0 {
				checkRoots(true)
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
		defer crash.Guard("backup log")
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

	checkRoots(true)
	if len(currentRootIssues()) > 0 {
		finishBackupProgress("failed", nil)
		issues := resticops.MergeSourceIssues(
			resticops.CheckSourcesReadable(context.Background(), preflightFS, targets),
			currentRootIssues(),
		)
		return encodeResponse(false, map[string]interface{}{"unreadable": issues},
			"cannot read selected sources: "+resticops.DescribeUnreadable(issues), "SOURCE_UNREADABLE")
	}
	checkDone := make(chan struct{})
	var checkWG sync.WaitGroup
	checkWG.Add(1)
	go func() {
		defer checkWG.Done()
		defer crash.Guard("backup folder check")
		ticker := time.NewTicker(500 * time.Millisecond)
		defer ticker.Stop()
		for {
			select {
			case <-checkDone:
				return
			case <-ticker.C:
				checkRoots(true)
			}
		}
	}()
	sn, id, _, err := arch.Snapshot(snapCtx, targets, client_adapter.SnapshotOptions{
		Time:            snapshotTime,
		BackupStart:     snapshotTime,
		Hostname:        hostname,
		ProgramVersion:  "syncter ffi",
		Tags:            trimUniqueStrings(req.Tags),
		ExcludesFunc:    filters.Excludes,
		ParentSnapshot:  parentSnapshot,
		SkipIfUnchanged: req.SkipIfUnchanged,
		Stop:            cancelCtx,
	})
	if testBackupAfterSnapshot != nil {
		testBackupAfterSnapshot()
	}
	close(snapshotDone)
	close(checkDone)
	checkWG.Wait()
	if cancelCtx.Err() != nil {
		debuglog.Printf("[DEBUG RcloneBackup] cancelled: %v", err)
		return backupCancelled()
	}
	snapshotSaved := err == nil && sn != nil
	if !snapshotSaved && (len(currentRootIssues()) > 0 || errors.Is(err, resticops.ErrSourceUnreadable)) {
		finishBackupProgress("failed", nil)
		issues := resticops.MergeSourceIssues(
			resticops.CheckSourcesReadable(context.Background(), preflightFS, targets),
			currentRootIssues(),
		)
		return encodeResponse(false, map[string]interface{}{"unreadable": issues},
			"cannot read selected sources: "+resticops.DescribeUnreadable(issues), "SOURCE_UNREADABLE")
	}
	if snapshotSaved && len(currentRootIssues()) > 0 {
		// The version is saved with every readable file already in it; a root
		// check that ran afterwards must not turn it into a failure.
		debuglog.Printf("[DEBUG RcloneBackup] ignoring late root check after snapshot saved: %v", currentRootIssues())
	}
	if snapshotSaved && !req.DryRun {
		// A drive or share that went away during the backup, while its mount
		// folder stayed, took only a part of the files.
		err = resticops.RequireRepository(context.WithoutCancel(ctx), repo)
	}
	if err != nil {
		debuglog.Printf("[DEBUG RcloneBackup] Snapshot ERROR: %v", err)
		finishBackupProgress("failed", nil)
		return encodeResticError(err, fmt.Sprintf("backup failed: %v", err), resticops.Code(err, "BACKUP_ERROR"))
	}

	backupData := map[string]interface{}{
		"snapshot_id":        id.String(),
		"size":               0,
		"files":              0,
		"dry_run":            req.DryRun,
		"skip_if_unchanged":  req.SkipIfUnchanged,
		"tags":               trimUniqueStrings(req.Tags),
		"sources":            targets,
		"effective_excludes": filters.Excludes(),
		"compression":        strings.TrimSpace(req.Compression),
	}
	if problems := backupWarnings.Problems(); len(problems) > 0 {
		backupData["ignore_problems"] = problems
		if count := backupWarnings.ProblemCount(); count > len(problems) {
			backupData["ignore_problems_count"] = count
		}
	}

	if sn == nil {
		backupData["snapshot_id"] = ""
		backupData["snapshot_skipped"] = true
		backupData["message"] = "No changes detected, snapshot creation skipped."
		resticops.AppendSourceReport(backupData, preflight, skipped)
		percentDone := 1.0
		finishBackupProgress("done", &percentDone)
		if skipped.Count() > 0 {
			return encodeResponseWithExitCode(true, backupData,
				fmt.Sprintf("backup completed with files skipped: %d", skipped.Count()),
				"INCOMPLETE_SOURCE_DATA", client_adapter.ResticExitIncompleteSourceData)
		}
		return encodeResponse(true, backupData, "", "")
	}

	backupData["snapshot_skipped"] = false
	if sn.Summary != nil {
		backupData["size"] = sn.Summary.TotalBytesProcessed
		backupData["files"] = sn.Summary.TotalFilesProcessed
		backupData["data_added"] = sn.Summary.DataAdded
		mutateBackupProgress(func(progress *BackupProgress) {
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
		capTreeEntries(treeByPath, maxTreeEntries)
		debugElapsed(walkStarted, "RcloneBackup.treeWalk", "paths=%d", len(treeByPath))
		backupData["tree_by_path"] = treeByPath
	}

	resticops.AppendSourceReport(backupData, preflight, skipped)
	warnings := backupWarnings.List()
	if len(warnings) > 0 {
		backupData["warnings"] = warnings
	}
	if skipped.Count() > 0 {
		percentDone := 1.0
		finishBackupProgress("done", &percentDone)
		return encodeResponseWithExitCode(true, backupData,
			fmt.Sprintf("backup completed with files skipped: %d", skipped.Count()),
			"INCOMPLETE_SOURCE_DATA", client_adapter.ResticExitIncompleteSourceData)
	}
	if len(warnings) > 0 {
		percentDone := 1.0
		finishBackupProgress("warning", &percentDone)
		// The version is saved, so this is a success, as with skipped files.
		return encodeResponseWithExitCode(true, backupData, fmt.Sprintf("backup completed with warnings: %s", warnings[0]), "INCOMPLETE_SOURCE_DATA", client_adapter.ResticExitIncompleteSourceData)
	}

	percentDone := 1.0
	finishBackupProgress("done", &percentDone)
	return encodeResponse(true, backupData, "", "")
}

func normalizePreSkippedReason(raw string) string {
	switch reason := strings.TrimSpace(raw); reason {
	case resticops.SourceReasonPermission, resticops.SourceReasonInUse,
		resticops.SourceReasonMissing, resticops.SourceReasonOther:
		return reason
	default:
		return resticops.SourceReasonOther
	}
}

// initDetachedTargetRepo opens a private repository connection for a named
// target, so a dry run never touches the current UI connection or its parked
// repository cache.
func initDetachedTargetRepo(ctx context.Context, t repoTarget, pwd, compression string) (*client_adapter.Repository, error) {
	mode, err := client_adapter.ParseCompressionMode(compression)
	if err != nil {
		return nil, err
	}
	if t.Remote == "" {
		t.Remote = "local"
	}
	be, err := backend.NewRcloneBackend(ctx, t.Remote, t.Path)
	if err != nil {
		return nil, err
	}
	return openRepoOnBackend(ctx, be, pwd, client_adapter.Options{Compression: mode}, "")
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
		ExcludeRules:         ignore.ParseRules(req.ExcludeRules),
	}
}
