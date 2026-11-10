//go:build !js

package main

// Resolve a two-way sync conflict by promoting one side's conflict copy back to
// the original path on both endpoints, then deleting the sibling conflict
// files. This is intentionally a small, explicit file operation: it never
// touches the restic repository and never uses the Syncter cloud.

import (
	"C"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"path"
	"strings"
	"time"

	syncterrclone "github.com/SyncterOrg/Syncter/go/internal/rclone"
	"github.com/rclone/rclone/fs"
	"github.com/rclone/rclone/fs/operations"
)

type syncConflictResolveRequest struct {
	Source         syncEndpoint `json:"source"`
	Destination    syncEndpoint `json:"destination"`
	Path           string       `json:"path"`
	Choice         string       `json:"choice"` // local | remote
	ConflictSuffix string       `json:"conflictSuffix"`
}

type syncConflictResolveResponse struct {
	Original string   `json:"original"`
	Kept     string   `json:"kept"`
	Deleted  []string `json:"deleted"`
	Renamed  []string `json:"renamed"`
}

func resolveConflictEndpoints(req *syncConflictResolveRequest) error {
	if strings.TrimSpace(req.Path) == "" {
		return fmt.Errorf("conflict path is required")
	}
	rawPath := strings.TrimSpace(req.Path)
	if strings.HasPrefix(rawPath, "/") || strings.Contains(rawPath, "\\") {
		return fmt.Errorf("conflict path must be relative and use forward slashes")
	}
	cleaned := path.Clean(rawPath)
	if cleaned != rawPath {
		return fmt.Errorf("conflict path must be clean")
	}
	for _, segment := range strings.Split(rawPath, "/") {
		if segment == "" || segment == "." || segment == ".." {
			return fmt.Errorf("conflict path must not contain empty, '.' or '..' segments")
		}
	}
	if strings.TrimSpace(req.Source.Path) == "" || strings.TrimSpace(req.Destination.Path) == "" {
		return fmt.Errorf("source and destination paths are required")
	}
	switch strings.ToLower(strings.TrimSpace(req.Choice)) {
	case "local", "remote", "both":
	default:
		return fmt.Errorf("choice must be local, remote or both")
	}
	if strings.TrimSpace(req.ConflictSuffix) == "" {
		req.ConflictSuffix = ".syncter-conflict"
	}
	if !strings.Contains(req.Path, req.ConflictSuffix) {
		return fmt.Errorf("conflict path does not contain %q", req.ConflictSuffix)
	}
	return nil
}

func resolveConflict(ctx context.Context, req *syncConflictResolveRequest) (*syncConflictResolveResponse, error) {
	if err := resolveConflictEndpoints(req); err != nil {
		return nil, err
	}

	conflictPath := strings.TrimSpace(req.Path)
	marker := "." + req.ConflictSuffix
	index := strings.LastIndex(conflictPath, marker)
	if index <= 0 {
		return nil, fmt.Errorf("could not derive original path from %q", conflictPath)
	}
	original := conflictPath[:index]
	localConflict := original + marker + "1"
	remoteConflict := original + marker + "2"

	srcFs, err := syncterrclone.NewRcloneFS(ctx, req.Source.Remote, req.Source.Path)
	if err != nil {
		return nil, fmt.Errorf("open source: %w", err)
	}
	dstFs, err := syncterrclone.NewRcloneFS(ctx, req.Destination.Remote, req.Destination.Path)
	if err != nil {
		return nil, fmt.Errorf("open destination: %w", err)
	}

	choice := strings.ToLower(strings.TrimSpace(req.Choice))
	if choice == "local" {
		if err := requireConflictCopy(ctx, srcFs, localConflict); err != nil {
			return nil, err
		}
		if err := requireConflictCopy(ctx, dstFs, localConflict); err != nil {
			return nil, err
		}
	} else if choice == "remote" {
		if err := requireConflictCopy(ctx, srcFs, remoteConflict); err != nil {
			return nil, err
		}
		if err := requireConflictCopy(ctx, dstFs, remoteConflict); err != nil {
			return nil, err
		}
	}
	if choice == "both" {
		stamp := time.Now().Format("20060102-150405")
		renamed := make([]string, 0, 4)
		for _, endpoint := range []struct {
			f    fs.Fs
			side string
		}{
			{srcFs, "local"},
			{dstFs, "remote"},
		} {
			for _, candidate := range []struct {
				name string
				kind string
			}{
				{localConflict, "local"},
				{remoteConflict, "remote"},
			} {
				target := original + ".syncter-kept-" + candidate.kind + "-" + stamp
				moved, err := renameConflictIfPresent(ctx, endpoint.f, candidate.name, target)
				if err != nil {
					return nil, fmt.Errorf("keep %s conflict on %s: %w", candidate.kind, endpoint.side, err)
				}
				if moved {
					renamed = append(renamed, target)
				}
			}
		}
		return &syncConflictResolveResponse{
			Original: original,
			Kept:     "both",
			Renamed:  renamed,
		}, nil
	}

	var kept string
	if choice == "local" {
		kept = localConflict
		if err := operations.CopyFile(ctx, srcFs, srcFs, original, localConflict); err != nil {
			return nil, fmt.Errorf("promote local conflict: %w", err)
		}
		if err := operations.CopyFile(ctx, dstFs, srcFs, original, localConflict); err != nil {
			return nil, fmt.Errorf("copy local conflict to destination: %w", err)
		}
	} else {
		kept = remoteConflict
		if err := operations.CopyFile(ctx, dstFs, dstFs, original, remoteConflict); err != nil {
			return nil, fmt.Errorf("promote remote conflict: %w", err)
		}
		if err := operations.CopyFile(ctx, srcFs, dstFs, original, remoteConflict); err != nil {
			return nil, fmt.Errorf("copy remote conflict to source: %w", err)
		}
	}

	deleted := make([]string, 0, 4)
	for _, endpoint := range []struct {
		f    fs.Fs
		side string
	}{
		{srcFs, "source"},
		{dstFs, "destination"},
	} {
		names, err := deleteMatchingConflicts(ctx, endpoint.f, original, marker)
		if err != nil {
			return nil, fmt.Errorf("clean %s conflict files: %w", endpoint.side, err)
		}
		deleted = append(deleted, names...)
	}

	return &syncConflictResolveResponse{
		Original: original,
		Kept:     kept,
		Deleted:  deleted,
	}, nil
}

func requireConflictCopy(ctx context.Context, f fs.Fs, name string) error {
	if _, err := f.NewObject(ctx, name); err != nil {
		return fmt.Errorf("conflict copy %q is missing; refusing to guess which side won", name)
	}
	return nil
}

func renameConflictIfPresent(ctx context.Context, f fs.Fs, source, target string) (bool, error) {
	if _, err := f.NewObject(ctx, source); err != nil {
		if errors.Is(err, fs.ErrorObjectNotFound) {
			return false, nil
		}
		return false, err
	}
	if err := operations.MoveFile(ctx, f, f, target, source); err != nil {
		return false, err
	}
	return true, nil
}

func deleteMatchingConflicts(ctx context.Context, f fs.Fs, original, marker string) ([]string, error) {
	var deleted []string
	var deleteErr error
	_ = operations.ListFn(ctx, f, func(object fs.Object) {
		name := object.Remote()
		if name != original && strings.HasPrefix(name, original+marker) {
			if err := object.Remove(ctx); err != nil {
				deleteErr = err
				return
			}
			deleted = append(deleted, name)
		}
	})
	return deleted, deleteErr
}

//export SyncResolveConflict
func SyncResolveConflict(inputJSON *C.char) *C.char {
	return syncFFIGuard(func() *C.char {
		if inputJSON == nil {
			return encodeResponse(false, nil, "request JSON is required", syncCodeInvalidInput)
		}
		var req syncConflictResolveRequest
		if err := json.Unmarshal([]byte(C.GoString(inputJSON)), &req); err != nil {
			return encodeResponse(false, nil, fmt.Sprintf("invalid conflict request: %v", err), syncCodeInvalidInput)
		}
		response, err := resolveConflict(context.Background(), &req)
		if err != nil {
			return encodeResponse(false, nil, err.Error(), "CONFLICT_RESOLVE_FAILED")
		}
		return encodeResponse(true, response, "", "")
	})
}
