//go:build !js

package engine

// Async working-folder sync manager.
//
// Copy, mirror and move run through rclone's CopyDir/Sync/MoveDir and two-way
// through its bisync, with a per-run context and per-run fs.ConfigInfo. Dry-run
// uses rclone's native ConfigInfo.DryRun, filters are applied with rclone's
// filter context, and mirror's maxDelete is enforced both by a preflight
// destination-only count and by ConfigInfo.MaxDelete before each delete.
// Progress comes from rclone accounting stats plus the preflight source counts;
// the preflight means progress can be reported before rclone's transfer queue
// is populated.

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path"
	"path/filepath"
	"runtime"
	"sort"
	"strings"
	stdsync "sync"
	"sync/atomic"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/crash"
	"github.com/SyncterOrg/Syncter/go/internal/ignore"
	syncterrclone "github.com/SyncterOrg/Syncter/go/internal/rclone"
	"github.com/SyncterOrg/Syncter/go/internal/resticops"
	"github.com/rclone/rclone/cmd/bisync"
	"github.com/rclone/rclone/fs"
	"github.com/rclone/rclone/fs/accounting"
	"github.com/rclone/rclone/fs/filter"
	"github.com/rclone/rclone/fs/hash"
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
	syncCodeSourceUnreadable     = "SOURCE_UNREADABLE"
	syncCodeDestPermissionDenied = "DEST_PERMISSION_DENIED"
	syncCodeSourceEmpty          = "SOURCE_EMPTY"
	syncCodeReviewMismatch       = "REVIEW_MISMATCH"
	syncCodeReviewNotFound       = "REVIEW_NOT_FOUND"
	syncCodeSyncError            = "SYNC_ERROR"
	syncCodeInternalError        = "INTERNAL_ERROR"
)

const (
	defaultSyncRetention = 5 * time.Minute
	defaultSyncMaxRuns   = 128
)

// syncStatsPollPeriod is how often the progress monitor reads rclone's
// accounting. It is a variable so a test can shorten it and still observe
// the transfers of a run that finishes quickly.
var syncStatsPollPeriod = 250 * time.Millisecond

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
	if hostKeyChanged(err.Error()) {
		return "HOST_KEY_CHANGED: " + hostKeyChangedMessage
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
	// MaxDelete is a file count for mirror: zero means unlimited, a positive
	// value is checked against the cumulative destination-only preflight count
	// and is also installed in rclone's ConfigInfo.MaxDelete as a per-delete
	// guard. For two-way it is the percentage of a side's files whose deletion
	// needs a review.
	MaxDelete int64 `json:"maxDelete"`
	// ConflictSuffix marks the copies a two-way run keeps of a file that
	// changed on both sides.
	ConflictSuffix string `json:"conflictSuffix"`
	// TrashPath enables rclone's --backup-dir for overwritten/deleted files.
	// It is a path on the destination remote (or a local directory path).
	TrashPath string `json:"trashPath"`
	// TrashRetentionDays purges trash entries older than this after a run.
	// Zero disables automatic cleanup.
	TrashRetentionDays int `json:"trashRetentionDays"`
	// Two-way (bisync) options.
	Resync          bool            `json:"resync"`
	ResyncMode      string          `json:"resyncMode"`
	ConflictResolve string          `json:"conflictResolve"`
	ConflictLoser   string          `json:"conflictLoser"`
	Workdir         string          `json:"workdir"`
	StateDir        string          `json:"stateDir"`
	Resilient       bool            `json:"resilient"`
	Recover         bool            `json:"recover"`
	MaxLockSeconds  int             `json:"maxLockSeconds"`
	ExcludeRules    json.RawMessage `json:"exclude_rules"`
	// ConfirmReviewID confirms the saved empty-side review:
	// the run skips the re-check tries and passes the empty-side guard once,
	// deleting only files that were on the list and are still there.
	ConfirmReviewID string `json:"confirmReviewId"`
	// AllowEmptySide runs once past the empty-side guard and the two-way
	// bulk-change stop, whatever it deletes, without tries (CLI
	// --allow-empty-side).
	AllowEmptySide bool `json:"allowEmptySide"`
}

type syncPollData struct {
	RunID          string             `json:"runId"`
	Status         string             `json:"status"`
	Phase          string             `json:"phase"`
	FilesDone      uint64             `json:"filesDone"`
	TotalFiles     uint64             `json:"totalFiles"`
	BytesDone      uint64             `json:"bytesDone"`
	TotalBytes     uint64             `json:"totalBytes"`
	CurrentPath    string             `json:"currentPath"`
	Error          string             `json:"error"`
	StartedAt      string             `json:"startedAt"`
	FinishedAt     string             `json:"finishedAt"`
	Conflicts      []syncConflictInfo `json:"conflicts,omitempty"`
	Warnings       []string           `json:"warnings,omitempty"`
	IgnoreProblems []ignore.Problem   `json:"ignore_problems,omitempty"`
	// IgnoreProblemsCount is the exact total when the ignore-problems list
	// was capped, like the backup response (contract section 5).
	IgnoreProblemsCount int `json:"ignore_problems_count,omitempty"`
	// Skipped lists the source files this run could not read; SkippedCount is
	// exact even when the list is capped at syncSkippedCap, in the shape of a
	// backup's skipped list.
	Skipped      []resticops.SourceIssue `json:"skipped,omitempty"`
	SkippedCount int                     `json:"skipped_count,omitempty"`
	// Refused lists the files the storage refused when the run ended;
	// RefusedCount is exact even when the list is capped at syncRefusedCap.
	Refused      []syncRefusedFile `json:"refused,omitempty"`
	RefusedCount int               `json:"refused_count,omitempty"`
	// Waiting reports the empty-side re-check wait while the
	// run waits; Review is the preview of a SOURCE_EMPTY stop,
	// with its file list capped at syncReviewFilesCap.
	Waiting *syncWaitingInfo `json:"waiting,omitempty"`
	Review  *syncReview      `json:"review,omitempty"`
}

// syncConflictInfo is one file with conflict copies: Path is the newest copy,
// Side is where it lies and Original is the file's own name.
type syncConflictInfo struct {
	Path     string `json:"path"`
	Side     string `json:"side"`
	Original string `json:"original"`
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

type syncWarningReporter interface {
	reportWarnings(warnings []string)
}

type syncIgnoreProblemReporter interface {
	// total is the exact number of distinct problems; the problems slice is
	// capped at syncIgnoreProblemsCap.
	reportIgnoreProblems(problems []ignore.Problem, total int)
}

// syncSkippedReporter receives the skipped source files of a run: the capped
// list and the exact count.
type syncSkippedReporter interface {
	reportSkipped(skipped []resticops.SourceIssue, count int)
}

// syncWaitingReporter receives the empty-side re-check wait of a run; a nil
// value ends it.
type syncWaitingReporter interface {
	reportWaiting(waiting *syncWaitingInfo)
}

// syncReviewReporter receives the review of a SOURCE_EMPTY stop.
type syncReviewReporter interface {
	reportReview(review *syncReview)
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

	currentPath    string
	errMsg         string
	conflicts      []syncConflictInfo
	warnings       []string
	ignoreProblems []ignore.Problem
	// ignoreProblemsCount is set only when the ignore-problems list was
	// capped, so the poll carries the exact total like a backup response.
	ignoreProblemsCount int
	skipped             []resticops.SourceIssue
	skippedCount        int
	refused             []syncRefusedFile
	refusedCount        int
	// waiting is set while the run waits before an empty-side re-check and
	// cleared when the wait ends; review is the capped preview
	// of a SOURCE_EMPTY stop.
	waiting *syncWaitingInfo
	review  *syncReview

	startedAt  time.Time
	finishedAt time.Time

	stateDir string // one per pair
	stopping bool   // cancelled, but still running
	ctx      context.Context
	cancel   context.CancelFunc
}

func newSyncRun(req *syncStartRequest, ctx context.Context, cancel context.CancelFunc) *syncRun {
	return &syncRun{
		id:        req.RunID,
		status:    syncStatusRunning,
		phase:     "queued",
		startedAt: time.Now(),
		stateDir:  strings.TrimSpace(req.StateDir),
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
	if r.status == syncStatusRunning && !r.stopping {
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

func (r *syncRun) reportWarnings(warnings []string) {
	r.mu.Lock()
	defer r.mu.Unlock()
	r.warnings = append([]string(nil), warnings...)
}

func (r *syncRun) reportIgnoreProblems(problems []ignore.Problem, total int) {
	r.mu.Lock()
	defer r.mu.Unlock()
	r.ignoreProblems = append([]ignore.Problem(nil), problems...)
	// Like the backup response, the count travels only when the list was
	// capped; an uncapped list already shows its own length.
	r.ignoreProblemsCount = 0
	if total > len(problems) {
		r.ignoreProblemsCount = total
	}
}

func (r *syncRun) reportSkipped(skipped []resticops.SourceIssue, count int) {
	r.mu.Lock()
	defer r.mu.Unlock()
	r.skipped = append([]resticops.SourceIssue(nil), skipped...)
	r.skippedCount = count
}

func (r *syncRun) reportRefused(files []syncRefusedFile) {
	r.mu.Lock()
	defer r.mu.Unlock()
	r.refusedCount = len(files)
	if len(files) > syncRefusedCap {
		files = files[:syncRefusedCap]
	}
	r.refused = append([]syncRefusedFile(nil), files...)
}

func (r *syncRun) reportWaiting(waiting *syncWaitingInfo) {
	r.mu.Lock()
	defer r.mu.Unlock()
	if waiting == nil {
		r.waiting = nil
		return
	}
	copied := *waiting
	r.waiting = &copied
}

func (r *syncRun) reportReview(review *syncReview) {
	r.mu.Lock()
	defer r.mu.Unlock()
	r.review = review
}

// finish records the terminal state. It is a no-op once a run is finished.
func (r *syncRun) finish(err error, cancelled bool) {
	r.mu.Lock()
	defer r.mu.Unlock()
	if r.status != syncStatusRunning {
		return
	}
	r.finishedAt = time.Now()
	r.currentPath = ""
	r.waiting = nil
	switch {
	case cancelled || r.stopping || errors.Is(err, context.Canceled):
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

// cancelRun asks the run to stop. The run counts as running until its last copy
// has ended, so nobody starts the pair again beside it.
func (r *syncRun) cancelRun() {
	r.mu.Lock()
	defer r.mu.Unlock()
	if r.status != syncStatusRunning || r.stopping {
		return
	}
	r.stopping = true
	r.phase = "cancelling"
	r.currentPath = ""
	r.waiting = nil
	r.cancel()
}

func (r *syncRun) snapshot() syncPollData {
	r.mu.Lock()
	defer r.mu.Unlock()
	return syncPollData{
		RunID:               r.id,
		Status:              r.status,
		Phase:               r.phase,
		FilesDone:           r.filesDone,
		TotalFiles:          r.totalFiles,
		BytesDone:           r.bytesDone,
		TotalBytes:          r.totalBytes,
		CurrentPath:         r.currentPath,
		Error:               r.errMsg,
		StartedAt:           formatSyncTime(r.startedAt),
		FinishedAt:          formatSyncTime(r.finishedAt),
		Conflicts:           append([]syncConflictInfo(nil), r.conflicts...),
		Warnings:            append([]string(nil), r.warnings...),
		IgnoreProblems:      append([]ignore.Problem(nil), r.ignoreProblems...),
		IgnoreProblemsCount: r.ignoreProblemsCount,
		Skipped:             append([]resticops.SourceIssue(nil), r.skipped...),
		SkippedCount:        r.skippedCount,
		Refused:             append([]syncRefusedFile(nil), r.refused...),
		RefusedCount:        r.refusedCount,
		Waiting:             r.waiting,
		Review:              r.review,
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
	for _, other := range m.runs {
		if _, ended := other.finishedAtTime(); !ended && run.stateDir != "" && other.stateDir == run.stateDir {
			m.mu.Unlock()
			cancel()
			return "", newSyncError(syncCodeRunExists, "another sync of these folders is still running")
		}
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
			crash.Log("folder sync", recovered)
			run.finish(newSyncError(syncCodeInternalError, crash.Message), false)
		}
		deleteSyncStatsGroup(group)
	}()

	if m.runner == nil {
		run.finish(newSyncError(syncCodeInternalError, "sync runner is not configured"), false)
		return
	}
	stop := keepLoginsFresh()
	defer stop()
	err := m.runner.Run(run.ctx, req, run)
	persistLoginTokens()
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

// syncRunStatsSeq numbers the accounting groups runs get when the caller did
// not assign one, so no run can land in another run's group.
var syncRunStatsSeq atomic.Int64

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
	if req.Mode == syncModeMove && len(req.Destinations) > 1 {
		return newSyncError(syncCodeInvalidInput, "move takes one destination: the first would take every file and leave none for the others")
	}
	if req.Mode == syncModeMirror {
		targets := map[string]bool{}
		for _, source := range req.Sources {
			target := combineSyncDestinationPath("", source.Path, req.IncludeSourceFolder)
			if targets[target] {
				return newSyncError(syncCodeInvalidInput, "two source folders cannot mirror into the same destination folder: each would delete the files of the other")
			}
			targets[target] = true
		}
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
	cleanedDest := path.Clean(filepath.ToSlash(destinationPath))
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
	cleaned := path.Clean(filepath.ToSlash(p))
	if cleaned == "." {
		return ""
	}
	return cleaned
}

func syncEndpointsSame(a, b syncEndpoint) bool {
	if normalizeSyncRemote(a.Remote) != normalizeSyncRemote(b.Remote) {
		return false
	}
	if normalizeSyncPath(a.Path) == normalizeSyncPath(b.Path) {
		return true
	}
	return normalizeSyncRemote(a.Remote) == "local" &&
		localFolderInside(a.Path, b.Path) && localFolderInside(b.Path, a.Path)
}

// syncEndpointsNested reports whether one root is inside the other. Paths on
// different rclone remotes are different namespaces and cannot be nested.
func syncEndpointsNested(a, b syncEndpoint) bool {
	if normalizeSyncRemote(a.Remote) != normalizeSyncRemote(b.Remote) {
		return false
	}
	if syncPathNested(a.Path, b.Path) || syncPathNested(b.Path, a.Path) {
		return true
	}
	return normalizeSyncRemote(a.Remote) == "local" &&
		(localFolderInside(a.Path, b.Path) || localFolderInside(b.Path, a.Path))
}

// localFolderInside reports whether child is the folder parent or below it on this
// device, also when links or a second mount make the paths look unrelated. A child that
// does not exist yet counts by the folder it will be made in.
func localFolderInside(parent, child string) bool {
	parentInfo, err := os.Stat(parent)
	if err != nil {
		return false
	}
	dir := filepath.Clean(child)
	for {
		if resolved, err := filepath.EvalSymlinks(dir); err == nil {
			dir = resolved
			break
		}
		up := filepath.Dir(dir)
		if up == dir {
			return false
		}
		dir = up
	}
	for {
		if info, err := os.Stat(dir); err == nil && os.SameFile(info, parentInfo) {
			return true
		}
		up := filepath.Dir(dir)
		if up == dir {
			return false
		}
		dir = up
	}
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

// anyFileOnBothSides reports whether a file has the same name and size on both sides. When
// the sides are one folder, every file has.
func anyFileOnBothSides(sourceFiles, destinationFiles map[string]int64) bool {
	for remote, size := range sourceFiles {
		if other, found := destinationFiles[remote]; found && other == size {
			return true
		}
	}
	return false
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
	// Both sides without the paths in excluded.
	srcFs *syncPlanFs
	dstFs *syncPlanFs
	// Files listed during preflight, when the mode can delete.
	sourceFiles map[string]int64
	destFiles   map[string]int64
	// srcAbs is the local source root ("" for a remote source) and srcRels
	// the source files the rules let through, both from preflight. The
	// re-probe after a failed attempt uses srcRels to see what vanished and
	// matchers/baseFilter to walk the source again, so a file created during
	// the run is probed as well.
	srcAbs  string
	srcRels []string
	// matchers is the union of both sides' ignore rules and baseFilter the
	// pair's rclone filter rules, exactly as preflight applied them.
	matchers   *syncMatchers
	baseFilter *filter.Filter
	// excluded carries this pair's hidden paths: the ignore rules plus the
	// files skipped because they could not be read. srcFs and dstFs leave them
	// out, so a newly skipped file only has to be added here.
	excluded *excludedSet
	// skipped counts the source files of this pair that could not be read;
	// skipReason is the first of them. They turn an empty source from a
	// "nothing to sync" stop into a "source cannot be read" stop.
	skipped    int
	skipReason string
	// firstRun is the winning side of a two-way run that only copies and
	// writes new listings; "" compares with the listings of the last run.
	firstRun string
	// listingSnap is the state of the bisync listings just before the current
	// attempt, so the restore after a failed attempt can prove that rclone's
	// "-err" file is the baseline the attempt started from.
	listingSnap bisyncListingSnapshot
}

var (
	syncGuardMu     stdsync.Mutex
	syncGuardMemory = map[string]int64{}
)

func syncSideKey(remote, path string) string {
	return normalizeSyncRemote(remote) + ":" + normalizeSyncPath(path)
}

func syncGuardFile(stateDir string) string {
	return filepath.Join(stateDir, "delete-guard.json")
}

func loadSyncGuard(req *syncStartRequest) map[string]int64 {
	out := map[string]int64{}
	if dir := strings.TrimSpace(req.StateDir); dir != "" {
		if raw, err := os.ReadFile(syncGuardFile(dir)); err == nil {
			_ = json.Unmarshal(raw, &out)
		}
		return out
	}
	syncGuardMu.Lock()
	defer syncGuardMu.Unlock()
	for k, v := range syncGuardMemory {
		out[k] = v
	}
	return out
}

func saveSyncGuard(req *syncStartRequest, updates map[string]int64) {
	if len(updates) == 0 {
		return
	}
	if dir := strings.TrimSpace(req.StateDir); dir != "" {
		existing := loadSyncGuard(req)
		for k, v := range updates {
			existing[k] = v
		}
		_ = writeSyncStateFile(syncGuardFile(dir), existing)
		return
	}
	syncGuardMu.Lock()
	defer syncGuardMu.Unlock()
	for k, v := range updates {
		syncGuardMemory[k] = v
	}
}

func localEndpointPath(ep syncEndpoint) (string, bool) {
	if normalizeSyncRemote(ep.Remote) != "local" {
		return "", false
	}
	return filepath.FromSlash(ep.Path), true
}

func classifySourceListError(path string, err error) error {
	if resticops.IsPermissionError(err) || errors.Is(err, os.ErrNotExist) {
		return newSyncError(syncCodeSourceUnreadable, "source folder cannot be read: %s (%s)", path, resticops.ClassifySourceError(err))
	}
	return newSyncError(syncCodeSourceListError, "list source %q: %v", path, err)
}

func classifyDestListError(path string, err error) error {
	if resticops.IsPermissionError(err) {
		return newSyncError(syncCodeDestPermissionDenied, "destination folder cannot be written: %s", path)
	}
	return newSyncError(syncCodeDestinationListError, "list destination %q: %v", path, err)
}

func (r *rcloneSyncRunner) Run(parent context.Context, req *syncStartRequest, reporter syncReporter) error {
	ctx, err := buildSyncRunContext(parent, req)
	if err != nil {
		return err
	}
	if err := guardBackupStorage(parent, req); err != nil {
		return err
	}
	// Every run needs its own accounting group: rclone keeps the delete
	// counter behind --max-delete and the IO-error flag there, and a run
	// without one shares the process-wide group with every other run. The
	// run manager assigns one already; a direct caller gets one here, with
	// a name no other run can reuse.
	if _, grouped := accounting.StatsGroupFromContext(ctx); !grouped {
		ctx = accounting.WithStatsGroup(ctx,
			fmt.Sprintf("%s-%d", syncStatsGroupName(req.RunID), syncRunStatsSeq.Add(1)))
	}
	// Refusals are read from finished transfer records on each monitor tick.
	// rclone's default cap (100) drops a record as each new one finishes, so
	// a fast run of small files could drop a refusal between ticks; this cap
	// keeps a bounded window (a few MB) that no tick can outrun.
	accounting.Stats(ctx).SetMaxCompletedTransfers(syncCompletedTransfersKept)
	skips := newSyncSkipList()
	plans, confirm, err := r.preflightWithEmptySideWait(ctx, req, reporter, skips)
	if err != nil {
		return err
	}
	if !req.DryRun {
		if err := beginSyncSetup(ctx, req, plans); err != nil {
			return newSyncError(syncCodeInternalError, "record the state of the pair: %v", err)
		}
	}
	if syncAfterPreflightTest != nil {
		syncAfterPreflightTest()
	}

	// The monitor reads finished transfers on each tick, so a refusal is kept
	// before rclone prunes its record.
	refusals := newSyncRefusalSweep(plans)
	stopMonitor := make(chan struct{})
	monitorDone := make(chan struct{})
	go func() {
		defer close(monitorDone)
		r.monitorAccounting(ctx, reporter, stopMonitor, refusals)
	}()

	monitorStopped := false
	stopMonitorLoop := func() {
		if !monitorStopped {
			monitorStopped = true
			close(stopMonitor)
		}
		<-monitorDone
	}
	defer stopMonitorLoop()
	var executeErr error
	if confirm != nil && confirm.confirmedDelete && req.Mode == syncModeTwoWay {
		executeErr = r.executeConfirmedTwoWayDeletes(ctx, req, plans, reporter, confirm)
	} else {
		executeErr = r.executePlans(ctx, req, plans, reporter, skips)
	}
	// Read after the monitor stops, so the last finished transfers count too.
	// Done before the error check: a run that ends on a refusal still names the
	// refused files.
	stopMonitorLoop()
	refusals.collect(ctx)
	if refusedReporter, ok := reporter.(syncRefusedReporter); ok && !req.DryRun {
		refusedReporter.reportRefused(refusals.files())
	}
	if executeErr != nil {
		return executeErr
	}
	if !req.DryRun && plans[0].firstRun != "" { // the first run has finished
		if err := saveSyncSetup(req.StateDir, syncSetup{ID: syncSetupID(req)}); err != nil {
			return newSyncError(syncCodeInternalError, "record the state of the pair: %v", err)
		}
	}
	// A confirmed delete leaves files the list did not name untouched; when
	// any remain the run stops again with a new review of them, after the confirmed part has run.
	if confirm != nil && len(confirm.kept) > 0 {
		trip := confirm.trip
		trip.files, trip.mtimes = confirm.kept, confirm.keptMtimes
		return stopEmptySideReview(req, reporter, trip)
	}
	return nil
}

// executeConfirmedTwoWayDeletes runs a confirmed two-way delete without
// bisync. rclone refuses to bisync while one side's listing is empty
// ("empty current Path1 listing"), and an empty side is exactly when the
// guard stopped this run. The listed files are removed from the side that
// has them, into the pair's trash when one is configured. The files the
// list did not name are copied to the empty side, the way any two-way run
// copies a file only one side has, the surviving directories are created
// there too, and both bisync listings are then rewritten from that
// surviving set: the two prior listings must hold the
// same paths with the same attributes, and this way they match both
// directories, so the next run needs no resync and the prior-listing safety
// of skipped files stays as it is.
func (r *rcloneSyncRunner) executeConfirmedTwoWayDeletes(ctx context.Context, req *syncStartRequest, plans []syncPairPlan, reporter syncReporter, confirm *syncConfirmState) error {
	reporter.reportPhase("bisyncing")
	for i := range plans {
		plan := &plans[i]
		if err := ctx.Err(); err != nil {
			return err
		}
		// The files live on the side that still has them: the opposite of
		// the empty side the trip names.
		var side, emptySide fs.Fs
		var sidePath, sideRemote string
		if confirm.trip.side == syncSideSource {
			side, emptySide = plan.dstFs, plan.srcFs
			sidePath, sideRemote = plan.destPath, plan.destRemote
		} else {
			side, emptySide = plan.srcFs, plan.dstFs
			sidePath, sideRemote = plan.source.Path, plan.source.Remote
		}
		// A dry run changes nothing: no copy, no delete, no listing write.
		if req.DryRun {
			continue
		}
		// Without its trash the run stops here: a file is never deleted for
		// good when the pair says it is kept.
		var backup fs.Fs
		trashCtx := ctx
		if strings.TrimSpace(req.TrashPath) != "" {
			trashDir, err := syncTrashDir(sidePath, req.TrashPath, sideRemote)
			if err != nil {
				return newSyncError(syncCodeInvalidInput, "invalid trash path: %v", err)
			}
			remote, remotePath := splitRemotePath(trashDir)
			trash, err := syncterrclone.NewRcloneFS(ctx, remote, remotePath)
			if err != nil {
				return newSyncError(syncCodeDestinationError, "open the trash folder: %v", err)
			}
			backup = trash
			trashCtx = withTrashSuffix(ctx)
		}
		// A kept file is copied to the empty side first, so a copy that
		// fails stops the run before anything is deleted. Copying is what a
		// two-way run does with a file only one side has, and it is what
		// keeps the two listings identical for the next run.
		for rel := range confirm.kept {
			if err := ctx.Err(); err != nil {
				return err
			}
			if err := operations.CopyFile(ctx, emptySide, side, rel, rel); err != nil {
				return newSyncError(syncCodeSyncError, "keep %q: %v", rel, err)
			}
		}
		for rel := range confirm.trip.files {
			if _, kept := confirm.kept[rel]; kept {
				continue
			}
			object, err := side.NewObject(ctx, rel)
			if err != nil {
				if errors.Is(err, fs.ErrorObjectNotFound) {
					continue
				}
				return newSyncError(syncCodeSyncError, "confirmed delete %q: %v", rel, err)
			}
			if backup != nil {
				err = operations.DeleteFileWithBackupDir(trashCtx, object, backup)
			} else {
				err = operations.DeleteFile(ctx, object)
			}
			if err != nil {
				return newSyncError(syncCodeSyncError, "confirmed delete %q: %v", rel, err)
			}
		}
		// The walk runs after the deletions, so the entries are the set that
		// survives: it feeds both the directory creation below and the
		// listings, which must describe that same set.
		//
		// The hash type is the one bisync's own listings carry: rclone only
		// records hashes when checksum comparison is on
		// (cmd/bisync/compare.go setCompareDefaults), and this engine never
		// turns it on, so a listing it writes holds "-".
		hashType := hash.None
		if fs.GetConfig(ctx).CheckSum {
			hashType = plan.srcFs.Hashes().Overlap(plan.dstFs.Hashes()).GetOne()
		}
		entries, err := collectSyncListingEntries(ctx, plan, side, hashType)
		if err != nil {
			return newSyncError(syncCodeSyncError, "list confirmed side: %v", err)
		}
		// The empty side gets the directory skeleton of the surviving set:
		// a directory only one side has is what bisync copies over, and the
		// listings written below claim both sides hold it. The entries are
		// sorted, so a parent is always created before its children.
		for _, entry := range entries {
			if !entry.isDir {
				continue
			}
			if err := emptySide.Mkdir(ctx, entry.rel); err != nil {
				return newSyncError(syncCodeSyncError, "keep directory %q: %v", entry.rel, err)
			}
		}
		// Rebuild both listings from the surviving set, and count what is left
		// on both sides for the next run.
		if err := writeSyncBisyncListings(ctx, plan, req.Workdir, entries, hashType); err != nil {
			return newSyncError(syncCodeSyncError, "update bisync listing: %v", err)
		}
		left := map[string]int64{}
		for rel, size := range confirm.kept {
			left[rel] = size
		}
		plan.sourceFiles, plan.destFiles = left, left
	}
	if !req.DryRun {
		saveSyncPairGuard(req, plans)
	}
	reporter.reportPhase("finalizing")
	return nil
}

// syncBisyncTimeFormat is rclone's listing timestamp layout
// (cmd/bisync/listing.go); the constant is not exported.
const syncBisyncTimeFormat = "2006-01-02T15:04:05.000000000-0700"

// syncListingEntry is one line of a bisync listing.
type syncListingEntry struct {
	rel   string
	size  int64
	time  time.Time
	hash  string
	isDir bool
}

// collectSyncListingEntries lists one side the way bisync's march does,
// with the pair's rules and the files this run hides, so the listing it
// builds is what the next run will see (the confirm's own excludes are per
// run and are not part of it).
func collectSyncListingEntries(ctx context.Context, plan *syncPairPlan, f fs.Fs, hashType hash.Type) ([]syncListingEntry, error) {
	var entries []syncListingEntry
	hidden := func(rel string) bool {
		return plan.excluded != nil && plan.excluded.matches(rel)
	}
	var walk func(dir string) error
	walk = func(dir string) error {
		if err := ctx.Err(); err != nil {
			return err
		}
		list, err := f.List(ctx, dir)
		if err != nil {
			return err
		}
		for _, item := range list {
			rel := strings.TrimLeft(filepath.ToSlash(item.Remote()), "/")
			if rel == "" {
				continue
			}
			if _, isDir := item.(fs.Directory); isDir {
				if hidden(rel) {
					continue
				}
				if err := walk(rel); err != nil {
					return err
				}
				entries = append(entries, syncListingEntry{rel: rel, time: item.ModTime(ctx), isDir: true})
				continue
			}
			object, ok := item.(fs.Object)
			if !ok || hidden(rel) {
				continue
			}
			if plan.baseFilter != nil && !plan.baseFilter.IncludeRemote(rel) {
				continue
			}
			entry := syncListingEntry{rel: rel, time: object.ModTime(ctx)}
			if size := object.Size(); size >= 0 {
				entry.size = size
			}
			if hashType != hash.None {
				if sum, err := object.Hash(ctx, hashType); err == nil {
					entry.hash = sum
				}
			}
			entries = append(entries, entry)
		}
		return nil
	}
	if err := walk(""); err != nil {
		return nil, err
	}
	sort.Slice(entries, func(i, j int) bool {
		return entries[i].rel < entries[j].rel
	})
	return entries, nil
}

// writeSyncBisyncListings replaces both of a pair's bisync listings with
// the given entries, collected from the side that still has them. The two
// prior listings must hold the same paths with the same attributes (bisync
// checks them against each other before it runs), and after a confirmed
// delete both directories hold the same surviving files, so one collection
// written twice is exactly right. For an empty set it removes the listings:
// bisync refuses an empty one, and the old ones name files that are gone.
func writeSyncBisyncListings(ctx context.Context, plan *syncPairPlan, workdir string, entries []syncListingEntry, hashType hash.Type) error {
	base := bisyncListingBase(ctx, plan, workdir)
	if base == "" {
		return nil
	}
	if len(entries) == 0 {
		dropBisyncListings(base)
		return nil
	}
	var buf strings.Builder
	fmt.Fprintf(&buf, "%s %s\n", bisync.ListingHeader,
		time.Now().In(bisync.TZ).Format(syncBisyncTimeFormat))
	for _, entry := range entries {
		flags, size := "-", entry.size
		if entry.isDir {
			flags, size = "d", -1
		}
		hashText := "-"
		if entry.hash != "" {
			hashText = hashType.String() + ":" + entry.hash
		}
		fmt.Fprintf(&buf, "%s %8d %s %s %s %q\n", flags, size, hashText, "-",
			entry.time.In(bisync.TZ).Format(syncBisyncTimeFormat), entry.rel)
	}
	for _, suffix := range []string{".path1.lst", ".path2.lst"} {
		path := base + suffix
		// The name is unique per write: two confirms of one pair can run at
		// once, and a shared temp name would let one rename swallow the
		// other's file.
		tmp := path + ".syncter-tmp-" + newSyncReviewID()
		if err := os.WriteFile(tmp, []byte(buf.String()), 0o600); err != nil {
			return err
		}
		if err := os.Rename(tmp, path); err != nil {
			_ = os.Remove(tmp)
			return err
		}
	}
	return nil
}

// preflightWithEmptySideWait re-plans the pair after an empty-side guard
// stop: it waits syncEmptySideWaitInterval before re-checking, up to
// syncEmptySideTries re-checks, then stops with the
// review. A dry run reports the review at once, and a run carrying
// confirmReviewId has already passed the guard inside preflight.
func (r *rcloneSyncRunner) preflightWithEmptySideWait(ctx context.Context, req *syncStartRequest, reporter syncReporter, skips *syncSkipList) ([]syncPairPlan, *syncConfirmState, error) {
	for recheck := 1; ; recheck++ {
		plans, confirm, err := r.preflight(ctx, req, reporter, skips)
		if err == nil {
			return plans, confirm, nil
		}
		var tripErr *syncEmptySideError
		if !errors.As(err, &tripErr) {
			return nil, nil, err
		}
		if req.DryRun || recheck > syncEmptySideTries {
			return nil, nil, stopEmptySideReview(req, reporter, tripErr.trip)
		}
		if wr, ok := reporter.(syncWaitingReporter); ok {
			wr.reportWaiting(&syncWaitingInfo{
				Side:        tripErr.trip.side,
				Path:        tripErr.trip.path,
				Name:        tripErr.trip.name(),
				Try:         recheck,
				Tries:       syncEmptySideTries,
				NextCheckAt: time.Now().Add(syncEmptySideWaitInterval).UTC().Format(time.RFC3339),
			})
		}
		reporter.reportPhase("waiting_empty_side")
		waitErr := syncEmptySideWait(ctx, syncEmptySideWaitInterval)
		if wr, ok := reporter.(syncWaitingReporter); ok {
			wr.reportWaiting(nil)
		}
		if waitErr != nil {
			return nil, nil, waitErr
		}
	}
}

// stopEmptySideReview saves the review of a trip under the pair's state dir,
// reports it in the poll data and returns the SOURCE_EMPTY stop.
func stopEmptySideReview(req *syncStartRequest, reporter syncReporter, trip syncEmptySideTrip) error {
	review := newSyncReview(trip)
	if !req.DryRun {
		_ = saveSyncReviewFile(req.StateDir, review)
	}
	if rr, ok := reporter.(syncReviewReporter); ok {
		rr.reportReview(review.capped())
	}
	return newSyncEmptySideError(trip)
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
	ci.TerminalColorMode = fs.TerminalColorModeNever // bisync colours its error texts
	ci.Transfers, ci.Checkers = syncTransfers(req)
	ci.DryRun = req.DryRun
	// Copy is additive and must never overwrite an existing destination file
	// Mirror is the only mode allowed to replace/delete.
	ci.IgnoreExisting = req.Mode == syncModeCopy
	ci.DeleteMode = fs.DeleteModeAfter
	ci.MaxDelete = -1
	ci.MaxDeleteSize = fs.SizeSuffix(-1)
	// A confirmed empty-side delete passes the pair's maxDelete for this run
	// only; preflight still enforces it for every other run,
	// and it enforces it here too whenever the confirm does not apply.
	if req.Mode == syncModeMirror && req.MaxDelete > 0 &&
		strings.TrimSpace(req.ConfirmReviewID) == "" {
		ci.MaxDelete = req.MaxDelete
	}

	parsedFilter, err := buildSyncFilter(req)
	if err != nil {
		return nil, err
	}
	return filter.ReplaceConfig(ctx, parsedFilter), nil
}

func (r *rcloneSyncRunner) preflight(ctx context.Context, req *syncStartRequest, reporter syncReporter, skips *syncSkipList) ([]syncPairPlan, *syncConfirmState, error) {
	reporter.reportPhase("scanning")

	// Totals for the progress bar come from rclone's accounting while the
	// sync runs (files and bytes that actually need transferring), so the
	// trees are listed here only for the permission/empty-delete guards.
	var plans []syncPairPlan
	var confirmState *syncConfirmState
	var plannedDeletes int64
	needsTreeCounts := req.Mode == syncModeMirror || req.Mode == syncModeMove || req.Mode == syncModeTwoWay
	guard := loadSyncGuard(req)
	setup, setupID := loadSyncSetup(req.StateDir), syncSetupID(req)
	if setup != nil && setup.ID != setupID {
		guard = map[string]int64{} // counts of other folders
	}
	baseFilter := filter.GetConfig(ctx)
	rules := ignore.ParseRules(req.ExcludeRules)
	warnings := newWarningCollector()

	for _, source := range req.Sources {
		for _, destination := range req.Destinations {
			if err := ctx.Err(); err != nil {
				return nil, nil, err
			}
			destPath := combineSyncDestinationPath(destination.Path, source.Path, req.IncludeSourceFolder)
			reporter.reportCurrentPath(source.Path + " -> " + destPath)

			srcLocalPath, srcIsLocal := localEndpointPath(source)
			if srcIsLocal {
				if issue := resticops.ProbeLocalReadable(srcLocalPath); issue != nil {
					return nil, nil, newSyncError(syncCodeSourceUnreadable,
						"source folder cannot be read: %s (%s)", source.Path, issue.Reason)
				}
			}
			destEndpoint := syncEndpoint{Remote: destination.Remote, Path: destPath}
			destLocalPath, destIsLocal := localEndpointPath(destEndpoint)
			if destIsLocal {
				if err := resticops.ProbeLocalWritable(destLocalPath); err != nil {
					if resticops.IsPermissionError(err) {
						return nil, nil, newSyncError(syncCodeDestPermissionDenied,
							"destination folder cannot be written: %s", destPath)
					}
					return nil, nil, newSyncError(syncCodeDestinationError,
						"destination %q: %v", destPath, err)
				}
			}

			srcFs, err := syncterrclone.NewRcloneFS(ctx, source.Remote, source.Path)
			if err != nil {
				if resticops.IsPermissionError(err) || errors.Is(err, os.ErrNotExist) {
					return nil, nil, newSyncError(syncCodeSourceUnreadable,
						"source folder cannot be read: %s (%s)", source.Path, resticops.ClassifySourceError(err))
				}
				return nil, nil, newSyncError(syncCodeSourceError, "source %q: %v", source.Path, err)
			}
			dstFs, err := syncterrclone.NewRcloneFS(ctx, destination.Remote, destPath)
			if err != nil {
				if resticops.IsPermissionError(err) {
					return nil, nil, newSyncError(syncCodeDestPermissionDenied,
						"destination folder cannot be written: %s", destPath)
				}
				return nil, nil, newSyncError(syncCodeDestinationError, "destination %q: %v", destPath, err)
			}

			srcFs.Fs = syncWrapFs(syncSideSource, srcFs.Fs)
			dstFs.Fs = syncWrapFs(syncSideDestination, dstFs.Fs)

			// One non-recursive listing fails fast (with a clear code) when
			// the source is missing or unreadable.
			if _, err := srcFs.List(ctx, ""); err != nil {
				return nil, nil, classifySourceListError(source.Path, err)
			}

			srcAbs := ""
			var srcTree ignore.Tree
			if srcIsLocal {
				srcAbs = filepath.Clean(srcLocalPath)
				srcTree = newLocalSyncTree(srcAbs, warnings)
			} else {
				srcTree = newRemoteSyncTree(ctx, srcFs, source.Path, warnings)
			}
			destAbs := ""
			var dstTree ignore.Tree
			if req.Mode != syncModeCopy {
				if destIsLocal {
					destAbs = filepath.Clean(destLocalPath)
					dstTree = newLocalSyncTree(destAbs, warnings)
				} else {
					dstTree = newRemoteSyncTree(ctx, dstFs, destPath, warnings)
				}
			}
			// Picked paths relative to either local root apply on both sides by
			// relative path for mirror/move/two-way.
			pickedRel := ignore.PickedRelativePaths(rules, srcAbs)
			if destAbs != "" {
				pickedRel = append(pickedRel, ignore.PickedRelativePaths(rules, destAbs)...)
			}
			srcMatcher := ignore.NewMatcher(rules, srcTree, pickedRel)
			var dstMatcher *ignore.Matcher
			if req.Mode != syncModeCopy {
				dstMatcher = ignore.NewMatcher(rules, dstTree, pickedRel)
			}
			matchers := &syncMatchers{list: []*ignore.Matcher{srcMatcher}, trash: strings.Trim(strings.TrimSpace(req.TrashPath), "/")}
			if dstMatcher != nil {
				matchers.list = append(matchers.list, dstMatcher)
			}

			var srcRes syncPrewalkResult
			if srcIsLocal {
				// Local source files are always collected: the re-probe after
				// a failed attempt works from that list. The probe opens each
				// file that passes the rules, so a file with no permission or
				// open in another app is skipped here instead of failing the
				// run.
				srcRes, err = prewalkLocalSyncTree(ctx, srcAbs, matchers, baseFilter, true, false,
					func(abs, rel string) string {
						if reason := skips.reasonFor(abs); reason != "" {
							return reason
						}
						reason := probeLocalSyncFile(abs)
						if reason != "" {
							skips.add(abs, reason)
						}
						return reason
					})
			} else {
				srcRes, err = prewalkRemoteSyncTree(ctx, srcFs, matchers, baseFilter, needsTreeCounts, false)
			}
			if err != nil {
				return nil, nil, classifySourceListError(source.Path, err)
			}
			var dstRes syncPrewalkResult
			if req.Mode != syncModeCopy {
				if destIsLocal {
					dstRes, err = prewalkLocalSyncTree(ctx, destAbs, matchers, baseFilter, true, true, nil)
				} else {
					dstRes, err = prewalkRemoteSyncTree(ctx, dstFs, matchers, baseFilter, true, true)
				}
				if err != nil {
					return nil, nil, classifyDestListError(destPath, err)
				}
			}
			excluded := newExcludedSet()
			excluded.addAll(srcRes.exclusions)
			excluded.addAll(dstRes.exclusions)
			sourceFiles := excluded.filterFiles(srcRes.files)
			destFiles := excluded.filterFiles(dstRes.files)
			if (req.Mode == syncModeMove || req.Mode == syncModeTwoWay) && syncBackupIn(sourceFiles, nil) {
				return nil, nil, newSyncBackupStorageError(syncSideSource)
			}
			// An encrypted copy may hold a synced backup; a real one does not
			// show there.
			if !isPairCrypt(destination.Remote) && !isPinCopy(destEndpoint) && syncBackupIn(destFiles, sourceFiles) {
				return nil, nil, newSyncBackupStorageError(syncSideDestination)
			}
			// The re-probe after a failed attempt works from this list: only
			// files the rules let through can be skipped, and a file skipped
			// by the rules is not touched at all.
			var srcRels []string
			if srcIsLocal {
				srcRels = make([]string, 0, len(sourceFiles))
				for rel := range sourceFiles {
					srcRels = append(srcRels, rel)
				}
				sort.Strings(srcRels)
			}
			planSkipped := len(srcRes.skipped)
			planSkipReason := ""
			if planSkipped > 0 {
				planSkipReason = srcRes.skipped[0].Reason
			}
			if req.Mode == syncModeCopy {
				sourceFiles = nil
				destFiles = nil
			}

			plan := syncPairPlan{
				source:      source,
				destPath:    destPath,
				destRemote:  destination.Remote,
				srcFs:       newSyncPlanFs(srcFs.Fs, excluded),
				dstFs:       newSyncPlanFs(dstFs.Fs, excluded),
				sourceFiles: sourceFiles,
				destFiles:   destFiles,
				srcAbs:      srcAbs,
				srcRels:     srcRels,
				matchers:    matchers,
				baseFilter:  baseFilter,
				excluded:    excluded,
				skipped:     planSkipped,
				skipReason:  planSkipReason,
			}
			if req.Mode == syncModeTwoWay {
				shortenBisyncNames(plan.srcFs, plan.dstFs)
				plan.firstRun, err = twoWayStart(req, setup, setupID, guard, &plan,
					bisyncListingBase(ctx, &plan, req.Workdir), len(sourceFiles) == 0 && len(destFiles) == 0)
				if err != nil {
					return nil, nil, err
				}
			}

			// confirm is set when confirmReviewId passed this pair's
			// empty-side guard; it carries the files the confirm keeps.
			var confirm *syncConfirmState
			// A first two-way run copies in both directions and deletes
			// nothing, so an empty side needs no review.
			if needsTreeCounts && plan.firstRun == "" && (!req.AllowEmptySide || req.Mode == syncModeTwoWay) {
				prevDst := guard[syncSideKey(destination.Remote, destPath)]
				srcCount, dstCount := ownFileCount(sourceFiles), ownFileCount(destFiles)
				rawDst := dstRes.rawHasFiles
				// A source whose files are all skipped is not an empty
				// folder: nothing can be read, so the run stops before it
				// changes anything, instead of reporting an
				// empty source the user can see is not empty.
				sourceUnreadable := func() error {
					return newSyncError(syncCodeSourceUnreadable,
						"source folder cannot be read: %s (%s)", source.Path, planSkipReason)
				}
				// A trip carries the review: side is the empty side, files
				// are the files on the side that still has them (the ones a
				// run would delete, or copy when only the destination is
				// empty). The message stays the one the app already maps.
				var trip *syncEmptySideTrip
				sourceEmptyTrip := func() *syncEmptySideTrip {
					return &syncEmptySideTrip{
						side:    syncSideSource,
						path:    source.Path,
						kind:    syncReviewKindDelete,
						message: "source folder is empty; nothing was changed",
						files:   destFiles,
						mtimes:  dstRes.mtimes,
					}
				}
				destEmptyTrip := func(kind string) *syncEmptySideTrip {
					return &syncEmptySideTrip{
						side:    syncSideDestination,
						path:    syncDestinationSidePath(destination.Path, destPath),
						kind:    kind,
						message: "destination folder is empty; nothing was changed",
						files:   sourceFiles,
						mtimes:  srcRes.mtimes,
					}
				}
				switch req.Mode {
				case syncModeMirror:
					// Both sides empty (nothing to delete, nothing to copy)
					// is a normal success; the run then rewrites the guard
					// counts to zero.
					if srcCount == 0 && dstCount > 0 {
						if planSkipped > 0 {
							return nil, nil, sourceUnreadable()
						}
						trip = sourceEmptyTrip()
					}
					if trip == nil && dstCount == 0 && srcCount > 0 && prevDst > 0 && !rawDst {
						trip = destEmptyTrip(syncReviewKindCopy)
					}
				case syncModeMove:
					// A move whose source is empty finishes as a normal
					// run with nothing to move; the guard
					// stays for an empty destination only.
					if srcCount == 0 && dstCount > 0 && planSkipped > 0 {
						return nil, nil, sourceUnreadable()
					}
					if trip == nil && dstCount == 0 && srcCount > 0 && prevDst > 0 && !rawDst {
						trip = destEmptyTrip(syncReviewKindCopy)
					}
				case syncModeTwoWay:
					if srcCount == 0 && dstCount > 0 {
						if planSkipped > 0 {
							return nil, nil, sourceUnreadable()
						}
						trip = sourceEmptyTrip()
					}
					// Bisync would propagate the destination's emptiness
					// onto the source's files: they are the ones at risk.
					// With no source files left nothing is at risk, so both
					// sides empty is a normal success.
					if trip == nil && dstCount == 0 && srcCount > 0 {
						trip = destEmptyTrip(syncReviewKindDelete)
					}
				}
				if trip != nil {
					if req.AllowEmptySide {
						confirm = &syncConfirmState{trip: *trip, confirmedDelete: true}
					} else if strings.TrimSpace(req.ConfirmReviewID) != "" {
						// The listed files live on the side that still has
						// them; its rclone precision is the tolerance for the
						// modified-time check.
						precision := dstFs.Precision()
						if trip.side == syncSideDestination {
							precision = srcFs.Precision()
						}
						state, confirmErr := applySyncConfirm(req, *trip, excluded, precision)
						if confirmErr != nil {
							return nil, nil, confirmErr
						}
						confirm = state
					} else {
						return nil, nil, newSyncEmptySideError(*trip)
					}
				}
			}

			if req.Mode == syncModeMirror && req.MaxDelete > 0 &&
				!(confirm != nil && confirm.confirmedDelete) {
				// All-or-nothing guard: refuse before deleting anything,
				// unlike rclone's --max-delete, which stops part way. A
				// confirmed delete of the listed files passes it for this
				// run only.
				plannedDeletes += int64(countDestinationOnly(sourceFiles, destFiles))
				if err := checkMaxDeleteGuard(plannedDeletes, req.MaxDelete); err != nil {
					return nil, nil, err
				}
			}

			if confirm != nil {
				if confirmState == nil {
					confirmState = confirm
				} else {
					if confirmState.kept == nil {
						confirmState.kept = map[string]int64{}
					}
					if confirmState.keptMtimes == nil {
						confirmState.keptMtimes = map[string]int64{}
					}
					for rel, size := range confirm.kept {
						confirmState.kept[rel] = size
						confirmState.keptMtimes[rel] = confirm.keptMtimes[rel]
					}
				}
			}
			plans = append(plans, plan)
		}
	}
	reporter.reportCurrentPath("")
	if wr, ok := reporter.(syncWarningReporter); ok {
		if list := warnings.list(); len(list) > 0 {
			wr.reportWarnings(list)
		}
	}
	if pr, ok := reporter.(syncIgnoreProblemReporter); ok {
		if problems := warnings.problemList(); len(problems) > 0 {
			pr.reportIgnoreProblems(problems, warnings.problemCount())
		}
	}
	if sr, ok := reporter.(syncSkippedReporter); ok {
		if list := skips.list(); len(list) > 0 {
			sr.reportSkipped(list, skips.count())
		}
	}
	return plans, confirmState, nil
}

func (r *rcloneSyncRunner) executePlans(ctx context.Context, req *syncStartRequest, plans []syncPairPlan, reporter syncReporter, skips *syncSkipList) error {
	for i := range plans {
		plan := &plans[i]
		if err := ctx.Err(); err != nil {
			return err
		}
		phase := "copying"
		if req.Mode == syncModeMirror {
			phase = "mirroring"
		}
		reporter.reportPhase(phase)

		if req.Mode == syncModeMove && !req.DryRun && anyFileOnBothSides(plan.sourceFiles, plan.destFiles) {
			same, err := syncterrclone.SameFolder(ctx, plan.srcFs, plan.dstFs)
			if err != nil {
				if ctx.Err() != nil {
					return ctx.Err()
				}
				return syncPlanFailure(err, req, plan)
			}
			if same {
				return newSyncError(syncCodeSourceDestSame,
					"source and destination are the same folder: %q and %q; nothing was moved", plan.source.Path, plan.destPath)
			}
		}

		for attempt := 0; ; attempt++ {
			planCtx := ctx
			if strings.TrimSpace(req.TrashPath) != "" {
				planCtx = withTrashSuffix(ctx)
				if req.Mode != syncModeTwoWay { // bisync takes one folder per side
					trashDir, trashErr := syncTrashDir(plan.destPath, req.TrashPath, plan.destRemote)
					if trashErr != nil {
						return newSyncError(syncCodeInvalidInput, "invalid trash path: %v", trashErr)
					}
					fs.GetConfig(planCtx).BackupDir = trashDir
				}
			}

			err := r.runPlan(ctx, req, plan, planCtx, reporter)
			if err == nil {
				break
			}
			// Put a failed bisync's listings back before anything else: a
			// failed attempt renames them, a cancelled one too, and every
			// later run of the pair would stop until they are back. The
			// restore proves they are the ones this attempt started from and
			// refuses anything else.
			var restoreErr error
			if req.Mode == syncModeTwoWay {
				restoreErr = restoreBisyncListings(context.WithoutCancel(ctx), plan, req.Workdir, plan.listingSnap, err)
			}
			if ctx.Err() != nil {
				return ctx.Err()
			}
			var stop *syncEmptySideError
			if errors.As(err, &stop) || syncErrorCode(err) == syncCodeReviewMismatch || syncErrorCode(err) == syncCodeRunExists {
				return err
			}
			if restoreErr != nil {
				return restoreErr
			}
			if syncAfterAttemptTest != nil {
				syncAfterAttemptTest(attempt)
			}
			// Only a source file that cannot be read is skipped: it is hidden
			// from this run's filter and the plan runs again, so the rest of
			// the sync finishes. A failure with no newly
			// unreadable source file is a real failure (network, quota,
			// destination write) and keeps today's behaviour.
			found := reprobeLocalSyncSource(ctx, plan)
			if len(found) == 0 || attempt >= syncMaxSkipRetries {
				// The run stops here; report what could not be read anyway,
				// so a failure at the bound still names the files instead of
				// only the error of the last attempt.
				for _, file := range found {
					skips.add(file.Abs, file.Reason)
				}
				if sr, ok := reporter.(syncSkippedReporter); ok && skips.count() > 0 {
					sr.reportSkipped(skips.list(), skips.count())
				}
				return syncPlanFailure(err, req, plan)
			}
			for _, file := range found {
				skips.add(file.Abs, file.Reason)
				plan.excluded.addFile(file.Rel)
				plan.skipped++
				if plan.skipReason == "" {
					plan.skipReason = file.Reason
				}
			}
			// rclone decides from the run's error state whether it may delete
			// ("not deleting files as there were IO errors") and whether a
			// bisync may build its listings at all. The state of the failed
			// attempt is cleared before the retry: the files that caused it
			// are skipped now, so this attempt must run as a clean one or its
			// deletions would be blocked forever.
			accounting.Stats(ctx).ResetErrors()
			if sr, ok := reporter.(syncSkippedReporter); ok {
				sr.reportSkipped(skips.list(), skips.count())
			}
		}
		if strings.TrimSpace(req.TrashPath) != "" && req.TrashRetentionDays > 0 && !req.DryRun {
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
	if !req.DryRun {
		saveSyncPairGuard(req, plans)
	}
	reporter.reportPhase("finalizing")
	return nil
}

// ownFileCount counts files for the empty-side guard, without those that Finder
// and Windows write into a folder by themselves. A folder with nothing else is
// empty to the person.
func ownFileCount(files map[string]int64) (count int64) {
	for rel := range files {
		name := strings.ToLower(path.Base(rel))
		if name != ".ds_store" && name != "thumbs.db" && name != "desktop.ini" && !strings.HasPrefix(name, "._") {
			count++
		}
	}
	return count
}

// saveSyncPairGuard records the post-run side counts that the empty-side
// guard compares against on the next run.
func saveSyncPairGuard(req *syncStartRequest, plans []syncPairPlan) {
	updates := map[string]int64{}
	for _, plan := range plans {
		if plan.sourceFiles == nil || plan.destFiles == nil {
			continue
		}
		// Files that could not be read are not counted, and a count of zero
		// would say that both sides have nothing to lose.
		if req.Mode == syncModeTwoWay && plan.skipped > 0 {
			continue
		}
		srcKey := syncSideKey(plan.source.Remote, plan.source.Path)
		dstKey := syncSideKey(plan.destRemote, plan.destPath)
		srcCount, dstCount := ownFileCount(plan.sourceFiles), ownFileCount(plan.destFiles)
		bigger := func(a, b int64) int64 {
			if a > b {
				return a
			}
			return b
		}
		switch req.Mode {
		case syncModeMove:
			// Source files moved to the destination (or were already there).
			dstCount = bigger(dstCount, srcCount)
			srcCount = 0
		case syncModeMirror:
			dstCount = bigger(dstCount, srcCount)
		case syncModeTwoWay:
			srcCount = bigger(srcCount, dstCount)
			dstCount = srcCount
		}
		updates[srcKey] = srcCount
		updates[dstKey] = dstCount
	}
	saveSyncGuard(req, updates)
}

// runPlan runs one mode once for one plan.
func (r *rcloneSyncRunner) runPlan(ctx context.Context, req *syncStartRequest, plan *syncPairPlan, planCtx context.Context, reporter syncReporter) error {
	switch req.Mode {
	case syncModeMirror:
		return rclonesync.Sync(planCtx, plan.dstFs, plan.srcFs, false)
	case syncModeMove:
		return rclonesync.MoveDir(planCtx, plan.dstFs, plan.srcFs, false, false)
	case syncModeTwoWay:
		if len(plan.sourceFiles) == 0 && len(plan.destFiles) == 0 {
			// Both sides are empty: nothing would be compared or
			// transferred, and rclone refuses to bisync against an empty
			// side, so the run is a normal success. The next files are a
			// first run; old listings would name them as deleted.
			if !req.DryRun && plan.skipped == 0 {
				dropBisyncListings(bisyncListingBase(ctx, plan, req.Workdir))
			}
			return nil
		}
		return r.runBisyncPlan(planCtx, req, plan, reporter)
	default:
		return rclonesync.CopyDir(planCtx, plan.dstFs, plan.srcFs, false)
	}
}

// syncPlanFailure maps a failed plan to the typed error the app shows. A
// permission error names the side it came from; anything else keeps the
// generic sync error.
func syncPlanFailure(err error, req *syncStartRequest, plan *syncPairPlan) error {
	if resticops.IsPermissionError(err) || errors.Is(err, os.ErrPermission) {
		text := strings.ToLower(err.Error())
		if strings.Contains(text, strings.ToLower(filepath.ToSlash(plan.destPath))) ||
			strings.Contains(text, "destination") {
			return newSyncError(syncCodeDestPermissionDenied,
				"destination folder cannot be written: %s", plan.destPath)
		}
		if strings.Contains(text, strings.ToLower(filepath.ToSlash(plan.source.Path))) ||
			strings.Contains(text, "source") {
			return newSyncError(syncCodeSourceUnreadable,
				"source folder cannot be read: %s (permission)", plan.source.Path)
		}
		return newSyncError(syncCodeDestPermissionDenied,
			"destination folder cannot be written: %s", plan.destPath)
	}
	return newSyncError(syncCodeSyncError, "%s failed for %q -> %q: %v",
		req.Mode, plan.source.Path, plan.destPath, err)
}

func (r *rcloneSyncRunner) runBisyncPlan(ctx context.Context, req *syncStartRequest, plan *syncPairPlan, reporter syncReporter) error {
	resyncMode := bisync.PreferNone
	if plan.firstRun != "" {
		resyncMode = parseBisyncPrefer(plan.firstRun, bisync.PreferNewer)
	}
	opts := &bisync.Options{
		Resync:             plan.firstRun != "",
		ResyncMode:         resyncMode,
		CreateEmptySrcDirs: true,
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
		opts.ConflictSuffixFlag = defaultConflictSuffix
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

	reporter.reportPhase("bisyncing")
	base := bisyncListingBase(ctx, plan, opts.Workdir)
	if plan.firstRun != "" {
		// The other modes make a new destination folder; bisync only fails.
		if _, err := plan.dstFs.List(ctx, ""); errors.Is(err, fs.ErrorDirNotFound) {
			if req.DryRun { // the first run into a new folder copies everything there
				if err := rclonesync.CopyDir(ctx, plan.dstFs, plan.srcFs, true); err != nil {
					return newSyncError(syncCodeSyncError, "bisync failed: %v", err)
				}
				return nil
			}
			if err := plan.dstFs.Mkdir(ctx, ""); err != nil {
				return newSyncError(syncCodeDestinationError, "make the folder %q: %v", plan.destPath, err)
			}
		}
	}
	if !req.DryRun {
		if err := waitForBisyncLock(ctx, base, time.Duration(opts.MaxLock)); err != nil {
			return err
		}
	}
	// Recorded before rclone runs: after a failure only a listing that still
	// matches it may be put back (restoreBisyncListings).
	plan.listingSnap = snapshotBisyncListings(ctx, plan, opts.Workdir)
	// rclone takes the share of files that may go from here and overwrites the
	// one in opts. Without it the limit is rclone's own 50 percent.
	bisyncCtx, ci := fs.AddConfig(ctx)
	ci.MaxDelete = req.MaxDelete
	err := bisync.Bisync(bisyncCtx, plan.srcFs, plan.dstFs, opts)
	if isBisyncBulkStop(err) && ctx.Err() == nil {
		if err := passBulkChange(ctx, req, reporter, plan, base); err != nil {
			return err
		}
		opts.Force = true
		err = bisync.Bisync(bisyncCtx, plan.srcFs, plan.dstFs, opts)
	}
	if err != nil {
		if ctx.Err() != nil {
			return ctx.Err()
		}
		if errors.Is(err, bisync.ErrBisyncAborted) {
			// rclone only logs why it aborted; the last counted error says it.
			if cause := accounting.Stats(ctx).GetLastError(); cause != nil {
				err = cause
			}
			return newSyncError("BISYNC_ABORTED", "bisync aborted: %v", err)
		}
		return newSyncError(syncCodeSyncError, "bisync failed: %v", err)
	}

	if reporter, ok := reporter.(syncConflictReporter); ok && !req.DryRun {
		conflicts, err := readSyncConflicts(base, req.ConflictSuffix)
		if err != nil {
			return newSyncError(syncCodeSyncError, "read the conflicts: %v", err)
		}
		reporter.reportConflicts(conflicts)
	}
	return nil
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

// withTrashSuffix dates the files a run moves to the trash. Retention reads
// this date, and it keeps two versions of one file apart.
func withTrashSuffix(ctx context.Context) context.Context {
	ctx, ci := fs.AddConfig(ctx)
	ci.Suffix = time.Now().Format(".20060102-150405")
	return ctx
}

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
	// The trash folder only exists once a run has moved something into it.
	// Listing it before that fails, and rclone logs every failed listing as
	// "ERROR : error listing: directory not found", so check first and stay
	// quiet when there is nothing to clean.
	if _, err := f.List(ctx, ""); err != nil {
		return
	}
	cutoff := time.Now().Add(-time.Duration(days) * 24 * time.Hour)
	_ = operations.ListFn(ctx, f, func(object fs.Object) {
		// An entry without a date says nothing about when it was trashed: its
		// own time is the time of the file's last edit. It stays.
		if trashed, ok := trashEntryTime(object.Remote()); ok && trashed.Before(cutoff) {
			_ = object.Remove(ctx)
		}
	})
}

// trashEntryTime reads rclone's ".20060102-150405" backup suffix.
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

// syncTrashDir returns the trash folder of one side. It is a sibling of the
// sync root, so the trash is never part of the synced tree. Where nothing can
// be created beside the root (a mounted disk, a bucket, a share) it lies inside
// the root, and the run's filter leaves it out.
func syncTrashDir(destPath, trashPath, destRemote string) (string, error) {
	trashPath = strings.TrimSpace(trashPath)
	if trashPath == "" {
		return "", nil
	}
	if strings.Contains(trashPath, "..") {
		return "", fmt.Errorf("trash path must not contain '..'")
	}
	local := strings.TrimSpace(destRemote) == "" || strings.EqualFold(destRemote, "local")
	cleanDest := destPath
	if local {
		cleanDest = filepath.Clean(cleanDest)
		trashRoot := filepath.Clean(filepath.Join(filepath.Dir(cleanDest), trashPath))
		if _, err := os.Lstat(trashRoot); err != nil && resticops.IsPermissionError(resticops.ProbeLocalWritable(trashRoot)) {
			trashRoot = filepath.Join(cleanDest, trashPath)
		}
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
	if top := strings.Trim(cleanDest, "/"); top != "" && top != "." && !strings.Contains(top, "/") {
		if t := syncterrclone.RemoteType(destRemote); t == "smb" || syncterrclone.ObjectStore(t) {
			trashRoot = path.Join(top, trashPath)
		}
	}
	base := path.Base(cleanDest)
	if base == "." || base == "/" || base == "" {
		base = "root"
	}
	return strings.TrimSpace(destRemote) + ":" + path.Join(trashRoot, base), nil
}

func (r *rcloneSyncRunner) monitorAccounting(ctx context.Context, reporter syncReporter, stop <-chan struct{}, refusals *syncRefusalSweep) {
	defer crash.Guard("folder sync progress") // the numbers are advisory

	ticker := time.NewTicker(syncStatsPollPeriod)
	defer ticker.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-stop:
			return
		case <-ticker.C:
			refusals.collect(ctx)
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

func syncFFIGuard(fn func() string) (result string) {
	defer func() {
		if recovered := recover(); recovered != nil {
			crash.Log("folder sync", recovered)
			result = encodeResponse(false, nil, crash.Message, syncCodeInternalError)
		}
	}()
	return fn()
}

func SyncStart(inputJSON string) string {
	return syncFFIGuard(func() string {
		if inputJSON == "" {
			return encodeResponse(false, nil, "request JSON is required", syncCodeInvalidInput)
		}
		runID, err := defaultSyncManager.Start(inputJSON)
		if err != nil {
			return encodeResponse(false, nil, err.Error(), syncErrorCode(err))
		}
		return encodeResponse(true, map[string]string{"runId": runID}, "", "")
	})
}

func SyncPoll(runID string) string {
	return syncFFIGuard(func() string {
		if runID == "" {
			return encodeResponse(false, nil, "runId is required", syncCodeInvalidRunID)
		}
		data, err := defaultSyncManager.Poll(runID)
		if err != nil {
			return encodeResponse(false, nil, err.Error(), syncErrorCode(err))
		}
		return encodeResponse(true, data, "", "")
	})
}

func SyncCancel(runID string) string {
	return syncFFIGuard(func() string {
		if runID == "" {
			return encodeResponse(false, nil, "runId is required", syncCodeInvalidRunID)
		}
		data, err := defaultSyncManager.Cancel(runID)
		if err != nil {
			return encodeResponse(false, nil, err.Error(), syncErrorCode(err))
		}
		return encodeResponse(true, map[string]string{
			"runId":  data.RunID,
			"status": data.Status,
		}, "", "")
	})
}
