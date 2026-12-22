package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/backend"
	"github.com/SyncterOrg/Syncter/go/internal/ignore"
	"github.com/SyncterOrg/Syncter/go/internal/opcancel"
	"github.com/SyncterOrg/Syncter/go/internal/rclone"
	"github.com/SyncterOrg/Syncter/go/internal/resticops"
	"github.com/golang-jwt/jwt/v4"
	"github.com/restic/restic/pkg/client_adapter"
)

var errEmbeddedLocalRepositoryNotInitialized = resticops.ErrRepositoryNotInitialized

var (
	embeddedLocalBackupProgressMu sync.RWMutex
	embeddedLocalBackupProgress   = newEmbeddedLocalIdleBackupProgress()

	embeddedLocalExtractProgressMu sync.Mutex
	embeddedLocalExtractProgress   = embeddedLocalExtractProgressState{}
)

type embeddedLocalBackupProgressState struct {
	MessageType      string    `json:"message_type"`
	Running          bool      `json:"running"`
	Phase            string    `json:"phase,omitempty"`
	SecondsElapsed   uint64    `json:"seconds_elapsed"`
	SecondsRemaining uint64    `json:"seconds_remaining"`
	PercentDone      float64   `json:"percent_done"`
	TotalFiles       uint64    `json:"total_files"`
	FilesDone        uint64    `json:"files_done"`
	TotalBytes       uint64    `json:"total_bytes"`
	BytesDone        uint64    `json:"bytes_done"`
	StartedAt        time.Time `json:"-"`
}

type embeddedLocalBackupRequest struct {
	Sources              []string        `json:"sources"`
	Password             string          `json:"password"`
	Tags                 []string        `json:"tags"`
	IncludePatterns      []string        `json:"include_patterns"`
	ExcludePatterns      []string        `json:"exclude_patterns"`
	ExcludePaths         []string        `json:"exclude_paths"`
	ExcludeIfPresent     []string        `json:"exclude_if_present"`
	SkipIfUnchanged      bool            `json:"skip_if_unchanged"`
	DryRun               bool            `json:"dry_run"`
	OneFileSystem        bool            `json:"one_file_system"`
	CaseInsensitiveMatch bool            `json:"case_insensitive_match"`
	ExcludeLargerThan    string          `json:"exclude_larger_than"`
	Compression          string          `json:"compression"`
	ExcludeRules         json.RawMessage `json:"exclude_rules"`
}

type embeddedLocalExtractProgressState struct {
	Active        bool   `json:"active"`
	FilesFinished uint64 `json:"files_finished"`
	FilesTotal    uint64 `json:"files_total"`
	BytesWritten  uint64 `json:"bytes_written"`
	BytesTotal    uint64 `json:"bytes_total"`
	CurrentPath   string `json:"current_path,omitempty"`
}

type embeddedLocalSnapshotBrowserEntry = resticops.BrowserEntry

type embeddedLocalSnapshotBrowserDirectoryData = resticops.BrowserDirectory

type embeddedLocalRepoStatsResult = resticops.RepositoryStats

type embeddedLocalExtractProgressPrinter struct{}

var embeddedLocalRestoreCompletedFiles uint64

// testEmbeddedLocalBackupFileDone, when set by a test, runs after each file is
// backed up so a test can revoke access to a chosen root mid-run.
var testEmbeddedLocalBackupFileDone func()

func (s *SyncServer) registerEmbeddedLocalRepositoryRoutes(mux *http.ServeMux) {
	mux.HandleFunc(
		"POST /api/v1/embedded/local-repository/{operation}",
		s.corsMiddleware(s.handleEmbeddedLocalRepositoryOperation),
	)
}

func (s *SyncServer) handleEmbeddedLocalRepositoryOperation(w http.ResponseWriter, r *http.Request) {
	if !s.canAccessEmbeddedLocalRepository(r) {
		s.writeEmbeddedLocalRepositoryJSON(
			w,
			http.StatusForbidden,
			embeddedLocalResponseWithExitCode(
				false,
				nil,
				"Embedded local repository operations require a request from the local machine or valid authentication.",
				"FORBIDDEN",
				client_adapter.ResticExitFailure,
			),
		)
		return
	}

	payload := map[string]interface{}{}
	if r.Body != nil {
		defer r.Body.Close()
		decoder := json.NewDecoder(r.Body)
		if err := decoder.Decode(&payload); err != nil && !errors.Is(err, context.Canceled) && err.Error() != "EOF" {
			s.writeEmbeddedLocalRepositoryJSON(
				w,
				http.StatusBadRequest,
				embeddedLocalResponseWithExitCode(false, nil, fmt.Sprintf("invalid request body: %v", err), "INVALID_INPUT", client_adapter.ResticExitFailure),
			)
			return
		}
	}

	operation := strings.TrimSpace(r.PathValue("operation"))
	ctx := r.Context()
	kind := embeddedLocalOperationKinds[operation]
	if kind != "" {
		var release func()
		ctx, release = opcancel.Start(ctx, kind)
		defer release()
	}
	result, status := s.executeEmbeddedLocalRepositoryOperation(ctx, operation, payload)
	if kind != "" && opcancel.ByUser(ctx) && result["success"] != true {
		result = embeddedLocalResponseWithExitCode(false, nil, kind+" cancelled", "CANCELLED", client_adapter.ResticExitInterrupted)
		status = http.StatusOK
	}
	s.writeEmbeddedLocalRepositoryJSON(w, status, result)
}

// embeddedLocalOperationKinds maps the long-running operations to the kind
// "cancelOperation" stops them by.
var embeddedLocalOperationKinds = map[string]string{
	"backup":                  opcancel.Backup,
	"restore":                 opcancel.Restore,
	"upgradeRepositoryLayout": opcancel.Layout,
	"check":                   opcancel.Check,
	"prune":                   opcancel.Prune,
	"extractFile":             opcancel.Extract,
	"extractFileWithProgress": opcancel.Extract,
	"extractSelection":        opcancel.Extract,
	"diffSnapshots":           opcancel.Diff,
	"forgetSnapshots":         opcancel.Forget,
	"forgetByPolicy":          opcancel.Forget,
	"rewriteSnapshot":         opcancel.Rewrite,
	"getRepoStats":            opcancel.Stats,
}

func (s *SyncServer) canAccessEmbeddedLocalRepository(r *http.Request) bool {
	if embeddedLocalRequestIsLoopback(r.RemoteAddr) {
		return true
	}

	authorization := strings.TrimSpace(r.Header.Get("Authorization"))
	if !strings.HasPrefix(authorization, "Bearer ") {
		return false
	}

	claims := &Claims{}
	_, err := jwt.ParseWithClaims(strings.TrimSpace(strings.TrimPrefix(authorization, "Bearer ")), claims, func(token *jwt.Token) (interface{}, error) {
		return []byte(s.jwtSecret), nil
	})
	return err == nil
}

func embeddedLocalRequestIsLoopback(remoteAddr string) bool {
	if strings.TrimSpace(remoteAddr) == "" {
		return false
	}

	host, _, err := net.SplitHostPort(remoteAddr)
	if err != nil {
		host = remoteAddr
	}
	host = strings.Trim(host, "[]")
	ip := net.ParseIP(host)
	return ip != nil && ip.IsLoopback()
}

func (s *SyncServer) executeEmbeddedLocalRepositoryOperation(
	ctx context.Context,
	operation string,
	payload map[string]interface{},
) (map[string]interface{}, int) {
	switch operation {
	case "connect":
		var req struct {
			RemoteName string `json:"remoteName"`
			Path       string `json:"path"`
		}
		if err := decodeEmbeddedLocalPayload(payload, &req); err != nil {
			return embeddedLocalInvalidInput(err), http.StatusBadRequest
		}
		if err := ensureEmbeddedLocalRemote(req.RemoteName); err != nil {
			return embeddedLocalResponseWithExitCode(false, nil, err.Error(), "LOCAL_ONLY", client_adapter.ResticExitFailure), http.StatusBadRequest
		}
		if _, err := openEmbeddedLocalBackend(ctx, req.Path); err != nil {
			return embeddedLocalResponseWithExitCode(false, nil, fmt.Sprintf("failed to connect: %v", err), "CONNECT_ERROR", client_adapter.ResticExitFailure), http.StatusBadRequest
		}
		return embeddedLocalResponseWithExitCode(true, map[string]string{
			"status": "connected",
			"remote": "local",
			"path":   strings.TrimSpace(req.Path),
		}, "", "", client_adapter.ResticExitSuccess), http.StatusOK

	case "cancelOperation":
		var req struct {
			Kind string `json:"kind"`
		}
		if err := decodeEmbeddedLocalPayload(payload, &req); err != nil {
			return embeddedLocalInvalidInput(err), http.StatusBadRequest
		}
		if n := opcancel.Cancel(strings.TrimSpace(req.Kind)); n > 0 {
			return embeddedLocalResponseWithExitCode(true, map[string]int{"cancelled": n}, "", "", client_adapter.ResticExitSuccess), http.StatusOK
		}
		return embeddedLocalResponseWithExitCode(false, nil, "nothing to cancel", "NOT_RUNNING", client_adapter.ResticExitFailure), http.StatusOK

	case "disconnect":
		return embeddedLocalResponseWithExitCode(true, map[string]bool{"disconnected": true}, "", "", client_adapter.ResticExitSuccess), http.StatusOK

	case "initRepository":
		var req struct {
			Remote   string `json:"remote"`
			Path     string `json:"path"`
			Password string `json:"password"`
		}
		if err := decodeEmbeddedLocalPayload(payload, &req); err != nil {
			return embeddedLocalInvalidInput(err), http.StatusBadRequest
		}
		if err := ensureEmbeddedLocalRemote(req.Remote); err != nil {
			return embeddedLocalResponseWithExitCode(false, nil, err.Error(), "LOCAL_ONLY", client_adapter.ResticExitFailure), http.StatusBadRequest
		}
		backendRef, err := openEmbeddedLocalBackend(ctx, req.Path)
		if err != nil {
			return embeddedLocalResponseWithExitCode(false, nil, fmt.Sprintf("failed to connect: %v", err), "CONNECT_ERROR", client_adapter.ResticExitFailure), http.StatusBadRequest
		}
		repo, err := resticops.InitRepository(ctx, backendRef, strings.TrimSpace(req.Password))
		if err != nil {
			code := "INIT_ERROR"
			if resticops.IsRepositoryExists(err) {
				code = "REPOSITORY_EXISTS"
			}
			return embeddedLocalResticErrorResponse(err, fmt.Sprintf("init failed: %v", err), code), http.StatusBadRequest
		}
		return embeddedLocalResponseWithExitCode(true, map[string]string{
			"message": "repository initialized",
			"id":      repo.Config().ID,
		}, "", "", client_adapter.ResticExitSuccess), http.StatusOK

	case "listSnapshots":
		var req struct {
			Path string `json:"path"`
		}
		if err := decodeEmbeddedLocalPayload(payload, &req); err != nil {
			return embeddedLocalInvalidInput(err), http.StatusBadRequest
		}
		backendRef, err := openEmbeddedLocalBackend(ctx, req.Path)
		if err != nil {
			return embeddedLocalResponseWithExitCode(false, nil, fmt.Sprintf("failed to connect: %v", err), "CONNECT_ERROR", client_adapter.ResticExitFailure), http.StatusBadRequest
		}
		snapshots, err := backendRef.ListSnapshots(ctx)
		if err != nil {
			return embeddedLocalResticErrorResponse(err, fmt.Sprintf("failed to list snapshots: %v", err), "LIST_ERROR"), http.StatusBadRequest
		}
		return embeddedLocalResponseWithExitCode(true, snapshots, "", "", client_adapter.ResticExitSuccess), http.StatusOK

	case "prepareRepository":
		var req struct {
			Path     string `json:"path"`
			Password string `json:"password"`
		}
		if err := decodeEmbeddedLocalPayload(payload, &req); err != nil {
			return embeddedLocalInvalidInput(err), http.StatusBadRequest
		}
		if _, _, err := openEmbeddedLocalRepository(ctx, req.Path, req.Password); err != nil {
			return embeddedLocalResticErrorResponse(err, fmt.Sprintf("failed to open repo: %v", err), "REPO_ERROR"), http.StatusBadRequest
		}
		return embeddedLocalResponseWithExitCode(true, map[string]bool{"prepared": true}, "", "", client_adapter.ResticExitSuccess), http.StatusOK

	case "getSnapshotSummariesBatch":
		var req struct {
			Path        string   `json:"path"`
			SnapshotIDs []string `json:"snapshotIDs"`
			Password    string   `json:"password"`
		}
		if err := decodeEmbeddedLocalPayload(payload, &req); err != nil {
			return embeddedLocalInvalidInput(err), http.StatusBadRequest
		}
		_, repo, err := openEmbeddedLocalRepository(ctx, req.Path, req.Password)
		if err != nil {
			return embeddedLocalResticErrorResponse(err, fmt.Sprintf("failed to open repo: %v", err), "REPO_ERROR"), http.StatusBadRequest
		}
		summaries, err := loadEmbeddedLocalSnapshotSummaries(ctx, repo, req.SnapshotIDs)
		if err != nil {
			return embeddedLocalResponseWithExitCode(false, nil, fmt.Sprintf("failed to load snapshots: %v", err), "LOAD_ERROR", client_adapter.ResticExitFailure), http.StatusBadRequest
		}
		return embeddedLocalResponseWithExitCode(true, summaries, "", "", client_adapter.ResticExitSuccess), http.StatusOK

	case "getSnapshot":
		var req struct {
			Path       string `json:"path"`
			SnapshotID string `json:"snapshotID"`
			Password   string `json:"password"`
		}
		if err := decodeEmbeddedLocalPayload(payload, &req); err != nil {
			return embeddedLocalInvalidInput(err), http.StatusBadRequest
		}
		_, repo, err := openEmbeddedLocalRepository(ctx, req.Path, req.Password)
		if err != nil {
			return embeddedLocalResticErrorResponse(err, fmt.Sprintf("failed to open repo: %v", err), "REPO_ERROR"), http.StatusBadRequest
		}
		parsedID, err := client_adapter.ParseID(strings.TrimSpace(req.SnapshotID))
		if err != nil {
			return embeddedLocalResponseWithExitCode(false, nil, fmt.Sprintf("invalid snapshot ID: %v", err), "INVALID_ID", client_adapter.ResticExitFailure), http.StatusBadRequest
		}
		snapshot, err := client_adapter.LoadSnapshot(ctx, repo, parsedID)
		if err != nil {
			return embeddedLocalResponseWithExitCode(false, nil, fmt.Sprintf("failed to load snapshot: %v", err), "LOAD_ERROR", client_adapter.ResticExitFailure), http.StatusBadRequest
		}
		return embeddedLocalResponseWithExitCode(true, embeddedLocalSnapshotSummaryData(req.SnapshotID, snapshot), "", "", client_adapter.ResticExitSuccess), http.StatusOK

	case "backup":
		var req embeddedLocalBackupRequest
		if err := decodeEmbeddedLocalPayload(payload, &req); err != nil {
			return embeddedLocalInvalidInput(err), http.StatusBadRequest
		}
		path, err := payloadString(payload, "path")
		if err != nil {
			return embeddedLocalInvalidInput(err), http.StatusBadRequest
		}
		result := runEmbeddedLocalBackup(ctx, strings.TrimSpace(path), req)
		return result, http.StatusOK

	case "detectIgnoreFiles":
		raw, err := json.Marshal(payload)
		if err != nil {
			return embeddedLocalInvalidInput(err), http.StatusBadRequest
		}
		paths, recursive, err := ignore.ParseDetectLocalRequest(raw)
		if err != nil {
			return embeddedLocalResponseWithExitCode(false, nil, err.Error(), "INVALID_INPUT", client_adapter.ResticExitFailure), http.StatusBadRequest
		}
		return embeddedLocalResponseWithExitCode(true, ignore.DetectLocal(paths, recursive), "", "", client_adapter.ResticExitSuccess), http.StatusOK

	case "getBackupProgress":
		return embeddedLocalResponseWithExitCode(true, snapshotEmbeddedLocalBackupProgress(), "", "", client_adapter.ResticExitSuccess), http.StatusOK

	case "restore":
		var req struct {
			Path       string `json:"path"`
			SnapshotID string `json:"snapshotID"`
			Dest       string `json:"dest"`
			Password   string `json:"password"`
		}
		if err := decodeEmbeddedLocalPayload(payload, &req); err != nil {
			return embeddedLocalInvalidInput(err), http.StatusBadRequest
		}
		result := restoreEmbeddedLocalSnapshot(ctx, req.Path, req.SnapshotID, req.Dest, req.Password)
		return result, http.StatusOK

	case "repositoryLayout":
		var req struct {
			Path string `json:"path"`
		}
		if err := decodeEmbeddedLocalPayload(payload, &req); err != nil {
			return embeddedLocalInvalidInput(err), http.StatusBadRequest
		}
		backendRef, err := openEmbeddedLocalBackend(ctx, req.Path)
		if err != nil {
			return embeddedLocalResponseWithExitCode(false, nil, fmt.Sprintf("failed to connect: %v", err), "CONNECT_ERROR", client_adapter.ResticExitFailure), http.StatusBadRequest
		}
		status, err := resticops.RepositoryLayout(ctx, backendRef)
		if err != nil {
			return embeddedLocalResticErrorResponse(err, fmt.Sprintf("detect repository layout: %v", err), "LAYOUT_ERROR"), http.StatusOK
		}
		return embeddedLocalResponseWithExitCode(true, status, "", "", client_adapter.ResticExitSuccess), http.StatusOK

	case "upgradeRepositoryLayout":
		var req struct {
			Path     string `json:"path"`
			Password string `json:"password"`
			Confirm  bool   `json:"confirm"`
		}
		if err := decodeEmbeddedLocalPayload(payload, &req); err != nil {
			return embeddedLocalInvalidInput(err), http.StatusBadRequest
		}
		if !req.Confirm {
			return embeddedLocalResponseWithExitCode(false, nil, "upgrading the repository layout requires confirm", "CONFIRM_REQUIRED", client_adapter.ResticExitFailure), http.StatusOK
		}
		backendRef, repo, err := openEmbeddedLocalRepository(ctx, req.Path, req.Password)
		if err != nil {
			return embeddedLocalResticErrorResponse(err, err.Error(), "REPO_ERROR"), http.StatusOK
		}
		progress, err := resticops.UpgradeLayout(ctx, backendRef, repo, nil)
		if err != nil {
			return embeddedLocalResticErrorResponse(err, err.Error(), resticops.Code(err, "LAYOUT_UPGRADE_ERROR")), http.StatusOK
		}
		return embeddedLocalResponseWithExitCode(true, progress, "", "", client_adapter.ResticExitSuccess), http.StatusOK

	case "check":
		var req struct {
			Path     string `json:"path"`
			Password string `json:"password"`
		}
		if err := decodeEmbeddedLocalPayload(payload, &req); err != nil {
			return embeddedLocalInvalidInput(err), http.StatusBadRequest
		}
		return checkEmbeddedLocalRepository(ctx, req.Path, req.Password), http.StatusOK

	case "prune":
		var req struct {
			Path          string `json:"path"`
			Password      string `json:"password"`
			UnusedPercent string `json:"unusedPercent"`
		}
		if err := decodeEmbeddedLocalPayload(payload, &req); err != nil {
			return embeddedLocalInvalidInput(err), http.StatusBadRequest
		}
		return pruneEmbeddedLocalRepository(ctx, req.Path, req.Password, req.UnusedPercent), http.StatusOK

	case "listDir":
		var req struct {
			Path       string `json:"path"`
			SnapshotID string `json:"snapshotID"`
			BrowseDir  string `json:"browseDir"`
			Password   string `json:"password"`
		}
		if err := decodeEmbeddedLocalPayload(payload, &req); err != nil {
			return embeddedLocalInvalidInput(err), http.StatusBadRequest
		}
		return listEmbeddedLocalDirectory(ctx, req.Path, req.SnapshotID, req.BrowseDir, req.Password), http.StatusOK

	case "extractFile":
		var req struct {
			Path       string `json:"path"`
			SnapshotID string `json:"snapshotID"`
			FilePath   string `json:"filePath"`
			Password   string `json:"password"`
		}
		if err := decodeEmbeddedLocalPayload(payload, &req); err != nil {
			return embeddedLocalInvalidInput(err), http.StatusBadRequest
		}
		return extractEmbeddedLocalFile(ctx, req.Path, req.SnapshotID, req.FilePath, req.Password, false), http.StatusOK

	case "diffSnapshots":
		var req struct {
			Path        string `json:"path"`
			SnapshotID1 string `json:"snapshotId1"`
			SnapshotID2 string `json:"snapshotId2"`
			Password    string `json:"password"`
		}
		if err := decodeEmbeddedLocalPayload(payload, &req); err != nil {
			return embeddedLocalInvalidInput(err), http.StatusBadRequest
		}
		return diffEmbeddedLocalSnapshots(ctx, req.Path, req.SnapshotID1, req.SnapshotID2, req.Password), http.StatusOK

	case "forgetSnapshots":
		var req struct {
			Path        string   `json:"path"`
			SnapshotIDs []string `json:"snapshotIds"`
			Password    string   `json:"password"`
		}
		if err := decodeEmbeddedLocalPayload(payload, &req); err != nil {
			return embeddedLocalInvalidInput(err), http.StatusBadRequest
		}
		return forgetEmbeddedLocalSnapshots(ctx, req.Path, req.SnapshotIDs, req.Password), http.StatusOK

	case "forgetByPolicy":
		var req struct {
			Path     string                 `json:"path"`
			Password string                 `json:"password"`
			Policy   map[string]interface{} `json:"policy"`
			GroupBy  map[string]interface{} `json:"groupBy"`
			DryRun   bool                   `json:"dryRun"`
		}
		if err := decodeEmbeddedLocalPayload(payload, &req); err != nil {
			return embeddedLocalInvalidInput(err), http.StatusBadRequest
		}
		return forgetEmbeddedLocalSnapshotsByPolicy(ctx, req.Path, req.Password, req.Policy, req.GroupBy, req.DryRun), http.StatusOK

	case "rewriteSnapshot":
		var req struct {
			Path         string   `json:"path"`
			SnapshotID   string   `json:"snapshotId"`
			ExcludePaths []string `json:"excludePaths"`
			Password     string   `json:"password"`
		}
		if err := decodeEmbeddedLocalPayload(payload, &req); err != nil {
			return embeddedLocalInvalidInput(err), http.StatusBadRequest
		}
		return rewriteEmbeddedLocalSnapshot(ctx, req.Path, req.SnapshotID, req.ExcludePaths, req.Password), http.StatusOK

	case "extractFileWithProgress":
		var req struct {
			Path         string `json:"path"`
			SnapshotID   string `json:"snapshotID"`
			FilePath     string `json:"filePath"`
			Password     string `json:"password"`
			ParentTreeID string `json:"parentTreeId"`
		}
		if err := decodeEmbeddedLocalPayload(payload, &req); err != nil {
			return embeddedLocalInvalidInput(err), http.StatusBadRequest
		}
		return extractEmbeddedLocalFile(ctx, req.Path, req.SnapshotID, req.FilePath, req.Password, true), http.StatusOK

	case "getExtractProgress":
		return embeddedLocalResponseWithExitCode(true, snapshotEmbeddedLocalExtractProgress(), "", "", client_adapter.ResticExitSuccess), http.StatusOK

	case "extractSelection":
		var req struct {
			Path       string   `json:"path"`
			SnapshotID string   `json:"snapshotID"`
			Paths      []string `json:"paths"`
			Password   string   `json:"password"`
			DestPath   string   `json:"destPath"`
		}
		if err := decodeEmbeddedLocalPayload(payload, &req); err != nil {
			return embeddedLocalInvalidInput(err), http.StatusBadRequest
		}
		return extractEmbeddedLocalSelection(ctx, req.Path, req.SnapshotID, req.Paths, req.Password, req.DestPath), http.StatusOK

	case "getRepoStats":
		var req struct {
			Path     string `json:"path"`
			Password string `json:"password"`
		}
		if err := decodeEmbeddedLocalPayload(payload, &req); err != nil {
			return embeddedLocalInvalidInput(err), http.StatusBadRequest
		}
		return getEmbeddedLocalRepositoryStats(ctx, req.Path, req.Password), http.StatusOK

	case "updateOptimizationSettings":
		var req struct {
			BrowseCacheMemoryCapMB int `json:"browseCacheMemoryCapMB"`
		}
		if err := decodeEmbeddedLocalPayload(payload, &req); err != nil {
			return embeddedLocalInvalidInput(err), http.StatusBadRequest
		}
		rclone.SetBrowseCacheMemoryCap(req.BrowseCacheMemoryCapMB)
		return embeddedLocalResponseWithExitCode(true, map[string]interface{}{
			"browseCacheMemoryCapMB": req.BrowseCacheMemoryCapMB,
		}, "", "", client_adapter.ResticExitSuccess), http.StatusOK

	default:
		return embeddedLocalResponseWithExitCode(false, nil, fmt.Sprintf("unsupported embedded local repository operation: %s", operation), "UNSUPPORTED_OPERATION", client_adapter.ResticExitFailure), http.StatusNotFound
	}
}

func (s *SyncServer) writeEmbeddedLocalRepositoryJSON(w http.ResponseWriter, status int, payload map[string]interface{}) {
	w.WriteHeader(status)
	if err := json.NewEncoder(w).Encode(payload); err != nil {
		log.Printf("failed to encode embedded local repository response: %v", err)
	}
}

func decodeEmbeddedLocalPayload(input map[string]interface{}, out interface{}) error {
	raw, err := json.Marshal(input)
	if err != nil {
		return err
	}
	if string(raw) == "null" {
		raw = []byte("{}")
	}
	return json.Unmarshal(raw, out)
}

func ensureEmbeddedLocalRemote(remote string) error {
	normalized := strings.TrimSpace(remote)
	if normalized == "" || normalized == "local" {
		return nil
	}
	return fmt.Errorf("only machine-local repositories are supported by the embedded server-backed repository adapter")
}

func payloadString(payload map[string]interface{}, key string) (string, error) {
	value, ok := payload[key]
	if !ok {
		return "", fmt.Errorf("%s is required", key)
	}
	text, ok := value.(string)
	if !ok {
		return "", fmt.Errorf("%s must be a string", key)
	}
	if strings.TrimSpace(text) == "" {
		return "", fmt.Errorf("%s is required", key)
	}
	return text, nil
}

func embeddedLocalInvalidInput(err error) map[string]interface{} {
	return embeddedLocalResponseWithExitCode(false, nil, err.Error(), "INVALID_INPUT", client_adapter.ResticExitFailure)
}

func embeddedLocalResponseWithExitCode(success bool, data interface{}, errMsg, code string, exitCode int) map[string]interface{} {
	response := map[string]interface{}{
		"success":   success,
		"exit_code": exitCode,
	}
	if data != nil {
		response["data"] = data
	}
	if strings.TrimSpace(errMsg) != "" {
		response["error"] = errMsg
	}
	if strings.TrimSpace(code) != "" {
		response["code"] = code
	}
	return response
}

func embeddedLocalResticErrorResponse(err error, message, code string) map[string]interface{} {
	resolvedCode, exitCode := embeddedLocalResticErrorMetadata(err, code)
	return embeddedLocalResponseWithExitCode(false, nil, message, resolvedCode, exitCode)
}

func embeddedLocalResticErrorMetadata(err error, preferredCode string) (string, int) {
	return resticops.ErrorMetadata(err, preferredCode)
}

func openEmbeddedLocalBackend(ctx context.Context, path string) (*backend.RcloneBackend, error) {
	normalizedPath := strings.TrimSpace(path)
	if normalizedPath == "" {
		return nil, fmt.Errorf("path is required")
	}
	return backend.NewRcloneBackend(ctx, "local", normalizedPath)
}

func openEmbeddedLocalRepository(ctx context.Context, path, password string) (*backend.RcloneBackend, *client_adapter.Repository, error) {
	return openEmbeddedLocalRepositoryWithOptions(ctx, path, password, client_adapter.Options{})
}

func openEmbeddedLocalRepositoryWithCompression(ctx context.Context, path, password, compression string) (*backend.RcloneBackend, *client_adapter.Repository, error) {
	mode, err := client_adapter.ParseCompressionMode(strings.TrimSpace(compression))
	if err != nil {
		return nil, nil, err
	}
	return openEmbeddedLocalRepositoryWithOptions(ctx, path, password, client_adapter.Options{Compression: mode})
}

func openEmbeddedLocalRepositoryWithOptions(ctx context.Context, path, password string, opts client_adapter.Options) (*backend.RcloneBackend, *client_adapter.Repository, error) {
	backendRef, err := openEmbeddedLocalBackend(ctx, path)
	if err != nil {
		return nil, nil, err
	}
	repo, err := resticops.OpenRepository(ctx, backendRef, strings.TrimSpace(password), resticops.OpenOptions{Repository: opts})
	if err != nil {
		return nil, nil, err
	}
	return backendRef, repo, nil
}

func embeddedLocalSnapshotSummaryData(snapshotID string, snapshot *client_adapter.Snapshot) map[string]interface{} {
	excludes := snapshot.Excludes
	if excludes == nil {
		excludes = []string{}
	}
	return map[string]interface{}{
		"id":       snapshotID,
		"time":     snapshot.Time.Format("2006-01-02T15:04:05Z07:00"),
		"paths":    snapshot.Paths,
		"hostname": snapshot.Hostname,
		"username": snapshot.Username,
		"tags":     snapshot.Tags,
		"excludes": excludes,
	}
}

func loadEmbeddedLocalSnapshotSummaries(ctx context.Context, repo *client_adapter.Repository, snapshotIDs []string) ([]map[string]interface{}, error) {
	summaries := make([]map[string]interface{}, 0, len(snapshotIDs))
	for _, snapshotID := range snapshotIDs {
		parsedID, err := client_adapter.ParseID(snapshotID)
		if err != nil {
			continue
		}
		snapshot, err := client_adapter.LoadSnapshot(ctx, repo, parsedID)
		if err != nil {
			continue
		}
		summaries = append(summaries, embeddedLocalSnapshotSummaryData(snapshotID, snapshot))
	}
	return summaries, nil
}

func newEmbeddedLocalIdleBackupProgress() embeddedLocalBackupProgressState {
	return embeddedLocalBackupProgressState{MessageType: "status"}
}

func beginEmbeddedLocalBackupProgress(phase string) {
	embeddedLocalBackupProgressMu.Lock()
	defer embeddedLocalBackupProgressMu.Unlock()
	embeddedLocalBackupProgress = embeddedLocalBackupProgressState{
		MessageType: "status",
		Running:     true,
		Phase:       phase,
		StartedAt:   time.Now(),
	}
	refreshEmbeddedLocalBackupProgressLocked()
}

func mutateEmbeddedLocalBackupProgress(update func(*embeddedLocalBackupProgressState)) {
	embeddedLocalBackupProgressMu.Lock()
	defer embeddedLocalBackupProgressMu.Unlock()
	update(&embeddedLocalBackupProgress)
	refreshEmbeddedLocalBackupProgressLocked()
}

func finishEmbeddedLocalBackupProgress(phase string, percentOverride *float64) {
	embeddedLocalBackupProgressMu.Lock()
	defer embeddedLocalBackupProgressMu.Unlock()
	embeddedLocalBackupProgress.Running = false
	embeddedLocalBackupProgress.Phase = phase
	refreshEmbeddedLocalBackupProgressLocked()
	if percentOverride != nil {
		embeddedLocalBackupProgress.PercentDone = *percentOverride
	}
	if !embeddedLocalBackupProgress.Running {
		embeddedLocalBackupProgress.SecondsRemaining = 0
	}
}

func snapshotEmbeddedLocalBackupProgress() embeddedLocalBackupProgressState {
	embeddedLocalBackupProgressMu.RLock()
	defer embeddedLocalBackupProgressMu.RUnlock()
	progress := embeddedLocalBackupProgress
	if !progress.StartedAt.IsZero() {
		progress.SecondsElapsed = uint64(time.Since(progress.StartedAt).Seconds())
	}
	if !progress.Running {
		progress.SecondsRemaining = 0
	}
	return progress
}

func refreshEmbeddedLocalBackupProgressLocked() {
	if embeddedLocalBackupProgress.StartedAt.IsZero() {
		embeddedLocalBackupProgress.PercentDone = 0
		embeddedLocalBackupProgress.SecondsElapsed = 0
		embeddedLocalBackupProgress.SecondsRemaining = 0
		return
	}

	embeddedLocalBackupProgress.SecondsElapsed = uint64(time.Since(embeddedLocalBackupProgress.StartedAt).Seconds())

	var percent float64
	if embeddedLocalBackupProgress.TotalBytes > 0 {
		percent = float64(embeddedLocalBackupProgress.BytesDone) / float64(embeddedLocalBackupProgress.TotalBytes)
	} else if embeddedLocalBackupProgress.TotalFiles > 0 {
		percent = float64(embeddedLocalBackupProgress.FilesDone) / float64(embeddedLocalBackupProgress.TotalFiles)
	}
	if percent < 0 {
		percent = 0
	}
	if percent > 1 {
		percent = 1
	}
	embeddedLocalBackupProgress.PercentDone = percent

	if !embeddedLocalBackupProgress.Running || percent <= 0 || percent >= 1 {
		embeddedLocalBackupProgress.SecondsRemaining = 0
		return
	}

	embeddedLocalBackupProgress.SecondsRemaining = uint64((float64(embeddedLocalBackupProgress.SecondsElapsed) * (1 - percent)) / percent)
}

func resetEmbeddedLocalExtractProgress() {
	embeddedLocalExtractProgressMu.Lock()
	defer embeddedLocalExtractProgressMu.Unlock()
	embeddedLocalExtractProgress = embeddedLocalExtractProgressState{}
}

func updateEmbeddedLocalExtractProgress(filesFinished, filesTotal, bytesWritten, bytesTotal uint64) {
	embeddedLocalExtractProgressMu.Lock()
	defer embeddedLocalExtractProgressMu.Unlock()
	embeddedLocalExtractProgress.Active = true
	embeddedLocalExtractProgress.FilesFinished = filesFinished
	embeddedLocalExtractProgress.FilesTotal = filesTotal
	embeddedLocalExtractProgress.BytesWritten = bytesWritten
	embeddedLocalExtractProgress.BytesTotal = bytesTotal
}

func setEmbeddedLocalExtractProgressCurrentPath(path string) {
	embeddedLocalExtractProgressMu.Lock()
	defer embeddedLocalExtractProgressMu.Unlock()
	embeddedLocalExtractProgress.CurrentPath = strings.TrimSpace(path)
}

func setEmbeddedLocalExtractProgressInactive() {
	embeddedLocalExtractProgressMu.Lock()
	defer embeddedLocalExtractProgressMu.Unlock()
	embeddedLocalExtractProgress.Active = false
}

func snapshotEmbeddedLocalExtractProgress() embeddedLocalExtractProgressState {
	embeddedLocalExtractProgressMu.Lock()
	defer embeddedLocalExtractProgressMu.Unlock()
	return embeddedLocalExtractProgress
}

func (printer *embeddedLocalExtractProgressPrinter) Update(state client_adapter.RestoreState, _ time.Duration) {
	updateEmbeddedLocalExtractProgress(state.FilesFinished, state.FilesTotal, state.AllBytesWritten, state.AllBytesTotal)
}

func (printer *embeddedLocalExtractProgressPrinter) Error(_ string, err error) error {
	return err
}

func (printer *embeddedLocalExtractProgressPrinter) CompleteItem(action client_adapter.RestoreItemAction, item string, _ uint64) {
	if string(action) == "file restored" || string(action) == "file updated" {
		embeddedLocalExtractProgressMu.Lock()
		embeddedLocalRestoreCompletedFiles++
		embeddedLocalExtractProgressMu.Unlock()
	}
	setEmbeddedLocalExtractProgressCurrentPath(item)
}

func (printer *embeddedLocalExtractProgressPrinter) Finish(state client_adapter.RestoreState, _ time.Duration) {
	updateEmbeddedLocalExtractProgress(state.FilesFinished, state.FilesTotal, state.AllBytesWritten, state.AllBytesTotal)
	setEmbeddedLocalExtractProgressInactive()
}

func (printer *embeddedLocalExtractProgressPrinter) NewCounter(_ string) client_adapter.ProgressCounter {
	return client_adapter.NoopCounter
}

func (printer *embeddedLocalExtractProgressPrinter) NewCounterTerminalOnly(_ string) client_adapter.ProgressCounter {
	return client_adapter.NoopCounter
}

func (printer *embeddedLocalExtractProgressPrinter) E(_ string, _ ...interface{})  {}
func (printer *embeddedLocalExtractProgressPrinter) S(_ string, _ ...interface{})  {}
func (printer *embeddedLocalExtractProgressPrinter) PT(_ string, _ ...interface{}) {}
func (printer *embeddedLocalExtractProgressPrinter) P(_ string, _ ...interface{})  {}
func (printer *embeddedLocalExtractProgressPrinter) V(_ string, _ ...interface{})  {}
func (printer *embeddedLocalExtractProgressPrinter) VV(_ string, _ ...interface{}) {}

func scanEmbeddedLocalBackupSources(targets []string, selectByName client_adapter.SelectByNameFunc, selectByInfo client_adapter.SelectFunc) (uint64, uint64) {
	fileSystem := client_adapter.NewLocalFS()
	scanner := client_adapter.NewScanner(fileSystem)
	scanner.SelectByName = selectByName
	scanner.Select = selectByInfo
	scanner.Error = func(item string, err error) error {
		log.Printf("embedded local backup scan warning path=%q err=%v", item, err)
		return nil
	}

	var totalFiles uint64
	var totalBytes uint64
	scanner.Result = func(_ string, stats client_adapter.ScanStats) {
		totalFiles = uint64(stats.Files)
		totalBytes = stats.Bytes
	}

	if err := scanner.Scan(context.Background(), targets); err != nil {
		log.Printf("embedded local backup scan failed: %v", err)
	}

	return totalFiles, totalBytes
}

func trimEmbeddedLocalStrings(values []string) []string {
	seen := make(map[string]struct{}, len(values))
	result := make([]string, 0, len(values))
	for _, raw := range values {
		value := strings.TrimSpace(raw)
		if value == "" {
			continue
		}
		if _, exists := seen[value]; exists {
			continue
		}
		seen[value] = struct{}{}
		result = append(result, value)
	}
	return result
}

func normalizeEmbeddedLocalPaths(values []string) ([]string, error) {
	paths := trimEmbeddedLocalStrings(values)
	result := make([]string, 0, len(paths))
	for _, value := range paths {
		absPath, err := filepath.Abs(value)
		if err != nil {
			return nil, err
		}
		result = append(result, filepath.Clean(absPath))
	}
	return result, nil
}

func runEmbeddedLocalBackup(ctx context.Context, path string, req embeddedLocalBackupRequest) map[string]interface{} {
	// As in the engine: until the archiver starts a cancel aborts at once;
	// then it stops the archiver gracefully, keeping what was uploaded.
	cancelCtx := ctx
	work, abort := context.WithCancel(context.WithoutCancel(ctx))
	defer abort()
	stopAborting := context.AfterFunc(cancelCtx, abort)
	ctx = work
	beginEmbeddedLocalBackupProgress("starting")
	snapshotTime := time.Now()
	hostname, hostErr := os.Hostname()
	if hostErr != nil {
		hostname = ""
	}

	targets, err := normalizeEmbeddedLocalPaths(req.Sources)
	if err != nil {
		finishEmbeddedLocalBackupProgress("failed", nil)
		return embeddedLocalResponseWithExitCode(false, nil, fmt.Sprintf("invalid source path: %v", err), "INVALID_PATH", client_adapter.ResticExitFailure)
	}
	if len(targets) == 0 {
		finishEmbeddedLocalBackupProgress("failed", nil)
		return embeddedLocalResponseWithExitCode(false, nil, "at least one source path is required", "INVALID_INPUT", client_adapter.ResticExitFailure)
	}

	preflightFS := client_adapter.NewLocalFS()
	if issues := resticops.CheckSourcesReadable(cancelCtx, preflightFS, targets); len(issues) > 0 {
		if cancelCtx.Err() != nil {
			finishEmbeddedLocalBackupProgress("cancelled", nil)
			return embeddedLocalResponseWithExitCode(false, nil, "backup cancelled", "CANCELLED", client_adapter.ResticExitInterrupted)
		}
		finishEmbeddedLocalBackupProgress("failed", nil)
		return embeddedLocalResponseWithExitCode(false, map[string]interface{}{"unreadable": issues},
			"cannot read selected sources: "+resticops.DescribeUnreadable(issues), "SOURCE_UNREADABLE", client_adapter.ResticExitFailure)
	}

	_, repo, err := openEmbeddedLocalRepositoryWithCompression(ctx, path, req.Password, req.Compression)
	if err != nil {
		finishEmbeddedLocalBackupProgress("failed", nil)
		return embeddedLocalResticErrorResponse(err, err.Error(), "REPO_ERROR")
	}

	if req.DryRun {
		// Safe: this repository instance is opened per request, never cached.
		client_adapter.SetRepositoryDryRun(repo)
	} else {
		unlock, lockedCtx, err := resticops.LockForBackup(ctx, repo)
		if err != nil {
			finishEmbeddedLocalBackupProgress("failed", nil)
			return embeddedLocalResticErrorResponse(err, err.Error(), resticops.Code(err, "REPO_ERROR"))
		}
		defer unlock()
		ctx = lockedCtx
	}

	backupWarnings := &resticops.Warnings{}
	filters, err := resticops.BuildBackupFilters(embeddedLocalBackupFilterRequest(req), targets, resticops.BackupFilterEnv{Warnings: backupWarnings})
	selectByName, selectByInfo := filters.SelectByName, filters.Select
	if err != nil {
		finishEmbeddedLocalBackupProgress("failed", nil)
		return embeddedLocalResponseWithExitCode(false, nil, fmt.Sprintf("invalid backup filters: %v", err), "INVALID_FILTERS", client_adapter.ResticExitFailure)
	}
	preflight, inspectErr := resticops.InspectBackupSources(ctx, preflightFS, targets, selectByName, selectByInfo)
	if inspectErr != nil {
		if ctx.Err() != nil {
			finishEmbeddedLocalBackupProgress("cancelled", nil)
			return embeddedLocalResponseWithExitCode(false, nil, "backup cancelled", "CANCELLED", client_adapter.ResticExitInterrupted)
		}
		finishEmbeddedLocalBackupProgress("failed", nil)
		return embeddedLocalResponseWithExitCode(false, nil, fmt.Sprintf("inspect selected sources: %v", inspectErr), "SOURCE_UNREADABLE", client_adapter.ResticExitFailure)
	}
	if ctx.Err() != nil {
		finishEmbeddedLocalBackupProgress("cancelled", nil)
		return embeddedLocalResponseWithExitCode(false, nil, "backup cancelled", "CANCELLED", client_adapter.ResticExitInterrupted)
	}
	if len(preflight.Unreadable) > 0 {
		finishEmbeddedLocalBackupProgress("failed", nil)
		return embeddedLocalResponseWithExitCode(false, map[string]interface{}{"unreadable": preflight.Unreadable},
			"cannot read selected sources: "+resticops.DescribeUnreadable(preflight.Unreadable), "SOURCE_UNREADABLE", client_adapter.ResticExitFailure)
	}
	if data, msg, stop := preflight.EmptyStop(targets); stop {
		finishEmbeddedLocalBackupProgress("failed", nil)
		return embeddedLocalResponseWithExitCode(false, data, msg, "SOURCE_EMPTY", client_adapter.ResticExitFailure)
	}

	mutateEmbeddedLocalBackupProgress(func(progress *embeddedLocalBackupProgressState) {
		progress.Phase = "scanning"
	})
	totalFiles, totalBytes := scanEmbeddedLocalBackupSources(targets, selectByName, selectByInfo)
	mutateEmbeddedLocalBackupProgress(func(progress *embeddedLocalBackupProgressState) {
		progress.Phase = "archiving"
		progress.TotalFiles = totalFiles
		progress.TotalBytes = totalBytes
	})

	archiver := client_adapter.NewArchiver(repo, client_adapter.NewLocalFS(), client_adapter.ArchiverOptions{})
	archiver.SelectByName = selectByName
	archiver.Select = selectByInfo

	skipped := resticops.NewSkippedList()
	snapCtx, cancelSnap := context.WithCancel(ctx)
	defer cancelSnap()
	var rootMu sync.Mutex
	var rootIssues []resticops.SourceIssue
	seenRoot := map[string]bool{}
	recordRoot := func(issues []resticops.SourceIssue) {
		if len(issues) == 0 {
			return
		}
		rootMu.Lock()
		changed := false
		for _, issue := range issues {
			if issue.Path == "" || seenRoot[issue.Path] {
				continue
			}
			seenRoot[issue.Path] = true
			rootIssues = append(rootIssues, issue)
			changed = true
		}
		rootMu.Unlock()
		if changed {
			cancelSnap()
		}
	}
	var rootCheckMu sync.Mutex
	lastRootCheck := time.Time{}
	checkRoots := func(force bool) {
		rootCheckMu.Lock()
		if !force && time.Since(lastRootCheck) < 250*time.Millisecond {
			rootCheckMu.Unlock()
			return
		}
		lastRootCheck = time.Now()
		rootCheckMu.Unlock()
		recordRoot(resticops.CheckSourcesReadable(context.Background(), preflightFS, targets))
	}
	currentRootIssues := func() []resticops.SourceIssue {
		rootMu.Lock()
		defer rootMu.Unlock()
		return append([]resticops.SourceIssue{}, rootIssues...)
	}
	reportRootIssues := func() map[string]interface{} {
		finishEmbeddedLocalBackupProgress("failed", nil)
		issues := resticops.MergeSourceIssues(
			resticops.CheckSourcesReadable(context.Background(), preflightFS, targets),
			currentRootIssues(),
		)
		return embeddedLocalResponseWithExitCode(false, map[string]interface{}{"unreadable": issues},
			"cannot read selected sources: "+resticops.DescribeUnreadable(issues), "SOURCE_UNREADABLE", client_adapter.ResticExitFailure)
	}
	archiver.Error = func(file string, err error) error {
		checkRoots(true)
		if len(currentRootIssues()) > 0 {
			return resticops.ErrSourceUnreadable
		}
		if issue := resticops.HandleArchiverError(preflightFS, file, err, targets, skipped); issue != nil {
			recordRoot([]resticops.SourceIssue{*issue})
			return resticops.ErrSourceUnreadable
		}
		return nil
	}
	archiver.CompleteItem = func(_ string, action client_adapter.ItemAction, s client_adapter.ItemStats, _ time.Duration) {
		switch action {
		case client_adapter.ActionFileNew, client_adapter.ActionFileUnchanged, client_adapter.ActionFileModified:
			mutateEmbeddedLocalBackupProgress(func(progress *embeddedLocalBackupProgressState) {
				progress.Phase = "archiving"
				progress.FilesDone++
				progress.BytesDone += s.DataSize
			})
			if testEmbeddedLocalBackupFileDone != nil {
				testEmbeddedLocalBackupFileDone()
			}
			checkRoots(testEmbeddedLocalBackupFileDone != nil)
			if len(currentRootIssues()) > 0 {
				checkRoots(true)
			}
		}
	}

	var parentSnapshot *client_adapter.Snapshot
	if req.SkipIfUnchanged {
		parentSnapshot, err = client_adapter.FindLatestSnapshotForBackup(
			ctx,
			repo,
			targets,
			trimEmbeddedLocalStrings(req.Tags),
			hostname,
			snapshotTime,
		)
		if err != nil {
			finishEmbeddedLocalBackupProgress("failed", nil)
			return embeddedLocalResticErrorResponse(err, fmt.Sprintf("failed to find parent snapshot: %v", err), "BACKUP_ERROR")
		}
	}

	if !stopAborting() {
		finishEmbeddedLocalBackupProgress("cancelled", nil)
		return embeddedLocalResponseWithExitCode(false, nil, "backup cancelled", "CANCELLED", client_adapter.ResticExitInterrupted)
	}

	checkRoots(true)
	if len(currentRootIssues()) > 0 {
		return reportRootIssues()
	}
	snapshotDone := make(chan struct{})
	go func() {
		ticker := time.NewTicker(30 * time.Second)
		defer ticker.Stop()
		for {
			select {
			case <-snapshotDone:
				return
			case <-ticker.C:
				progress := snapshotEmbeddedLocalBackupProgress()
				log.Printf(
					"embedded local backup still running elapsed=%ds phase=%q files=%d/%d bytes=%d/%d percent=%.2f",
					progress.SecondsElapsed,
					progress.Phase,
					progress.FilesDone,
					progress.TotalFiles,
					progress.BytesDone,
					progress.TotalBytes,
					progress.PercentDone,
				)
			}
		}
	}()
	checkDone := make(chan struct{})
	var checkWG sync.WaitGroup
	checkWG.Add(1)
	go func() {
		defer checkWG.Done()
		ticker := time.NewTicker(500 * time.Millisecond)
		defer ticker.Stop()
		for {
			select {
			case <-checkDone:
				return
			case <-ticker.C:
				checkRoots(true)
			}
		}
	}()

	snapshot, snapshotID, _, err := archiver.Snapshot(snapCtx, targets, client_adapter.SnapshotOptions{
		Time:            snapshotTime,
		BackupStart:     snapshotTime,
		Hostname:        hostname,
		ProgramVersion:  "syncter embedded server",
		Tags:            trimEmbeddedLocalStrings(req.Tags),
		ExcludesFunc:    filters.Excludes,
		ParentSnapshot:  parentSnapshot,
		SkipIfUnchanged: req.SkipIfUnchanged,
		Stop:            cancelCtx,
	})
	close(snapshotDone)
	close(checkDone)
	checkWG.Wait()
	if cancelCtx.Err() != nil {
		finishEmbeddedLocalBackupProgress("cancelled", nil)
		return embeddedLocalResponseWithExitCode(false, nil, "backup cancelled", "CANCELLED", client_adapter.ResticExitInterrupted)
	}
	if len(currentRootIssues()) > 0 || errors.Is(err, resticops.ErrSourceUnreadable) {
		return reportRootIssues()
	}
	if err != nil {
		finishEmbeddedLocalBackupProgress("failed", nil)
		return embeddedLocalResticErrorResponse(err, fmt.Sprintf("backup failed: %v", err), "BACKUP_ERROR")
	}

	backupData := map[string]interface{}{
		"snapshot_id":        snapshotID.String(),
		"size":               0,
		"files":              0,
		"dry_run":            req.DryRun,
		"skip_if_unchanged":  req.SkipIfUnchanged,
		"tags":               trimEmbeddedLocalStrings(req.Tags),
		"sources":            targets,
		"effective_excludes": filters.Excludes(),
		"compression":        strings.TrimSpace(req.Compression),
	}
	if problems := backupWarnings.Problems(); len(problems) > 0 {
		backupData["ignore_problems"] = problems
		if count := backupWarnings.ProblemCount(); count > len(problems) {
			backupData["ignore_problems_count"] = count
		}
	}

	if snapshot == nil {
		backupData["snapshot_id"] = ""
		backupData["snapshot_skipped"] = true
		backupData["message"] = "No changes detected, snapshot creation skipped."
		resticops.AppendSourceReport(backupData, preflight, skipped)
		percentDone := 1.0
		finishEmbeddedLocalBackupProgress("done", &percentDone)
		if skipped.Count() > 0 {
			return embeddedLocalResponseWithExitCode(true, backupData,
				fmt.Sprintf("backup completed with files skipped: %d", skipped.Count()),
				"INCOMPLETE_SOURCE_DATA", client_adapter.ResticExitIncompleteSourceData)
		}
		return embeddedLocalResponseWithExitCode(true, backupData, "", "", client_adapter.ResticExitSuccess)
	}

	backupData["snapshot_skipped"] = false
	if snapshot.Summary != nil {
		backupData["size"] = snapshot.Summary.TotalBytesProcessed
		backupData["files"] = snapshot.Summary.TotalFilesProcessed
		backupData["data_added"] = snapshot.Summary.DataAdded
		mutateEmbeddedLocalBackupProgress(func(progress *embeddedLocalBackupProgressState) {
			progress.TotalFiles = uint64(snapshot.Summary.TotalFilesProcessed)
			progress.TotalBytes = snapshot.Summary.TotalBytesProcessed
			progress.FilesDone = uint64(snapshot.Summary.TotalFilesProcessed)
			progress.BytesDone = snapshot.Summary.TotalBytesProcessed
		})
	}

	if snapshot.Tree != nil {
		treeByPath := make(map[string]embeddedLocalSnapshotBrowserDirectoryData)
		walkEmbeddedLocalSnapshotTree(ctx, repo, *snapshot.Tree, "/", treeByPath)
		backupData["tree_by_path"] = treeByPath
	}

	resticops.AppendSourceReport(backupData, preflight, skipped)
	warnings := backupWarnings.List()
	if len(warnings) > 0 {
		backupData["warnings"] = warnings
	}
	if skipped.Count() > 0 {
		percentDone := 1.0
		finishEmbeddedLocalBackupProgress("done", &percentDone)
		return embeddedLocalResponseWithExitCode(true, backupData,
			fmt.Sprintf("backup completed with files skipped: %d", skipped.Count()),
			"INCOMPLETE_SOURCE_DATA", client_adapter.ResticExitIncompleteSourceData)
	}
	if len(warnings) > 0 {
		percentDone := 1.0
		finishEmbeddedLocalBackupProgress("warning", &percentDone)
		return embeddedLocalResponseWithExitCode(false, backupData, fmt.Sprintf("backup completed with warnings: %s", warnings[0]), "INCOMPLETE_SOURCE_DATA", client_adapter.ResticExitIncompleteSourceData)
	}

	percentDone := 1.0
	finishEmbeddedLocalBackupProgress("done", &percentDone)
	return embeddedLocalResponseWithExitCode(true, backupData, "", "", client_adapter.ResticExitSuccess)
}

func restoreEmbeddedLocalSnapshot(ctx context.Context, path, snapshotID, destPath, password string) map[string]interface{} {
	resetEmbeddedLocalExtractProgress()
	_, repo, err := openEmbeddedLocalRepository(ctx, path, password)
	if err != nil {
		setEmbeddedLocalExtractProgressInactive()
		return embeddedLocalResticErrorResponse(err, err.Error(), "REPO_ERROR")
	}

	parsedID, err := client_adapter.ParseID(strings.TrimSpace(snapshotID))
	if err != nil {
		setEmbeddedLocalExtractProgressInactive()
		return embeddedLocalResponseWithExitCode(false, nil, fmt.Sprintf("invalid snapshot id: %v", err), "INVALID_ID", client_adapter.ResticExitFailure)
	}
	snapshot, err := client_adapter.LoadSnapshot(ctx, repo, parsedID)
	if err != nil {
		setEmbeddedLocalExtractProgressInactive()
		return embeddedLocalResponseWithExitCode(false, nil, fmt.Sprintf("failed to load snapshot: %v", err), "LOAD_ERROR", client_adapter.ResticExitFailure)
	}

	options := client_adapter.RestoreOptions{
		Sparse:   false,
		Progress: client_adapter.NewRestoreProgress(&embeddedLocalExtractProgressPrinter{}, 250*time.Millisecond),
	}
	embeddedLocalExtractProgressMu.Lock()
	embeddedLocalRestoreCompletedFiles = 0
	embeddedLocalExtractProgressMu.Unlock()
	restorer := client_adapter.NewRestorer(repo, snapshot, options)
	restoredCount, err := restorer.RestoreTo(ctx, strings.TrimSpace(destPath))
	if err != nil {
		setEmbeddedLocalExtractProgressInactive()
		embeddedLocalExtractProgressMu.Lock()
		filesWritten := embeddedLocalRestoreCompletedFiles
		embeddedLocalExtractProgressMu.Unlock()
		code := resticops.WriteErrorCode(err, "RESTORE_ERROR", "RESTORE_PERMISSION_DENIED")
		return embeddedLocalResponseWithExitCode(false, map[string]interface{}{
			"files_written": filesWritten,
			"destination":   strings.TrimSpace(destPath),
		}, fmt.Sprintf("restore failed: %v", err), code, client_adapter.ResticExitFailure)
	}
	setEmbeddedLocalExtractProgressInactive()
	return embeddedLocalResponseWithExitCode(true, map[string]interface{}{
		"status":        "restored",
		"destination":   strings.TrimSpace(destPath),
		"snapshot_id":   strings.TrimSpace(snapshotID),
		"files_written": restoredCount,
	}, "", "", client_adapter.ResticExitSuccess)
}

func checkEmbeddedLocalRepository(ctx context.Context, path, password string) map[string]interface{} {
	_, repo, err := openEmbeddedLocalRepository(ctx, path, password)
	if err != nil {
		return embeddedLocalResticErrorResponse(err, fmt.Sprintf("failed to open repo: %v", err), "REPO_ERROR")
	}
	result, err := resticops.Check(ctx, repo, false)
	if err != nil {
		return embeddedLocalResticErrorResponse(err, err.Error(), resticops.Code(err, "CHECK_ERROR"))
	}
	return embeddedLocalResponseWithExitCode(true, map[string]interface{}{
		"healthy": result.Healthy,
		"errors":  result.Errors,
		"hints":   result.Hints,
	}, "", "", client_adapter.ResticExitSuccess)
}

func pruneEmbeddedLocalRepository(ctx context.Context, path, password, unusedPercent string) map[string]interface{} {
	ops := resticops.PruneRequest{UnusedPercent: unusedPercent}
	if err := ops.Validate(); err != nil {
		return embeddedLocalResponseWithExitCode(false, nil, err.Error(), resticops.Code(err, "INVALID_INPUT"), client_adapter.ResticExitFailure)
	}
	_, repo, err := openEmbeddedLocalRepository(ctx, path, password)
	if err != nil {
		return embeddedLocalResticErrorResponse(err, fmt.Sprintf("failed to open repository: %v", err), "REPO_OPEN_ERROR")
	}
	result, err := resticops.Prune(ctx, repo, ops)
	if err != nil {
		return embeddedLocalResticErrorResponse(err, err.Error(), resticops.Code(err, "PRUNE_EXEC_ERROR"))
	}
	return embeddedLocalResponseWithExitCode(true, result, "", "", client_adapter.ResticExitSuccess)
}

func normalizeEmbeddedLocalBrowsePath(absPath string) string {
	trimmed := strings.TrimSpace(absPath)
	if trimmed == "" || trimmed == "/" {
		return "/"
	}
	parts := splitEmbeddedLocalPath(trimmed)
	if len(parts) == 0 {
		return "/"
	}
	return "/" + strings.Join(parts, "/")
}

func loadEmbeddedLocalTreeAtPath(ctx context.Context, repo *client_adapter.Repository, treeID *client_adapter.ID, absPath string) (*client_adapter.Tree, error) {
	current, err := client_adapter.LoadTree(ctx, repo, *treeID)
	if err != nil {
		return nil, err
	}

	normalizedPath := normalizeEmbeddedLocalBrowsePath(absPath)
	if normalizedPath == "/" {
		return current, nil
	}

	for _, part := range splitEmbeddedLocalPath(normalizedPath) {
		var next *client_adapter.ID
		for _, node := range current.Nodes {
			if node.Name == part && node.Type == "dir" && node.Subtree != nil {
				next = node.Subtree
				break
			}
		}
		if next == nil {
			return nil, fmt.Errorf("directory %q not found", part)
		}
		current, err = client_adapter.LoadTree(ctx, repo, *next)
		if err != nil {
			return nil, err
		}
	}

	return current, nil
}

func embeddedLocalDirectoryDataForTree(treeID client_adapter.ID, tree *client_adapter.Tree) embeddedLocalSnapshotBrowserDirectoryData {
	return resticops.DirectoryForTree(treeID, tree)
}

func walkEmbeddedLocalSnapshotTree(ctx context.Context, repo *client_adapter.Repository, treeID client_adapter.ID, currentPath string, result map[string]embeddedLocalSnapshotBrowserDirectoryData) {
	walked, err := resticops.WalkSnapshotTree(ctx, repo, treeID, currentPath)
	for path, directory := range walked {
		result[path] = directory
	}
	if err != nil {
		log.Printf("embedded local tree walk failed: %v", err)
	}
}

func splitEmbeddedLocalPath(path string) []string {
	parts := make([]string, 0)
	for _, segment := range strings.Split(path, "/") {
		if segment != "" {
			parts = append(parts, segment)
		}
	}
	return parts
}

func listEmbeddedLocalDirectory(ctx context.Context, path, snapshotID, browseDir, password string) map[string]interface{} {
	_, repo, err := openEmbeddedLocalRepository(ctx, path, password)
	if err != nil {
		return embeddedLocalResticErrorResponse(err, err.Error(), "REPO_ERROR")
	}

	parsedID, err := client_adapter.ParseID(strings.TrimSpace(snapshotID))
	if err != nil {
		return embeddedLocalResponseWithExitCode(false, nil, fmt.Sprintf("invalid id: %v", err), "INVALID_ID", client_adapter.ResticExitFailure)
	}
	snapshot, err := client_adapter.LoadSnapshot(ctx, repo, parsedID)
	if err != nil {
		return embeddedLocalResponseWithExitCode(false, nil, fmt.Sprintf("load snapshot: %v", err), "LOAD_ERROR", client_adapter.ResticExitFailure)
	}
	tree, err := loadEmbeddedLocalTreeAtPath(ctx, repo, snapshot.Tree, browseDir)
	if err != nil {
		return embeddedLocalResponseWithExitCode(false, nil, fmt.Sprintf("list dir: %v", err), "TREE_ERROR", client_adapter.ResticExitFailure)
	}

	requestedTreeID := *snapshot.Tree
	if normalizedDir := normalizeEmbeddedLocalBrowsePath(browseDir); normalizedDir != "/" {
		currentTreeID := *snapshot.Tree
		currentTree, treeErr := client_adapter.LoadTree(ctx, repo, currentTreeID)
		if treeErr == nil {
			for _, part := range splitEmbeddedLocalPath(normalizedDir) {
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
				currentTree, treeErr = client_adapter.LoadTree(ctx, repo, currentTreeID)
				if treeErr != nil {
					break
				}
			}
		}
	}

	return embeddedLocalResponseWithExitCode(true, embeddedLocalDirectoryDataForTree(requestedTreeID, tree), "", "", client_adapter.ResticExitSuccess)
}

func restoreEmbeddedLocalSelectionToDestination(ctx context.Context, repo *client_adapter.Repository, snapshot *client_adapter.Snapshot, paths []string, destPath string, trackProgress bool) (string, uint64, error) {
	if destPath == "" {
		var err error
		destPath, err = os.MkdirTemp("", "restic-selection-*")
		if err != nil {
			return "", 0, err
		}
	}

	options := client_adapter.RestoreOptions{Sparse: false}
	if trackProgress {
		resetEmbeddedLocalExtractProgress()
		options.Progress = client_adapter.NewRestoreProgress(&embeddedLocalExtractProgressPrinter{}, 250*time.Millisecond)
	}
	restorer := client_adapter.NewRestorer(repo, snapshot, options)
	restorer.SelectFilter = resticops.SelectionFilter(paths)
	restorer.Error = func(_ string, err error) error { return err }

	fileCount, err := restorer.RestoreTo(ctx, destPath)
	if trackProgress {
		setEmbeddedLocalExtractProgressInactive()
	}
	return destPath, fileCount, err
}

func extractEmbeddedLocalFile(ctx context.Context, path, snapshotID, filePath, password string, trackProgress bool) map[string]interface{} {
	_, repo, err := openEmbeddedLocalRepository(ctx, path, password)
	if err != nil {
		if trackProgress {
			setEmbeddedLocalExtractProgressInactive()
		}
		return embeddedLocalResticErrorResponse(err, err.Error(), "REPO_ERROR")
	}

	parsedID, err := client_adapter.ParseID(strings.TrimSpace(snapshotID))
	if err != nil {
		if trackProgress {
			setEmbeddedLocalExtractProgressInactive()
		}
		return embeddedLocalResponseWithExitCode(false, nil, fmt.Sprintf("invalid id: %v", err), "INVALID_ID", client_adapter.ResticExitFailure)
	}
	snapshot, err := client_adapter.LoadSnapshot(ctx, repo, parsedID)
	if err != nil {
		if trackProgress {
			setEmbeddedLocalExtractProgressInactive()
		}
		return embeddedLocalResponseWithExitCode(false, nil, fmt.Sprintf("load snapshot: %v", err), "LOAD_ERROR", client_adapter.ResticExitFailure)
	}

	destPath, filesWritten, err := restoreEmbeddedLocalSelectionToDestination(ctx, repo, snapshot, []string{filePath}, "", trackProgress)
	if err != nil {
		if trackProgress {
			setEmbeddedLocalExtractProgressInactive()
		}
		code := resticops.WriteErrorCode(err, "RESTORE_ERROR", "RESTORE_PERMISSION_DENIED")
		return embeddedLocalResponseWithExitCode(false, map[string]interface{}{"files_written": filesWritten}, fmt.Sprintf("restore: %v", err), code, client_adapter.ResticExitFailure)
	}

	restoredPath := filepath.Join(destPath, strings.TrimPrefix(filepath.Clean(filePath), string(os.PathSeparator)))
	info, statErr := os.Stat(restoredPath)
	if statErr != nil {
		return embeddedLocalResponseWithExitCode(false, nil, fmt.Sprintf("extracted file missing: %v", statErr), "IO_ERROR", client_adapter.ResticExitFailure)
	}
	if info.IsDir() {
		return embeddedLocalResponseWithExitCode(false, nil, "requested path is a directory", "NOT_A_FILE", client_adapter.ResticExitFailure)
	}

	return embeddedLocalResponseWithExitCode(true, map[string]interface{}{
		"local_path":    restoredPath,
		"files_written": uint64(1),
	}, "", "", client_adapter.ResticExitSuccess)
}

func extractEmbeddedLocalSelection(ctx context.Context, path, snapshotID string, selection []string, password, destPath string) map[string]interface{} {
	_, repo, err := openEmbeddedLocalRepository(ctx, path, password)
	if err != nil {
		return embeddedLocalResticErrorResponse(err, err.Error(), "REPO_ERROR")
	}

	parsedID, err := client_adapter.ParseID(strings.TrimSpace(snapshotID))
	if err != nil {
		return embeddedLocalResponseWithExitCode(false, nil, fmt.Sprintf("invalid id: %v", err), "INVALID_ID", client_adapter.ResticExitFailure)
	}
	snapshot, err := client_adapter.LoadSnapshot(ctx, repo, parsedID)
	if err != nil {
		return embeddedLocalResponseWithExitCode(false, nil, fmt.Sprintf("load snapshot: %v", err), "LOAD_ERROR", client_adapter.ResticExitFailure)
	}

	destination, fileCount, err := restoreEmbeddedLocalSelectionToDestination(ctx, repo, snapshot, selection, destPath, false)
	if err != nil {
		code := resticops.WriteErrorCode(err, "RESTORE_ERROR", "RESTORE_PERMISSION_DENIED")
		return embeddedLocalResponseWithExitCode(false, map[string]interface{}{"files_written": fileCount}, fmt.Sprintf("restore: %v", err), code, client_adapter.ResticExitFailure)
	}
	return embeddedLocalResponseWithExitCode(true, map[string]interface{}{
		"dest_path":     destination,
		"file_count":    fileCount,
		"files_written": fileCount,
	}, "", "", client_adapter.ResticExitSuccess)
}

func diffEmbeddedLocalSnapshots(ctx context.Context, path, snapshotID1, snapshotID2, password string) map[string]interface{} {
	_, repo, err := openEmbeddedLocalRepository(ctx, path, password)
	if err != nil {
		return embeddedLocalResticErrorResponse(err, err.Error(), "REPO_ERROR")
	}

	id1, err := client_adapter.ParseID(strings.TrimSpace(snapshotID1))
	if err != nil {
		return embeddedLocalResponseWithExitCode(false, nil, fmt.Sprintf("invalid snapshot_id_1: %v", err), "INVALID_ID", client_adapter.ResticExitFailure)
	}
	id2, err := client_adapter.ParseID(strings.TrimSpace(snapshotID2))
	if err != nil {
		return embeddedLocalResponseWithExitCode(false, nil, fmt.Sprintf("invalid snapshot_id_2: %v", err), "INVALID_ID", client_adapter.ResticExitFailure)
	}
	snapshot1, err := client_adapter.LoadSnapshot(ctx, repo, id1)
	if err != nil {
		return embeddedLocalResponseWithExitCode(false, nil, fmt.Sprintf("load snapshot 1: %v", err), "LOAD_ERROR", client_adapter.ResticExitFailure)
	}
	snapshot2, err := client_adapter.LoadSnapshot(ctx, repo, id2)
	if err != nil {
		return embeddedLocalResponseWithExitCode(false, nil, fmt.Sprintf("load snapshot 2: %v", err), "LOAD_ERROR", client_adapter.ResticExitFailure)
	}

	changes, stats, err := client_adapter.ComputeDiff(ctx, repo, snapshot1, snapshot2)
	if err != nil {
		return embeddedLocalResponseWithExitCode(false, nil, fmt.Sprintf("diff failed: %v", err), "DIFF_ERROR", client_adapter.ResticExitFailure)
	}
	return embeddedLocalResponseWithExitCode(true, map[string]interface{}{
		"changes": changes,
		"stats":   stats,
	}, "", "", client_adapter.ResticExitSuccess)
}

func forgetEmbeddedLocalSnapshots(ctx context.Context, path string, snapshotIDs []string, password string) map[string]interface{} {
	_, repo, err := openEmbeddedLocalRepository(ctx, path, password)
	if err != nil {
		return embeddedLocalResticErrorResponse(err, err.Error(), "REPO_ERROR")
	}
	forgotten, err := resticops.ForgetSnapshots(ctx, repo, snapshotIDs)
	if err != nil {
		return embeddedLocalResticErrorResponse(err, err.Error(), resticops.Code(err, "FORGET_ERROR"))
	}
	return embeddedLocalResponseWithExitCode(true, map[string]interface{}{"forgotten": forgotten}, "", "", client_adapter.ResticExitSuccess)
}

func forgetEmbeddedLocalSnapshotsByPolicy(ctx context.Context, path, password string, policyPayload, groupByPayload map[string]interface{}, dryRun bool) map[string]interface{} {
	policy := client_adapter.ExpirePolicy{
		Last:    payloadInt(policyPayload, "last"),
		Hourly:  payloadInt(policyPayload, "hourly"),
		Daily:   payloadInt(policyPayload, "daily"),
		Weekly:  payloadInt(policyPayload, "weekly"),
		Monthly: payloadInt(policyPayload, "monthly"),
		Yearly:  payloadInt(policyPayload, "yearly"),
	}
	// Refuse an empty policy before opening the repository.
	if err := resticops.ValidateExpirePolicy(policy); err != nil {
		return embeddedLocalResponseWithExitCode(false, nil, err.Error(), resticops.Code(err, "EMPTY_POLICY"), client_adapter.ResticExitFailure)
	}
	_, repo, err := openEmbeddedLocalRepository(ctx, path, password)
	if err != nil {
		return embeddedLocalResticErrorResponse(err, err.Error(), "REPO_ERROR")
	}
	result, err := resticops.ForgetByPolicy(ctx, repo, policy, client_adapter.SnapshotGroupByOptions{
		Host: payloadBool(groupByPayload, "host"),
		Path: payloadBool(groupByPayload, "path"),
		Tag:  payloadBool(groupByPayload, "tag"),
	}, dryRun)
	if err != nil {
		return embeddedLocalResticErrorResponse(err, err.Error(), resticops.Code(err, "FORGET_ERROR"))
	}
	return embeddedLocalResponseWithExitCode(true, result, "", "", client_adapter.ResticExitSuccess)
}

func rewriteEmbeddedLocalSnapshot(ctx context.Context, path, snapshotID string, excludePaths []string, password string) map[string]interface{} {
	_, repo, err := openEmbeddedLocalRepository(ctx, path, password)
	if err != nil {
		return embeddedLocalResticErrorResponse(err, err.Error(), "REPO_ERROR")
	}
	result, err := resticops.Rewrite(ctx, repo, snapshotID, excludePaths, nil)
	if err != nil {
		return embeddedLocalResticErrorResponse(err, err.Error(), resticops.Code(err, "REWRITE_ERROR"))
	}
	return embeddedLocalResponseWithExitCode(true, map[string]interface{}{
		"new_snapshot_id": result.NewSnapshotID,
		"excluded_paths":  result.ExcludedPaths,
		"snapshot_size": map[string]interface{}{
			"file_count": result.FileCount,
			"file_size":  result.FileSize,
		},
	}, "", "", client_adapter.ResticExitSuccess)
}

func computeEmbeddedLocalRepositoryStats(ctx context.Context, _ *backend.RcloneBackend, repo *client_adapter.Repository) (*embeddedLocalRepoStatsResult, error) {
	return resticops.Stats(ctx, repo)
}

func getEmbeddedLocalRepositoryStats(ctx context.Context, path, password string) map[string]interface{} {
	backendRef, repo, err := openEmbeddedLocalRepository(ctx, path, password)
	if err != nil {
		return embeddedLocalResticErrorResponse(err, err.Error(), "REPO_ERROR")
	}
	stats, err := computeEmbeddedLocalRepositoryStats(ctx, backendRef, repo)
	if err != nil {
		return embeddedLocalResponseWithExitCode(false, nil, fmt.Sprintf("stats failed: %v", err), "STATS_ERROR", client_adapter.ResticExitFailure)
	}
	return embeddedLocalResponseWithExitCode(true, map[string]interface{}{
		"total_size_bytes":              stats.TotalSize,
		"total_file_count":              stats.TotalFileCount,
		"total_blob_count":              stats.TotalBlobCount,
		"snapshots_count":               stats.SnapshotsCount,
		"total_uncompressed_size_bytes": stats.TotalUncompressedSize,
		"compression_space_saving":      stats.CompressionSpaceSaving,
		"compression_ratio":             stats.CompressionRatio,
	}, "", "", client_adapter.ResticExitSuccess)
}

func payloadBool(payload map[string]interface{}, key string) bool {
	value, ok := payload[key]
	if !ok {
		return false
	}
	switch typed := value.(type) {
	case bool:
		return typed
	case string:
		return strings.EqualFold(strings.TrimSpace(typed), "true")
	case float64:
		return typed != 0
	default:
		return false
	}
}

func payloadInt(payload map[string]interface{}, key string) int {
	value, ok := payload[key]
	if !ok {
		return 0
	}
	switch typed := value.(type) {
	case int:
		return typed
	case int64:
		return int(typed)
	case float64:
		return int(typed)
	case string:
		parsed, _ := strconv.Atoi(strings.TrimSpace(typed))
		return parsed
	default:
		return 0
	}
}

func embeddedLocalBackupFilterRequest(req embeddedLocalBackupRequest) resticops.BackupFilterRequest {
	return resticops.BackupFilterRequest{
		IncludePatterns:      req.IncludePatterns,
		ExcludePatterns:      req.ExcludePatterns,
		ExcludePaths:         req.ExcludePaths,
		ExcludeIfPresent:     req.ExcludeIfPresent,
		CaseInsensitiveMatch: req.CaseInsensitiveMatch,
		OneFileSystem:        req.OneFileSystem,
		ExcludeLargerThan:    req.ExcludeLargerThan,
		ExcludeRules:         ignore.ParseRules(req.ExcludeRules),
	}
}
