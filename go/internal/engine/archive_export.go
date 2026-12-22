//go:build !js

package engine

import (
	"archive/zip"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"os"
	pathpkg "path"
	"path/filepath"
	"sort"
	"strings"

	"github.com/SyncterOrg/Syncter/go/internal/opcancel"
	"github.com/SyncterOrg/Syncter/go/internal/resticops"
	"github.com/restic/restic/pkg/client_adapter"
)

type archiveSelection struct {
	archivePath string
	node        *client_adapter.Node
	isDirectory bool
}

func appendSnapshotArchiveSelections(
	ctx context.Context,
	repo *client_adapter.Repository,
	treeID client_adapter.ID,
	prefix string,
	selections *[]archiveSelection,
	totalBytes *uint64,
	fileCount *uint64,
) error {
	tree, err := cachedLoadTree(ctx, repo, treeID)
	if err != nil {
		return fmt.Errorf("load tree %s: %w", treeID, err)
	}

	nodes := append([]*client_adapter.Node(nil), tree.Nodes...)
	sort.Slice(nodes, func(i, j int) bool {
		return nodes[i].Name < nodes[j].Name
	})

	for _, node := range nodes {
		if node == nil || strings.TrimSpace(node.Name) == "" {
			continue
		}

		archivePath := strings.TrimPrefix(
			pathpkg.Clean(pathpkg.Join("/", prefix, node.Name)),
			"/",
		)

		switch node.Type {
		case "dir":
			*selections = append(*selections, archiveSelection{
				archivePath: archivePath + "/",
				node:        node,
				isDirectory: true,
			})
			if node.Subtree != nil {
				if err := appendSnapshotArchiveSelections(
					ctx,
					repo,
					*node.Subtree,
					archivePath,
					selections,
					totalBytes,
					fileCount,
				); err != nil {
					return err
				}
			}
		case "file":
			*totalBytes += node.Size
			*fileCount++
			*selections = append(*selections, archiveSelection{
				archivePath: archivePath,
				node:        node,
			})
		}
	}

	return nil

}

func snapshotArchiveName(snapshotID string) string {
	trimmed := strings.TrimSpace(snapshotID)
	if len(trimmed) > 12 {
		trimmed = trimmed[:12]
	}
	if trimmed == "" {
		trimmed = "snapshot"
	}
	return fmt.Sprintf("snapshot-%s.zip", trimmed)
}

func writeSnapshotNodeContent(
	ctx context.Context,
	repo *client_adapter.Repository,
	node *client_adapter.Node,
	writer io.Writer,
	onChunk func(uint64),
) error {
	if node == nil {
		return fmt.Errorf("missing snapshot node")
	}
	if len(node.Content) == 0 {
		return nil
	}

	return resticops.ReadFileContent(ctx, repo, node.Content, func(chunk []byte) error {
		written, err := writer.Write(chunk)
		if err != nil {
			return fmt.Errorf("content write: %w", err)
		}
		if onChunk != nil {
			onChunk(uint64(written))
		}
		return nil
	})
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

	selections := make([]archiveSelection, 0, 64)
	totalBytes := uint64(0)
	fileCount := uint64(0)
	if snapshot.Tree != nil {
		if err := appendSnapshotArchiveSelections(
			ctx,
			repo,
			*snapshot.Tree,
			"",
			&selections,
			&totalBytes,
			&fileCount,
		); err != nil {
			return encodeResponse(false, nil, err.Error(), "LOAD_ERROR")
		}
	}

	if err := os.MkdirAll(filepath.Dir(req.OutputPath), 0o755); err != nil {
		return encodeResponse(false, map[string]interface{}{"files_written": uint64(0)},
			fmt.Sprintf("mkdir: %v", err), resticops.WriteErrorCode(err, "IO_ERROR", "EXPORT_PERMISSION_DENIED"))
	}

	archiveFile, err := os.Create(req.OutputPath)
	if err != nil {
		return encodeResponse(false, map[string]interface{}{"files_written": uint64(0)},
			fmt.Sprintf("create archive: %v", err), resticops.WriteErrorCode(err, "IO_ERROR", "EXPORT_PERMISSION_DENIED"))
	}
	complete := false
	defer func() {
		_ = archiveFile.Close()
		if !complete {
			_ = os.Remove(req.OutputPath) // a cancelled or failed export would look usable
		}
	}()

	resetExtractProgress()
	updateExtractProgress(0, fileCount, 0, totalBytes)

	archiveWriter := zip.NewWriter(archiveFile)
	bytesWritten := uint64(0)
	filesFinished := uint64(0)
	for _, selection := range selections {
		method := uint16(zip.Deflate)
		if selection.isDirectory {
			method = zip.Store
		}
		header := &zip.FileHeader{Name: selection.archivePath, Method: method}
		header.SetModTime(selection.node.ModTime)
		entryWriter, err := archiveWriter.CreateHeader(header)
		if err != nil {
			setExtractProgressInactive()
			return encodeResponse(false, map[string]interface{}{"files_written": filesFinished},
				fmt.Sprintf("zip entry: %v", err), resticops.WriteErrorCode(err, "IO_ERROR", "EXPORT_PERMISSION_DENIED"))
		}
		if selection.isDirectory {
			continue
		}

		setExtractProgressCurrentPath("/" + strings.TrimPrefix(selection.archivePath, "/"))
		err = writeSnapshotNodeContent(ctx, repo, selection.node, entryWriter, func(delta uint64) {
			bytesWritten += delta
			updateExtractProgress(filesFinished, fileCount, bytesWritten, totalBytes)
		})
		if err != nil {
			setExtractProgressInactive()
			return encodeResponse(false, map[string]interface{}{"files_written": filesFinished},
				err.Error(), resticops.WriteErrorCode(err, "BLOB_ERROR", "EXPORT_PERMISSION_DENIED"))
		}

		filesFinished++
		updateExtractProgress(filesFinished, fileCount, bytesWritten, totalBytes)
	}
	if err := archiveWriter.Close(); err != nil {
		setExtractProgressInactive()
		return encodeResponse(false, map[string]interface{}{"files_written": filesFinished},
			fmt.Sprintf("zip finalize: %v", err), resticops.WriteErrorCode(err, "IO_ERROR", "EXPORT_PERMISSION_DENIED"))
	}
	complete = true

	setExtractProgressInactive()
	return encodeResponse(true, map[string]interface{}{
		"local_path":    req.OutputPath,
		"file_count":    fileCount,
		"files_written": filesFinished,
		"archive_name":  snapshotArchiveName(req.SnapshotID),
	}, "", "")
}
