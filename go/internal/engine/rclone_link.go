//go:build !js

package engine

import (
	"context"
	"encoding/json"
	"fmt"
	"os"
	"path"
	"path/filepath"
	"strings"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/locations"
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
	remote, root := req.Remote, ""
	if remote == "" {
		remote = "local"
	}
	if strings.HasPrefix(remotePath, "/") {
		root = "/"
	}
	target := locations.Resolved{
		ID:      locations.ID{Kind: locations.KindConn, Head: locations.ConnectionToken(remote), Rel: strings.Trim(path.Clean(remotePath), "/")},
		Backend: syncterrclone.RemoteType(remote),
		Remote:  remote,
		Root:    root,
	}
	if err := locations.GuardWrite(ctx, engineSources{}, locations.ActionWrite, target); err != nil {
		return locationsFailure(err)
	}
	dstFs, err := syncterrclone.NewRcloneFS(ctx, req.Remote, path.Dir(remotePath))
	if err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("open destination: %v", err), "DESTINATION_ERROR")
	}
	srcFs, err := syncterrclone.NewRcloneFS(ctx, "local", filepath.Dir(localPath))
	if err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("open source: %v", err), "SOURCE_ERROR")
	}
	base := path.Base(remotePath)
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
	return encodeResponse(true, map[string]string{"url": link, "remote_path": remotePath}, "", "")
}
