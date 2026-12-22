//go:build js && wasm

package main

import (
	"bytes"
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	pathpkg "path"
	"sort"
	"strings"
	"sync"
	"syscall/js"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/ignore"
	"github.com/SyncterOrg/Syncter/go/internal/opcancel"
	"github.com/SyncterOrg/Syncter/go/internal/resticops"
	"github.com/restic/restic/pkg/client_adapter"
)

const maxBrowserBackupUploadBytes = 64 << 20
const browserUploadReadChunkSize = 512 << 10

var (
	browserUploadSessionsMu sync.RWMutex
	browserUploadSessions   = map[string]*browserUploadSession{}
	browserUploadBuilds     = map[string]*browserUploadBuildSession{}
	browserUploadSessionSeq uint64
	backupMu                sync.Mutex
	backupProgressMu        sync.RWMutex
	backupProgress          = newIdleBackupProgress()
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
	Sources                []string        `json:"sources"`
	Password               string          `json:"password"`
	Tags                   []string        `json:"tags"`
	IncludePatterns        []string        `json:"include_patterns"`
	ExcludePatterns        []string        `json:"exclude_patterns"`
	ExcludePaths           []string        `json:"exclude_paths"`
	ExcludeIfPresent       []string        `json:"exclude_if_present"`
	SkipIfUnchanged        bool            `json:"skip_if_unchanged"`
	DryRun                 bool            `json:"dry_run"`
	OneFileSystem          bool            `json:"one_file_system"`
	CaseInsensitiveMatch   bool            `json:"case_insensitive_match"`
	ExcludeLargerThan      string          `json:"exclude_larger_than"`
	Compression            string          `json:"compression"`
	BrowserUploadSessionID string          `json:"browser_upload_session_id"`
	ExcludeRules           json.RawMessage `json:"exclude_rules"`
}

type browserUploadFileInput struct {
	Name             string `json:"name"`
	RelativePath     string `json:"relativePath"`
	BytesBase64      string `json:"bytesBase64"`
	BrowserFileToken string `json:"browserFileToken"`
	Size             int64  `json:"size"`
	ModifiedAtMillis int64  `json:"modifiedAtMillis"`
}

type stageBrowserBackupUploadInput struct {
	Files []browserUploadFileInput `json:"files"`
}

type appendBrowserBackupUploadChunkInput struct {
	SessionID        string `json:"session_id"`
	FileID           string `json:"file_id"`
	Name             string `json:"name"`
	RelativePath     string `json:"relativePath"`
	Size             int64  `json:"size"`
	ModifiedAtMillis int64  `json:"modifiedAtMillis"`
	Offset           int64  `json:"offset"`
	BytesBase64      string `json:"bytesBase64"`
	FinalChunk       bool   `json:"finalChunk"`
}

type browserUploadBuildSessionIDInput struct {
	SessionID string `json:"session_id"`
}

type browserUploadBuildSession struct {
	ID         string
	CreatedAt  time.Time
	Files      map[string]*browserUploadBuildFile
	Order      []string
	SeenPaths  map[string]struct{}
	TotalBytes uint64
}

type browserUploadBuildFile struct {
	FileID       string
	Path         string
	ExpectedSize int64
	ModifiedAt   time.Time
	Content      []byte
	Finalized    bool
}

type browserUploadSession struct {
	ID         string
	CreatedAt  time.Time
	Sources    []string
	Nodes      map[string]*browserUploadNode
	TotalFiles uint64
	TotalBytes uint64
	nextInode  uint64
}

type browserUploadNode struct {
	Path             string
	Name             string
	IsDir            bool
	ModTime          time.Time
	Content          []byte
	BrowserFileToken string
	Children         []string
	Info             *client_adapter.ExtendedFileInfo
}

type browserUploadFileSystem struct {
	session *browserUploadSession
}

type browserUploadOpenFile struct {
	node      *browserUploadNode
	readable  bool
	reader    *bytes.Reader
	buffer    []byte
	bufferPos int
	offset    int64
	dirOffset int
	closed    bool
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
	backupProgress.SecondsRemaining = 0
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

	percent := 0.0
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

	backupProgress.SecondsRemaining = uint64((float64(backupProgress.SecondsElapsed) * (1 - percent)) / percent)
}

func getBackupProgressJSON() string {
	return encodeResponseJSON(true, snapshotBackupProgress(), "", "")
}

func initRepoWithCompression(ctx context.Context, pwd, compression string) (*client_adapter.Repository, error) {
	mode, err := client_adapter.ParseCompressionMode(compression)
	if err != nil {
		return nil, err
	}
	return initRepoWithOptions(ctx, pwd, client_adapter.Options{Compression: mode})
}

func stageBackupUploadSessionFromJSON(payload string) string {
	var req stageBrowserBackupUploadInput
	if err := json.Unmarshal([]byte(payload), &req); err != nil {
		return encodeResponseJSON(false, nil, fmt.Sprintf("invalid upload request: %v", err), "INVALID_INPUT")
	}
	if len(req.Files) == 0 {
		return encodeResponseJSON(false, nil, "Select at least one file to upload.", "INVALID_INPUT")
	}

	session := newBrowserUploadSession()
	seenPaths := make(map[string]struct{}, len(req.Files))

	for index, file := range req.Files {
		normalizedPath, err := normalizeBrowserUploadPath(file.RelativePath, file.Name)
		if err != nil {
			return encodeResponseJSON(false, nil, fmt.Sprintf("invalid selected file %d: %v", index+1, err), "INVALID_INPUT")
		}
		uniquePath := uniqueBrowserUploadPath(normalizedPath, seenPaths)
		browserFileToken := strings.TrimSpace(file.BrowserFileToken)
		modifiedAt := time.Now().UTC()
		if file.ModifiedAtMillis > 0 {
			modifiedAt = time.UnixMilli(file.ModifiedAtMillis).UTC()
		}

		if browserFileToken != "" && strings.TrimSpace(file.BytesBase64) == "" {
			size := file.Size
			if size < 0 {
				size = 0
			}
			session.TotalBytes += uint64(size)
			session.addBrowserFile(uniquePath, browserFileToken, size, modifiedAt)
			continue
		}

		decoded, err := base64.StdEncoding.DecodeString(strings.TrimSpace(file.BytesBase64))
		if err != nil {
			return encodeResponseJSON(false, nil, fmt.Sprintf("decode %q: %v", uniquePath, err), "INVALID_INPUT")
		}
		if file.Size >= 0 && int64(len(decoded)) != file.Size {
			return encodeResponseJSON(false, nil, fmt.Sprintf("selected file %q changed while reading; please pick it again", uniquePath), "SIZE_MISMATCH")
		}
		session.TotalBytes += uint64(len(decoded))
		if session.TotalBytes > maxBrowserBackupUploadBytes {
			return encodeResponseJSON(false, nil, fmt.Sprintf("selected files exceed the browser upload limit (%d bytes max)", maxBrowserBackupUploadBytes), "UPLOAD_TOO_LARGE")
		}
		session.addFile(uniquePath, decoded, modifiedAt)
	}

	if session.TotalFiles == 0 {
		return encodeResponseJSON(false, nil, "Select at least one file to upload.", "INVALID_INPUT")
	}

	storeBrowserUploadSession(session)
	return encodeResponseJSON(true, map[string]interface{}{
		"session_id":  session.ID,
		"sources":     session.Sources,
		"total_files": session.TotalFiles,
		"total_bytes": session.TotalBytes,
	}, "", "")
}

func createBackupUploadSessionFromJSON(payload string) string {
	build := &browserUploadBuildSession{
		CreatedAt: time.Now().UTC(),
		Files:     map[string]*browserUploadBuildFile{},
		SeenPaths: map[string]struct{}{},
	}
	storeBrowserUploadBuildSession(build)
	return encodeResponseJSON(true, map[string]interface{}{
		"session_id": build.ID,
	}, "", "")
}

func appendBackupUploadChunkFromJSON(payload string) string {
	var req appendBrowserBackupUploadChunkInput
	if err := json.Unmarshal([]byte(payload), &req); err != nil {
		return encodeResponseJSON(false, nil, fmt.Sprintf("invalid upload chunk request: %v", err), "INVALID_INPUT")
	}
	if strings.TrimSpace(req.SessionID) == "" {
		return encodeResponseJSON(false, nil, "session_id is required", "INVALID_INPUT")
	}
	if strings.TrimSpace(req.FileID) == "" {
		return encodeResponseJSON(false, nil, "file_id is required", "INVALID_INPUT")
	}
	if req.Offset < 0 {
		return encodeResponseJSON(false, nil, "offset must be non-negative", "INVALID_INPUT")
	}

	decoded, err := base64.StdEncoding.DecodeString(strings.TrimSpace(req.BytesBase64))
	if err != nil {
		return encodeResponseJSON(false, nil, fmt.Sprintf("decode upload chunk: %v", err), "INVALID_INPUT")
	}

	browserUploadSessionsMu.Lock()
	build, ok := browserUploadBuilds[strings.TrimSpace(req.SessionID)]
	if !ok {
		browserUploadSessionsMu.Unlock()
		return encodeResponseJSON(false, nil, "selected browser files are no longer available; choose them again and retry", "UPLOAD_SESSION_EXPIRED")
	}

	file, ok := build.Files[req.FileID]
	if !ok {
		if req.Offset != 0 {
			browserUploadSessionsMu.Unlock()
			return encodeResponseJSON(false, nil, "first chunk offset must be zero", "INVALID_INPUT")
		}
		normalizedPath, err := normalizeBrowserUploadPath(req.RelativePath, req.Name)
		if err != nil {
			browserUploadSessionsMu.Unlock()
			return encodeResponseJSON(false, nil, err.Error(), "INVALID_INPUT")
		}
		uniquePath := uniqueBrowserUploadPath(normalizedPath, build.SeenPaths)
		modifiedAt := build.CreatedAt
		if req.ModifiedAtMillis > 0 {
			modifiedAt = time.UnixMilli(req.ModifiedAtMillis).UTC()
		}
		file = &browserUploadBuildFile{
			FileID:       req.FileID,
			Path:         uniquePath,
			ExpectedSize: req.Size,
			ModifiedAt:   modifiedAt,
		}
		build.Files[req.FileID] = file
		build.Order = append(build.Order, req.FileID)
	} else {
		if file.Finalized {
			browserUploadSessionsMu.Unlock()
			return encodeResponseJSON(false, nil, "file upload is already complete", "INVALID_INPUT")
		}
		if file.ExpectedSize != req.Size {
			browserUploadSessionsMu.Unlock()
			return encodeResponseJSON(false, nil, "file size changed while uploading; please choose it again", "SIZE_MISMATCH")
		}
	}

	if req.Offset != int64(len(file.Content)) {
		browserUploadSessionsMu.Unlock()
		return encodeResponseJSON(false, nil, "upload chunk offset is out of sync; please retry the backup", "INVALID_INPUT")
	}

	file.Content = append(file.Content, decoded...)
	build.TotalBytes += uint64(len(decoded))
	if file.ExpectedSize >= 0 && int64(len(file.Content)) > file.ExpectedSize {
		browserUploadSessionsMu.Unlock()
		return encodeResponseJSON(false, nil, "file grew while uploading; please choose it again", "SIZE_MISMATCH")
	}
	if req.FinalChunk {
		if file.ExpectedSize >= 0 && int64(len(file.Content)) != file.ExpectedSize {
			browserUploadSessionsMu.Unlock()
			return encodeResponseJSON(false, nil, "file changed while uploading; please choose it again", "SIZE_MISMATCH")
		}
		file.Finalized = true
	}
	currentBytes := len(file.Content)
	finalized := file.Finalized
	browserUploadSessionsMu.Unlock()

	return encodeResponseJSON(true, map[string]interface{}{
		"session_id":     strings.TrimSpace(req.SessionID),
		"file_id":        strings.TrimSpace(req.FileID),
		"received_bytes": currentBytes,
		"finalized":      finalized,
	}, "", "")
}

func finishBackupUploadSessionFromJSON(payload string) string {
	var req browserUploadBuildSessionIDInput
	if err := json.Unmarshal([]byte(payload), &req); err != nil {
		return encodeResponseJSON(false, nil, fmt.Sprintf("invalid upload finalize request: %v", err), "INVALID_INPUT")
	}
	if strings.TrimSpace(req.SessionID) == "" {
		return encodeResponseJSON(false, nil, "session_id is required", "INVALID_INPUT")
	}

	browserUploadSessionsMu.Lock()
	build, ok := browserUploadBuilds[strings.TrimSpace(req.SessionID)]
	if !ok {
		browserUploadSessionsMu.Unlock()
		return encodeResponseJSON(false, nil, "selected browser files are no longer available; choose them again and retry", "UPLOAD_SESSION_EXPIRED")
	}
	delete(browserUploadBuilds, strings.TrimSpace(req.SessionID))
	browserUploadSessionsMu.Unlock()

	finalSession := newBrowserUploadSession()
	finalSession.CreatedAt = build.CreatedAt
	for _, fileID := range build.Order {
		file := build.Files[fileID]
		if file == nil {
			continue
		}
		if !file.Finalized {
			return encodeResponseJSON(false, nil, fmt.Sprintf("selected file %q did not finish uploading", file.Path), "UPLOAD_INCOMPLETE")
		}
		finalSession.TotalBytes += uint64(len(file.Content))
		finalSession.addFile(file.Path, file.Content, file.ModifiedAt)
	}

	if finalSession.TotalFiles == 0 {
		return encodeResponseJSON(false, nil, "Select at least one file to upload.", "INVALID_INPUT")
	}

	storeBrowserUploadSession(finalSession)
	return encodeResponseJSON(true, map[string]interface{}{
		"session_id":  finalSession.ID,
		"sources":     finalSession.Sources,
		"total_files": finalSession.TotalFiles,
		"total_bytes": finalSession.TotalBytes,
	}, "", "")
}

func discardBackupUploadSessionFromJSON(payload string) string {
	var req browserUploadBuildSessionIDInput
	if err := json.Unmarshal([]byte(payload), &req); err != nil {
		return encodeResponseJSON(false, nil, fmt.Sprintf("invalid upload discard request: %v", err), "INVALID_INPUT")
	}
	browserUploadSessionsMu.Lock()
	delete(browserUploadBuilds, strings.TrimSpace(req.SessionID))
	browserUploadSessionsMu.Unlock()
	return encodeResponseJSON(true, map[string]bool{"discarded": true}, "", "")
}

func backupFromJSON(payload string) string {
	var req backupRequest
	if err := json.Unmarshal([]byte(payload), &req); err != nil {
		return encodeResponseJSON(false, nil, fmt.Sprintf("invalid backup request: %v", err), "INVALID_INPUT")
	}

	sessionID := strings.TrimSpace(req.BrowserUploadSessionID)
	if sessionID == "" {
		return encodeResponseJSON(false, nil, "browser_upload_session_id is required in the web build", "INVALID_INPUT")
	}
	session, ok := loadBrowserUploadSession(sessionID)
	if !ok {
		return encodeResponseJSON(false, nil, "selected browser files are no longer available; choose them again and retry", "UPLOAD_SESSION_EXPIRED")
	}
	defer removeBrowserUploadSession(sessionID)

	return runBrowserBackup(req, session)
}

func runBrowserBackup(req backupRequest, session *browserUploadSession) (response string) {
	// Only one backup can update the shared repository and progress state.
	if !backupMu.TryLock() {
		return encodeResponseJSON(false, nil, "a backup is already running", "BACKUP_BUSY")
	}
	defer backupMu.Unlock()

	cancelCtx, finish := cancellable(context.Background(), opcancel.Backup)
	defer func() { response = finish(response) }()
	// As in the engine: until the archiver starts a cancel aborts at once;
	// then it stops the archiver gracefully, keeping what was uploaded.
	ctx, abort := context.WithCancel(context.WithoutCancel(cancelCtx))
	defer abort()
	stopAborting := context.AfterFunc(cancelCtx, abort)
	beginBackupProgress("starting")
	snapshotTime := time.Now().UTC()
	hostname := "browser-upload"

	sources, err := session.resolveSources(req.Sources)
	if err != nil {
		finishBackupProgress("failed", nil)
		return encodeResponseJSON(false, nil, err.Error(), "INVALID_INPUT")
	}
	if len(sources) == 0 {
		finishBackupProgress("failed", nil)
		return encodeResponseJSON(false, nil, "Select at least one uploaded file.", "INVALID_INPUT")
	}
	if strings.TrimSpace(req.Password) == "" {
		finishBackupProgress("failed", nil)
		return encodeResponseJSON(false, nil, "Password must not be empty.", "INVALID_INPUT")
	}

	fileSystem := &browserUploadFileSystem{session: session}
	backupWarnings := &resticops.Warnings{}
	filters, err := resticops.BuildBackupFilters(browserBackupFilterRequest(req), sources, resticops.BackupFilterEnv{
		FS: fileSystem,
		NormalizePaths: func(values []string) ([]string, error) {
			return normalizeBrowserPaths(values, fileSystem)
		},
		RejectPaths: func(paths []string) client_adapter.RejectByNameFunc {
			return makeBrowserExcludePathRejector(paths, fileSystem)
		},
		Warnings: backupWarnings,
	})
	selectByName, selectByInfo := filters.SelectByName, filters.Select
	if err != nil {
		finishBackupProgress("failed", nil)
		return encodeResponseJSON(false, nil, fmt.Sprintf("invalid backup filters: %v", err), "INVALID_FILTERS")
	}
	preflight, inspectErr := resticops.InspectBackupSources(cancelCtx, fileSystem, sources, selectByName, selectByInfo)
	if inspectErr != nil {
		if cancelCtx.Err() != nil {
			finishBackupProgress("cancelled", nil)
			return encodeResponseJSON(false, nil, "backup cancelled", "CANCELLED")
		}
		finishBackupProgress("failed", nil)
		return encodeResponseJSON(false, nil, fmt.Sprintf("inspect selected files: %v", inspectErr), "SOURCE_UNREADABLE")
	}
	if cancelCtx.Err() != nil {
		finishBackupProgress("cancelled", nil)
		return encodeResponseJSON(false, nil, "backup cancelled", "CANCELLED")
	}
	if len(preflight.Unreadable) > 0 {
		finishBackupProgress("failed", nil)
		return encodeResponseJSON(false, map[string]interface{}{"unreadable": preflight.Unreadable},
			"cannot read selected files: "+resticops.DescribeUnreadable(preflight.Unreadable), "SOURCE_UNREADABLE")
	}
	if data, msg, stop := preflight.EmptyStop(sources); stop {
		finishBackupProgress("failed", nil)
		return encodeResponseJSON(false, data, msg, "SOURCE_EMPTY")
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
		finishBackupProgress("failed", nil)
		return encodeResticErrorJSON(err, err.Error(), "REPO_ERROR")
	}
	if !req.DryRun {
		unlock, lockedCtx, err := resticops.LockForBackup(ctx, repo)
		if err != nil {
			finishBackupProgress("failed", nil)
			return encodeResticErrorJSON(err, err.Error(), resticops.Code(err, "REPO_ERROR"))
		}
		defer unlock()
		ctx = lockedCtx
	}

	mutateBackupProgress(func(progress *backupProgressState) {
		progress.Phase = "scanning"
	})
	totalFiles, totalBytes := scanBrowserBackupSources(fileSystem, sources, selectByName, selectByInfo)
	mutateBackupProgress(func(progress *backupProgressState) {
		progress.Phase = "archiving"
		progress.TotalFiles = totalFiles
		progress.TotalBytes = totalBytes
	})

	archiver := client_adapter.NewArchiver(repo, fileSystem, client_adapter.ArchiverOptions{})
	archiver.SelectByName = selectByName
	archiver.Select = selectByInfo

	skipped := resticops.NewSkippedList()
	var rootIssue *resticops.SourceIssue
	archiver.Error = func(file string, err error) error {
		if issue := resticops.HandleArchiverError(fileSystem, file, err, sources, skipped); issue != nil {
			rootIssue = issue
			return resticops.ErrSourceUnreadable
		}
		return nil
	}
	archiver.CompleteItem = func(item string, action client_adapter.ItemAction, stats client_adapter.ItemStats, d time.Duration) {
		switch action {
		case client_adapter.ActionFileNew, client_adapter.ActionFileUnchanged, client_adapter.ActionFileModified:
			mutateBackupProgress(func(progress *backupProgressState) {
				progress.Phase = "archiving"
				progress.FilesDone++
				progress.BytesDone += stats.DataSize
			})
		}
	}

	var parentSnapshot *client_adapter.Snapshot
	if req.SkipIfUnchanged {
		parentSnapshot, err = client_adapter.FindLatestSnapshotForBackup(
			ctx,
			repo,
			sources,
			trimUniqueStrings(req.Tags),
			hostname,
			snapshotTime,
		)
		if err != nil {
			finishBackupProgress("failed", nil)
			return encodeResticErrorJSON(err, fmt.Sprintf("failed to find parent snapshot: %v", err), "BACKUP_ERROR")
		}
	}

	if !stopAborting() {
		finishBackupProgress("cancelled", nil)
		return encodeResponseJSON(false, nil, "backup cancelled", "CANCELLED")
	}
	snapshot, id, _, err := archiver.Snapshot(ctx, sources, client_adapter.SnapshotOptions{
		Time:            snapshotTime,
		BackupStart:     snapshotTime,
		Hostname:        hostname,
		ProgramVersion:  "syncter wasm upload",
		Tags:            trimUniqueStrings(req.Tags),
		ExcludesFunc:    filters.Excludes,
		ParentSnapshot:  parentSnapshot,
		SkipIfUnchanged: req.SkipIfUnchanged,
		Stop:            cancelCtx,
	})
	if rootIssue != nil || errors.Is(err, resticops.ErrSourceUnreadable) {
		finishBackupProgress("failed", nil)
		issues := []resticops.SourceIssue{}
		if rootIssue != nil {
			issues = append(issues, *rootIssue)
		}
		return encodeResponseJSON(false, map[string]interface{}{"unreadable": issues},
			"cannot read selected files: "+resticops.DescribeUnreadable(issues), "SOURCE_UNREADABLE")
	}
	if err == nil && snapshot != nil && !req.DryRun {
		err = resticops.RequireRepository(ctx, repo)
	}
	if err != nil {
		finishBackupProgress("failed", nil)
		return encodeResticErrorJSON(err, fmt.Sprintf("backup failed: %v", err), resticops.Code(err, "BACKUP_ERROR"))
	}

	backupData := map[string]interface{}{
		"snapshot_id":        id.String(),
		"size":               0,
		"files":              0,
		"dry_run":            req.DryRun,
		"skip_if_unchanged":  req.SkipIfUnchanged,
		"tags":               trimUniqueStrings(req.Tags),
		"sources":            sources,
		"effective_excludes": filters.Excludes(),
		"compression":        strings.TrimSpace(req.Compression),
	}
	if problems := backupWarnings.Problems(); len(problems) > 0 {
		backupData["ignore_problems"] = problems
		if count := backupWarnings.ProblemCount(); count > len(problems) {
			backupData["ignore_problems_count"] = count
		}
	}

	if snapshot == nil {
		backupData["snapshot_id"] = ""
		backupData["snapshot_skipped"] = true
		backupData["message"] = "No changes detected, snapshot creation skipped."
		resticops.AppendSourceReport(backupData, preflight, skipped)
		percentDone := 1.0
		finishBackupProgress("done", &percentDone)
		if skipped.Count() > 0 {
			return encodeResponseWithExitCodeJSON(true, backupData,
				fmt.Sprintf("backup completed with files skipped: %d", skipped.Count()),
				"INCOMPLETE_SOURCE_DATA", client_adapter.ResticExitIncompleteSourceData)
		}
		return encodeResponseJSON(true, backupData, "", "")
	}

	backupData["snapshot_skipped"] = false
	if snapshot.Summary != nil {
		backupData["size"] = snapshot.Summary.TotalBytesProcessed
		backupData["files"] = snapshot.Summary.TotalFilesProcessed
		backupData["data_added"] = snapshot.Summary.DataAdded
		mutateBackupProgress(func(progress *backupProgressState) {
			progress.TotalFiles = uint64(snapshot.Summary.TotalFilesProcessed)
			progress.TotalBytes = snapshot.Summary.TotalBytesProcessed
			progress.FilesDone = uint64(snapshot.Summary.TotalFilesProcessed)
			progress.BytesDone = snapshot.Summary.TotalBytesProcessed
		})
	}

	if !req.DryRun {
		invalidateConnectedRepositoryState()
	}

	resticops.AppendSourceReport(backupData, preflight, skipped)
	warnings := backupWarnings.List()
	if len(warnings) > 0 {
		backupData["warnings"] = warnings
	}
	if skipped.Count() > 0 {
		percentDone := 1.0
		finishBackupProgress("done", &percentDone)
		return encodeResponseWithExitCodeJSON(
			true,
			backupData,
			fmt.Sprintf("backup completed with files skipped: %d", skipped.Count()),
			"INCOMPLETE_SOURCE_DATA",
			client_adapter.ResticExitIncompleteSourceData,
		)
	}
	if len(warnings) > 0 {
		percentDone := 1.0
		finishBackupProgress("warning", &percentDone)
		// The version is saved, so this is a success, as with skipped files.
		return encodeResponseWithExitCodeJSON(
			true,
			backupData,
			fmt.Sprintf("backup completed with warnings: %s", warnings[0]),
			"INCOMPLETE_SOURCE_DATA",
			client_adapter.ResticExitIncompleteSourceData,
		)
	}

	percentDone := 1.0
	finishBackupProgress("done", &percentDone)
	return encodeResponseJSON(true, backupData, "", "")
}

func scanBrowserBackupSources(
	fileSystem client_adapter.FileSystem,
	targets []string,
	selectByName client_adapter.SelectByNameFunc,
	selectByInfo client_adapter.SelectFunc,
) (uint64, uint64) {
	scanner := client_adapter.NewScanner(fileSystem)
	scanner.SelectByName = selectByName
	scanner.Select = selectByInfo
	scanner.Error = func(item string, err error) error {
		return nil
	}

	var totalFiles uint64
	var totalBytes uint64
	scanner.Result = func(_ string, stats client_adapter.ScanStats) {
		totalFiles = uint64(stats.Files)
		totalBytes = stats.Bytes
	}

	_ = scanner.Scan(context.Background(), targets)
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

func normalizeBrowserPaths(values []string, fileSystem *browserUploadFileSystem) ([]string, error) {
	paths := trimUniqueStrings(values)
	out := make([]string, 0, len(paths))
	for _, value := range paths {
		cleaned := fileSystem.Clean(value)
		if cleaned == "." || cleaned == "" {
			return nil, fmt.Errorf("invalid path %q", value)
		}
		out = append(out, cleaned)
	}
	return out, nil
}

func makeBrowserExcludePathRejector(paths []string, fileSystem *browserUploadFileSystem) client_adapter.RejectByNameFunc {
	normalized := make([]string, 0, len(paths))
	for _, value := range paths {
		normalized = append(normalized, fileSystem.Clean(value))
	}
	return func(item string) bool {
		candidate := fileSystem.Clean(item)
		for _, excluded := range normalized {
			if candidate == excluded {
				return true
			}
			if strings.HasPrefix(candidate, excluded+fileSystem.Separator()) {
				return true
			}
		}
		return false
	}
}

func newBrowserUploadSession() *browserUploadSession {
	return &browserUploadSession{
		CreatedAt: time.Now().UTC(),
		Nodes:     map[string]*browserUploadNode{},
		nextInode: 1,
	}
}

func (session *browserUploadSession) nextNodeInode() uint64 {
	inode := session.nextInode
	session.nextInode++
	return inode
}

func (session *browserUploadSession) ensureRootNode() {
	if _, ok := session.Nodes["."]; ok {
		return
	}
	now := session.CreatedAt
	if now.IsZero() {
		now = time.Now().UTC()
	}
	session.Nodes["."] = &browserUploadNode{
		Path:    ".",
		Name:    ".",
		IsDir:   true,
		ModTime: now,
		Info:    newBrowserExtendedFileInfo(".", os.ModeDir|0o755, 0, now, session.nextNodeInode()),
	}
}

func (session *browserUploadSession) addFile(relPath string, content []byte, modifiedAt time.Time) {
	session.ensureRootNode()
	parts := splitPath(relPath)
	currentPath := "."
	currentNode := session.Nodes[currentPath]
	for index, part := range parts {
		isLeaf := index == len(parts)-1
		nextPath := part
		if currentPath != "." {
			nextPath = pathpkg.Join(currentPath, part)
		}
		node, ok := session.Nodes[nextPath]
		if !ok {
			mode := os.ModeDir | 0o755
			size := int64(0)
			data := []byte(nil)
			isDir := !isLeaf
			if isLeaf {
				mode = 0o644
				size = int64(len(content))
				data = content
				isDir = false
			}
			node = &browserUploadNode{
				Path:    nextPath,
				Name:    part,
				IsDir:   isDir,
				ModTime: modifiedAt,
				Content: data,
				Info:    newBrowserExtendedFileInfo(part, mode, size, modifiedAt, session.nextNodeInode()),
			}
			session.Nodes[nextPath] = node
			currentNode.addChild(part)
		}
		currentPath = nextPath
		currentNode = node
	}
	session.Sources = append(session.Sources, relPath)
	session.TotalFiles++
}

func (session *browserUploadSession) addBrowserFile(relPath string, browserFileToken string, size int64, modifiedAt time.Time) {
	session.ensureRootNode()
	if size < 0 {
		size = 0
	}
	parts := splitPath(relPath)
	currentPath := "."
	currentNode := session.Nodes[currentPath]
	for index, part := range parts {
		isLeaf := index == len(parts)-1
		nextPath := part
		if currentPath != "." {
			nextPath = pathpkg.Join(currentPath, part)
		}
		node, ok := session.Nodes[nextPath]
		if !ok {
			mode := os.ModeDir | 0o755
			nodeSize := int64(0)
			isDir := !isLeaf
			token := ""
			if isLeaf {
				mode = 0o644
				nodeSize = size
				isDir = false
				token = browserFileToken
			}
			node = &browserUploadNode{
				Path:             nextPath,
				Name:             part,
				IsDir:            isDir,
				ModTime:          modifiedAt,
				BrowserFileToken: token,
				Info:             newBrowserExtendedFileInfo(part, mode, nodeSize, modifiedAt, session.nextNodeInode()),
			}
			session.Nodes[nextPath] = node
			currentNode.addChild(part)
		}
		currentPath = nextPath
		currentNode = node
	}
	session.Sources = append(session.Sources, relPath)
	session.TotalFiles++
}

func (node *browserUploadNode) addChild(name string) {
	for _, existing := range node.Children {
		if existing == name {
			return
		}
	}
	node.Children = append(node.Children, name)
	sort.Strings(node.Children)
}

func newBrowserExtendedFileInfo(name string, mode os.FileMode, size int64, modTime time.Time, inode uint64) *client_adapter.ExtendedFileInfo {
	blocks := int64(0)
	if size > 0 {
		blocks = (size + 511) / 512
	}
	return &client_adapter.ExtendedFileInfo{
		Name:       name,
		Mode:       mode,
		DeviceID:   1,
		Inode:      inode,
		Links:      1,
		UID:        0,
		GID:        0,
		Device:     0,
		BlockSize:  4096,
		Blocks:     blocks,
		Size:       size,
		AccessTime: modTime,
		ModTime:    modTime,
		ChangeTime: modTime,
	}
}

func storeBrowserUploadSession(session *browserUploadSession) {
	browserUploadSessionsMu.Lock()
	defer browserUploadSessionsMu.Unlock()
	browserUploadSessionSeq++
	session.ID = fmt.Sprintf("browser-upload-%d-%d", time.Now().UnixNano(), browserUploadSessionSeq)
	browserUploadSessions[session.ID] = session
}

func storeBrowserUploadBuildSession(session *browserUploadBuildSession) {
	browserUploadSessionsMu.Lock()
	defer browserUploadSessionsMu.Unlock()
	browserUploadSessionSeq++
	session.ID = fmt.Sprintf("browser-upload-build-%d-%d", time.Now().UnixNano(), browserUploadSessionSeq)
	browserUploadBuilds[session.ID] = session
}

func loadBrowserUploadSession(sessionID string) (*browserUploadSession, bool) {
	browserUploadSessionsMu.RLock()
	defer browserUploadSessionsMu.RUnlock()
	session, ok := browserUploadSessions[sessionID]
	return session, ok
}

func removeBrowserUploadSession(sessionID string) {
	browserUploadSessionsMu.Lock()
	delete(browserUploadSessions, sessionID)
	browserUploadSessionsMu.Unlock()
}

func normalizeBrowserUploadPath(relativePath, fallbackName string) (string, error) {
	value := strings.TrimSpace(relativePath)
	if value == "" {
		value = strings.TrimSpace(fallbackName)
	}
	value = strings.ReplaceAll(value, "\\", "/")
	value = strings.TrimPrefix(value, "./")
	value = strings.TrimLeft(value, "/")
	if value == "" {
		return "", fmt.Errorf("file name is required")
	}
	cleaned := pathpkg.Clean(value)
	if cleaned == "." || cleaned == "" || cleaned == "/" {
		return "", fmt.Errorf("file path is empty")
	}
	if cleaned == ".." || strings.HasPrefix(cleaned, "../") {
		return "", fmt.Errorf("parent-relative paths are not allowed")
	}
	return cleaned, nil
}

func uniqueBrowserUploadPath(candidate string, seen map[string]struct{}) string {
	if _, ok := seen[candidate]; !ok {
		seen[candidate] = struct{}{}
		return candidate
	}
	dir := pathpkg.Dir(candidate)
	if dir == "." {
		dir = ""
	}
	base := pathpkg.Base(candidate)
	ext := pathpkg.Ext(base)
	stem := strings.TrimSuffix(base, ext)
	for index := 2; ; index++ {
		nextBase := fmt.Sprintf("%s (%d)%s", stem, index, ext)
		next := nextBase
		if dir != "" {
			next = pathpkg.Join(dir, nextBase)
		}
		if _, ok := seen[next]; ok {
			continue
		}
		seen[next] = struct{}{}
		return next
	}
}

func (session *browserUploadSession) resolveSources(requested []string) ([]string, error) {
	if len(requested) == 0 {
		return append([]string(nil), session.Sources...), nil
	}
	resolved := make([]string, 0, len(requested))
	seen := make(map[string]struct{}, len(requested))
	for _, source := range requested {
		cleaned := (&browserUploadFileSystem{session: session}).Clean(source)
		if cleaned == "." || cleaned == "" {
			continue
		}
		if _, ok := session.Nodes[cleaned]; !ok {
			return nil, fmt.Errorf("selected file %q is no longer staged", cleaned)
		}
		if _, ok := seen[cleaned]; ok {
			continue
		}
		seen[cleaned] = struct{}{}
		resolved = append(resolved, cleaned)
	}
	return resolved, nil
}

func (fs *browserUploadFileSystem) lookup(path string) (*browserUploadNode, error) {
	normalized := fs.Clean(path)
	node, ok := fs.session.Nodes[normalized]
	if !ok {
		return nil, fmt.Errorf("path not found: %s", normalized)
	}
	return node, nil
}

func (fs *browserUploadFileSystem) OpenFile(name string, flag int, metadataOnly bool) (client_adapter.File, error) {
	node, err := fs.lookup(name)
	if err != nil {
		return nil, err
	}
	if flag&client_adapter.O_DIRECTORY != 0 && !node.IsDir {
		return nil, fmt.Errorf("not a directory: %s", node.Path)
	}
	openFile := &browserUploadOpenFile{node: node, readable: !metadataOnly}
	if openFile.readable && !node.IsDir {
		if node.BrowserFileToken != "" {
			openFile.offset = 0
		} else {
			openFile.reader = bytes.NewReader(node.Content)
		}
	}
	return openFile, nil
}

func (fs *browserUploadFileSystem) Lstat(name string) (*client_adapter.ExtendedFileInfo, error) {
	node, err := fs.lookup(name)
	if err != nil {
		return nil, err
	}
	return cloneBrowserExtendedFileInfo(node.Info), nil
}

func (fs *browserUploadFileSystem) Join(elem ...string) string {
	return fs.Clean(pathpkg.Join(elem...))
}

func (fs *browserUploadFileSystem) Separator() string {
	return "/"
}

func (fs *browserUploadFileSystem) Abs(path string) (string, error) {
	return fs.Clean(path), nil
}

func (fs *browserUploadFileSystem) Clean(path string) string {
	value := strings.ReplaceAll(strings.TrimSpace(path), "\\", "/")
	if value == "" || value == "/" {
		return "."
	}
	cleaned := pathpkg.Clean(value)
	cleaned = strings.TrimPrefix(cleaned, "/")
	if cleaned == "" || cleaned == "." {
		return "."
	}
	return cleaned
}

func (fs *browserUploadFileSystem) VolumeName(path string) string {
	return ""
}

func (fs *browserUploadFileSystem) IsAbs(path string) bool {
	return strings.HasPrefix(strings.TrimSpace(path), "/")
}

func (fs *browserUploadFileSystem) Dir(path string) string {
	cleaned := fs.Clean(path)
	if cleaned == "." {
		return "."
	}
	parent := pathpkg.Dir(cleaned)
	if parent == "" || parent == "." {
		return "."
	}
	return fs.Clean(parent)
}

func (fs *browserUploadFileSystem) Base(path string) string {
	cleaned := fs.Clean(path)
	if cleaned == "." {
		return "."
	}
	return pathpkg.Base(cleaned)
}

func (file *browserUploadOpenFile) MakeReadable() error {
	if file.readable {
		panic("file is already readable")
	}
	file.readable = true
	if !file.node.IsDir {
		if file.node.BrowserFileToken != "" {
			file.offset = 0
			file.buffer = nil
			file.bufferPos = 0
		} else {
			file.reader = bytes.NewReader(file.node.Content)
		}
	}
	return nil
}

func (file *browserUploadOpenFile) Read(p []byte) (int, error) {
	if file.closed {
		return 0, io.EOF
	}
	if file.node.IsDir {
		return 0, io.EOF
	}
	if !file.readable {
		return 0, fmt.Errorf("file is not readable")
	}
	if file.node.BrowserFileToken != "" {
		return file.readFromBrowserUploadToken(p)
	}
	if file.reader == nil {
		file.reader = bytes.NewReader(file.node.Content)
	}
	return file.reader.Read(p)
}

func (file *browserUploadOpenFile) readFromBrowserUploadToken(p []byte) (int, error) {
	if len(p) == 0 {
		return 0, nil
	}

	totalRead := 0
	for len(p) > 0 {
		if file.bufferPos < len(file.buffer) {
			copied := copy(p, file.buffer[file.bufferPos:])
			file.bufferPos += copied
			totalRead += copied
			p = p[copied:]
			if len(p) == 0 {
				return totalRead, nil
			}
			continue
		}

		chunkLength := len(p)
		if chunkLength < browserUploadReadChunkSize {
			chunkLength = browserUploadReadChunkSize
		}
		chunk, err := readBrowserUploadChunkFromJS(file.node.BrowserFileToken, file.offset, chunkLength)
		if err != nil {
			if totalRead > 0 {
				return totalRead, err
			}
			return 0, err
		}
		if len(chunk) == 0 {
			if totalRead > 0 {
				return totalRead, nil
			}
			return 0, io.EOF
		}

		file.offset += int64(len(chunk))
		file.buffer = chunk
		file.bufferPos = 0
	}

	return totalRead, nil
}

func (file *browserUploadOpenFile) Close() error {
	file.closed = true
	return nil
}

func (file *browserUploadOpenFile) Readdirnames(n int) ([]string, error) {
	if !file.node.IsDir {
		return nil, fmt.Errorf("not a directory: %s", file.node.Path)
	}
	if file.dirOffset >= len(file.node.Children) {
		return nil, io.EOF
	}
	if n <= 0 || file.dirOffset+n > len(file.node.Children) {
		n = len(file.node.Children) - file.dirOffset
	}
	start := file.dirOffset
	file.dirOffset += n
	entries := append([]string(nil), file.node.Children[start:file.dirOffset]...)
	if file.dirOffset >= len(file.node.Children) {
		return entries, io.EOF
	}
	return entries, nil
}

func (file *browserUploadOpenFile) Stat() (*client_adapter.ExtendedFileInfo, error) {
	return cloneBrowserExtendedFileInfo(file.node.Info), nil
}

func (file *browserUploadOpenFile) ToNode(ignoreXattrListError bool, warnf func(format string, args ...any)) (*client_adapter.Node, error) {
	info := cloneBrowserExtendedFileInfo(file.node.Info)
	nodeType := client_adapter.NodeTypeFile
	if file.node.IsDir {
		nodeType = client_adapter.NodeTypeDir
	}
	return &client_adapter.Node{
		Path:       file.node.Path,
		Name:       file.node.Name,
		Type:       nodeType,
		Mode:       info.Mode,
		ModTime:    info.ModTime,
		AccessTime: info.AccessTime,
		ChangeTime: info.ChangeTime,
		UID:        info.UID,
		GID:        info.GID,
		Inode:      info.Inode,
		DeviceID:   info.DeviceID,
		Links:      info.Links,
		Size:       uint64(max(0, int(info.Size))),
	}, nil
}

func cloneBrowserExtendedFileInfo(info *client_adapter.ExtendedFileInfo) *client_adapter.ExtendedFileInfo {
	if info == nil {
		return nil
	}
	clone := *info
	return &clone
}

type browserUploadPromiseResult struct {
	value js.Value
	err   error
}

func readBrowserUploadChunkFromJS(token string, offset int64, length int) (_ []byte, err error) {
	defer func() {
		if recovered := recover(); recovered != nil {
			err = fmt.Errorf("browser upload read failed: %v", recovered)
		}
	}()

	bridge := js.Global().Get("syncterBrowserUploads")
	if bridge.IsUndefined() || bridge.IsNull() {
		return nil, fmt.Errorf("browser upload bridge is not available")
	}

	promise := bridge.Call("readChunk", token, offset, length)
	value, err := awaitBrowserUploadPromise(promise)
	if err != nil {
		return nil, err
	}
	if value.IsUndefined() || value.IsNull() {
		return []byte{}, nil
	}

	byteLength := value.Get("byteLength")
	if byteLength.IsUndefined() || byteLength.IsNull() {
		return nil, fmt.Errorf("browser upload bridge returned an invalid chunk")
	}
	size := byteLength.Int()
	if size <= 0 {
		return []byte{}, nil
	}

	data := make([]byte, size)
	copied := js.CopyBytesToGo(data, value)
	if copied < size {
		data = data[:copied]
	}
	return data, nil
}

func awaitBrowserUploadPromise(promise js.Value) (js.Value, error) {
	if promise.IsUndefined() || promise.IsNull() {
		return js.Undefined(), fmt.Errorf("browser upload bridge did not return a promise")
	}

	resultCh := make(chan browserUploadPromiseResult, 1)
	var resolveFn js.Func
	var rejectFn js.Func
	resolveFn = js.FuncOf(func(this js.Value, args []js.Value) any {
		value := js.Undefined()
		if len(args) > 0 {
			value = args[0]
		}
		resultCh <- browserUploadPromiseResult{value: value}
		return nil
	})
	rejectFn = js.FuncOf(func(this js.Value, args []js.Value) any {
		message := "browser upload read failed"
		if len(args) > 0 {
			message = browserUploadJSValueString(args[0])
		}
		resultCh <- browserUploadPromiseResult{err: fmt.Errorf("%s", message)}
		return nil
	})
	promise.Call("then", resolveFn, rejectFn)
	result := <-resultCh
	resolveFn.Release()
	rejectFn.Release()
	return result.value, result.err
}

func browserUploadJSValueString(value js.Value) string {
	if value.IsUndefined() || value.IsNull() {
		return "browser upload read failed"
	}
	message := value.Get("message")
	if message.Type() == js.TypeString {
		return message.String()
	}
	if value.Type() == js.TypeString {
		return value.String()
	}
	toString := value.Get("toString")
	if toString.Type() == js.TypeFunction {
		stringValue := toString.Invoke()
		if stringValue.Type() == js.TypeString {
			return stringValue.String()
		}
	}
	return "browser upload read failed"
}

func browserBackupFilterRequest(req backupRequest) resticops.BackupFilterRequest {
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
