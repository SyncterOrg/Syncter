//go:build !js

package main

// Async working-folder sync manager.
//
// Copy and mirror run through rclone's CopyDir/Sync with a per-run context and
// per-run fs.ConfigInfo. Dry-run uses rclone's native ConfigInfo.DryRun, filters
// are applied with rclone's filter context, and mirror's maxDelete is enforced
// both by a preflight destination-only count and by ConfigInfo.MaxDelete before
// each delete. Progress comes from rclone accounting stats plus the preflight
// source counts; the preflight means progress can be reported before rclone's
// transfer queue is populated.
//
// TODO: Move and bisync are intentionally out of scope. ConflictSuffix is
// accepted but only Copy/Mirror exist, so there is no conflict handling yet.

import (
	"C"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path"
	"path/filepath"
	"runtime"
	"runtime/debug"
	"sort"
	"strings"
	stdsync "sync"
	"time"

	syncterrclone "github.com/SyncterOrg/Syncter/go/internal/rclone"
	"github.com/rclone/rclone/cmd/bisync"
	"github.com/rclone/rclone/fs"
	"github.com/rclone/rclone/fs/accounting"
	"github.com/rclone/rclone/fs/filter"
	"github.com/rclone/rclone/fs/operations"
	"github.com/rclone/rclone/fs/rc"
	rclonesync "github.com/rclone/rclone/fs/sync"
)

const (
	syncModeCopy   = "copy"
	syncModeMirror = "mirror"
	syncModeMove   = "move"
	syncModeTwoWay = "twoway"

	syncStatusRunning   = "running"
	syncStatusSuccess   = "success"
	syncStatusFailed    = "failed"
	syncStatusCancelled = "cancelled"
)

const (
	syncCodeInvalidInput         = "INVALID_INPUT"
	syncCodeInvalidRunID         = "INVALID_RUN_ID"
	syncCodeInvalidMode          = "INVALID_MODE"
	syncCodeMissingSources       = "MISSING_SOURCES"
	syncCodeMissingDestinations  = "MISSING_DESTINATIONS"
	syncCodeEmptySourcePath      = "EMPTY_SOURCE_PATH"
	syncCodeEmptyDestinationPath = "EMPTY_DESTINATION_PATH"
	syncCodeSourceNotAbsolute    = "SOURCE_NOT_ABSOLUTE"
	syncCodeSourceDestSame       = "SOURCE_DESTINATION_SAME"
	syncCodeSourceDestNested     = "SOURCE_DESTINATION_NESTED"
	syncCodeInvalidMaxDelete     = "INVALID_MAX_DELETE"
	syncCodeInvalidFilter        = "INVALID_FILTER"
	syncCodeRunExists            = "RUN_EXISTS"
	syncCodeRunNotFound          = "RUN_NOT_FOUND"
	syncCodeMaxDeleteExceeded    = "MAXDELETE_EXCEEDED"
	syncCodeSourceError          = "SOURCE_ERROR"
	syncCodeDestinationError     = "DEST_ERROR"
	syncCodeSourceListError      = "SOURCE_LIST_ERROR"
	syncCodeDestinationListError = "DEST_LIST_ERROR"
	syncCodeSyncError            = "SYNC_ERROR"
	syncCodeInternalError        = "INTERNAL_ERROR"
)

const (
	defaultSyncRetention = 5 * time.Minute
	defaultSyncMaxRuns   = 128
	syncStatsPollPeriod  = 250 * time.Millisecond
)

type syncManagerError struct {
	Code    string
	Message string
}

func newSyncError(code, format string, args ...interface{}) *syncManagerError {
	return &syncManagerError{Code: code, Message: fmt.Sprintf(format, args...)}
}

func (e *syncManagerError) Error() string { return e.Message }

func syncErrorCode(err error) string {
	if err == nil {
		return ""
	}
	var managerErr *syncManagerError
	if errors.As(err, &managerErr) && managerErr.Code != "" {
		return managerErr.Code
	}
	return syncCodeSyncError
}

// syncRunErrorMessage includes the machine-readable code in the polled error
// because SyncPoll's documented schema only has a single "error" string.
func syncRunErrorMessage(err error) string {
	if err == nil {
		return ""
	}
	var managerErr *syncManagerError
	if errors.As(err, &managerErr) && managerErr.Code != "" {
		return managerErr.Code + ": " + managerErr.Message
	}
	return err.Error()
}

type syncEndpoint struct {
	Remote string `json:"remote"`
	Path   string `json:"path"`
}

type syncStartRequest struct {
	RunID               string         `json:"runId"`
	Mode                string         `json:"mode"`
	Sources             []syncEndpoint `json:"sources"`
	Destinations        []syncEndpoint `json:"destinations"`
	DryRun              bool           `json:"dryRun"`
	Filters             []string       `json:"filters"`
	IncludeSourceFolder bool           `json:"includeSourceFolder"`
	// MaxDelete applies to mirror only. Zero means unlimited; a positive value
	// is checked against the cumulative destination-only preflight count and is
	// also installed in rclone's ConfigInfo.MaxDelete as a per-delete guard.
	MaxDelete int64 `json:"maxDelete"`
	// ConflictSuffix is accepted for forward compatibility. Copy and mirror
	// do not have conflict resolution yet, so it is currently unused.
	ConflictSuffix string `json:"conflictSuffix"`
	// TrashPath enables rclone's --backup-dir for overwritten/deleted files.
	// It is a path on the destination remote (or a local directory path).
	TrashPath string `json:"trashPath"`
	// TrashRetentionDays purges trash entries older than this after a run.
	// Zero disables automatic cleanup.
	TrashRetentionDays int `json:"trashRetentionDays"`
	// Two-way (bisync) options.
	Resync          bool   `json:"resync"`
	ResyncMode      string `json:"resyncMode"`
	ConflictResolve string `json:"conflictResolve"`
	ConflictLoser   string `json:"conflictLoser"`
	Workdir         string `json:"workdir"`
	CheckAccess     bool   `json:"checkAccess"`
	Resilient       bool   `json:"resilient"`
	Recover         bool   `json:"recover"`
	MaxLockSeconds  int    `json:"maxLockSeconds"`
}

type syncPollData struct {
	RunID       string             `json:"runId"`
	Status      string             `json:"status"`
	Phase       string             `json:"phase"`
	FilesDone   uint64             `json:"filesDone"`
	TotalFiles  uint64             `json:"totalFiles"`
	BytesDone   uint64             `json:"bytesDone"`
	TotalBytes  uint64             `json:"totalBytes"`
	CurrentPath string             `json:"currentPath"`
	Error       string             `json:"error"`
	StartedAt   string             `json:"startedAt"`
	FinishedAt  string             `json:"finishedAt"`
	Conflicts   []syncConflictInfo `json:"conflicts,omitempty"`
}

type syncConflictInfo struct {
	Path string `json:"path"`
	Side string `json:"side"`
}

type syncReporter interface {
	reportPhase(phase string)
	reportTotals(files, bytes uint64)
	reportProgress(files, bytes uint64)
	reportCurrentPath(path string)
}

type syncConflictReporter interface {
	reportConflicts(conflicts []syncConflictInfo)
}

type syncRunner interface {
	Run(ctx context.Context, req *syncStartRequest, reporter syncReporter) error
}

type syncRun struct {
	mu stdsync.Mutex

	id     string
	status string
	phase  string

	filesDone  uint64
	totalFiles uint64
	bytesDone  uint64
	totalBytes uint64

	currentPath string
	errMsg      string
	conflicts   []syncConflictInfo

	startedAt  time.Time
	finishedAt time.Time

	ctx    context.Context
	cancel context.CancelFunc
}

func newSyncRun(req *syncStartRequest, ctx context.Context, cancel context.CancelFunc) *syncRun {
	return &syncRun{
		id:        req.RunID,
		status:    syncStatusRunning,
		phase:     "queued",
		startedAt: time.Now(),
		ctx:       ctx,
		cancel:    cancel,
	}
}

func (r *syncRun) reportPhase(phase string) {
	if phase == "" {
		return
	}
	r.mu.Lock()
	defer r.mu.Unlock()
	if r.status == syncStatusRunning {
		r.phase = phase
	}
}

func (r *syncRun) reportTotals(files, bytes uint64) {
	r.mu.Lock()
	defer r.mu.Unlock()
	if r.status != syncStatusRunning {
		return
	}
	r.totalFiles = files
	r.totalBytes = bytes
}

func (r *syncRun) reportProgress(files, bytes uint64) {
	r.mu.Lock()
	defer r.mu.Unlock()
	if r.status != syncStatusRunning {
		return
	}
	if r.totalFiles > 0 && files > r.totalFiles {
		files = r.totalFiles
	}
	if r.totalBytes > 0 && bytes > r.totalBytes {
		bytes = r.totalBytes
	}
	r.filesDone = files
	r.bytesDone = bytes
}

func (r *syncRun) reportCurrentPath(currentPath string) {
	r.mu.Lock()
	defer r.mu.Unlock()
	if r.status == syncStatusRunning {
		r.currentPath = currentPath
	}
}

func (r *syncRun) reportConflicts(conflicts []syncConflictInfo) {
	r.mu.Lock()
	defer r.mu.Unlock()
	r.conflicts = append([]syncConflictInfo(nil), conflicts...)
}

// finish records the terminal state. It is a no-op once a run is finished, so
// a context cancellation that races with a runner return cannot overwrite the
// cancellation status set by SyncCancel.
func (r *syncRun) finish(err error, cancelled bool) {
	r.mu.Lock()
	defer r.mu.Unlock()
	if r.status != syncStatusRunning {
		return
	}
	r.finishedAt = time.Now()
	r.currentPath = ""
	switch {
	case cancelled || errors.Is(err, context.Canceled):
		r.status = syncStatusCancelled
		r.phase = "cancelled"
	case err != nil:
		r.status = syncStatusFailed
		r.phase = "failed"
		r.errMsg = syncRunErrorMessage(err)
	default:
		r.status = syncStatusSuccess
		r.phase = "done"
		// TotalFiles/TotalBytes describe all planned source work. Unchanged
		// files are still processed by the scan, so a successful run is 100%.
		if r.totalFiles > 0 {
			r.filesDone = r.totalFiles
		}
		if r.totalBytes > 0 {
			r.bytesDone = r.totalBytes
		}
	}
}

// cancelRun is idempotent. It marks the run cancelled before releasing the
// lock so a concurrent finish cannot report success first.
func (r *syncRun) cancelRun() {
	r.mu.Lock()
	if r.status != syncStatusRunning {
		r.mu.Unlock()
		return
	}
	r.status = syncStatusCancelled
	r.phase = "cancelled"
	r.finishedAt = time.Now()
	r.currentPath = ""
	cancel := r.cancel
	r.mu.Unlock()
	if cancel != nil {
		cancel()
	}
}

func (r *syncRun) snapshot() syncPollData {
	r.mu.Lock()
	defer r.mu.Unlock()
	return syncPollData{
		RunID:       r.id,
		Status:      r.status,
		Phase:       r.phase,
		FilesDone:   r.filesDone,
		TotalFiles:  r.totalFiles,
		BytesDone:   r.bytesDone,
		TotalBytes:  r.totalBytes,
		CurrentPath: r.currentPath,
		Error:       r.errMsg,
		StartedAt:   formatSyncTime(r.startedAt),
		FinishedAt:  formatSyncTime(r.finishedAt),
		Conflicts:   append([]syncConflictInfo(nil), r.conflicts...),
	}
}

func (r *syncRun) finishedBefore(cutoff time.Time) bool {
	r.mu.Lock()
	defer r.mu.Unlock()
	if r.status == syncStatusRunning {
		return false
	}
	return !r.finishedAt.After(cutoff)
}

func (r *syncRun) finishedAtTime() (time.Time, bool) {
	r.mu.Lock()
	defer r.mu.Unlock()
	return r.finishedAt, r.status != syncStatusRunning
}

func formatSyncTime(t time.Time) string {
	if t.IsZero() {
		return ""
	}
	return t.UTC().Format(time.RFC3339Nano)
}

type syncRunManager struct {
	mu stdsync.Mutex

	runs   map[string]*syncRun
	runner syncRunner

	retention time.Duration
	maxRuns   int
}

func newSyncRunManager(runner syncRunner) *syncRunManager {
	return &syncRunManager{
		runs:      make(map[string]*syncRun),
		runner:    runner,
		retention: defaultSyncRetention,
		maxRuns:   defaultSyncMaxRuns,
	}
}

var defaultSyncManager = newSyncRunManager(&rcloneSyncRunner{})

// Start validates the request, registers the run, and returns immediately.
func (m *syncRunManager) Start(raw string) (string, error) {
	req, err := parseSyncStartRequest(raw)
	if err != nil {
		return "", err
	}

	baseCtx, cancel := context.WithCancel(context.Background())
	runCtx := accounting.WithStatsGroup(baseCtx, syncStatsGroupName(req.RunID))
	run := newSyncRun(req, runCtx, cancel)

	m.mu.Lock()
	m.pruneLocked(time.Now())
	if _, exists := m.runs[req.RunID]; exists {
		m.mu.Unlock()
		cancel()
		return "", newSyncError(syncCodeRunExists, "sync run %q already exists", req.RunID)
	}
	m.runs[req.RunID] = run
	m.mu.Unlock()

	go m.execute(run, req)
	return req.RunID, nil
}

func (m *syncRunManager) Poll(runID string) (*syncPollData, error) {
	runID = strings.TrimSpace(runID)
	if runID == "" {
		return nil, newSyncError(syncCodeInvalidRunID, "runId is required")
	}

	m.mu.Lock()
	m.pruneLocked(time.Now())
	run := m.runs[runID]
	m.mu.Unlock()
	if run == nil {
		return nil, newSyncError(syncCodeRunNotFound, "sync run %q not found", runID)
	}

	data := run.snapshot()
	return &data, nil
}

func (m *syncRunManager) Cancel(runID string) (*syncPollData, error) {
	runID = strings.TrimSpace(runID)
	if runID == "" {
		return nil, newSyncError(syncCodeInvalidRunID, "runId is required")
	}

	m.mu.Lock()
	m.pruneLocked(time.Now())
	run := m.runs[runID]
	m.mu.Unlock()
	if run == nil {
		return nil, newSyncError(syncCodeRunNotFound, "sync run %q not found", runID)
	}

	run.cancelRun()
	data := run.snapshot()
	return &data, nil
}

func (m *syncRunManager) execute(run *syncRun, req *syncStartRequest) {
	group := syncStatsGroupName(req.RunID)
	defer func() {
		if recovered := recover(); recovered != nil {
			fmt.Fprintf(os.Stderr, "[SyncManager] run %s panicked: %v\n%s\n", req.RunID, recovered, debug.Stack())
			run.finish(fmt.Errorf("internal sync panic: %v", recovered), false)
		}
		deleteSyncStatsGroup(group)
	}()

	if m.runner == nil {
		run.finish(newSyncError(syncCodeInternalError, "sync runner is not configured"), false)
		return
	}
	err := m.runner.Run(run.ctx, req, run)
	run.finish(err, run.ctx.Err() != nil)
}

// pruneLocked removes finished runs after the retention window and keeps the
// map bounded even if a caller never polls old runs. Caller holds m.mu.
func (m *syncRunManager) pruneLocked(now time.Time) {
	cutoff := now.Add(-m.retention)
	for id, run := range m.runs {
		if run.finishedBefore(cutoff) {
			delete(m.runs, id)
		}
	}
	if m.maxRuns <= 0 || len(m.runs) <= m.maxRuns {
		return
	}

	type finishedRun struct {
		id       string
		finished time.Time
	}
	var finished []finishedRun
	for id, run := range m.runs {
		if finishedAt, ok := run.finishedAtTime(); ok {
			finished = append(finished, finishedRun{id: id, finished: finishedAt})
		}
	}
	sort.Slice(finished, func(i, j int) bool {
		return finished[i].finished.Before(finished[j].finished)
	})
	for _, run := range finished {
		if len(m.runs) <= m.maxRuns {
			break
		}
		delete(m.runs, run.id)
	}
}

func syncStatsGroupName(runID string) string {
	return "syncter-sync-" + runID
}

// deleteSyncStatsGroup releases rclone's process-global stats group. rclone
// v1.72.1 has no typed delete API; core/stats-delete is its registered
// remote-control endpoint for this.
func deleteSyncStatsGroup(group string) {
	call := rc.Calls.Get("core/stats-delete")
	if call == nil || call.Fn == nil {
		return
	}
	_, _ = call.Fn(context.Background(), rc.Params{"group": group})
}

func parseSyncStartRequest(raw string) (*syncStartRequest, error) {
	if strings.TrimSpace(raw) == "" {
		return nil, newSyncError(syncCodeInvalidInput, "request JSON is required")
	}
	var req syncStartRequest
	if err := json.Unmarshal([]byte(raw), &req); err != nil {
		return nil, newSyncError(syncCodeInvalidInput, "invalid sync request JSON: %v", err)
	}
	if err := validateSyncRequest(&req); err != nil {
		return nil, err
	}
	return &req, nil
}

func validateSyncRequest(req *syncStartRequest) error {
	req.RunID = strings.TrimSpace(req.RunID)
	req.Mode = strings.ToLower(strings.TrimSpace(req.Mode))

	if req.RunID == "" {
		return newSyncError(syncCodeInvalidRunID, "runId is required")
	}
	switch req.Mode {
	case syncModeCopy, syncModeMirror, syncModeMove, syncModeTwoWay:
	default:
		return newSyncError(syncCodeInvalidMode, "mode must be copy, mirror, move or twoWay")
	}
	if req.Mode == syncModeTwoWay {
		if len(req.Sources) != 1 || len(req.Destinations) != 1 {
			return newSyncError(syncCodeInvalidInput, "two-way requires exactly one source and one destination")
		}
		if strings.TrimSpace(req.Workdir) == "" {
			return newSyncError(syncCodeInvalidInput, "two-way requires a workdir")
		}
		if req.MaxDelete < 0 || req.MaxDelete > 100 {
			return newSyncError(syncCodeInvalidMaxDelete, "two-way maxDelete is a percentage from 0 to 100")
		}
	}
	if len(req.Sources) == 0 {
		return newSyncError(syncCodeMissingSources, "at least one source is required")
	}
	if len(req.Destinations) == 0 {
		return newSyncError(syncCodeMissingDestinations, "at least one destination is required")
	}
	if req.Mode != syncModeTwoWay && req.MaxDelete < 0 {
		return newSyncError(syncCodeInvalidMaxDelete, "maxDelete must be zero (unlimited) or greater")
	}

	for i := range req.Sources {
		req.Sources[i].Remote = strings.TrimSpace(req.Sources[i].Remote)
		if strings.TrimSpace(req.Sources[i].Path) == "" {
			return newSyncError(syncCodeEmptySourcePath, "source[%d].path is required", i)
		}
		if normalizeSyncRemote(req.Sources[i].Remote) == "local" &&
			!filepath.IsAbs(req.Sources[i].Path) {
			return newSyncError(syncCodeSourceNotAbsolute, "source[%d].path must be an absolute local path: %q", i, req.Sources[i].Path)
		}
	}
	for i := range req.Destinations {
		req.Destinations[i].Remote = strings.TrimSpace(req.Destinations[i].Remote)
		// An empty path would sync into a remote's root, and a mirror would
		// delete everything else there. The crypt remote the app wraps around
		// an encrypted destination is rooted at the folder the pair chose.
		if strings.TrimSpace(req.Destinations[i].Path) == "" &&
			syncterrclone.RemoteType(req.Destinations[i].Remote) != "crypt" {
			return newSyncError(syncCodeEmptyDestinationPath, "destination[%d].path is required", i)
		}
	}

	if err := validateSyncFilters(req.Filters); err != nil {
		return err
	}

	for i := range req.Sources {
		for j := range req.Destinations {
			destinationPath := combineSyncDestinationPath(
				req.Destinations[j].Path,
				req.Sources[i].Path,
				req.IncludeSourceFolder,
			)
			destination := syncEndpoint{Remote: req.Destinations[j].Remote, Path: destinationPath}
			if syncEndpointsSame(req.Sources[i], destination) {
				return newSyncError(syncCodeSourceDestSame,
					"source[%d] and destination[%d] resolve to the same path: %q",
					i, j, destinationPath)
			}
			if syncEndpointsNested(req.Sources[i], destination) {
				return newSyncError(syncCodeSourceDestNested,
					"source[%d] and destination[%d] must not be nested: %q vs %q",
					i, j, req.Sources[i].Path, destinationPath)
			}
		}
	}
	return nil
}

func validateSyncFilters(filters []string) error {
	parsed, err := filter.NewFilter(nil)
	if err != nil {
		return newSyncError(syncCodeInvalidFilter, "invalid filter configuration: %v", err)
	}
	for i, rule := range filters {
		rule = strings.TrimSpace(rule)
		if rule == "" {
			continue
		}
		if err := parsed.AddRule(rule); err != nil {
			return newSyncError(syncCodeInvalidFilter, "filter[%d] %q is invalid: %v", i, rule, err)
		}
	}
	return nil
}

// combineSyncDestinationPath appends the source folder name when requested.
// rclone remote paths use forward slashes even on Windows/macOS clients.
func combineSyncDestinationPath(destinationPath, sourcePath string, includeSourceFolder bool) string {
	cleanedDest := path.Clean(filepath.ToSlash(strings.TrimSpace(destinationPath)))
	if cleanedDest == "." {
		cleanedDest = ""
	}
	if !includeSourceFolder {
		return cleanedDest
	}
	base := syncSourceBase(sourcePath)
	if base == "" {
		return cleanedDest
	}
	if cleanedDest == "" {
		return base
	}
	return path.Join(cleanedDest, base)
}

func syncSourceBase(sourcePath string) string {
	cleaned := filepath.Clean(sourcePath)
	base := filepath.Base(cleaned)
	if base == "." || base == string(filepath.Separator) || base == "/" || base == `\` {
		return ""
	}
	return base
}

func normalizeSyncRemote(remote string) string {
	normalized := strings.ToLower(strings.TrimSpace(remote))
	if normalized == "" || normalized == "local" {
		return "local"
	}
	return normalized
}

func normalizeSyncPath(p string) string {
	cleaned := path.Clean(filepath.ToSlash(strings.TrimSpace(p)))
	if cleaned == "." {
		return ""
	}
	return cleaned
}

func syncEndpointsSame(a, b syncEndpoint) bool {
	if normalizeSyncRemote(a.Remote) != normalizeSyncRemote(b.Remote) {
		return false
	}
	return normalizeSyncPath(a.Path) == normalizeSyncPath(b.Path)
}

// syncEndpointsNested reports whether one root is inside the other. Paths on
// different rclone remotes are different namespaces and cannot be nested.
func syncEndpointsNested(a, b syncEndpoint) bool {
	if normalizeSyncRemote(a.Remote) != normalizeSyncRemote(b.Remote) {
		return false
	}
	return syncPathNested(a.Path, b.Path) || syncPathNested(b.Path, a.Path)
}

func syncPathNested(parent, child string) bool {
	parent = normalizeSyncPath(parent)
	child = normalizeSyncPath(child)
	if parent == "" || child == "" {
		return false
	}
	if parent == child {
		return true
	}
	if !strings.HasSuffix(parent, "/") {
		parent += "/"
	}
	return strings.HasPrefix(child, parent)
}

// countDestinationOnly counts files that exist on the destination but not on
// the source. It is the preflight delete count for mirror mode.
func countDestinationOnly(sourceFiles, destinationFiles map[string]int64) int {
	count := 0
	for remote := range destinationFiles {
		if _, found := sourceFiles[remote]; !found {
			count++
		}
	}
	return count
}

// checkMaxDeleteGuard is intentionally a preflight check. rclone's own
// ConfigInfo.MaxDelete is also set as a second guard that is enforced before
// each individual delete, but this check runs before any pair executes.
func checkMaxDeleteGuard(plannedDeletes, maxDelete int64) error {
	if maxDelete > 0 && plannedDeletes > maxDelete {
		return newSyncError(syncCodeMaxDeleteExceeded,
			"mirror would delete %d destination-only file(s), exceeding maxDelete %d",
			plannedDeletes, maxDelete)
	}
	return nil
}

type rcloneSyncRunner struct{}

type syncPairPlan struct {
	source     syncEndpoint
	destPath   string
	destRemote string
	srcFs      fs.Fs
	dstFs      fs.Fs
}

func (r *rcloneSyncRunner) Run(parent context.Context, req *syncStartRequest, reporter syncReporter) error {
	ctx, err := buildSyncRunContext(parent, req)
	if err != nil {
		return err
	}

	plans, err := r.preflight(ctx, req, reporter)
	if err != nil {
		return err
	}

	stopMonitor := make(chan struct{})
	monitorDone := make(chan struct{})
	go func() {
		defer close(monitorDone)
		r.monitorAccounting(ctx, reporter, stopMonitor)
	}()

	defer func() {
		close(stopMonitor)
		<-monitorDone
	}()
	return r.executePlans(ctx, req, plans, reporter)
}

// syncTransfers returns how many files a sync moves and checks at once.
// Synced folders are mostly small files, each upload a request round trip
// or a few, so more transfers than rclone's default 4 pay off:
//   - object stores: 2000 small files to R2 at 16/32/64 transfers took
//     47/24/13 s (each PUT waits ~0.35 s); big files are capped by
//     rclone's max_buffer_memory (see internal/rclone);
//   - other HTTP remotes (OneDrive, Dropbox, WebDAV) get 16: they throttle;
//   - SFTP/SMB/FTP get 16 transfers but 8 checkers: each checker opens a
//     session, and 32 made an unchanged sync four times slower;
//   - Google Drive stays at 4: it accepts about 2 new files a second per
//     user, so more transfers only collect rate-limit retries.
//
// Phones use half.
func syncTransfers(req *syncStartRequest) (transfers, checkers int) {
	limit := func(t, c int) {
		if transfers == 0 || t < transfers {
			transfers = t
		}
		if checkers == 0 || c < checkers {
			checkers = c
		}
	}
	for _, endpoint := range append(append([]syncEndpoint{}, req.Sources...), req.Destinations...) {
		switch t := syncterrclone.BackendType(endpoint.Remote); {
		case t == "drive":
			return 4, 8
		case t == "local":
		case syncterrclone.ObjectStore(t):
			limit(64, 64)
		case syncterrclone.SessionBased(t):
			limit(16, 8)
		default:
			limit(16, 32)
		}
	}
	if transfers == 0 { // local to local
		transfers, checkers = 16, 32
	}
	if runtime.GOOS == "android" || runtime.GOOS == "ios" {
		return transfers / 2, max(checkers/2, 8)
	}
	return transfers, checkers
}

func buildSyncRunContext(parent context.Context, req *syncStartRequest) (context.Context, error) {
	ctx, ci := fs.AddConfig(parent)
	ci.UseListR = true
	ci.Transfers, ci.Checkers = syncTransfers(req)
	ci.DryRun = req.DryRun
	// Copy is additive and must never overwrite an existing destination file
	// (user decision Q19). Mirror is the only mode allowed to replace/delete.
	ci.IgnoreExisting = req.Mode == syncModeCopy
	ci.DeleteMode = fs.DeleteModeAfter
	ci.MaxDelete = -1
	ci.MaxDeleteSize = fs.SizeSuffix(-1)
	if req.Mode == syncModeMirror && req.MaxDelete > 0 {
		ci.MaxDelete = req.MaxDelete
	}

	parsedFilter, err := filter.NewFilter(nil)
	if err != nil {
		return nil, newSyncError(syncCodeInvalidFilter, "invalid filter configuration: %v", err)
	}
	for i, rule := range req.Filters {
		rule = strings.TrimSpace(rule)
		if rule == "" {
			continue
		}
		if err := parsedFilter.AddRule(rule); err != nil {
			return nil, newSyncError(syncCodeInvalidFilter, "filter[%d] %q is invalid: %v", i, rule, err)
		}
	}
	if trash := strings.TrimSpace(req.TrashPath); trash != "" {
		if strings.ContainsAny(trash, "\n\r") {
			return nil, newSyncError(syncCodeInvalidInput, "trash path must be a single line")
		}
		// Keep the backup hierarchy out of the synced tree. This is required
		// when the trash directory lives under the destination root (for
		// example, an encrypted crypt remote whose root is the pair root).
		if err := parsedFilter.AddRule("- /" + strings.Trim(trash, "/") + "/**"); err != nil {
			return nil, newSyncError(syncCodeInvalidFilter, "trash filter is invalid: %v", err)
		}
	}
	return filter.ReplaceConfig(ctx, parsedFilter), nil
}

func (r *rcloneSyncRunner) preflight(ctx context.Context, req *syncStartRequest, reporter syncReporter) ([]syncPairPlan, error) {
	reporter.reportPhase("scanning")

	// Totals for the progress bar come from rclone's accounting while the
	// sync runs (files and bytes that actually need transferring), so the
	// trees are listed here only when the mirror delete guard needs it.
	// Listing every source just to count it doubled the provider requests,
	// and counting unchanged files kept incremental syncs far from 100%.
	var plans []syncPairPlan
	var plannedDeletes int64

	for _, source := range req.Sources {
		for _, destination := range req.Destinations {
			if err := ctx.Err(); err != nil {
				return nil, err
			}
			destPath := combineSyncDestinationPath(destination.Path, source.Path, req.IncludeSourceFolder)
			reporter.reportCurrentPath(source.Path + " -> " + destPath)

			srcFs, err := syncterrclone.NewRcloneFS(ctx, source.Remote, source.Path)
			if err != nil {
				return nil, newSyncError(syncCodeSourceError, "source %q: %v", source.Path, err)
			}
			dstFs, err := syncterrclone.NewRcloneFS(ctx, destination.Remote, destPath)
			if err != nil {
				return nil, newSyncError(syncCodeDestinationError, "destination %q: %v", destPath, err)
			}

			// One non-recursive listing fails fast (with a clear code) when
			// the source is missing, without walking the whole tree.
			if _, err := srcFs.List(ctx, ""); err != nil {
				return nil, newSyncError(syncCodeSourceListError, "list source %q: %v", source.Path, err)
			}

			if req.Mode == syncModeMirror && req.MaxDelete > 0 {
				// All-or-nothing guard: refuse before deleting anything,
				// unlike rclone's --max-delete, which stops part way.
				sourceFiles, _, err := listSyncFiles(ctx, srcFs, false)
				if err != nil {
					return nil, newSyncError(syncCodeSourceListError, "list source %q: %v", source.Path, err)
				}
				destinationFiles, _, err := listSyncFiles(ctx, dstFs, true)
				if err != nil {
					return nil, newSyncError(syncCodeDestinationListError, "list destination %q: %v", destPath, err)
				}
				plannedDeletes += int64(countDestinationOnly(sourceFiles, destinationFiles))
				if err := checkMaxDeleteGuard(plannedDeletes, req.MaxDelete); err != nil {
					return nil, err
				}
			}

			plans = append(plans, syncPairPlan{
				source:     source,
				destPath:   destPath,
				destRemote: destination.Remote,
				srcFs:      srcFs,
				dstFs:      dstFs,
			})
		}
	}
	reporter.reportCurrentPath("")
	return plans, nil
}

func (r *rcloneSyncRunner) executePlans(ctx context.Context, req *syncStartRequest, plans []syncPairPlan, reporter syncReporter) error {
	for _, plan := range plans {
		if err := ctx.Err(); err != nil {
			return err
		}
		phase := "copying"
		if req.Mode == syncModeMirror {
			phase = "mirroring"
		}
		reporter.reportPhase(phase)

		planCtx := ctx
		if req.Mode != syncModeTwoWay && strings.TrimSpace(req.TrashPath) != "" {
			trashDir, trashErr := syncTrashDir(plan.destPath, req.TrashPath, plan.destRemote)
			if trashErr != nil {
				return newSyncError(syncCodeInvalidInput, "invalid trash path: %v", trashErr)
			}
			var ci *fs.ConfigInfo
			planCtx, ci = fs.AddConfig(ctx)
			ci.BackupDir = trashDir
			ci.Suffix = time.Now().Format(".20060102-150405")
		}

		var err error
		switch req.Mode {
		case syncModeMirror:
			err = rclonesync.Sync(planCtx, plan.dstFs, plan.srcFs, false)
		case syncModeMove:
			err = rclonesync.MoveDir(planCtx, plan.dstFs, plan.srcFs, false, false)
		case syncModeTwoWay:
			err = r.runBisyncPlan(planCtx, req, plan, reporter)
		default:
			err = rclonesync.CopyDir(planCtx, plan.dstFs, plan.srcFs, false)
		}
		if err != nil {
			if ctx.Err() != nil {
				return ctx.Err()
			}
			return newSyncError(syncCodeSyncError, "%s failed for %q -> %q: %v",
				req.Mode, plan.source.Path, plan.destPath, err)
		}
		if strings.TrimSpace(req.TrashPath) != "" && req.TrashRetentionDays > 0 {
			if req.Mode == syncModeTwoWay {
				for _, endpoint := range []struct {
					path   string
					remote string
				}{
					{plan.source.Path, plan.source.Remote},
					{plan.destPath, plan.destRemote},
				} {
					if trashDir, trashErr := syncTrashDir(endpoint.path, req.TrashPath, endpoint.remote); trashErr == nil {
						cleanTrashOlderThan(ctx, trashDir, req.TrashRetentionDays)
					}
				}
			} else if trashDir, trashErr := syncTrashDir(plan.destPath, req.TrashPath, plan.destRemote); trashErr == nil {
				cleanTrashOlderThan(ctx, trashDir, req.TrashRetentionDays)
			}
		}
	}
	reporter.reportPhase("finalizing")
	return nil
}

func (r *rcloneSyncRunner) runBisyncPlan(ctx context.Context, req *syncStartRequest, plan syncPairPlan, reporter syncReporter) error {
	resyncMode := bisync.PreferNone
	if req.Resync {
		resyncMode = parseBisyncPrefer(req.ResyncMode, bisync.PreferNone)
		if resyncMode == bisync.PreferNone {
			resyncMode = bisync.PreferNewer
		}
	}
	opts := &bisync.Options{
		Resync:             req.Resync,
		ResyncMode:         resyncMode,
		CheckAccess:        req.CheckAccess,
		CreateEmptySrcDirs: true,
		MaxDelete:          int(req.MaxDelete),
		Workdir:            req.Workdir,
		DryRun:             req.DryRun,
		Resilient:          req.Resilient,
		Recover:            req.Recover,
		ConflictResolve:    parseBisyncPrefer(req.ConflictResolve, bisync.PreferNone),
		ConflictLoser:      parseBisyncConflictLoser(req.ConflictLoser),
	}
	if opts.ConflictSuffixFlag == "" {
		opts.ConflictSuffixFlag = req.ConflictSuffix
	}
	if opts.ConflictSuffixFlag == "" {
		opts.ConflictSuffixFlag = ".syncter-conflict"
	}
	if req.MaxLockSeconds > 0 {
		opts.MaxLock = fs.Duration(time.Duration(req.MaxLockSeconds) * time.Second)
	}

	if strings.TrimSpace(req.TrashPath) != "" {
		if dir, err := syncTrashDir(plan.source.Path, req.TrashPath, plan.source.Remote); err == nil {
			opts.BackupDir1 = dir
		} else {
			return newSyncError(syncCodeInvalidInput, "invalid source trash path: %v", err)
		}
		if dir, err := syncTrashDir(plan.destPath, req.TrashPath, plan.destRemote); err == nil {
			opts.BackupDir2 = dir
		} else {
			return newSyncError(syncCodeInvalidInput, "invalid destination trash path: %v", err)
		}
	}

	if len(req.Filters) > 0 {
		filterFile, err := os.CreateTemp("", "syncter-bisync-filters-*.txt")
		if err != nil {
			return newSyncError(syncCodeInvalidInput, "create filters file: %v", err)
		}
		filterPath := filterFile.Name()
		defer os.Remove(filterPath)
		for _, rule := range req.Filters {
			if _, err := filterFile.WriteString(strings.TrimSpace(rule) + "\n"); err != nil {
				filterFile.Close()
				return newSyncError(syncCodeInvalidInput, "write filters file: %v", err)
			}
		}
		if err := filterFile.Close(); err != nil {
			return newSyncError(syncCodeInvalidInput, "close filters file: %v", err)
		}
		opts.FiltersFile = filterPath
	}

	reporter.reportPhase("bisyncing")
	if err := bisync.Bisync(ctx, plan.srcFs, plan.dstFs, opts); err != nil {
		if ctx.Err() != nil {
			return ctx.Err()
		}
		if errors.Is(err, bisync.ErrBisyncAborted) {
			return newSyncError("BISYNC_ABORTED", "bisync aborted: %v", err)
		}
		if strings.Contains(strings.ToLower(err.Error()), "resync") {
			return newSyncError("NEEDS_RESYNC", "bisync needs a resync: %v", err)
		}
		return newSyncError(syncCodeSyncError, "bisync failed: %v", err)
	}

	suffix := req.ConflictSuffix
	if strings.TrimSpace(suffix) == "" {
		suffix = ".syncter-conflict"
	}
	conflicts := scanSyncConflicts(ctx, plan.srcFs, "path1", suffix)
	conflicts = append(conflicts, scanSyncConflicts(ctx, plan.dstFs, "path2", suffix)...)
	if reporter, ok := reporter.(syncConflictReporter); ok {
		reporter.reportConflicts(conflicts)
	}
	return nil
}

func scanSyncConflicts(ctx context.Context, f fs.Fs, side, suffix string) []syncConflictInfo {
	var conflicts []syncConflictInfo
	_ = operations.ListFn(ctx, f, func(object fs.Object) {
		name := object.Remote()
		if strings.Contains(filepath.Base(name), suffix) {
			conflicts = append(conflicts, syncConflictInfo{Path: name, Side: side})
		}
	})
	return conflicts
}

func parseBisyncPrefer(raw string, fallback bisync.Prefer) bisync.Prefer {
	switch strings.ToLower(strings.TrimSpace(raw)) {
	case "none":
		return bisync.PreferNone
	case "path1":
		return bisync.PreferPath1
	case "path2":
		return bisync.PreferPath2
	case "newer":
		return bisync.PreferNewer
	case "older":
		return bisync.PreferOlder
	case "larger":
		return bisync.PreferLarger
	case "smaller":
		return bisync.PreferSmaller
	default:
		return fallback
	}
}

func parseBisyncConflictLoser(raw string) bisync.ConflictLoserAction {
	switch strings.ToLower(strings.TrimSpace(raw)) {
	case "pathname":
		return bisync.ConflictLoserPathname
	case "delete":
		return bisync.ConflictLoserDelete
	default:
		return bisync.ConflictLoserNumber
	}
}

// syncTrashDir returns a non-overlapping backup directory for one destination.
// The trash root is a sibling of the sync root so rclone never treats the
// backup hierarchy as part of the synced tree.
// cleanTrashOlderThan removes stale backup entries after a run. Cleanup is
// best-effort: a trash failure must not turn a successful sync into a failure.
func cleanTrashOlderThan(ctx context.Context, trashDir string, days int) {
	if days <= 0 || strings.TrimSpace(trashDir) == "" {
		return
	}
	remote, remotePath := splitRemotePath(trashDir)
	f, err := syncterrclone.NewRcloneFS(ctx, remote, remotePath)
	if err != nil {
		return
	}
	cutoff := time.Now().Add(-time.Duration(days) * 24 * time.Hour)
	_ = operations.ListFn(ctx, f, func(object fs.Object) {
		entryTime := object.ModTime(ctx)
		if parsed, ok := trashEntryTime(object.Remote()); ok {
			entryTime = parsed
		}
		if !entryTime.Before(cutoff) {
			return
		}
		_ = object.Remove(ctx)
	})
}

// trashEntryTime reads rclone's ".20060102-150405" backup suffix. Using the
// file's source mtime would delete an old file that was trashed today, or keep
// a recently modified file far past retention.
func trashEntryTime(remote string) (time.Time, bool) {
	extension := path.Ext(remote)
	if len(extension) != 16 || extension[0] != '.' {
		return time.Time{}, false
	}
	parsed, err := time.ParseInLocation("20060102-150405", extension[1:], time.Local)
	if err != nil {
		return time.Time{}, false
	}
	return parsed, true
}

func splitRemotePath(full string) (string, string) {
	full = strings.TrimSpace(full)
	if strings.HasPrefix(full, ":") {
		parts := strings.SplitN(strings.TrimPrefix(full, ":"), ":", 2)
		if len(parts) == 2 {
			return parts[0], parts[1]
		}
	}
	if index := strings.Index(full, ":"); index > 0 {
		return full[:index], full[index+1:]
	}
	return "local", full
}

func syncTrashDir(destPath, trashPath, destRemote string) (string, error) {
	trashPath = strings.TrimSpace(trashPath)
	if trashPath == "" {
		return "", nil
	}
	if strings.Contains(trashPath, "..") {
		return "", fmt.Errorf("trash path must not contain '..'")
	}
	local := strings.TrimSpace(destRemote) == "" || strings.EqualFold(destRemote, "local")
	cleanDest := strings.TrimSpace(destPath)
	if local {
		cleanDest = filepath.Clean(cleanDest)
		trashRoot := filepath.Clean(filepath.Join(filepath.Dir(cleanDest), trashPath))
		base := filepath.Base(cleanDest)
		if base == "." || base == string(filepath.Separator) || base == "" {
			base = "root"
		}
		// rclone resolves --backup-dir as a remote path. Use the explicit
		// local remote so SameConfig sees the same backend as the destination.
		return ":local:" + filepath.Join(trashRoot, base), nil
	}
	cleanDest = path.Clean(cleanDest)
	trashRoot := path.Clean(path.Join(path.Dir(cleanDest), trashPath))
	base := path.Base(cleanDest)
	if base == "." || base == "/" || base == "" {
		base = "root"
	}
	return strings.TrimSpace(destRemote) + ":" + path.Join(trashRoot, base), nil
}

// listSyncFiles respects the run's filter and stats contexts. A missing
// destination root is treated as empty so the first mirror run can create it.
func listSyncFiles(ctx context.Context, f fs.Fs, allowMissing bool) (map[string]int64, uint64, error) {
	files := make(map[string]int64)
	var totalBytes uint64
	var mu stdsync.Mutex

	err := operations.ListFn(ctx, f, func(object fs.Object) {
		size := object.Size()
		if size < 0 {
			size = 0
		}
		mu.Lock()
		files[object.Remote()] = size
		totalBytes += uint64(size)
		mu.Unlock()
	})
	if err != nil && !(allowMissing && errors.Is(err, fs.ErrorDirNotFound)) {
		return nil, 0, err
	}
	return files, totalBytes, nil
}

func (r *rcloneSyncRunner) monitorAccounting(ctx context.Context, reporter syncReporter, stop <-chan struct{}) {
	defer func() {
		// Stats are advisory; a panic here must not take down the FFI process.
		_ = recover()
	}()

	ticker := time.NewTicker(syncStatsPollPeriod)
	defer ticker.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-stop:
			return
		case <-ticker.C:
			stats := accounting.Stats(ctx)
			params, err := stats.RemoteStats(false)
			if err != nil {
				continue
			}
			// totalTransfers/totalBytes cover the files rclone has decided
			// to transfer so far; they grow while checkers walk the trees.
			if total := nonNegative(params["totalTransfers"]); total > 0 {
				reporter.reportTotals(total, nonNegative(params["totalBytes"]))
			}
			reporter.reportProgress(nonNegative(params["transfers"]), nonNegative(params["bytes"]))

			transfersRaw, ok := params["transferring"].([]rc.Params)
			if !ok || len(transfersRaw) == 0 {
				reporter.reportCurrentPath("")
				continue
			}
			if name, ok := transfersRaw[0]["name"].(string); ok {
				reporter.reportCurrentPath(name)
			}
		}
	}
}

func nonNegative(value any) uint64 {
	switch v := value.(type) {
	case int64:
		if v > 0 {
			return uint64(v)
		}
	case int:
		if v > 0 {
			return uint64(v)
		}
	}
	return 0
}

func syncFFIGuard(fn func() *C.char) (result *C.char) {
	defer func() {
		if recovered := recover(); recovered != nil {
			result = encodeResponse(false, nil, fmt.Sprintf("internal sync error: %v", recovered), syncCodeInternalError)
		}
	}()
	return fn()
}

//export SyncStart
func SyncStart(inputJSON *C.char) *C.char {
	return syncFFIGuard(func() *C.char {
		if inputJSON == nil {
			return encodeResponse(false, nil, "request JSON is required", syncCodeInvalidInput)
		}
		runID, err := defaultSyncManager.Start(C.GoString(inputJSON))
		if err != nil {
			return encodeResponse(false, nil, err.Error(), syncErrorCode(err))
		}
		return encodeResponse(true, map[string]string{"runId": runID}, "", "")
	})
}

//export SyncPoll
func SyncPoll(runID *C.char) *C.char {
	return syncFFIGuard(func() *C.char {
		if runID == nil {
			return encodeResponse(false, nil, "runId is required", syncCodeInvalidRunID)
		}
		data, err := defaultSyncManager.Poll(C.GoString(runID))
		if err != nil {
			return encodeResponse(false, nil, err.Error(), syncErrorCode(err))
		}
		return encodeResponse(true, data, "", "")
	})
}

//export SyncCancel
func SyncCancel(runID *C.char) *C.char {
	return syncFFIGuard(func() *C.char {
		if runID == nil {
			return encodeResponse(false, nil, "runId is required", syncCodeInvalidRunID)
		}
		data, err := defaultSyncManager.Cancel(C.GoString(runID))
		if err != nil {
			return encodeResponse(false, nil, err.Error(), syncErrorCode(err))
		}
		return encodeResponse(true, map[string]string{
			"runId":  data.RunID,
			"status": data.Status,
		}, "", "")
	})
}
