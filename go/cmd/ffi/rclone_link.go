//go:build !js

package main

import (
	"C"
	"context"
	"encoding/json"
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

//export RclonePublicShareLink
func RclonePublicShareLink(inputJSON *C.char) *C.char {
	if inputJSON == nil {
		return encodeResponse(false, nil, "request JSON is required", "INVALID_INPUT")
	}
	var req rcloneLinkRequest
	if err := json.Unmarshal([]byte(C.GoString(inputJSON)), &req); err != nil {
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
