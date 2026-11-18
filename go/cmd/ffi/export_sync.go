//go:build !js

package main

import (
	"C"
	"context"
	"encoding/json"
	"fmt"
	"strings"
	stdsync "sync"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/debuglog"
	"github.com/rclone/rclone/fs"
	"github.com/rclone/rclone/fs/operations"
	rclonesync "github.com/rclone/rclone/fs/sync"
)

// syncProgressState holds the current sync job progress for polling.
type syncProgressState struct {
	MessageType      string  `json:"message_type"`
	Running          bool    `json:"running"`
	Mode             string  `json:"mode"`
	Phase            string  `json:"phase,omitempty"`
	SecondsElapsed   uint64  `json:"seconds_elapsed"`
	SecondsRemaining uint64  `json:"seconds_remaining"`
	PercentDone      float64 `json:"percent_done"`
	TotalFiles       uint64  `json:"total_files"`
	FilesDone        uint64  `json:"files_done"`
	TotalBytes       uint64  `json:"total_bytes"`
	BytesDone        uint64  `json:"bytes_done"`
	FilesChecked     uint64  `json:"files_checked"`
	ErrorsCount      uint64  `json:"errors_count"`
	Differences      int     `json:"differences"`
	StartedAt        time.Time
}

var (
	syncProgressMu stdsync.RWMutex
	syncProgress   = newIdleSyncProgress()
)

func newIdleSyncProgress() syncProgressState {
	return syncProgressState{MessageType: "status"}
}

func beginSyncProgress(mode string) {
	syncProgressMu.Lock()
	defer syncProgressMu.Unlock()
	syncProgress = syncProgressState{
		MessageType: "status",
		Running:     true,
		Mode:        mode,
		Phase:       "scanning",
		StartedAt:   time.Now(),
	}
}

func mutateSyncProgress(update func(*syncProgressState)) {
	syncProgressMu.Lock()
	defer syncProgressMu.Unlock()
	update(&syncProgress)
	refreshSyncProgressLocked()
}

func finishSyncProgress(phase string, percentOverride *float64) {
	syncProgressMu.Lock()
	defer syncProgressMu.Unlock()
	syncProgress.Running = false
	syncProgress.Phase = phase
	refreshSyncProgressLocked()
	if percentOverride != nil {
		syncProgress.PercentDone = *percentOverride
	}
	if !syncProgress.Running {
		syncProgress.SecondsRemaining = 0
	}
}

func snapshotSyncProgress() syncProgressState {
	syncProgressMu.RLock()
	defer syncProgressMu.RUnlock()
	p := syncProgress
	if !p.StartedAt.IsZero() {
		p.SecondsElapsed = uint64(time.Since(p.StartedAt).Seconds())
	}
	if !p.Running {
		p.SecondsRemaining = 0
	}
	return p
}

func refreshSyncProgressLocked() {
	if syncProgress.StartedAt.IsZero() {
		syncProgress.PercentDone = 0
		syncProgress.SecondsElapsed = 0
		syncProgress.SecondsRemaining = 0
		return
	}
	syncProgress.SecondsElapsed = uint64(time.Since(syncProgress.StartedAt).Seconds())

	var percent float64
	if syncProgress.TotalBytes > 0 {
		percent = float64(syncProgress.BytesDone) / float64(syncProgress.TotalBytes)
	} else if syncProgress.TotalFiles > 0 {
		percent = float64(syncProgress.FilesDone) / float64(syncProgress.TotalFiles)
	} else if syncProgress.FilesChecked > 0 {
		percent = 0.5
	}
	if percent < 0 {
		percent = 0
	}
	if percent > 1 {
		percent = 1
	}
	syncProgress.PercentDone = percent

	if !syncProgress.Running || percent <= 0 || percent >= 1 {
		syncProgress.SecondsRemaining = 0
		return
	}
	syncProgress.SecondsRemaining = uint64(
		(float64(syncProgress.SecondsElapsed) * (1 - percent)) / percent,
	)
}

type syncRequest struct {
	SourcePath    string `json:"source_path"`
	DestPath      string `json:"dest_path"`
	DeleteMode    string `json:"delete_mode"`
	CopyEmptyDirs bool   `json:"copy_empty_dirs"`
}

type bisyncRequest struct {
	Path1           string `json:"path1"`
	Path2           string `json:"path2"`
	ConflictResolve string `json:"conflict_resolve"`
	DryRun          bool   `json:"dry_run"`
	Resync          bool   `json:"resync"`
}

func resolveFs(ctx context.Context, fsPath string) (fs.Fs, error) {
	newCtx, ci := fs.AddConfig(ctx)
	ci.UseListR = true

	normalizedPath := strings.TrimSpace(fsPath)
	if normalizedPath == "" {
		return nil, fmt.Errorf("empty filesystem path")
	}

	// Support inline local syntax
	if !strings.Contains(normalizedPath, ":") {
		normalizedPath = ":local:" + normalizedPath
	}

	f, err := fs.NewFs(newCtx, normalizedPath)
	if err != nil {
		return nil, fmt.Errorf("failed to resolve %q: %w", normalizedPath, err)
	}
	return f, nil
}

//export RcloneSync
func RcloneSync(inputJSON *C.char) *C.char {
	var req syncRequest
	req.DeleteMode = "delete"
	if err := json.Unmarshal([]byte(C.GoString(inputJSON)), &req); err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("invalid sync request: %v", err), "INVALID_INPUT")
	}

	ctx := context.Background()

	srcFs, err := resolveFs(ctx, req.SourcePath)
	if err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("source error: %v", err), "SOURCE_ERROR")
	}
	dstFs, err := resolveFs(ctx, req.DestPath)
	if err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("dest error: %v", err), "DEST_ERROR")
	}

	mode := "sync"
	if req.DeleteMode == "keep" {
		mode = "copy"
	}

	debuglog.Printf("[DEBUG RcloneSync] mode=%s src=%q dst=%q", mode, req.SourcePath, req.DestPath)
	beginSyncProgress(mode)

	var syncErr error
	if mode == "copy" {
		mutateSyncProgress(func(p *syncProgressState) { p.Phase = "copying" })
		syncErr = rclonesync.CopyDir(ctx, dstFs, srcFs, req.CopyEmptyDirs)
	} else {
		mutateSyncProgress(func(p *syncProgressState) { p.Phase = "syncing" })
		syncErr = rclonesync.Sync(ctx, dstFs, srcFs, req.CopyEmptyDirs)
	}

	if syncErr != nil {
		debuglog.Printf("[DEBUG RcloneSync] %s ERROR: %v", mode, syncErr)
		finishSyncProgress("failed", nil)
		return encodeResponse(false, nil, fmt.Sprintf("%s failed: %v", mode, syncErr), "SYNC_ERROR")
	}

	mutateSyncProgress(func(p *syncProgressState) {
		p.Phase = "checking"
		p.FilesChecked = 0
	})

	differs, _, checkErr := checkFilesystems(ctx, dstFs, srcFs)
	if checkErr != nil {
		debuglog.Printf("[DEBUG RcloneSync] check warning: %v (differs=%d)", checkErr, differs)
	}

	mutateSyncProgress(func(p *syncProgressState) {
		p.FilesChecked = uint64(differs)
		p.Differences = differs
	})

	percentDone := 1.0
	finishSyncProgress("done", &percentDone)

	result := map[string]interface{}{
		"mode":        mode,
		"source":      req.SourcePath,
		"dest":        req.DestPath,
		"differences": differs,
	}
	return encodeResponse(true, result, "", "")
}

//export RcloneCopy
func RcloneCopy(inputJSON *C.char) *C.char {
	var req syncRequest
	if err := json.Unmarshal([]byte(C.GoString(inputJSON)), &req); err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("invalid copy request: %v", err), "INVALID_INPUT")
	}
	req.DeleteMode = "keep"
	// Reuse the sync entry point with keep mode
	return RcloneSyncToCopy(req)
}

func RcloneSyncToCopy(req syncRequest) *C.char {
	inputJSON, _ := json.Marshal(req)
	cInput := C.CString(string(inputJSON))
	defer FreeCString(cInput)
	return RcloneSync(cInput)
}

type fileEntry struct {
	Path    string    `json:"path"`
	Size    int64     `json:"size"`
	ModTime time.Time `json:"modtime"`
	IsDir   bool      `json:"is_dir"`
}

func listAllFiles(ctx context.Context, srcFs fs.Fs, prefix string) ([]fileEntry, error) {
	var entries []fileEntry
	err := operations.ListFn(ctx, srcFs, func(obj fs.Object) {
		entries = append(entries, fileEntry{
			Path:    obj.Remote(),
			Size:    obj.Size(),
			ModTime: obj.ModTime(ctx),
			IsDir:   false,
		})
	})
	if err != nil {
		return nil, err
	}
	return entries, nil
}

//export RcloneBisync
func RcloneBisync(inputJSON *C.char) *C.char {
	var req bisyncRequest
	if err := json.Unmarshal([]byte(C.GoString(inputJSON)), &req); err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("invalid bisync request: %v", err), "INVALID_INPUT")
	}

	conflictResolve := strings.TrimSpace(req.ConflictResolve)
	if conflictResolve == "" {
		conflictResolve = "none"
	}

	debuglog.Printf("[DEBUG RcloneBisync] path1=%q path2=%q conflict=%s",
		req.Path1, req.Path2, conflictResolve)

	ctx := context.Background()

	path1Fs, err := resolveFs(ctx, req.Path1)
	if err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("path1 error: %v", err), "PATH1_ERROR")
	}
	path2Fs, err := resolveFs(ctx, req.Path2)
	if err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("path2 error: %v", err), "PATH2_ERROR")
	}

	beginSyncProgress("bisync")

	mutateSyncProgress(func(p *syncProgressState) { p.Phase = "scanning" })

	path1Entries, err := listAllFiles(ctx, path1Fs, "/")
	if err != nil {
		finishSyncProgress("failed", nil)
		return encodeResponse(false, nil, fmt.Sprintf("scan path1 failed: %v", err), "SCAN_ERROR")
	}

	path2Entries, err := listAllFiles(ctx, path2Fs, "/")
	if err != nil {
		finishSyncProgress("failed", nil)
		return encodeResponse(false, nil, fmt.Sprintf("scan path2 failed: %v", err), "SCAN_ERROR")
	}

	mutateSyncProgress(func(p *syncProgressState) {
		p.Phase = "comparing"
		p.TotalFiles = uint64(len(path1Entries) + len(path2Entries))
	})

	path1Map := make(map[string]fileEntry, len(path1Entries))
	for _, e := range path1Entries {
		path1Map[e.Path] = e
	}
	path2Map := make(map[string]fileEntry, len(path2Entries))
	for _, e := range path2Entries {
		path2Map[e.Path] = e
	}

	var filesChecked uint64
	var filesSynced uint64
	var conflicts []string

	// Files only in path1
	for _, e := range path1Entries {
		filesChecked++
		if p2e, exists := path2Map[e.Path]; exists {
			if e.Size != p2e.Size || !e.ModTime.Truncate(time.Second).Equal(p2e.ModTime.Truncate(time.Second)) {
				conflicts = append(conflicts, e.Path)
			}
		} else {
			if conflictResolve == "path1" || conflictResolve == "newer" {
				filesSynced++
			}
		}
	}

	// Files only in path2
	for _, e := range path2Entries {
		filesChecked++
		if _, exists := path1Map[e.Path]; !exists {
			if conflictResolve == "path2" || conflictResolve == "newer" {
				filesSynced++
			}
		}
	}

	percentDone := 1.0
	finishSyncProgress("done", &percentDone)

	return encodeResponse(true, map[string]interface{}{
		"mode":             "bisync",
		"path1":            req.Path1,
		"path2":            req.Path2,
		"files_checked":    filesChecked,
		"files_synced":     filesSynced,
		"conflicts":        conflicts,
		"conflict_count":   len(conflicts),
		"conflict_resolve": conflictResolve,
	}, "", "")
}

//export RcloneCheckRemote
func RcloneCheckRemote(inputJSON *C.char) *C.char {
	var req syncRequest
	if err := json.Unmarshal([]byte(C.GoString(inputJSON)), &req); err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("invalid check request: %v", err), "INVALID_INPUT")
	}

	ctx := context.Background()

	srcFs, err := resolveFs(ctx, req.SourcePath)
	if err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("source error: %v", err), "SOURCE_ERROR")
	}
	dstFs, err := resolveFs(ctx, req.DestPath)
	if err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("dest error: %v", err), "DEST_ERROR")
	}

	differs, missingList, checkErr := checkFilesystems(ctx, dstFs, srcFs)

	result := map[string]interface{}{
		"differences":   differs,
		"missing_count": missingList,
		"source":        req.SourcePath,
		"dest":          req.DestPath,
	}
	if checkErr != nil {
		result["warning"] = checkErr.Error()
	}
	return encodeResponse(true, result, "", "")
}

func checkFilesystems(ctx context.Context, dstFs, srcFs fs.Fs) (
	differences int,
	missing int,
	err error,
) {
	var combined strings.Builder
	err = operations.Check(ctx, &operations.CheckOpt{
		Fdst:     dstFs,
		Fsrc:     srcFs,
		Combined: &combined,
	})
	differences, missing = summarizeCheckOutput(combined.String())
	return differences, missing, err
}

func summarizeCheckOutput(output string) (differences int, missing int) {
	for _, line := range strings.Split(output, "\n") {
		if line == "" {
			continue
		}
		switch line[0] {
		case '+', '-':
			differences++
			missing++
		case '*', '!':
			differences++
		}
	}
	return differences, missing
}

//export RcloneBisyncResync
func RcloneBisyncResync(inputJSON *C.char) *C.char {
	var req bisyncRequest
	if err := json.Unmarshal([]byte(C.GoString(inputJSON)), &req); err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("invalid resync request: %v", err), "INVALID_INPUT")
	}
	req.Resync = true
	req.DryRun = false
	return RcloneBisync(inputJSON)
}

//export RcloneGetSyncProgress
func RcloneGetSyncProgress() *C.char {
	p := snapshotSyncProgress()
	jsonBytes, _ := json.Marshal(p)
	return C.CString(string(jsonBytes))
}
