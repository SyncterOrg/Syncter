//go:build !js

package engine

import (
	"context"
	"encoding/json"
	"fmt"
	"os"
	"strings"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/debuglog"
	"github.com/SyncterOrg/Syncter/go/internal/opcancel"
	"github.com/SyncterOrg/Syncter/go/internal/resticops"
	"github.com/restic/restic/pkg/client_adapter"
)

// ============================================================================
// SNAPSHOT BROWSER EXPORTS
// ============================================================================

// RcloneListDir lists the entries of a directory inside a snapshot.
// snapshotID: full hex ID; browseDir: absolute path inside snapshot (e.g. "/" or "/home/user");
// password: repo password.
// Returns JSON array of {name, type ("file"|"dir"), size, mtime} under data.
func RcloneListDir(snapshotID string, browseDir string, password string) string {
	return rcloneListDir(context.Background(), snapshotID, browseDir, password)
}

// rcloneListDir is RcloneListDir on the repository ctx names (see repoTarget).
func rcloneListDir(ctx context.Context, snapshotID string, browseDir string, password string) string {
	startedAt := time.Now()
	sID := snapshotID
	dir := browseDir
	pwd := password

	repo, err := initRepo(ctx, pwd)
	if err != nil {
		return encodeResticError(err, err.Error(), "REPO_ERROR")
	}

	parsedID, err := client_adapter.ParseID(sID)
	if err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("invalid id: %v", err), "INVALID_ID")
	}
	sn, err := getOrLoadSnapshot(ctx, repo, sID, parsedID)
	if err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("load snapshot: %v", err), "LOAD_ERROR")
	}

	// Walk tree to the requested directory
	tree, err := loadTreeAtPath(ctx, repo, sID, sn.Tree, dir)
	if err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("list dir: %v", err), "TREE_ERROR")
	}

	requestedTreeID := *sn.Tree
	if normalizedDir := normalizeBrowsePath(dir); normalizedDir != "/" {
		parts := splitPath(normalizedDir)
		currentTreeID := *sn.Tree
		currentTree, loadErr := cachedLoadTree(ctx, repo, currentTreeID)
		if loadErr == nil {
			for _, part := range parts {
				var next *client_adapter.ID
				for _, n := range currentTree.Nodes {
					if n.Name == part && n.Type == "dir" && n.Subtree != nil {
						next = n.Subtree
						break
					}
				}
				if next == nil {
					break
				}
				requestedTreeID = *next
				currentTreeID = *next
				currentTree, loadErr = cachedLoadTree(ctx, repo, currentTreeID)
				if loadErr != nil {
					break
				}
			}
		}
	}
	debugElapsed(startedAt, "RcloneListDir", "snapshot=%q dir=%q entries=%d", sID, dir, len(tree.Nodes))
	return encodeResponse(true, directoryDataForTree(requestedTreeID, tree), "", "")
}

func RcloneExtractFile(snapshotID string, filePath string, password string) (out string) {
	sID := snapshotID
	fPath := filePath
	pwd := password
	ctx, done := operation(opcancel.Extract)
	defer func() { out = done(out) }()

	// Fast path: return previously extracted file if it still exists on disk.
	if cached, ok := lookupExtractedFile(sID, fPath); ok {
		debuglog.Printf("[DEBUG RcloneExtractFile] cache hit: %s", cached)
		return encodeResponse(true, map[string]string{"local_path": cached}, "", "")
	}

	repo, err := initRepo(ctx, pwd)
	if err != nil {
		return encodeResticError(err, err.Error(), "REPO_ERROR")
	}

	parsedID, err := client_adapter.ParseID(sID)
	if err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("invalid id: %v", err), "INVALID_ID")
	}
	sn, err := getOrLoadSnapshot(ctx, repo, sID, parsedID)
	if err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("load snapshot: %v", err), "LOAD_ERROR")
	}

	result, code, err := extractSingleFileToTemp(ctx, repo, sID, sn, fPath, "preview-*", false)
	if err != nil {
		return encodeResponse(false, nil, err.Error(), code)
	}

	debuglog.Printf("[DEBUG RcloneExtractFile] OK: blobs=%d path=%s", result.blobCount, result.path)
	return encodeResponse(true, map[string]string{"local_path": result.path}, "", "")
}

// ============================================================================
// RESTORE / EXTRACT WITH PROGRESS
// ============================================================================

func RcloneExtractFileWithProgress(inputJSON string) (out string) {
	startedAt := time.Now()
	var req struct {
		repoTarget
		SnapshotID   string `json:"snapshot_id"`
		FilePath     string `json:"file_path"`
		Password     string `json:"password"`
		ParentTreeID string `json:"parent_tree_id"`
	}
	if err := json.Unmarshal([]byte(inputJSON), &req); err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("json: %v", err), "INVALID_INPUT")
	}

	ctx, done := operation(opcancel.Extract)
	defer func() { out = done(out) }()
	ctx = req.repoTarget.context(ctx)
	sID := req.SnapshotID
	fPath := req.FilePath

	// Fast path: cache hit
	if cached, ok := lookupExtractedFile(sID, fPath); ok {
		setExtractProgressCurrentPath(fPath)
		updateExtractProgress(1, 1, 0, 0)
		setExtractProgressInactive()
		return encodeResponse(true, map[string]string{"local_path": cached}, "", "")
	}

	resetExtractProgress()
	repo, err := initRepo(ctx, req.Password)
	if err != nil {
		setExtractProgressInactive()
		return encodeResticError(err, err.Error(), "REPO_ERROR")
	}

	usedParentTreeHint := false
	if parentTreeIDText := strings.TrimSpace(req.ParentTreeID); parentTreeIDText != "" {
		parentTreeID, parseErr := client_adapter.ParseID(parentTreeIDText)
		if parseErr != nil {
			debuglog.Printf("[DEBUG RcloneExtractFileWithProgress] ignore invalid parent_tree_id=%q err=%v", parentTreeIDText, parseErr)
		} else {
			result, code, hintErr := extractSingleFileToTempFromParentTree(
				ctx,
				repo,
				sID,
				fPath,
				parentTreeID,
				"open-*",
				true,
			)
			if hintErr == nil {
				usedParentTreeHint = true
				debugElapsed(startedAt, "RcloneExtractFileWithProgress", "snapshot=%q file=%q blobs=%d parent_tree_hint=true", sID, fPath, result.blobCount)
				setExtractProgressInactive()
				return encodeResponse(true, map[string]string{"local_path": result.path}, "", "")
			}

			if code != "TREE_ERROR" && code != "NOT_FOUND" && code != "NOT_A_FILE" {
				setExtractProgressInactive()
				return encodeResponse(false, nil, hintErr.Error(), code)
			}

			debuglog.Printf("[DEBUG RcloneExtractFileWithProgress] parent tree hint fallback file=%q code=%s err=%v", fPath, code, hintErr)
		}
	}

	parsedID, err := client_adapter.ParseID(sID)
	if err != nil {
		setExtractProgressInactive()
		return encodeResponse(false, nil, fmt.Sprintf("invalid id: %v", err), "INVALID_ID")
	}
	sn, err := getOrLoadSnapshot(ctx, repo, sID, parsedID)
	if err != nil {
		setExtractProgressInactive()
		return encodeResponse(false, nil, fmt.Sprintf("load snapshot: %v", err), "LOAD_ERROR")
	}

	result, code, err := extractSingleFileToTemp(
		ctx,
		repo,
		sID,
		sn,
		fPath,
		"open-*",
		true,
	)
	if err != nil {
		setExtractProgressInactive()
		return encodeResponse(false, nil, err.Error(), code)
	}

	debugElapsed(startedAt, "RcloneExtractFileWithProgress", "snapshot=%q file=%q blobs=%d parent_tree_hint=%v", sID, fPath, result.blobCount, usedParentTreeHint)
	setExtractProgressInactive()
	return encodeResponse(true, map[string]string{"local_path": result.path}, "", "")
}

func RcloneGetExtractProgress() string {
	extractProgressMu.Lock()
	state := struct {
		Active        bool   `json:"active"`
		FilesFinished uint64 `json:"files_finished"`
		FilesTotal    uint64 `json:"files_total"`
		BytesWritten  uint64 `json:"bytes_written"`
		BytesTotal    uint64 `json:"bytes_total"`
		CurrentPath   string `json:"current_path,omitempty"`
	}{
		Active:        extractProgressState.Active,
		FilesFinished: extractProgressState.FilesFinished,
		FilesTotal:    extractProgressState.FilesTotal,
		BytesWritten:  extractProgressState.BytesWritten,
		BytesTotal:    extractProgressState.BytesTotal,
		CurrentPath:   extractProgressState.CurrentPath,
	}
	extractProgressMu.Unlock()
	return encodeResponse(true, state, "", "")
}

func RcloneExtractSelection(inputJSON string) (out string) {
	var req struct {
		repoTarget
		SnapshotID string   `json:"snapshot_id"`
		Paths      []string `json:"paths"`
		DestPath   string   `json:"dest_path"`
		Password   string   `json:"password"`
	}
	if err := json.Unmarshal([]byte(inputJSON), &req); err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("json: %v", err), "INVALID_INPUT")
	}

	ctx, done := operation(opcancel.Extract)
	defer func() { out = done(out) }()
	ctx = req.repoTarget.context(ctx)

	repo, err := initRepo(ctx, req.Password)
	if err != nil {
		return encodeResticError(err, err.Error(), "REPO_ERROR")
	}

	parsedID, err := client_adapter.ParseID(req.SnapshotID)
	if err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("invalid id: %v", err), "INVALID_ID")
	}
	sn, err := getOrLoadSnapshot(ctx, repo, req.SnapshotID, parsedID)
	if err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("load snapshot: %v", err), "LOAD_ERROR")
	}

	resetExtractProgress()
	prog := client_adapter.NewRestoreProgress(&extractProgressPrinter{}, 250*time.Millisecond)

	// OverwriteIfChanged skips files already extracted with the same content,
	// so a paused download resumes with the files not written yet.
	res := client_adapter.NewRestorer(repo, sn, client_adapter.RestoreOptions{
		Progress:  prog,
		Overwrite: 1,
	})
	res.SelectFilter = resticops.SelectionFilter(req.Paths)

	destPath := req.DestPath
	ownFolder := destPath == ""
	if ownFolder {
		destPath, err = newDecryptedDir("selection-*")
		if err != nil {
			setExtractProgressInactive()
			return encodeResponse(false, map[string]interface{}{"files_written": uint64(0)},
				fmt.Sprintf("mktemp: %v", err), resticops.WriteErrorCode(err, "IO_ERROR", "RESTORE_PERMISSION_DENIED"))
		}
	}

	restoreCompletedFiles.Store(0)
	outcome, err := runRestorer(ctx, repo, res, destPath)
	setExtractProgressInactive()
	if err != nil {
		data := map[string]interface{}{"files_written": restoreCompletedFiles.Load()}
		if ownFolder {
			// Nobody knows this folder, so nobody could use or delete it.
			_ = os.RemoveAll(destPath)
		} else {
			data["dest_path"] = destPath
		}
		return encodeRestoreError(err, data, fmt.Sprintf("restore: %v", err))
	}
	failMissing(ctx, repo, sn, req.Paths, &outcome)

	return encodeRestored(outcome, map[string]interface{}{
		"dest_path":     destPath,
		"local_path":    destPath,
		"file_count":    outcome.Restored,
		"files_written": outcome.Restored,
	})
}
