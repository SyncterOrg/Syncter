//go:build !js

package main

import (
	"C"
	"context"
	"encoding/json"
	"fmt"
	"sync"

	"github.com/SyncterOrg/Syncter/go/internal/resticwebdav"
)

var webdavMu sync.Mutex
var webdavServer *resticwebdav.Server

//export WebDAVStart
func WebDAVStart(inputJSON *C.char) *C.char {
	if inputJSON == nil {
		return encodeResponse(false, nil, "request JSON is required", "INVALID_INPUT")
	}
	var req struct {
		repoTarget
		Password string `json:"password"`
	}
	if err := json.Unmarshal([]byte(C.GoString(inputJSON)), &req); err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("invalid WebDAV request: %v", err), "INVALID_INPUT")
	}
	ctx := context.Background()
	ctx = req.repoTarget.context(ctx)
	repo, err := initRepo(ctx, req.Password)
	if err != nil {
		return encodeResticError(err, fmt.Sprintf("Failed to open repository: %v", err), "REPO_OPEN_ERROR")
	}
	webdavMu.Lock()
	defer webdavMu.Unlock()
	if webdavServer != nil {
		_ = webdavServer.Close()
		webdavServer = nil
	}
	server, err := resticwebdav.Start(ctx, repo)
	if err != nil {
		return encodeResticError(err, fmt.Sprintf("Failed to start WebDAV: %v", err), "WEBDAV_ERROR")
	}
	webdavServer = server
	return encodeResponse(true, map[string]interface{}{
		"url":   server.URL(),
		"token": server.Token(),
	}, "", "")
}

//export WebDAVStop
func WebDAVStop() *C.char {
	webdavMu.Lock()
	defer webdavMu.Unlock()
	if webdavServer == nil {
		return encodeResponse(true, map[string]bool{"stopped": false}, "", "")
	}
	err := webdavServer.Close()
	webdavServer = nil
	if err != nil {
		return encodeResponse(false, nil, err.Error(), "WEBDAV_ERROR")
	}
	return encodeResponse(true, map[string]bool{"stopped": true}, "", "")
}
