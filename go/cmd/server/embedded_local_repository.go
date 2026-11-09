package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"math"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/backend"
	"github.com/SyncterOrg/Syncter/go/internal/rclone"
	"github.com/golang-jwt/jwt/v4"
	"github.com/restic/restic/pkg/client_adapter"
)

var errEmbeddedLocalRepositoryNotInitialized = errors.New("repository not initialized")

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
	Sources              []string `json:"sources"`
	Password             string   `json:"password"`
	Tags                 []string `json:"tags"`
	IncludePatterns      []string `json:"include_patterns"`
	ExcludePatterns      []string `json:"exclude_patterns"`
	ExcludePaths         []string `json:"exclude_paths"`
	ExcludeIfPresent     []string `json:"exclude_if_present"`
	SkipIfUnchanged      bool     `json:"skip_if_unchanged"`
	DryRun               bool     `json:"dry_run"`
	OneFileSystem        bool     `json:"one_file_system"`
	CaseInsensitiveMatch bool     `json:"case_insensitive_match"`
	ExcludeLargerThan    string   `json:"exclude_larger_than"`
	Compression          string   `json:"compression"`
}

type embeddedLocalExtractProgressState struct {
	Active        bool   `json:"active"`
	FilesFinished uint64 `json:"files_finished"`
	FilesTotal    uint64 `json:"files_total"`
	BytesWritten  uint64 `json:"bytes_written"`
	BytesTotal    uint64 `json:"bytes_total"`
	CurrentPath   string `json:"current_path,omitempty"`
}

type embeddedLocalSnapshotBrowserEntry struct {
	Name         string `json:"name"`
	Type         string `json:"type"`
	Size         uint64 `json:"size"`
	Mtime        string `json:"mtime"`
	ParentTreeID string `json:"_parent_tree_id,omitempty"`
	SubtreeID    string `json:"_subtree_id,omitempty"`
}

type embeddedLocalSnapshotBrowserDirectoryData struct {
	TreeID  string                              `json:"tree_id"`
	Entries []embeddedLocalSnapshotBrowserEntry `json:"entries"`
}

type embeddedLocalRepoStatsResult struct {
	TotalSize              uint64
	TotalFileCount         uint64
	TotalBlobCount         uint64
	SnapshotsCount         int
	TotalUncompressedSize  uint64
	CompressionSpaceSaving float64
	CompressionRatio       float64
}

type embeddedLocalExtractProgressPrinter struct{}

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

	result, status := s.executeEmbeddedLocalRepositoryOperation(
		r.Context(),
		strings.TrimSpace(r.PathValue("operation")),
		payload,
	)
	s.writeEmbeddedLocalRepositoryJSON(w, status, result)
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
		repo, err := client_adapter.InitRepository(ctx, backendRef, strings.TrimSpace(req.Password))
		if err != nil {
			return embeddedLocalResticErrorResponse(err, fmt.Sprintf("init failed: %v", err), "INIT_ERROR"), http.StatusBadRequest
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
	switch {
	case err == nil:
		return preferredCode, client_adapter.ResticExitSuccess
	case errors.Is(err, errEmbeddedLocalRepositoryNotInitialized):
		if preferredCode == "" {
			preferredCode = "NOT_INITIALIZED"
		}
		return preferredCode, client_adapter.ResticExitRepositoryDoesNotExist
	case client_adapter.IsNoRepository(err):
		if preferredCode == "" {
			preferredCode = "REPOSITORY_DOES_NOT_EXIST"
		}
		return preferredCode, client_adapter.ResticExitRepositoryDoesNotExist
	case client_adapter.IsAlreadyLocked(err):
		if preferredCode == "" {
			preferredCode = "REPOSITORY_LOCKED"
		}
		return preferredCode, client_adapter.ResticExitRepositoryLocked
	case client_adapter.IsNoKeyFound(err):
		if preferredCode == "" || preferredCode == "AUTH_ERROR" || preferredCode == "REPO_ERROR" {
			preferredCode = "WRONG_PASSWORD"
		}
		return preferredCode, client_adapter.ResticExitWrongPassword
	case client_adapter.IsCanceled(err):
		if preferredCode == "" {
			preferredCode = "INTERRUPTED"
		}
		return preferredCode, client_adapter.ResticExitInterrupted
	default:
		if preferredCode == "" {
			preferredCode = "COMMAND_FAILED"
		}
		return preferredCode, client_adapter.ResticExitFailure
	}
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

	repo, err := client_adapter.NewRepository(backendRef, opts)
	if err != nil {
		return nil, nil, fmt.Errorf("failed to create repository: %w", err)
	}

	keyCount := 0
	if err := backendRef.List(ctx, client_adapter.KeyFile, func(_ client_adapter.FileInfo) error {
		keyCount++
		return nil
	}); err != nil {
		return nil, nil, fmt.Errorf("failed to inspect repository keys: %w", err)
	}
	if keyCount == 0 {
		return nil, nil, fmt.Errorf("%w: no key files found", errEmbeddedLocalRepositoryNotInitialized)
	}

	if err := repo.SearchKey(ctx, strings.TrimSpace(password), 10, ""); err != nil {
		return nil, nil, fmt.Errorf("invalid password: %w", err)
	}
	if err := repo.LoadIndex(ctx, nil); err != nil {
		return nil, nil, fmt.Errorf("failed to load index: %w", err)
	}

	return backendRef, repo, nil
}

func embeddedLocalSnapshotSummaryData(snapshotID string, snapshot *client_adapter.Snapshot) map[string]interface{} {
	return map[string]interface{}{
		"id":       snapshotID,
		"time":     snapshot.Time.Format("2006-01-02T15:04:05Z07:00"),
		"paths":    snapshot.Paths,
		"hostname": snapshot.Hostname,
		"username": snapshot.Username,
		"tags":     snapshot.Tags,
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

func (printer *embeddedLocalExtractProgressPrinter) CompleteItem(_ client_adapter.RestoreItemAction, item string, _ uint64) {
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

func combineEmbeddedLocalSelectByNames(selectors []client_adapter.SelectByNameFunc) client_adapter.SelectByNameFunc {
	return func(item string) bool {
		for _, selector := range selectors {
			if selector == nil {
				continue
			}
			if !selector(item) {
				return false
			}
		}
		return true
	}
}

func makeEmbeddedLocalExcludePathRejector(paths []string) client_adapter.RejectByNameFunc {
	normalized := make([]string, 0, len(paths))
	for _, value := range paths {
		normalized = append(normalized, filepath.Clean(value))
	}

	return func(item string) bool {
		candidate := filepath.Clean(item)
		for _, excluded := range normalized {
			if candidate == excluded || strings.HasPrefix(candidate, excluded+string(os.PathSeparator)) {
				return true
			}
		}
		return false
	}
}

func buildEmbeddedLocalSnapshotExcludes(req embeddedLocalBackupRequest, excludePaths []string) []string {
	excludes := trimEmbeddedLocalStrings(req.ExcludePatterns)
	for _, path := range excludePaths {
		excludes = append(excludes, "path:"+path)
	}
	for _, spec := range trimEmbeddedLocalStrings(req.ExcludeIfPresent) {
		excludes = append(excludes, "exclude-if-present:"+spec)
	}
	if req.OneFileSystem {
		excludes = append(excludes, "one-file-system")
	}
	if value := strings.TrimSpace(req.ExcludeLargerThan); value != "" {
		excludes = append(excludes, "exclude-larger-than:"+value)
	}
	if req.CaseInsensitiveMatch && len(req.ExcludePatterns) > 0 {
		excludes = append(excludes, "exclude-patterns-case-insensitive")
	}
	return trimEmbeddedLocalStrings(excludes)
}

func buildEmbeddedLocalBackupFilters(req embeddedLocalBackupRequest, targets []string) (client_adapter.SelectByNameFunc, client_adapter.SelectFunc, []string, []string, error) {
	selectByNameParts := make([]client_adapter.SelectByNameFunc, 0, 2)
	rejectByNameFuncs := make([]client_adapter.RejectByNameFunc, 0)
	rejectFuncs := make([]client_adapter.RejectFunc, 0)
	warnings := make([]string, 0)

	warnf := func(msg string, args ...interface{}) {
		warning := fmt.Sprintf(msg, args...)
		warnings = append(warnings, warning)
		log.Printf("embedded local backup filter warning: %s", warning)
	}

	includePatterns := trimEmbeddedLocalStrings(req.IncludePatterns)
	if len(includePatterns) > 0 {
		includeFuncs := make([]client_adapter.IncludeByNameFunc, 0, 1)
		if req.CaseInsensitiveMatch {
			includeFuncs = append(includeFuncs, client_adapter.IncludeByInsensitivePattern(includePatterns, warnf))
		} else {
			includeFuncs = append(includeFuncs, client_adapter.IncludeByPattern(includePatterns, warnf))
		}
		selectByNameParts = append(selectByNameParts, client_adapter.CombineIncludeByNames(includeFuncs))
	}

	excludePatterns := trimEmbeddedLocalStrings(req.ExcludePatterns)
	if len(excludePatterns) > 0 {
		if req.CaseInsensitiveMatch {
			rejectByNameFuncs = append(rejectByNameFuncs, client_adapter.RejectByInsensitivePattern(excludePatterns, warnf))
		} else {
			rejectByNameFuncs = append(rejectByNameFuncs, client_adapter.RejectByPattern(excludePatterns, warnf))
		}
	}

	excludePaths, err := normalizeEmbeddedLocalPaths(req.ExcludePaths)
	if err != nil {
		return nil, nil, warnings, nil, err
	}
	if len(excludePaths) > 0 {
		rejectByNameFuncs = append(rejectByNameFuncs, makeEmbeddedLocalExcludePathRejector(excludePaths))
	}

	if len(rejectByNameFuncs) > 0 {
		selectByNameParts = append(selectByNameParts, client_adapter.CombineRejectByNames(rejectByNameFuncs))
	}

	localFS := client_adapter.NewLocalFS()
	if req.OneFileSystem {
		rejectByDevice, err := client_adapter.RejectByDevice(targets, localFS)
		if err != nil {
			return nil, nil, warnings, nil, err
		}
		rejectFuncs = append(rejectFuncs, rejectByDevice)
	}

	if strings.TrimSpace(req.ExcludeLargerThan) != "" {
		maxSize, err := client_adapter.ParseBytes(strings.TrimSpace(req.ExcludeLargerThan))
		if err != nil {
			return nil, nil, warnings, nil, err
		}
		rejectBySize, err := client_adapter.RejectBySize(maxSize)
		if err != nil {
			return nil, nil, warnings, nil, err
		}
		rejectFuncs = append(rejectFuncs, rejectBySize)
	}

	for _, spec := range trimEmbeddedLocalStrings(req.ExcludeIfPresent) {
		rejectIfPresent, err := client_adapter.RejectIfPresent(spec, warnf)
		if err != nil {
			return nil, nil, warnings, nil, err
		}
		rejectFuncs = append(rejectFuncs, rejectIfPresent)
	}

	selectByName := combineEmbeddedLocalSelectByNames(selectByNameParts)
	selectByInfo := client_adapter.CombineRejects(rejectFuncs)
	snapshotExcludes := buildEmbeddedLocalSnapshotExcludes(req, excludePaths)
	return selectByName, selectByInfo, warnings, snapshotExcludes, nil
}

func runEmbeddedLocalBackup(ctx context.Context, path string, req embeddedLocalBackupRequest) map[string]interface{} {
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

	for _, target := range targets {
		info, statErr := os.Stat(target)
		if statErr != nil {
			finishEmbeddedLocalBackupProgress("failed", nil)
			if os.IsNotExist(statErr) {
				return embeddedLocalResponseWithExitCode(false, nil, fmt.Sprintf("source path not found: %s", target), "INVALID_PATH", client_adapter.ResticExitFailure)
			}
			return embeddedLocalResponseWithExitCode(false, nil, fmt.Sprintf("cannot access source path %s: %v", target, statErr), "INVALID_PATH", client_adapter.ResticExitFailure)
		}
		log.Printf("embedded local backup source path=%q isDir=%v size=%d", target, info.IsDir(), info.Size())
	}

	_, repo, err := openEmbeddedLocalRepositoryWithCompression(ctx, path, req.Password, req.Compression)
	if err != nil {
		finishEmbeddedLocalBackupProgress("failed", nil)
		return embeddedLocalResticErrorResponse(err, err.Error(), "REPO_ERROR")
	}

	if req.DryRun {
		client_adapter.SetRepositoryDryRun(repo)
	}

	selectByName, selectByInfo, filterWarnings, snapshotExcludes, err := buildEmbeddedLocalBackupFilters(req, targets)
	if err != nil {
		finishEmbeddedLocalBackupProgress("failed", nil)
		return embeddedLocalResponseWithExitCode(false, nil, fmt.Sprintf("invalid backup filters: %v", err), "INVALID_FILTERS", client_adapter.ResticExitFailure)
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

	var (
		warningMu      sync.Mutex
		backupWarnings = append([]string(nil), filterWarnings...)
	)
	archiver.Error = func(file string, err error) error {
		warning := err.Error()
		if file != "" {
			warning = fmt.Sprintf("%s: %v", file, err)
		}
		warningMu.Lock()
		backupWarnings = append(backupWarnings, warning)
		warningMu.Unlock()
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

	snapshot, snapshotID, _, err := archiver.Snapshot(ctx, targets, client_adapter.SnapshotOptions{
		Time:            snapshotTime,
		BackupStart:     snapshotTime,
		Hostname:        hostname,
		ProgramVersion:  "syncter embedded server",
		Tags:            trimEmbeddedLocalStrings(req.Tags),
		Excludes:        snapshotExcludes,
		ParentSnapshot:  parentSnapshot,
		SkipIfUnchanged: req.SkipIfUnchanged,
	})
	close(snapshotDone)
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
		"effective_excludes": snapshotExcludes,
		"compression":        strings.TrimSpace(req.Compression),
	}

	if snapshot == nil {
		backupData["snapshot_id"] = ""
		backupData["snapshot_skipped"] = true
		backupData["message"] = "No changes detected, snapshot creation skipped."
		percentDone := 1.0
		finishEmbeddedLocalBackupProgress("done", &percentDone)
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

	warningMu.Lock()
	hadWarnings := len(backupWarnings) > 0
	warnings := append([]string(nil), backupWarnings...)
	warningMu.Unlock()
	if hadWarnings {
		percentDone := 1.0
		finishEmbeddedLocalBackupProgress("warning", &percentDone)
		backupData["warnings"] = warnings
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
	restorer := client_adapter.NewRestorer(repo, snapshot, options)
	if _, err := restorer.RestoreTo(ctx, strings.TrimSpace(destPath)); err != nil {
		setEmbeddedLocalExtractProgressInactive()
		return embeddedLocalResticErrorResponse(err, fmt.Sprintf("restore failed: %v", err), "RESTORE_ERROR")
	}
	setEmbeddedLocalExtractProgressInactive()
	return embeddedLocalResponseWithExitCode(true, map[string]string{
		"status":      "restored",
		"destination": strings.TrimSpace(destPath),
		"snapshot_id": strings.TrimSpace(snapshotID),
	}, "", "", client_adapter.ResticExitSuccess)
}

func checkEmbeddedLocalRepository(ctx context.Context, path, password string) map[string]interface{} {
	_, repo, err := openEmbeddedLocalRepository(ctx, path, password)
	if err != nil {
		return embeddedLocalResticErrorResponse(err, fmt.Sprintf("failed to open repo: %v", err), "REPO_ERROR")
	}

	checker := client_adapter.NewChecker(repo, true)
	if err := client_adapter.CheckerLoadSnapshots(ctx, checker, nil); err != nil {
		return embeddedLocalResponseWithExitCode(false, nil, fmt.Sprintf("failed to load snapshots: %v", err), "CHECK_ERROR", client_adapter.ResticExitFailure)
	}

	errChan := make(chan error)
	go checker.Packs(ctx, errChan)
	errorsList := make([]string, 0)
	for err := range errChan {
		errorsList = append(errorsList, err.Error())
	}

	errChan = make(chan error)
	go client_adapter.CheckerStructure(ctx, checker, nil, errChan)
	for err := range errChan {
		errorsList = append(errorsList, err.Error())
	}

	return embeddedLocalResponseWithExitCode(true, map[string]interface{}{
		"healthy": len(errorsList) == 0,
		"errors":  errorsList,
	}, "", "", client_adapter.ResticExitSuccess)
}

func pruneEmbeddedLocalRepository(ctx context.Context, path, password, _ string) map[string]interface{} {
	_, repo, err := openEmbeddedLocalRepository(ctx, path, password)
	if err != nil {
		return embeddedLocalResticErrorResponse(err, fmt.Sprintf("failed to open repository: %v", err), "REPO_OPEN_ERROR")
	}

	options := client_adapter.PruneOptions{MaxRepackBytes: math.MaxUint64}
	percentValue := 5.0
	options.MaxUnusedBytes = func(used uint64) uint64 {
		return uint64(float64(used) * percentValue / 100.0)
	}

	printer := client_adapter.NewNoopPrinter()
	plan, err := client_adapter.PlanPrune(ctx, options, repo, func(ctx context.Context, repository client_adapter.RepositoryInterface, usedBlobs client_adapter.FindBlobSet) error {
		var snapshots []client_adapter.ID
		err := repository.List(ctx, client_adapter.ResticFileType(client_adapter.SnapshotFile), func(id client_adapter.ID, _ int64) error {
			snapshots = append(snapshots, id)
			return nil
		})
		if err != nil {
			return err
		}

		var treeIDs []client_adapter.ID
		for _, snapshotID := range snapshots {
			snapshot, err := client_adapter.LoadSnapshot(ctx, repository, snapshotID)
			if err != nil {
				return err
			}
			if snapshot.Tree != nil {
				treeIDs = append(treeIDs, *snapshot.Tree)
			}
		}

		tempBlobs := make(client_adapter.BlobSet)
		if err := client_adapter.FindUsedBlobs(ctx, repository, treeIDs, tempBlobs, nil); err != nil {
			return err
		}
		for blobID := range tempBlobs {
			usedBlobs.Insert(blobID)
		}
		return nil
	}, printer)
	if err != nil {
		return embeddedLocalResticErrorResponse(err, fmt.Sprintf("Prune plan failed: %v", err), "PRUNE_PLAN_ERROR")
	}
	if err := plan.Execute(ctx, printer); err != nil {
		return embeddedLocalResticErrorResponse(err, fmt.Sprintf("Prune execute failed: %v", err), "PRUNE_EXEC_ERROR")
	}
	return embeddedLocalResponseWithExitCode(true, nil, "", "", client_adapter.ResticExitSuccess)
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
	data := embeddedLocalSnapshotBrowserDirectoryData{
		TreeID:  treeID.String(),
		Entries: []embeddedLocalSnapshotBrowserEntry{},
	}
	if tree == nil || len(tree.Nodes) == 0 {
		return data
	}

	entries := make([]embeddedLocalSnapshotBrowserEntry, 0, len(tree.Nodes))
	parentTreeID := treeID.String()
	for _, node := range tree.Nodes {
		entryType := "file"
		if node.Type == "dir" {
			entryType = "dir"
		}
		entry := embeddedLocalSnapshotBrowserEntry{
			Name:         node.Name,
			Type:         entryType,
			Size:         node.Size,
			Mtime:        node.ModTime.Format(time.RFC3339),
			ParentTreeID: parentTreeID,
		}
		if node.Type == "dir" && node.Subtree != nil {
			entry.SubtreeID = node.Subtree.String()
		}
		entries = append(entries, entry)
	}
	return embeddedLocalSnapshotBrowserDirectoryData{TreeID: treeID.String(), Entries: entries}
}

func walkEmbeddedLocalSnapshotTree(ctx context.Context, repo *client_adapter.Repository, treeID client_adapter.ID, currentPath string, result map[string]embeddedLocalSnapshotBrowserDirectoryData) {
	var pathMu sync.Mutex
	pathMap := map[client_adapter.ID][]string{treeID: {currentPath}}

	var resultMu sync.Mutex
	seen := client_adapter.NewIDSet()

	err := client_adapter.StreamTrees(
		ctx,
		repo,
		[]client_adapter.ID{treeID},
		nil,
		func(id client_adapter.ID) bool {
			if seen.Has(id) {
				return true
			}
			seen.Insert(id)
			return false
		},
		func(id client_adapter.ID, loadErr error, nodes client_adapter.TreeNodeIterator) error {
			if loadErr != nil {
				if nodes != nil {
					for range nodes {
					}
				}
				return nil
			}

			pathMu.Lock()
			paths := append([]string(nil), pathMap[id]...)
			pathMu.Unlock()
			if len(paths) == 0 {
				return nil
			}

			entries := make([]embeddedLocalSnapshotBrowserEntry, 0, 64)
			parentTreeID := id.String()
			for item := range nodes {
				if item.Error != nil {
					return item.Error
				}
				node := item.Node
				if node == nil {
					continue
				}

				entryType := "file"
				if node.Type == "dir" {
					entryType = "dir"
				}
				entry := embeddedLocalSnapshotBrowserEntry{
					Name:         node.Name,
					Type:         entryType,
					Size:         node.Size,
					Mtime:        node.ModTime.Format(time.RFC3339),
					ParentTreeID: parentTreeID,
				}

				if node.Type == "dir" && node.Subtree != nil {
					entry.SubtreeID = node.Subtree.String()
					pathMu.Lock()
					for _, parentPath := range paths {
						childPath := parentPath + "/" + node.Name
						if parentPath == "/" {
							childPath = "/" + node.Name
						}
						pathMap[*node.Subtree] = append(pathMap[*node.Subtree], childPath)
					}
					pathMu.Unlock()
				}

				entries = append(entries, entry)
			}

			sort.SliceStable(entries, func(i, j int) bool {
				if entries[i].Type != entries[j].Type {
					return entries[i].Type == "dir"
				}
				return strings.ToLower(entries[i].Name) < strings.ToLower(entries[j].Name)
			})

			directoryData := embeddedLocalSnapshotBrowserDirectoryData{TreeID: parentTreeID, Entries: entries}
			resultMu.Lock()
			for _, path := range paths {
				result[path] = directoryData
			}
			resultMu.Unlock()
			return nil
		},
	)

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

func buildEmbeddedLocalRestoreSelection(paths []string) (map[string]bool, map[string]bool) {
	selected := make(map[string]bool, len(paths))
	ancestors := make(map[string]bool)
	for _, rawPath := range paths {
		clean := strings.TrimPrefix(filepath.Clean(rawPath), string(os.PathSeparator))
		selected[clean] = true
		dir := filepath.Dir(clean)
		for dir != "." && dir != "" {
			ancestors[dir] = true
			dir = filepath.Dir(dir)
		}
	}
	return selected, ancestors
}

func restoreEmbeddedLocalSelectionToDestination(ctx context.Context, repo *client_adapter.Repository, snapshot *client_adapter.Snapshot, paths []string, destPath string, trackProgress bool) (string, uint64, error) {
	selected, ancestors := buildEmbeddedLocalRestoreSelection(paths)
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
	restorer.SelectFilter = func(item string, isDir bool) (bool, bool) {
		item = strings.TrimPrefix(item, "/")
		if selected[item] {
			return true, isDir
		}
		if isDir && ancestors[item] {
			return false, true
		}
		return false, false
	}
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

	destPath, _, err := restoreEmbeddedLocalSelectionToDestination(ctx, repo, snapshot, []string{filePath}, "", trackProgress)
	if err != nil {
		if trackProgress {
			setEmbeddedLocalExtractProgressInactive()
		}
		return embeddedLocalResponseWithExitCode(false, nil, fmt.Sprintf("restore: %v", err), "RESTORE_ERROR", client_adapter.ResticExitFailure)
	}

	restoredPath := filepath.Join(destPath, strings.TrimPrefix(filepath.Clean(filePath), string(os.PathSeparator)))
	info, statErr := os.Stat(restoredPath)
	if statErr != nil {
		return embeddedLocalResponseWithExitCode(false, nil, fmt.Sprintf("extracted file missing: %v", statErr), "IO_ERROR", client_adapter.ResticExitFailure)
	}
	if info.IsDir() {
		return embeddedLocalResponseWithExitCode(false, nil, "requested path is a directory", "NOT_A_FILE", client_adapter.ResticExitFailure)
	}

	return embeddedLocalResponseWithExitCode(true, map[string]string{"local_path": restoredPath}, "", "", client_adapter.ResticExitSuccess)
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
		return embeddedLocalResponseWithExitCode(false, nil, fmt.Sprintf("restore: %v", err), "RESTORE_ERROR", client_adapter.ResticExitFailure)
	}
	return embeddedLocalResponseWithExitCode(true, map[string]interface{}{
		"dest_path":  destination,
		"file_count": fileCount,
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

	forgotten := make([]string, 0, len(snapshotIDs))
	for _, snapshotID := range snapshotIDs {
		parsedID, err := client_adapter.ParseID(snapshotID)
		if err != nil {
			return embeddedLocalResponseWithExitCode(false, nil, fmt.Sprintf("invalid snapshot id %q: %v", snapshotID, err), "INVALID_ID", client_adapter.ResticExitFailure)
		}
		if err := client_adapter.RemoveSnapshot(ctx, repo, parsedID); err != nil {
			return embeddedLocalResponseWithExitCode(false, nil, fmt.Sprintf("forget snapshot %s: %v", snapshotID, err), "FORGET_ERROR", client_adapter.ResticExitFailure)
		}
		forgotten = append(forgotten, snapshotID)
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
	if policy.Last == 0 && policy.Hourly == 0 && policy.Daily == 0 &&
		policy.Weekly == 0 && policy.Monthly == 0 && policy.Yearly == 0 {
		return embeddedLocalResponseWithExitCode(false, nil, "empty retention policy: all keep counts are zero; refusing to forget snapshots", "EMPTY_POLICY", client_adapter.ResticExitFailure)
	}

	_, repo, err := openEmbeddedLocalRepository(ctx, path, password)
	if err != nil {
		return embeddedLocalResticErrorResponse(err, err.Error(), "REPO_ERROR")
	}

	var snapshots client_adapter.Snapshots
	err = client_adapter.ForAllSnapshots(ctx, repo, nil, func(_ client_adapter.ID, snapshot *client_adapter.Snapshot, loadErr error) error {
		if loadErr != nil {
			return nil
		}
		snapshots = append(snapshots, snapshot)
		return nil
	})
	if err != nil {
		return embeddedLocalResponseWithExitCode(false, nil, fmt.Sprintf("list snapshots: %v", err), "LIST_ERROR", client_adapter.ResticExitFailure)
	}

	groupBy := client_adapter.SnapshotGroupByOptions{
		Host: payloadBool(groupByPayload, "host"),
		Path: payloadBool(groupByPayload, "path"),
		Tag:  payloadBool(groupByPayload, "tag"),
	}
	groups, _, err := client_adapter.GroupSnapshots(snapshots, groupBy)
	if err != nil {
		return embeddedLocalResponseWithExitCode(false, nil, fmt.Sprintf("group snapshots: %v", err), "GROUP_ERROR", client_adapter.ResticExitFailure)
	}

	type groupResult struct {
		GroupKey string   `json:"group_key"`
		Keep     []string `json:"keep"`
		Remove   []string `json:"remove"`
	}

	results := make([]groupResult, 0, len(groups))
	allRemoved := make([]string, 0)
	for key, group := range groups {
		keep, remove, _ := client_adapter.ApplyPolicy(group, policy)
		keepIDs := make([]string, len(keep))
		for index, snapshot := range keep {
			keepIDs[index] = snapshot.ID().String()
		}
		removeIDs := make([]string, len(remove))
		for index, snapshot := range remove {
			removeIDs[index] = snapshot.ID().String()
		}
		if !dryRun {
			for _, snapshot := range remove {
				if err := client_adapter.RemoveSnapshot(ctx, repo, *snapshot.ID()); err != nil {
					return embeddedLocalResponseWithExitCode(false, nil, fmt.Sprintf("forget %s: %v", snapshot.ID().String(), err), "FORGET_ERROR", client_adapter.ResticExitFailure)
				}
			}
		}
		allRemoved = append(allRemoved, removeIDs...)
		results = append(results, groupResult{GroupKey: key, Keep: keepIDs, Remove: removeIDs})
	}

	return embeddedLocalResponseWithExitCode(true, map[string]interface{}{
		"groups":  results,
		"removed": allRemoved,
		"dry_run": dryRun,
	}, "", "", client_adapter.ResticExitSuccess)
}

func rewriteEmbeddedLocalSnapshot(ctx context.Context, path, snapshotID string, excludePaths []string, password string) map[string]interface{} {
	_, repo, err := openEmbeddedLocalRepository(ctx, path, password)
	if err != nil {
		return embeddedLocalResticErrorResponse(err, err.Error(), "REPO_ERROR")
	}
	parsedID, err := client_adapter.ParseID(snapshotID)
	if err != nil {
		return embeddedLocalResponseWithExitCode(false, nil, fmt.Sprintf("invalid snapshot_id: %v", err), "INVALID_ID", client_adapter.ResticExitFailure)
	}
	snapshot, err := client_adapter.LoadSnapshot(ctx, repo, parsedID)
	if err != nil {
		return embeddedLocalResponseWithExitCode(false, nil, fmt.Sprintf("load snapshot: %v", err), "LOAD_ERROR", client_adapter.ResticExitFailure)
	}
	newID, size, err := client_adapter.RewriteSnapshot(ctx, repo, snapshot, excludePaths)
	if err != nil {
		return embeddedLocalResponseWithExitCode(false, nil, fmt.Sprintf("rewrite failed: %v", err), "REWRITE_ERROR", client_adapter.ResticExitFailure)
	}
	return embeddedLocalResponseWithExitCode(true, map[string]interface{}{
		"new_snapshot_id": newID.String(),
		"excluded_paths":  excludePaths,
		"snapshot_size": map[string]interface{}{
			"file_count": size.FileCount,
			"file_size":  size.FileSize,
		},
	}, "", "", client_adapter.ResticExitSuccess)
}

func computeEmbeddedLocalRepositoryStats(ctx context.Context, backendRef *backend.RcloneBackend, repo *client_adapter.Repository) (*embeddedLocalRepoStatsResult, error) {
	stats := &embeddedLocalRepoStatsResult{}
	if err := backendRef.List(ctx, client_adapter.PackFile, func(fileInfo client_adapter.FileInfo) error {
		stats.TotalSize += uint64(fileInfo.Size)
		stats.TotalBlobCount++
		return nil
	}); err != nil {
		return nil, fmt.Errorf("list pack files: %w", err)
	}

	snapshotIDs := make([]client_adapter.ID, 0, 32)
	if err := backendRef.List(ctx, client_adapter.SnapshotFile, func(fileInfo client_adapter.FileInfo) error {
		id, err := client_adapter.ParseID(fileInfo.Name)
		if err == nil {
			snapshotIDs = append(snapshotIDs, id)
		}
		return nil
	}); err != nil {
		return nil, fmt.Errorf("list snapshots: %w", err)
	}
	stats.SnapshotsCount = len(snapshotIDs)

	type snapshotResult struct {
		snapshot *client_adapter.Snapshot
		err      error
	}
	results := make([]snapshotResult, len(snapshotIDs))
	var wg sync.WaitGroup
	sem := make(chan struct{}, 4)

	for index, snapshotID := range snapshotIDs {
		wg.Add(1)
		go func(index int, snapshotID client_adapter.ID) {
			defer wg.Done()
			sem <- struct{}{}
			defer func() { <-sem }()
			snapshot, err := client_adapter.LoadSnapshot(ctx, repo, snapshotID)
			results[index] = snapshotResult{snapshot: snapshot, err: err}
		}(index, snapshotID)
	}
	wg.Wait()

	var latest *client_adapter.Snapshot
	for _, result := range results {
		if result.err != nil || result.snapshot == nil {
			continue
		}
		if result.snapshot.Summary != nil {
			stats.TotalUncompressedSize += result.snapshot.Summary.DataAdded
		}
		if latest == nil || result.snapshot.Time.After(latest.Time) {
			latest = result.snapshot
		}
	}

	if latest != nil && latest.Summary != nil {
		stats.TotalFileCount = uint64(latest.Summary.TotalFilesProcessed)
	}
	if stats.TotalUncompressedSize > 0 && stats.TotalSize > 0 {
		stats.CompressionRatio = float64(stats.TotalUncompressedSize) / float64(stats.TotalSize)
		if stats.TotalUncompressedSize > stats.TotalSize {
			stats.CompressionSpaceSaving = (1 - float64(stats.TotalSize)/float64(stats.TotalUncompressedSize)) * 100
		}
	}

	return stats, nil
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
