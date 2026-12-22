//go:build js && wasm

package main

import (
	"encoding/json"
	"fmt"
	"maps"
	"strings"
	"sync"
	"syscall/js"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/backend"
	"github.com/SyncterOrg/Syncter/go/internal/debuglog"
	"github.com/SyncterOrg/Syncter/go/internal/resticops"
	"github.com/restic/restic/pkg/client_adapter"
	"golang.org/x/sync/singleflight"
)

var (
	currentRcloneBackend  *backend.RcloneBackend
	currentBackendRemote  string
	currentBackendPath    string
	repoGeneration        uint64
	cachedRepo            *client_adapter.Repository
	cachedRepoPwd         string
	cachedRepoCompression string
	cachedKeyHint         string
	repoStateMu           sync.RWMutex

	errRepositoryNotInitialized = resticops.ErrRepositoryNotInitialized
)

type snapshotCacheKey struct {
	generation uint64
	snapshotID string
}

type treeCacheKey struct {
	generation uint64
	treeID     client_adapter.ID
}

var (
	snapshotCacheMu sync.RWMutex
	snapshotCache   = map[snapshotCacheKey]*client_adapter.Snapshot{}

	treeCacheMu sync.RWMutex
	treeCache   = map[treeCacheKey]*client_adapter.Tree{}

	browserExtractedFileMu sync.RWMutex
	browserExtractedFiles  = map[string]string{}

	snapshotLoadGroup singleflight.Group
	treeLoadGroup     singleflight.Group
	repoInitGroup     singleflight.Group
)

var extractProgressMu sync.Mutex

var extractProgressState = struct {
	Active        bool   `json:"active"`
	FilesFinished uint64 `json:"files_finished"`
	FilesTotal    uint64 `json:"files_total"`
	BytesWritten  uint64 `json:"bytes_written"`
	BytesTotal    uint64 `json:"bytes_total"`
	CurrentPath   string `json:"current_path,omitempty"`
}{}

func resetExtractProgress() {
	extractProgressMu.Lock()
	extractProgressState.Active = false
	extractProgressState.FilesFinished = 0
	extractProgressState.FilesTotal = 0
	extractProgressState.BytesWritten = 0
	extractProgressState.BytesTotal = 0
	extractProgressState.CurrentPath = ""
	extractProgressMu.Unlock()
}

func updateExtractProgress(filesFinished, filesTotal, bytesWritten, bytesTotal uint64) {
	extractProgressMu.Lock()
	extractProgressState.Active = true
	extractProgressState.FilesFinished = filesFinished
	extractProgressState.FilesTotal = filesTotal
	extractProgressState.BytesWritten = bytesWritten
	extractProgressState.BytesTotal = bytesTotal
	extractProgressMu.Unlock()
}

func setExtractProgressCurrentPath(path string) {
	extractProgressMu.Lock()
	extractProgressState.CurrentPath = strings.TrimSpace(path)
	extractProgressMu.Unlock()
}

func setExtractProgressInactive() {
	extractProgressMu.Lock()
	extractProgressState.Active = false
	extractProgressMu.Unlock()
}

func resetRepositoryCaches() {
	snapshotCacheMu.Lock()
	snapshotCache = map[snapshotCacheKey]*client_adapter.Snapshot{}
	snapshotCacheMu.Unlock()

	treeCacheMu.Lock()
	treeCache = map[treeCacheKey]*client_adapter.Tree{}
	treeCacheMu.Unlock()

	browserExtractedFileMu.Lock()
	for _, value := range browserExtractedFiles {
		revokeBrowserObjectURLIfNeeded(value)
	}
	browserExtractedFiles = map[string]string{}
	browserExtractedFileMu.Unlock()

	resetExtractProgress()
}

func invalidateConnectedRepositoryState() {
	repoStateMu.Lock()
	repoGeneration++
	cachedRepo = nil
	cachedRepoPwd = ""
	cachedRepoCompression = ""
	cachedKeyHint = ""
	repoStateMu.Unlock()

	resetRepositoryCaches()
}

func setConnectedBackend(b *backend.RcloneBackend, remoteName, repoPath string) {
	repoStateMu.Lock()
	currentRcloneBackend = b
	currentBackendRemote = remoteName
	currentBackendPath = repoPath
	repoGeneration++
	cachedRepo = nil
	cachedRepoPwd = ""
	cachedRepoCompression = ""
	cachedKeyHint = ""
	repoStateMu.Unlock()

	resetRepositoryCaches()
}

func disconnectBackend() {
	repoStateMu.Lock()
	currentRcloneBackend = nil
	currentBackendRemote = ""
	currentBackendPath = ""
	repoGeneration++
	cachedRepo = nil
	cachedRepoPwd = ""
	cachedRepoCompression = ""
	cachedKeyHint = ""
	repoStateMu.Unlock()

	resetRepositoryCaches()
}

func lookupBrowserExtractedFile(snapshotID, filePath string) (string, bool) {
	key := snapshotID + ":" + filePath
	browserExtractedFileMu.RLock()
	value, ok := browserExtractedFiles[key]
	browserExtractedFileMu.RUnlock()
	return value, ok
}

func storeBrowserExtractedFile(snapshotID, filePath, dataURL string) {
	key := snapshotID + ":" + filePath
	browserExtractedFileMu.Lock()
	if existing, ok := browserExtractedFiles[key]; ok && existing != dataURL {
		revokeBrowserObjectURLIfNeeded(existing)
	}
	browserExtractedFiles[key] = dataURL
	browserExtractedFileMu.Unlock()
}

func revokeBrowserObjectURLIfNeeded(value string) {
	if !strings.HasPrefix(strings.TrimSpace(value), "blob:") {
		return
	}
	urlAPI := js.Global().Get("URL")
	if urlAPI.IsUndefined() || urlAPI.IsNull() {
		return
	}
	urlAPI.Call("revokeObjectURL", value)
}

func currentRepoGeneration() uint64 {
	repoStateMu.RLock()
	generation := repoGeneration
	repoStateMu.RUnlock()
	return generation
}

func repoInitSingleflightKey(generation uint64, pwd, compression string) string {
	return fmt.Sprintf("%d|%s|%s", generation, pwd, compression)
}

func snapshotCacheEntryKey(generation uint64, snapshotID string) snapshotCacheKey {
	return snapshotCacheKey{generation: generation, snapshotID: snapshotID}
}

func snapshotLoadSingleflightKey(generation uint64, snapshotID string) string {
	return fmt.Sprintf("%d|%s", generation, snapshotID)
}

func treeCacheEntryKey(generation uint64, treeID client_adapter.ID) treeCacheKey {
	return treeCacheKey{generation: generation, treeID: treeID}
}

func treeLoadSingleflightKey(generation uint64, treeID client_adapter.ID) string {
	return fmt.Sprintf("%d|%s", generation, treeID.String())
}

func debugElapsed(start time.Time, label string, format string, args ...interface{}) {
	debuglog.Elapsed(start, label, format, args...)
}

func isRemoteAuthExpiredError(err error) bool {
	return resticops.IsRemoteAuthExpired(err)
}

func remoteAuthExpiredMessage(remoteName string) string {
	remoteName = strings.TrimSpace(remoteName)
	if remoteName == "" || remoteName == "local" {
		return "cloud authentication expired; reconnect the cloud account and try again"
	}
	return fmt.Sprintf(
		"cloud authentication expired for remote %q; reconnect the cloud account and try again",
		remoteName,
	)
}

func resticErrorMetadata(err error, preferredCode string) (string, int) {
	return resticops.ErrorMetadata(err, preferredCode)
}

func encodeResticErrorJSON(err error, errMsg, code string) string {
	resolvedCode, exitCode := resticErrorMetadata(err, code)
	return encodeResponseWithExitCodeJSON(false, nil, errMsg, resolvedCode, exitCode)
}

func encodeResponseJSON(success bool, data interface{}, errMsg, code string) string {
	exitCode := client_adapter.ResticExitFailure
	if success {
		exitCode = client_adapter.ResticExitSuccess
	}
	return encodeResponseWithExitCodeJSON(success, data, errMsg, code, exitCode)
}

func encodeResponseWithExitCodeJSON(success bool, data interface{}, errMsg, code string, exitCode int) string {
	return encodeEnvelopeJSON(success, data, errMsg, code, exitCode, nil)
}

// encodeEnvelopeJSON is encodeResponseWithExitCodeJSON with further fields
// beside the data.
func encodeEnvelopeJSON(success bool, data interface{}, errMsg, code string, exitCode int, beside map[string]interface{}) string {
	resp := map[string]interface{}{
		"success":   success,
		"exit_code": exitCode,
	}
	maps.Copy(resp, beside)

	if data != nil {
		resp["data"] = data
	}

	if errMsg != "" {
		resp["error"] = errMsg
	}

	if code != "" {
		resp["code"] = code
	}

	jsonBytes, _ := json.Marshal(resp)
	return string(jsonBytes)
}
