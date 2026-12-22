//go:build js && wasm

package main

import (
	"context"
	"encoding/json"
	"fmt"
	"strings"
	"syscall/js"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/backend"
	"github.com/SyncterOrg/Syncter/go/internal/opcancel"
	"github.com/SyncterOrg/Syncter/go/internal/rclone"
	"github.com/SyncterOrg/Syncter/go/internal/resticops"
	fsconfig "github.com/rclone/rclone/fs/config"
	"github.com/restic/restic/pkg/client_adapter"
)

type registerRemoteInput struct {
	RemoteName string            `json:"remoteName"`
	Config     map[string]string `json:"config"`
}

type invokeRequest struct {
	RemoteName             string            `json:"remoteName"`
	Remote                 string            `json:"remote"`
	Path                   string            `json:"path"`
	Password               string            `json:"password"`
	SnapshotID             string            `json:"snapshotID"`
	SnapshotIDs            []string          `json:"snapshotIDs"`
	BrowseDir              string            `json:"browseDir"`
	FilePath               string            `json:"filePath"`
	ParentTreeID           string            `json:"parentTreeId"`
	ConfigMap              map[string]string `json:"config"`
	BrowseCacheMemoryCapMB int               `json:"browseCacheMemoryCapMB"`
}

var jsFunctions []js.Func

const wasmOperationTimeout = 45 * time.Second

func operationContext() (context.Context, context.CancelFunc) {
	return context.WithTimeout(context.Background(), wasmOperationTimeout)
}

// cancellable registers an operation under kind so "cancelOperation" can stop
// it (calls run on their own goroutines); done reports a failure that cancel
// caused as CANCELLED.
func cancellable(parent context.Context, kind string) (context.Context, func(string) string) {
	return opcancel.Operation(parent, kind, func() string {
		return encodeResponseJSON(false, nil, kind+" cancelled", "CANCELLED")
	})
}

// cancelOperationFromJSON stops the running operations of {"kind": ...}, or
// all of them for an empty kind.
func cancelOperationFromJSON(payload string) string {
	var req struct {
		Kind string `json:"kind"`
	}
	if strings.TrimSpace(payload) != "" {
		if err := json.Unmarshal([]byte(payload), &req); err != nil {
			return encodeResponseJSON(false, nil, fmt.Sprintf("invalid request: %v", err), "INVALID_INPUT")
		}
	}
	if n := opcancel.Cancel(strings.TrimSpace(req.Kind)); n > 0 {
		return encodeResponseJSON(true, map[string]int{"cancelled": n}, "", "")
	}
	return encodeResponseJSON(false, nil, "nothing to cancel", "NOT_RUNNING")
}

func main() {
	api := js.Global().Get("Object").New()
	invokeFunc := js.FuncOf(func(this js.Value, args []js.Value) any {
		method := ""
		payload := ""
		if len(args) > 0 {
			method = args[0].String()
		}
		if len(args) > 1 && args[1].Type() != js.TypeUndefined && args[1].Type() != js.TypeNull {
			payload = args[1].String()
		}
		// Keep long-running rclone/restic work off the synchronous JS callback.
		// A synchronous callback blocks the browser event loop, which prevents
		// fetch completion and even Dart's Future.timeout timer from running.
		return invokePromise(method, payload)
	})
	jsFunctions = append(jsFunctions, invokeFunc)
	api.Set("invoke", invokeFunc)
	js.Global().Set("resticWasm", api)
	js.Global().Set("resticWasmReady", true)
	select {}
}

// invokePromise adapts the synchronous Go operation dispatcher to the browser
// Promise contract. Go WASM network calls yield while their goroutine waits on
// fetch; returning the Promise immediately keeps Chrome's event loop alive so
// responses, timers, and cancellation diagnostics can be delivered.
func invokePromise(method, payload string) js.Value {
	promiseConstructor := js.Global().Get("Promise")
	executor := js.FuncOf(func(this js.Value, args []js.Value) any {
		resolve := args[0]
		reject := args[1]
		go func() {
			defer func() {
				if recovered := recover(); recovered != nil {
					reject.Invoke(fmt.Sprintf("wasm panic in %s: %v", method, recovered))
				}
			}()
			resolve.Invoke(invoke(method, payload))
		}()
		return nil
	})
	promise := promiseConstructor.New(executor)
	// Promise invokes the executor synchronously during construction; the
	// goroutine retains resolve/reject, so the executor itself can be released.
	executor.Release()
	return promise
}

func invoke(method, payload string) (result string) {
	defer func() {
		if recovered := recover(); recovered != nil {
			// Keep panic failures on the same JSON response contract as ordinary
			// operation errors. Without a named result, assigning to the local
			// payload here would recover the panic but return an empty string,
			// causing the Dart bridge to fail later while decoding JSON.
			result = encodeResponseJSON(
				false,
				nil,
				fmt.Sprintf("wasm panic in %s: %v", method, recovered),
				"GO_PANIC",
			)
		}
	}()
	// Write back a login token that rclone refreshed during this call.
	defer persistWebLoginTokens()

	switch method {
	case "keyStoreConnectBackup":
		return browserKeyConnect(payload)
	case "vaultStatus":
		return browserVaultStatus()
	case "keyStoreLocalRecoveryKeyStatus":
		return browserLocalRecoveryKeyStatus()
	case "keyStoreBackupSettingsGet":
		return browserBackupSettingsGet(payload)
	case "keyStoreBackupSettingsPut":
		return browserBackupSettingsPut(payload)
	case "keyStoreForgetLogin":
		return browserForgetLogin(payload)
	case "keyStoreBackupSettingsDelete":
		return browserBackupSettingsDelete(payload)
	case "keyStoreBackupsList":
		return browserBackupsList()
	case "keyStoreLoginDisplay":
		return browserLoginDisplay(payload)
	case "keyStoreLoginUpdate":
		return browserLoginUpdate(payload)
	case "keyStoreOpenBackup":
		return browserKeyOpenBackup(payload)
	case "keyStoreRegisterLogin":
		return browserLoginRegister(payload)
	case "rcloneRegisterRemoteByLogin":
		return browserRegisterRemoteByLogin(payload)
	}
	if out, ok := accountMethod(method, payload); ok {
		return out
	}
	if out, ok := accountDeleteMethod(method, payload); ok {
		return out
	}
	// An operation that names a backup by backupId gets its access key from
	// the key store, so the app never sends the key on the web either.
	filled, err := browserKeys.FillBackupPassword(payload, method == "initRepository")
	if err != nil {
		return browserKeyFail(err)
	}
	payload = filled

	switch method {
	case "connect":
		return connectFromJSON(payload)
	case "prune", "pruneAdvanced":
		return pruneFromJSON(payload)
	case "listSnapshots":
		return listSnapshotsJSON()
	case "prepareRepository":
		return prepareRepositoryFromJSON(payload)
	case "createBackupUploadSession":
		return createBackupUploadSessionFromJSON(payload)
	case "appendBackupUploadChunk":
		return appendBackupUploadChunkFromJSON(payload)
	case "finishBackupUploadSession":
		return finishBackupUploadSessionFromJSON(payload)
	case "discardBackupUploadSession":
		return discardBackupUploadSessionFromJSON(payload)
	case "stageBackupUploadSession":
		return stageBackupUploadSessionFromJSON(payload)
	case "backup":
		return backupFromJSON(payload)
	case "detectIgnoreFiles":
		return detectIgnoreFilesFromJSON(payload)
	case "getBackupProgress":
		return getBackupProgressJSON()
	case "getSnapshotSummariesBatch":
		return getSnapshotSummariesBatchFromJSON(payload)
	case "getSnapshot":
		return getSnapshotFromJSON(payload)
	case "diffSnapshots":
		return diffSnapshotsFromJSON(payload)
	case "forgetSnapshots":
		return forgetSnapshotsFromJSON(payload)
	case "forgetByPolicy":
		return forgetByPolicyFromJSON(payload)
	case "rewriteSnapshot":
		return rewriteSnapshotFromJSON(payload)
	case "check":
		return checkFromJSON(payload)
	case "cancelOperation":
		return cancelOperationFromJSON(payload)
	case "configure":
		return configureFromJSON(payload)
	case "repositoryLayout":
		return repositoryLayoutJSON()
	case "upgradeRepositoryLayout":
		return upgradeRepositoryLayoutFromJSON(payload)
	case "disconnect":
		return disconnectJSON()
	case "registerRemote":
		return registerRemoteFromJSON(payload)
	case "initRepository":
		return initRepositoryFromJSON(payload)
	case "listDir":
		return listDirFromJSON(payload)
	case "extractFile":
		return extractFileFromJSON(payload, false)
	case "extractFileWithProgress":
		return extractFileFromJSON(payload, true)
	case "extractSelection":
		return extractSelectionFromJSON(payload)
	case "extractSnapshotArchive":
		return extractSnapshotArchiveFromJSON(payload)
	case "restoreSnapshotToDirectory":
		return restoreSnapshotToDirectoryFromJSON(payload)
	case "getExtractProgress":
		return getExtractProgressJSON()
	case "getRepoStats":
		return getRepoStatsFromJSON(payload)
	case "updateOptimizationSettings":
		return updateOptimizationSettingsFromJSON(payload)
	case "unlockRepository":
		return unlockFromJSON(payload)
	case "locationsReadFile":
		return locationsReadFileFromJSON(payload)
	default:
		if filesB7Methods[method] {
			return filesB7Unsupported()
		}
		return encodeResponseJSON(false, nil, fmt.Sprintf("unknown wasm method: %s", method), "UNKNOWN_METHOD")
	}
}

func decodeRequest(payload string) (invokeRequest, error) {
	if strings.TrimSpace(payload) == "" {
		return invokeRequest{}, nil
	}
	var req invokeRequest
	if err := json.Unmarshal([]byte(payload), &req); err != nil {
		return invokeRequest{}, err
	}
	return req, nil
}

func normalizeRemoteName(remoteName, fallback string) string {
	value := strings.TrimSpace(remoteName)
	if value == "" {
		value = strings.TrimSpace(fallback)
	}
	if value == "" {
		value = "local"
	}
	return value
}

func localWebUnsupportedResponse() string {
	return encodeResponseJSON(false, nil, "Local repositories are not yet supported in the web build. Use a cloud remote for browser access.", "UNSUPPORTED_WEB_LOCAL")
}

func connectFromJSON(payload string) string {
	startedAt := time.Now()
	req, err := decodeRequest(payload)
	if err != nil {
		return encodeResponseJSON(false, nil, fmt.Sprintf("invalid connect request: %v", err), "INVALID_INPUT")
	}

	ctx, cancel := operationContext()
	defer cancel()
	repoPath := strings.TrimSpace(req.Path)
	if repoPath == "" {
		return encodeResponseJSON(false, nil, "path is required", "INVALID_INPUT")
	}

	effectiveRemote := normalizeRemoteName(req.RemoteName, req.Remote)
	if effectiveRemote == "local" {
		return localWebUnsupportedResponse()
	}

	repoStateMu.RLock()
	alreadyConnected := currentRcloneBackend != nil && currentBackendRemote == effectiveRemote && currentBackendPath == repoPath
	repoStateMu.RUnlock()
	if alreadyConnected {
		debugElapsed(startedAt, "wasm.connect", "remote=%q path=%q reused=true", effectiveRemote, repoPath)
		return encodeResponseJSON(true, map[string]string{"status": "connected", "remote": effectiveRemote, "path": repoPath}, "", "")
	}

	b, err := backend.NewRcloneBackend(ctx, effectiveRemote, repoPath)
	if err != nil {
		if isRemoteAuthExpiredError(err) {
			return encodeResponseJSON(false, nil, remoteAuthExpiredMessage(effectiveRemote), "REMOTE_AUTH_EXPIRED")
		}
		return encodeResponseJSON(false, nil, fmt.Sprintf("failed to connect: %v", err), "RCLONE_ERROR")
	}

	setConnectedBackend(b, effectiveRemote, repoPath)
	debugElapsed(startedAt, "wasm.connect", "remote=%q path=%q reused=false", effectiveRemote, repoPath)
	return encodeResponseJSON(true, map[string]string{"status": "connected", "remote": effectiveRemote, "path": repoPath}, "", "")
}

func listSnapshotsJSON() string {
	repoStateMu.RLock()
	backendRef := currentRcloneBackend
	repoStateMu.RUnlock()
	if backendRef == nil {
		return encodeResponseJSON(false, nil, "no backend connected", "NOT_CONNECTED")
	}

	ctx, cancel := operationContext()
	defer cancel()
	snapshots, err := backendRef.ListSnapshots(ctx)
	if err != nil {
		return encodeResticErrorJSON(err, fmt.Sprintf("failed to list snapshots: %v", err), "LIST_ERROR")
	}
	return encodeResponseJSON(true, snapshots, "", "")
}

func prepareRepositoryFromJSON(payload string) string {
	req, err := decodeRequest(payload)
	if err != nil {
		return encodeResponseJSON(false, nil, fmt.Sprintf("invalid prepare request: %v", err), "INVALID_INPUT")
	}
	ctx, cancel := operationContext()
	defer cancel()
	if _, err := initRepo(ctx, req.Password); err != nil {
		return encodeResticErrorJSON(err, fmt.Sprintf("failed to open repo: %v", err), "REPO_ERROR")
	}
	return encodeResponseJSON(true, map[string]bool{"prepared": true}, "", "")
}

func getSnapshotFromJSON(payload string) string {
	req, err := decodeRequest(payload)
	if err != nil {
		return encodeResponseJSON(false, nil, fmt.Sprintf("invalid snapshot request: %v", err), "INVALID_INPUT")
	}

	ctx, cancel := operationContext()
	defer cancel()
	repo, err := initRepo(ctx, req.Password)
	if err != nil {
		return encodeResticErrorJSON(err, fmt.Sprintf("failed to open repo: %v", err), "REPO_ERROR")
	}

	parsedID, err := client_adapter.ParseID(req.SnapshotID)
	if err != nil {
		return encodeResponseJSON(false, nil, fmt.Sprintf("invalid snapshot ID: %v", err), "INVALID_ID")
	}
	snapshot, err := getOrLoadSnapshot(ctx, repo, req.SnapshotID, parsedID)
	if err != nil {
		return encodeResponseJSON(false, nil, fmt.Sprintf("failed to load snapshot: %v", err), "LOAD_ERROR")
	}
	return encodeResponseJSON(true, resticops.SnapshotSummary(req.SnapshotID, snapshot), "", "")
}

func getSnapshotSummariesBatchFromJSON(payload string) string {
	req, err := decodeRequest(payload)
	if err != nil {
		return encodeResponseJSON(false, nil, fmt.Sprintf("invalid snapshot batch request: %v", err), "INVALID_INPUT")
	}

	ctx, cancel := operationContext()
	defer cancel()
	repo, err := initRepo(ctx, req.Password)
	if err != nil {
		return encodeResticErrorJSON(err, fmt.Sprintf("failed to open repo: %v", err), "REPO_ERROR")
	}

	summaries, unreadable, err := resticops.SnapshotSummaries(ctx, repo, req.SnapshotIDs)
	if err != nil {
		return encodeResticErrorJSON(err, fmt.Sprintf("failed to load snapshots: %v", err), "LOAD_ERROR")
	}
	// The data is a list, so the number of missing versions goes beside it.
	raw, _ := json.Marshal(map[string]interface{}{
		"success": true, "exit_code": client_adapter.ResticExitSuccess, "data": summaries, "unreadable_count": unreadable,
	})
	return string(raw)
}

func checkFromJSON(payload string) (out string) {
	req, err := decodeRequest(payload)
	if err != nil {
		return encodeResponseJSON(false, nil, fmt.Sprintf("invalid check request: %v", err), "INVALID_INPUT")
	}

	repoStateMu.RLock()
	hasBackend := currentRcloneBackend != nil
	repoStateMu.RUnlock()
	if !hasBackend {
		return encodeResponseJSON(false, nil, "no backend connected", "NOT_CONNECTED")
	}

	ctx, cancel := operationContext()
	defer cancel()
	ctx, done := cancellable(ctx, opcancel.Check)
	defer func() { out = done(out) }()
	repo, err := initRepo(ctx, req.Password)
	if err != nil {
		return encodeResticErrorJSON(err, fmt.Sprintf("failed to open repo: %v", err), "REPO_ERROR")
	}

	result, err := resticops.Check(ctx, repo, false)
	if err != nil {
		return encodeResticErrorJSON(err, err.Error(), resticops.Code(err, "CHECK_ERROR"))
	}
	return encodeResponseJSON(true, map[string]interface{}{"healthy": result.Healthy, "errors": result.Errors, "hints": result.Hints}, "", "")
}

func disconnectJSON() string {
	disconnectBackend()
	return encodeResponseJSON(true, nil, "", "")
}

func registerRemoteFromJSON(payload string) string {
	var input registerRemoteInput
	if err := json.Unmarshal([]byte(payload), &input); err != nil {
		return encodeResponseJSON(false, nil, "invalid JSON: "+err.Error(), "INVALID_INPUT")
	}
	if strings.TrimSpace(input.RemoteName) == "" {
		return encodeResponseJSON(false, nil, "remoteName is required", "INVALID_INPUT")
	}
	if len(input.Config) == 0 {
		return encodeResponseJSON(false, nil, "config map must not be empty", "INVALID_INPUT")
	}

	for key, value := range input.Config {
		fsconfig.FileSetValue(input.RemoteName, key, value)
	}

	return encodeResponseJSON(true, map[string]string{"remote": input.RemoteName}, "", "")
}

func initRepositoryFromJSON(payload string) string {
	req, err := decodeRequest(payload)
	if err != nil {
		return encodeResponseJSON(false, nil, fmt.Sprintf("invalid init request: %v", err), "INVALID_INPUT")
	}

	ctx, cancel := operationContext()
	defer cancel()
	effectiveRemote := normalizeRemoteName(req.Remote, req.RemoteName)
	if effectiveRemote == "local" {
		return localWebUnsupportedResponse()
	}
	if strings.TrimSpace(req.Path) == "" {
		return encodeResponseJSON(false, nil, "path is required", "INVALID_INPUT")
	}

	b, err := backend.NewRcloneBackend(ctx, effectiveRemote, strings.TrimSpace(req.Path))
	if err != nil {
		if isRemoteAuthExpiredError(err) {
			return encodeResponseJSON(false, nil, remoteAuthExpiredMessage(effectiveRemote), "REMOTE_AUTH_EXPIRED")
		}
		return encodeResponseJSON(false, nil, fmt.Sprintf("failed to connect: %v", err), "CONNECT_ERROR")
	}

	repo, err := resticops.InitRepository(ctx, b, req.Password)
	if err != nil {
		if resticops.IsRepositoryExists(err) {
			return encodeResticErrorJSON(err, fmt.Sprintf("init failed: %v", err), "REPOSITORY_EXISTS")
		}
		return encodeResticErrorJSON(err, fmt.Sprintf("init failed: %v", err), "INIT_ERROR")
	}

	setConnectedBackend(b, effectiveRemote, strings.TrimSpace(req.Path))
	return encodeResponseJSON(true, map[string]string{"message": "repository initialized", "id": repo.Config().ID}, "", "")
}

func listDirFromJSON(payload string) string {
	req, err := decodeRequest(payload)
	if err != nil {
		return encodeResponseJSON(false, nil, fmt.Sprintf("invalid listDir request: %v", err), "INVALID_INPUT")
	}

	ctx, cancel := operationContext()
	defer cancel()
	repo, err := initRepo(ctx, req.Password)
	if err != nil {
		return encodeResticErrorJSON(err, err.Error(), "REPO_ERROR")
	}

	parsedID, err := client_adapter.ParseID(req.SnapshotID)
	if err != nil {
		return encodeResponseJSON(false, nil, fmt.Sprintf("invalid id: %v", err), "INVALID_ID")
	}
	snapshot, err := getOrLoadSnapshot(ctx, repo, req.SnapshotID, parsedID)
	if err != nil {
		return encodeResponseJSON(false, nil, fmt.Sprintf("load snapshot: %v", err), "LOAD_ERROR")
	}

	tree, err := loadTreeAtPath(ctx, repo, req.SnapshotID, snapshot.Tree, req.BrowseDir)
	if err != nil {
		return encodeResponseJSON(false, nil, fmt.Sprintf("list dir: %v", err), "TREE_ERROR")
	}

	requestedTreeID := *snapshot.Tree
	if normalizedDir := normalizeBrowsePath(req.BrowseDir); normalizedDir != "/" {
		parts := splitPath(normalizedDir)
		currentTreeID := *snapshot.Tree
		currentTree, loadErr := cachedLoadTree(ctx, repo, currentTreeID)
		if loadErr == nil {
			for _, part := range parts {
				var next *client_adapter.ID
				for _, node := range currentTree.Nodes {
					if node.Name == part && node.Type == "dir" && node.Subtree != nil {
						next = node.Subtree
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

	return encodeResponseJSON(true, directoryDataForTree(requestedTreeID, tree), "", "")
}

func extractFileFromJSON(payload string, trackProgress bool) (out string) {
	req, err := decodeRequest(payload)
	if err != nil {
		return encodeResponseJSON(false, nil, fmt.Sprintf("invalid extract request: %v", err), "INVALID_INPUT")
	}

	if cached, ok := lookupBrowserExtractedFile(req.SnapshotID, req.FilePath); ok {
		if trackProgress {
			resetExtractProgress()
			updateExtractProgress(1, 1, 0, 0)
			setExtractProgressInactive()
		}
		return encodeResponseJSON(true, map[string]string{"local_path": cached}, "", "")
	}

	ctx, cancel := operationContext()
	defer cancel()
	ctx, done := cancellable(ctx, opcancel.Extract)
	defer func() { out = done(out) }()
	repo, err := initRepo(ctx, req.Password)
	if err != nil {
		return encodeResticErrorJSON(err, err.Error(), "REPO_ERROR")
	}

	downloadURL := ""
	code := ""
	if strings.TrimSpace(req.ParentTreeID) != "" {
		parentTreeID, err := client_adapter.ParseID(req.ParentTreeID)
		if err != nil {
			return encodeResponseJSON(false, nil, fmt.Sprintf("invalid parent tree id: %v", err), "INVALID_ID")
		}
		downloadURL, code, err = extractSingleFileToObjectURLFromParentTree(ctx, repo, req.SnapshotID, req.FilePath, parentTreeID, trackProgress)
	} else {
		parsedID, err := client_adapter.ParseID(req.SnapshotID)
		if err != nil {
			return encodeResponseJSON(false, nil, fmt.Sprintf("invalid id: %v", err), "INVALID_ID")
		}
		snapshot, err := getOrLoadSnapshot(ctx, repo, req.SnapshotID, parsedID)
		if err != nil {
			return encodeResponseJSON(false, nil, fmt.Sprintf("load snapshot: %v", err), "LOAD_ERROR")
		}
		downloadURL, code, err = extractSingleFileToObjectURL(ctx, repo, req.SnapshotID, snapshot, req.FilePath, trackProgress)
	}
	if err != nil {
		if trackProgress {
			setExtractProgressInactive()
		}
		return encodeResponseJSON(false, nil, err.Error(), code)
	}

	return encodeResponseJSON(true, map[string]string{"local_path": downloadURL}, "", "")
}

func getExtractProgressJSON() string {
	extractProgressMu.Lock()
	state := extractProgressState
	extractProgressMu.Unlock()
	return encodeResponseJSON(true, state, "", "")
}

func getRepoStatsFromJSON(payload string) (out string) {
	req, err := decodeRequest(payload)
	if err != nil {
		return encodeResponseJSON(false, nil, fmt.Sprintf("invalid stats request: %v", err), "INVALID_INPUT")
	}

	ctx, cancel := operationContext()
	defer cancel()
	ctx, done := cancellable(ctx, opcancel.Stats)
	defer func() { out = done(out) }()
	repo, err := initRepo(ctx, req.Password)
	if err != nil {
		return encodeResticErrorJSON(err, err.Error(), "REPO_ERROR")
	}

	stats, err := computeRepoStats(ctx, repo)
	if err != nil {
		return encodeResponseJSON(false, nil, fmt.Sprintf("stats failed: %v", err), "STATS_ERROR")
	}

	return encodeResponseJSON(true, map[string]interface{}{
		"total_size_bytes":              stats.TotalSize,
		"total_file_count":              stats.TotalFileCount,
		"total_blob_count":              stats.TotalBlobCount,
		"snapshots_count":               stats.SnapshotsCount,
		"total_uncompressed_size_bytes": stats.TotalUncompressedSize,
		"compression_space_saving":      stats.CompressionSpaceSaving,
		"compression_ratio":             stats.CompressionRatio,
	}, "", "")
}

func updateOptimizationSettingsFromJSON(payload string) string {
	req, err := decodeRequest(payload)
	if err != nil {
		return encodeResponseJSON(false, nil, fmt.Sprintf("invalid settings: %v", err), "INVALID_INPUT")
	}
	rclone.SetBrowseCacheMemoryCap(req.BrowseCacheMemoryCapMB)
	return encodeResponseJSON(true, map[string]interface{}{"browseCacheMemoryCapMB": req.BrowseCacheMemoryCapMB}, "", "")
}
