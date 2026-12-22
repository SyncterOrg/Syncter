//go:build !js

package engine

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path"
	"path/filepath"
	"strings"
	"time"

	syncterrclone "github.com/SyncterOrg/Syncter/go/internal/rclone"
	"github.com/rclone/rclone/fs"
	"github.com/rclone/rclone/fs/operations"
)

type rcloneLinkRequest struct {
	Remote        string `json:"remote"`
	Path          string `json:"path"`
	LocalPath     string `json:"local_path"`
	ExpireSeconds int    `json:"expire_seconds"`
}

func RclonePublicShareLink(inputJSON string) string {
	if inputJSON == "" {
		return encodeResponse(false, nil, "request JSON is required", "INVALID_INPUT")
	}
	var req rcloneLinkRequest
	if err := json.Unmarshal([]byte(inputJSON), &req); err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("invalid rclone link request: %v", err), "INVALID_INPUT")
	}
	localPath := strings.TrimSpace(req.LocalPath)
	if localPath == "" {
		return encodeResponse(false, nil, "local_path is required", "INVALID_INPUT")
	}
	if _, err := os.Stat(localPath); err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("local file: %v", err), "INVALID_INPUT")
	}
	remotePath := strings.TrimSpace(req.Path)
	if remotePath == "" {
		return encodeResponse(false, nil, "path is required", "INVALID_INPUT")
	}
	ctx := context.Background()
	dstFs, err := syncterrclone.NewRcloneFS(ctx, req.Remote, path.Dir(remotePath))
	if err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("open destination: %v", err), "DESTINATION_ERROR")
	}
	srcFs, err := syncterrclone.NewRcloneFS(ctx, "local", filepath.Dir(localPath))
	if err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("open source: %v", err), "SOURCE_ERROR")
	}
	base, err := freeRemoteName(ctx, dstFs, srcFs, path.Base(remotePath), filepath.Base(localPath))
	if err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("open destination: %v", err), "DESTINATION_ERROR")
	}
	if err := operations.CopyFile(ctx, dstFs, srcFs, base, filepath.Base(localPath)); err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("upload failed: %v", err), "UPLOAD_ERROR")
	}
	expire := fs.Duration(time.Duration(req.ExpireSeconds) * time.Second)
	link, err := operations.PublicLink(ctx, dstFs, base, expire, false)
	if err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("public link failed: %v", err), "LINK_ERROR")
	}
	if strings.TrimSpace(link) == "" {
		return encodeResponse(false, nil, "backend returned an empty link", "LINK_ERROR")
	}
	return encodeResponse(true, map[string]string{"url": link, "remote_path": path.Join(path.Dir(remotePath), base)}, "", "")
}

// freeRemoteName returns name, or "name (2)" and so on when another file has
// that name already: sharing a file must not replace one that is there. The
// same file shared again keeps its name and its link.
func freeRemoteName(ctx context.Context, dst, src fs.Fs, name, localName string) (string, error) {
	local, err := src.NewObject(ctx, localName)
	if err != nil {
		return "", err
	}
	ext := path.Ext(name)
	for candidate, n := name, 2; ; n++ {
		existing, err := dst.NewObject(ctx, candidate)
		if errors.Is(err, fs.ErrorObjectNotFound) || errors.Is(err, fs.ErrorDirNotFound) {
			return candidate, nil
		}
		if err == nil && operations.Equal(ctx, local, existing) {
			return candidate, nil
		}
		if err != nil && !errors.Is(err, fs.ErrorIsDir) && !errors.Is(err, fs.ErrorNotAFile) {
			return "", err
		}
		if n > 100 {
			return "", fmt.Errorf("no free name for %q", name)
		}
		candidate = fmt.Sprintf("%s (%d)%s", strings.TrimSuffix(name, ext), n, ext)
	}
}
