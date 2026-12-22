//go:build !js

package engine

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"strings"

	"github.com/SyncterOrg/Syncter/go/internal/opcancel"
	"github.com/SyncterOrg/Syncter/go/internal/resticops"
	"github.com/restic/restic/pkg/client_adapter"
)

// archiveFile is a ZIP while it is written. It gets its real name when it is
// complete, so a failed or cancelled export neither leaves half a ZIP nor
// touches a file that was there before.
type archiveFile struct {
	*os.File
	target string
}

func createArchive(target string) (*archiveFile, error) {
	if err := os.MkdirAll(filepath.Dir(target), 0o755); err != nil {
		return nil, err
	}
	id := make([]byte, 4)
	if _, err := rand.Read(id); err != nil {
		return nil, err
	}
	const flags = os.O_WRONLY | os.O_CREATE | os.O_EXCL
	file, err := os.OpenFile(target+".part-"+hex.EncodeToString(id), flags, 0o644)
	if resticops.IsPermissionError(err) {
		// A sandboxed app may write the file the person chose in the save
		// panel, but no other file beside it.
		file, err = os.Create(target)
	}
	if err != nil {
		return nil, err
	}
	return &archiveFile{File: file, target: target}, nil
}

// finish closes the file and gives it its name, or removes it after an error.
func (a *archiveFile) finish(err error) error {
	if closeErr := a.Close(); err == nil {
		err = closeErr
	}
	if err == nil && a.Name() != a.target {
		err = os.Rename(a.Name(), a.target)
	}
	if err != nil {
		_ = os.Remove(a.Name())
	}
	return err
}

func RcloneExportSnapshotArchive(inputJSON string) (out string) {
	var req struct {
		repoTarget
		SnapshotID string `json:"snapshot_id"`
		Password   string `json:"password"`
		OutputPath string `json:"output_path"`
	}
	if err := json.Unmarshal([]byte(inputJSON), &req); err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("json: %v", err), "INVALID_INPUT")
	}
	if strings.TrimSpace(req.SnapshotID) == "" {
		return encodeResponse(false, nil, "snapshot_id is required", "INVALID_INPUT")
	}
	if strings.TrimSpace(req.OutputPath) == "" {
		return encodeResponse(false, nil, "output_path is required", "INVALID_INPUT")
	}

	ctx, done := operation(opcancel.Restore)
	defer func() { out = done(out) }()
	ctx = req.repoTarget.context(ctx)
	repo, err := initRepo(ctx, req.Password)
	if err != nil {
		return encodeResticError(err, err.Error(), "REPO_ERROR")
	}

	parsedID, err := client_adapter.ParseID(req.SnapshotID)
	if err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("invalid snapshot ID: %v", err), "INVALID_ID")
	}
	snapshot, err := getOrLoadSnapshot(ctx, repo, req.SnapshotID, parsedID)
	if err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("load snapshot: %v", err), "LOAD_ERROR")
	}

	var (
		archive *resticops.Archive
		written uint64
	)
	defer setExtractProgressInactive()
	err = readLocked(ctx, repo, func(ctx context.Context) error {
		archive, err = resticops.ListArchive(ctx, snapshot.Tree, func(ctx context.Context, id client_adapter.ID) (*client_adapter.Tree, error) {
			return cachedLoadTree(ctx, repo, id)
		})
		if err != nil {
			return &resticops.Error{Code: "LOAD_ERROR", Err: err}
		}
		file, err := createArchive(req.OutputPath)
		if err != nil {
			return &resticops.Error{Code: "IO_ERROR", Err: fmt.Errorf("create archive: %w", err)}
		}
		resetExtractProgress()
		updateExtractProgress(0, archive.Files, 0, archive.Bytes)
		written, err = archive.WriteZip(ctx, repo, file, func(current string, files, bytes uint64) {
			setExtractProgressCurrentPath(current)
			updateExtractProgress(files, archive.Files, bytes, archive.Bytes)
		})
		if err = file.finish(err); err != nil && resticops.Code(err, "") == "" {
			err = &resticops.Error{Code: "IO_ERROR", Err: fmt.Errorf("finish archive: %w", err)}
		}
		return err
	})
	if err != nil {
		code, exitCode := resticErrorMetadata(err, resticops.WriteErrorCode(err, resticops.Code(err, "BLOB_ERROR"), "EXPORT_PERMISSION_DENIED"))
		return encodeResponseWithExitCode(false, map[string]interface{}{"files_written": written}, err.Error(), code, exitCode)
	}

	return encodeResponse(true, map[string]interface{}{
		"local_path":    req.OutputPath,
		"file_count":    archive.Files,
		"files_written": written,
		"skipped_count": archive.Skipped.Count(),
		"skipped":       archive.Skipped.List(),
		"archive_name":  resticops.ArchiveName(req.SnapshotID),
	}, "", "")
}
