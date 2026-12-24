package scheduler

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"path/filepath"
	"slices"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/constraints"
	"github.com/SyncterOrg/Syncter/go/internal/crash"
	"github.com/SyncterOrg/Syncter/go/internal/devicekey"
	"github.com/SyncterOrg/Syncter/go/internal/engine"
	"github.com/SyncterOrg/Syncter/go/internal/foldersync"
	"github.com/SyncterOrg/Syncter/go/internal/instance"
	"github.com/SyncterOrg/Syncter/go/internal/maintenance"
	"github.com/SyncterOrg/Syncter/go/internal/session"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	"github.com/SyncterOrg/Syncter/go/internal/vault"
	"github.com/SyncterOrg/Syncter/go/internal/watch"
)

// ErrShutdown is the context cause used by Stop: an interruption, never a
// failure. It is the folder syncs' own cause, so a sync that Stop ends goes on at
// the next start instead of counting as cancelled by the person.
var ErrShutdown = foldersync.ErrShutdown

var errUserCancelled = errors.New("cancelled by the user")

// runOnceSetupHook, when set by tests, widens the RunOnce setup window.
var runOnceSetupHook func()

// leaseAcquiredHook, when set by tests, counts the starts of the drive and the
// transfers.
var leaseAcquiredHook func()

// Error is a scheduler operation failure with a stable machine code.
type Error struct {
	Code    string
	Message string
	Owner   *SlotOwner
}

func (e *Error) Error() string { return e.Message }

func newError(code, format string, args ...any) *Error {
	return &Error{Code: code, Message: fmt.Sprintf(format, args...)}
}

// Options configures one Service. Paths are explicit; Go never guesses the
// app's database or vault location here.
type Options struct {
	DataDir      string
	DatabasePath string
	VaultPath    string
	CacheDir     string
	TempDir      string

	Store *store.Store
	Vault *vault.Vault

	Backup             BackupJobFunc
	Progress           func() engine.BackupProgress
	DisableMaintenance bool
	DisableFolderSync  bool
	EvalInterval       time.Duration
	SyncInterval       time.Duration
	LeaseRetry         time.Duration
	ProgressInterval   time.Duration
	Now                func() time.Time
	Logf               func(format string, args ...any)
	MaintenanceOps     maintenance.Ops
}

// StartRequest is the JSON input of SyncterSchedulerStart.
type StartRequest struct {
	DataDir      string `json:"data_dir"`
	DatabasePath string `json:"database_path"`
	VaultPath    string `json:"vault_path"`
	CacheDir     string `json:"cache_dir"`
	TempDir      string `json:"temp_dir"`
}

// StartResult is the data of SyncterSchedulerStart.
type StartResult struct {
	Status string `json:"status"`
	Lease  string `json:"lease"`
}

// ConditionsInput is the JSON input of SyncterSchedulerSetConditions.
type ConditionsInput struct {
	BatteryPercent    *int   `json:"battery_percent"`
	Charging          *bool  `json:"charging"`
	Network           string `json:"network"`
	PermissionBlocked *bool  `json:"permission_blocked"`
}

// RunOnceConditions is the conditions object inside RunOnce.
type RunOnceConditions struct {
	BatteryPercent    *int   `json:"battery_percent"`
	Charging          *bool  `json:"charging"`
	Network           string `json:"network"`
	PermissionBlocked *bool  `json:"permission_blocked"`
}

// RunOnceRequest is the JSON input of SyncterSchedulerRunOnce.
type RunOnceRequest struct {
	Conditions   *RunOnceConditions `json:"conditions"`
	Trigger      string             `json:"trigger"`
	DeadlineMs   int                `json:"deadline_ms"`
	DataDir      string             `json:"data_dir"`
	DatabasePath string             `json:"database_path"`
	VaultPath    string             `json:"vault_path"`
	CacheDir     string             `json:"cache_dir"`
	TempDir      string             `json:"temp_dir"`
}

// RunOnceResult is the data of SyncterSchedulerRunOnce.
type RunOnceResult struct {
	Status string `json:"status"`
	Reason string `json:"reason,omitempty"`
	Ran    int    `json:"ran"`
}

// StopResult is the data of SyncterSchedulerStop.
type StopResult struct {
	Stopped bool   `json:"stopped"`
	Reason  string `json:"reason"`
}

// Active describes the one operation currently running.
type Active struct {
	Kind         string  `json:"kind"`
	JobID        string  `json:"jobId"`
	PairID       string  `json:"pairId"`
	RepositoryID string  `json:"repositoryId"`
	Title        string  `json:"title"`
	Status       string  `json:"status"`
	Progress     float64 `json:"progress"`
	FilesDone    int64   `json:"filesDone"`
	FilesTotal   int64   `json:"filesTotal"`
	BytesDone    int64   `json:"bytesDone"`
	BytesTotal   int64   `json:"bytesTotal"`
	Paused       bool    `json:"paused"`
}

type activeEntry struct {
	Active
	cancel func()
}

// JobSummary is one queued or paused sync job in SchedulerState.
type JobSummary struct {
	JobID          string  `json:"jobId"`
	RepositoryID   string  `json:"repositoryId"`
	RepositoryName string  `json:"repositoryName"`
	TriggerType    string  `json:"triggerType"`
	Status         string  `json:"status"`
	Progress       float64 `json:"progress"`
	CreatedAt      int64   `json:"createdAt"`
	ErrorMessage   string  `json:"errorMessage"`
}

// VaultState is the vault part of SchedulerState.
type VaultState struct {
	Unlocked bool   `json:"unlocked"`
	Reason   string `json:"reason"`
}

// State is the data of SyncterSchedulerState.
type State struct {
	Running bool         `json:"running"`
	Lease   string       `json:"lease"`
	Vault   VaultState   `json:"vault"`
	Active  *Active      `json:"active"`
	Queued  []JobSummary `json:"queued"`
	Paused  []JobSummary `json:"paused"`
	// WaitingCleanups are the due cleanups that wait behind a backup. Read from
	// memory: State is polled by the UI.
	WaitingCleanups   []maintenance.WaitingCleanup `json:"waitingCleanups"`
	PermissionBlocked bool                         `json:"permissionBlocked"`
	LastError         string                       `json:"lastError"`
}

// Service is the one in-process scheduler: backup queue, folder sync,
// maintenance, vault key, shared backup slot and loop.
type Service struct {
	// teamBusy is set while a workspace team pass runs, so passes never overlap.
	teamBusy atomic.Bool

	// lifecycleMu serializes Start, Stop and RunOnce setup so only one
	// lifecycle transition runs at a time; a running evaluation holds evalMu
	// instead so Stop can still cancel it.
	lifecycleMu sync.Mutex

	mu sync.Mutex

	opts      Options
	store     *store.Store
	ownsStore bool

	vault         *vault.Vault
	vaultPath     string
	vaultSet      bool
	vaultUnlocked bool
	vaultReason   string
	keyOffPending bool
	retiredVaults []*vault.Vault
	keyOffWatch   bool

	running    bool
	loopCtx    context.Context
	loopCancel context.CancelCauseFunc
	loopDone   chan struct{}
	wakeCh     chan struct{}

	leaseHeld           bool
	leaseRelease        func()
	needsRecovery       bool
	pausedResumePending bool

	runOnceRunning bool
	// startNext is a Start that came during a single run: a phone's worker runs
	// when the person opens the app. It happens when the run ends.
	startNext     *StartRequest
	runOnceCancel context.CancelCauseFunc
	runOnceDone   chan struct{}

	slot   *Slot
	active *activeEntry // the running backup or maintenance
	// folders are the running folder syncs, oldest first. Several can run: one
	// that waits for an empty folder to fill steps aside for the others.
	folders     []*activeEntry
	folderRuns  sync.WaitGroup
	lastErr     string
	errInRound  bool
	permBlocked bool
	evaluating  bool
	// maintHeld is set when a Cancel stopped a maintenance run in this round.
	// The round does not start maintenance again until the next round.
	maintHeld bool

	queue       *Queue
	maint       *maintenance.Runner
	runner      *foldersync.Runner
	jobsStarted int64

	triggers *Triggers
	watcher  *watch.Watcher

	lastFolderSync time.Time
	evalMu         sync.Mutex
	startedOnce    bool
}

// NewService creates a service with explicit options. The store is opened
// lazily by Start/RunOnce unless Options.Store is already supplied.
func NewService(opts Options) *Service {
	s := &Service{
		opts:        opts,
		vaultPath:   opts.VaultPath,
		vaultReason: "not_set",
		wakeCh:      make(chan struct{}, 1),
		slot:        &Slot{LockDir: opts.DataDir},
	}
	if opts.Store != nil {
		s.store = opts.Store
	}
	if opts.Vault != nil {
		s.vault = opts.Vault
		s.vaultSet = true
		if opts.Vault.Unlocked() {
			s.vaultUnlocked = true
			s.vaultReason = ""
		} else {
			s.vaultUnlocked = false
			s.vaultReason = "vault_locked"
		}
	}
	s.slot.OnChange = s.onSlotChange
	return s
}

func (s *Service) now() time.Time {
	if s.opts.Now != nil {
		return s.opts.Now()
	}
	return time.Now()
}

func (s *Service) logf(format string, args ...any) {
	if s.opts.Logf != nil {
		s.opts.Logf(format, args...)
	}
}

func (s *Service) evalInterval() time.Duration {
	if s.opts.EvalInterval > 0 {
		return s.opts.EvalInterval
	}
	return 60 * time.Second
}

func (s *Service) syncInterval() time.Duration {
	if s.opts.SyncInterval > 0 {
		return s.opts.SyncInterval
	}
	return 15 * time.Minute
}

func (s *Service) leaseRetry() time.Duration {
	if s.opts.LeaseRetry > 0 {
		return s.opts.LeaseRetry
	}
	return 30 * time.Second
}

func (s *Service) progressInterval() time.Duration {
	if s.opts.ProgressInterval > 0 {
		return s.opts.ProgressInterval
	}
	return time.Second
}

func (s *Service) progress() engine.BackupProgress {
	if s.opts.Progress != nil {
		return s.opts.Progress()
	}
	return engine.CurrentBackupProgress()
}

func (s *Service) wake() {
	select {
	case s.wakeCh <- struct{}{}:
	default:
	}
}

// Wake nudges the running loop to reconcile watchers and evaluate soon.
func (s *Service) Wake() {
	s.wake()
}

func (s *Service) configureEngine() error {
	if s.opts.CacheDir != "" || s.opts.TempDir != "" {
		if err := session.ConfigurePaths(s.opts.CacheDir, s.opts.TempDir); err != nil {
			return err
		}
	}
	return nil
}

// Configure applies new path options to a service that is not running.
func (s *Service) configurePaths(req StartRequest) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.running || s.runOnceRunning {
		return newError("ALREADY_RUNNING", "the scheduler is already running")
	}
	if req.DataDir != "" {
		s.opts.DataDir = req.DataDir
	}
	if req.DatabasePath != "" {
		if s.opts.DatabasePath != "" && s.opts.DatabasePath != req.DatabasePath && s.store != nil && s.ownsStore && s.opts.Store == nil {
			_ = s.store.Close()
			s.store = nil
			s.queue = nil
			s.maint = nil
			s.runner = nil
		}
		s.opts.DatabasePath = req.DatabasePath
	}
	if req.VaultPath != "" {
		s.opts.VaultPath = req.VaultPath
		if s.vaultPath == "" {
			s.vaultPath = req.VaultPath
		}
	}
	if req.CacheDir != "" {
		s.opts.CacheDir = req.CacheDir
	}
	if req.TempDir != "" {
		s.opts.TempDir = req.TempDir
	}
	s.slot.SetLockDir(s.opts.DataDir)
	return nil
}

func (s *Service) ensureStoreLocked() error {
	if s.store != nil {
		return nil
	}
	if s.opts.DatabasePath == "" {
		return newError("NOT_CONFIGURED", "database_path is required")
	}
	if s.opts.DataDir == "" {
		return newError("NOT_CONFIGURED", "data_dir is required")
	}
	st, err := store.Open(s.opts.DatabasePath)
	if err != nil {
		return err
	}
	s.store = st
	s.ownsStore = true
	return nil
}

// Start opens the configured store (if needed), takes the in-process service
// lock and the cross-process scheduler lease when free, and starts the loop in
// a goroutine. It returns immediately.
func (s *Service) Start(req StartRequest) (StartResult, error) {
	s.lifecycleMu.Lock()
	defer s.lifecycleMu.Unlock()
	if req.DataDir == "" && s.opts.DataDir != "" {
		req.DataDir = s.opts.DataDir
	}
	if req.DatabasePath == "" && s.opts.DatabasePath != "" {
		req.DatabasePath = s.opts.DatabasePath
	}
	if req.DataDir == "" || req.DatabasePath == "" {
		return StartResult{}, newError("INVALID_INPUT", "data_dir and database_path are required")
	}
	s.mu.Lock()
	if s.running || s.runOnceRunning {
		if !s.running {
			s.startNext = &req
		}
		lease := "waiting"
		if s.leaseHeld {
			lease = "held"
		}
		s.mu.Unlock()
		return StartResult{Status: "already_running", Lease: lease}, nil
	}
	s.mu.Unlock()
	if err := s.configurePaths(req); err != nil {
		return StartResult{}, err
	}
	if err := s.configureEngine(); err != nil {
		return StartResult{}, err
	}

	s.mu.Lock()
	if s.running || s.runOnceRunning {
		lease := "waiting"
		if s.leaseHeld {
			lease = "held"
		}
		s.mu.Unlock()
		return StartResult{Status: "already_running", Lease: lease}, nil
	}
	if err := s.ensureStoreLocked(); err != nil {
		s.mu.Unlock()
		return StartResult{}, err
	}
	ctx, cancel := context.WithCancelCause(context.Background())
	done := make(chan struct{})
	s.loopCtx = ctx
	s.loopCancel = cancel
	s.loopDone = done
	s.running = true
	// A new service session re-arms once-per-launch app-open backups.
	s.queue = nil
	s.maint = nil
	s.runner = nil
	s.lastFolderSync = time.Time{}
	s.needsRecovery = false
	s.pausedResumePending = false
	s.mu.Unlock()

	lease := s.acquireLease()
	if lease == "held" {
		s.leaseAcquired()
	}
	status := "started"
	if lease != "held" {
		status = "waiting_for_lease"
	}
	go s.loop(ctx, done)
	return StartResult{Status: status, Lease: lease}, nil
}

func (s *Service) acquireLease() string {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.leaseHeld {
		return "held"
	}
	if s.opts.DataDir == "" {
		return "waiting"
	}
	release, err := instance.AcquireFile(s.opts.DataDir, instance.SchedulerLockFile)
	if err != nil {
		if errors.Is(err, instance.ErrHeld) {
			return "waiting"
		}
		s.lastErr = err.Error()
		return "waiting"
	}
	s.leaseHeld = true
	s.leaseRelease = release
	s.needsRecovery = true
	s.pausedResumePending = true
	return "held"
}

func (s *Service) releaseLease() {
	s.mu.Lock()
	release := s.leaseRelease
	s.leaseRelease = nil
	s.leaseHeld = false
	s.mu.Unlock()
	if release != nil {
		release()
	}
}

// teamSyncEvery is how often the scheduler runs the account pass. Keys for
// waiting devices, copies for waiting members and team key changes need a
// signed-in device, and this device is one while the app runs.
const teamSyncEvery = 5 * time.Minute

// startTeamSync runs one team pass in the background. The account code
// handles its own failures and reports only unexpected ones.
func (s *Service) startTeamSync() {
	if !s.teamBusy.CompareAndSwap(false, true) {
		return
	}
	go func() {
		defer s.teamBusy.Store(false)
		defer crash.Guard("team sync")
		if err := engine.AccountTeamSync(); err != nil {
			s.logf("team sync: %v", err)
		}
	}()
}

func (s *Service) loop(ctx context.Context, done chan struct{}) {
	defer close(done)
	defer s.closeWatchers()
	// Drop wakes queued before the loop existed; the first round covers them.
	select {
	case <-s.wakeCh:
	default:
	}
	teamTicker := time.NewTicker(teamSyncEvery)
	defer teamTicker.Stop()
	s.startTeamSync()
	// First round at start: scheduled due work and once-per-launch app-open.
	s.evaluate(ctx, true, true)
	evalTicker := time.NewTicker(s.evalInterval())
	defer evalTicker.Stop()
	leaseTicker := time.NewTicker(s.leaseRetry())
	defer leaseTicker.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-s.wakeCh:
			s.evaluate(ctx, true, false)
		case <-evalTicker.C:
			s.evaluate(ctx, true, false)
		case <-teamTicker.C:
			s.startTeamSync()
		case <-leaseTicker.C:
			// Only retry the lease while another process owns it; a held
			// lease must not add a second evaluation cadence.
			s.mu.Lock()
			held := s.leaseHeld
			s.mu.Unlock()
			if !held && s.acquireLease() == "held" {
				s.leaseAcquired()
				s.evaluate(ctx, true, false)
			}
		}
	}
}

// leaseAcquired starts the drive and the transfers, which run in one process.
func (s *Service) leaseAcquired() {
	defer crash.Guard("scheduler lease")
	if leaseAcquiredHook != nil {
		leaseAcquiredHook()
	}
	engine.DriveLeaseAcquired(s.opts.DataDir, s.opts.DatabasePath, s.currentVault)
	engine.TransfersLeaseAcquired()
}

func (s *Service) vaultUsableLocked() bool {
	return s.vault != nil && s.vaultUnlocked && !s.keyOffPending
}

func (s *Service) currentVault() *vault.Vault {
	s.mu.Lock()
	defer s.mu.Unlock()
	if !s.vaultUsableLocked() {
		return nil
	}
	return s.vault
}

func folderSyncWorkDir(dataDir string) string {
	if dataDir == "" {
		return ""
	}
	return filepath.Join(dataDir, "folder_sync", "bisync")
}

// backupJob runs the configured backup (or the engine backup) with live
// progress written to sync_jobs and SchedulerState.
func (s *Service) backupJob(ctx context.Context, job store.SyncJob, repo store.Repository, sources []string) (BackupResult, error) {
	v := s.currentVault()
	if v == nil {
		return BackupResult{}, ErrDeferred
	}
	if err := ctx.Err(); err != nil {
		return BackupResult{}, err
	}
	backup := s.opts.Backup
	if backup == nil {
		backup = EngineBackupJob(v)
	}
	done := make(chan struct{})
	go s.trackBackupProgress(ctx, job.ID, done)
	defer close(done)
	return backup(ctx, job, repo, sources)
}

func (s *Service) trackBackupProgress(ctx context.Context, jobID string, done <-chan struct{}) {
	trackJobProgress(ctx, s.progressInterval(), jobID, s.progress, done, func(prog engine.BackupProgress) {
		if s.store != nil {
			_ = s.store.UpdateSyncJobProgress(jobID, prog.PercentDone,
				int(prog.FilesDone), 0, int64(prog.BytesDone))
		}
		s.mu.Lock()
		if s.active != nil && s.active.Kind == "backup" && s.active.JobID == jobID {
			s.active.Progress = prog.PercentDone
			s.active.FilesDone = int64(prog.FilesDone)
			s.active.FilesTotal = int64(prog.TotalFiles)
			s.active.BytesDone = int64(prog.BytesDone)
			s.active.BytesTotal = int64(prog.TotalBytes)
		}
		s.mu.Unlock()
	})
}

func trackJobProgress(ctx context.Context, interval time.Duration, jobID string,
	progress func() engine.BackupProgress, done <-chan struct{}, onTick func(engine.BackupProgress)) {
	defer crash.Guard("backup progress")
	ticker := time.NewTicker(interval)
	defer ticker.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-done:
			return
		case <-ticker.C:
			prog := progress()
			if prog.JobID != "" && prog.JobID != jobID {
				continue
			}
			onTick(prog)
		}
	}
}

// ProgressBackupJob wraps a headless backup so it writes the same live
// sync_jobs progress as the app service, at most once per interval (1s when
// interval <= 0). A nil progress reader uses the engine's current backup.
func ProgressBackupJob(st *store.Store, interval time.Duration, progress func() engine.BackupProgress, backup BackupJobFunc) BackupJobFunc {
	if interval <= 0 {
		interval = time.Second
	}
	if progress == nil {
		progress = engine.CurrentBackupProgress
	}
	return func(ctx context.Context, job store.SyncJob, repo store.Repository, sources []string) (BackupResult, error) {
		done := make(chan struct{})
		go trackJobProgress(ctx, interval, job.ID, progress, done, func(prog engine.BackupProgress) {
			if st != nil {
				_ = st.UpdateSyncJobProgress(job.ID, prog.PercentDone,
					int(prog.FilesDone), 0, int64(prog.BytesDone))
			}
		})
		defer close(done)
		return backup(ctx, job, repo, sources)
	}
}

func (s *Service) onJobStart(job store.SyncJob, repo store.Repository, cancel context.CancelFunc) {
	s.mu.Lock()
	s.active = &activeEntry{
		Active: Active{
			Kind:         "backup",
			JobID:        job.ID,
			RepositoryID: repo.ID,
			Title:        repo.Name,
			Status:       "active",
		},
		cancel: cancel,
	}
	s.jobsStarted++
	s.mu.Unlock()
}

func (s *Service) onJobEnd(job store.SyncJob) {
	s.mu.Lock()
	if s.active != nil && s.active.Kind == "backup" && s.active.JobID == job.ID {
		s.active = nil
	}
	s.mu.Unlock()
	s.maybeClearPendingVault()
}

func (s *Service) onFolderPairStart(pair store.SyncPair, cancel context.CancelCauseFunc) {
	s.folderRuns.Add(1)
	s.mu.Lock()
	defer s.mu.Unlock()
	s.folders = append(s.folders, &activeEntry{
		Active: Active{
			Kind:         "folderSync",
			PairID:       pair.ID,
			RepositoryID: pair.RepositoryID,
			Title:        pair.Name,
			Status:       "running",
		},
		cancel: func() { cancel(errUserCancelled) },
	})
}

func (s *Service) onFolderRunStart(pair store.SyncPair, run store.SyncRun) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if entry := s.folderLocked(pair.ID); entry != nil {
		entry.JobID = run.ID
	}
}

// folderLocked returns the running folder sync that id names, by its run or by
// its pair.
func (s *Service) folderLocked(id string) *activeEntry {
	for _, entry := range s.folders {
		if entry.PairID == id || entry.JobID == id {
			return entry
		}
	}
	return nil
}

// busyLocked reports whether any background operation runs.
func (s *Service) busyLocked() bool {
	return s.active != nil || len(s.folders) > 0
}

func (s *Service) onFolderProgress(run store.SyncRun, data map[string]any) {
	done := toInt64(data["filesDone"])
	total := toInt64(data["totalFiles"])
	bytesDone := toInt64(data["bytesDone"])
	bytesTotal := toInt64(data["totalBytes"])
	progress := 0.0
	if total > 0 {
		progress = float64(done) / float64(total)
	} else if bytesTotal > 0 {
		progress = float64(bytesDone) / float64(bytesTotal)
	}
	if progress > 1 {
		progress = 1
	}
	s.mu.Lock()
	if entry := s.folderLocked(run.ID); entry != nil {
		entry.FilesDone = done
		entry.FilesTotal = total
		entry.BytesDone = bytesDone
		entry.BytesTotal = bytesTotal
		entry.Progress = progress
	}
	s.mu.Unlock()
}

func (s *Service) onFolderPairEnd(pair store.SyncPair) {
	s.mu.Lock()
	s.folders = slices.DeleteFunc(s.folders, func(entry *activeEntry) bool { return entry.PairID == pair.ID })
	s.mu.Unlock()
	s.folderRuns.Done()
	s.maybeClearPendingVault()
}

func (s *Service) onMaintenanceStart(repo store.Repository, cancel context.CancelCauseFunc) {
	s.mu.Lock()
	s.active = &activeEntry{
		Active: Active{
			Kind:         "maintenance",
			JobID:        "maintenance:" + repo.ID,
			RepositoryID: repo.ID,
			Title:        repo.Name,
			Status:       "running",
		},
		cancel: func() { cancel(errUserCancelled) },
	}
	s.mu.Unlock()
}

func (s *Service) onMaintenanceStep(repo store.Repository, step string) {
	title := repo.Name
	switch step {
	case "check":
		title = "Checking " + repo.Name
	case "cleanup":
		title = "Cleaning up " + repo.Name
	case "prune":
		title = "Pruning " + repo.Name
	}
	s.mu.Lock()
	if s.active != nil && s.active.Kind == "maintenance" && s.active.RepositoryID == repo.ID {
		s.active.Title = title
	}
	s.mu.Unlock()
}

func (s *Service) onMaintenanceEnd(repo store.Repository) {
	s.mu.Lock()
	if s.active != nil && s.active.Kind == "maintenance" && s.active.RepositoryID == repo.ID {
		s.active = nil
	}
	s.mu.Unlock()
	s.maybeClearPendingVault()
}

func toInt64(value any) int64 {
	switch v := value.(type) {
	case float64:
		return int64(v)
	case int64:
		return v
	case int:
		return int64(v)
	case uint64:
		return int64(v)
	case json.Number:
		n, _ := v.Int64()
		return n
	default:
		return 0
	}
}

func (s *Service) loopRunning() bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.running
}

func (s *Service) currentTriggers() *Triggers {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.triggers
}

// ensureWatchers starts the native file watchers with the loop, once the lease
// is held. A failed watcher only disables triggers; the periodic round stays
// the fallback.
func (s *Service) ensureWatchers() {
	if !watchersSupported {
		return
	}
	s.mu.Lock()
	if s.triggers != nil || s.watcher != nil || s.store == nil {
		s.mu.Unlock()
		return
	}
	st := s.store
	roots := watcherIgnoreRoots(s.opts.DataDir, s.opts.CacheDir, s.opts.TempDir)
	s.mu.Unlock()
	q, _, _ := s.workers()
	trig := NewTriggers(st, q, nil, s.logf, s.wake)
	trig.runPair = s.runPairOnChange
	trig.busy = s.backupBusy
	w, err := watch.NewWithChanges(trig.OnChange, s.logf)
	if err != nil {
		s.logf("file change triggers disabled: %v", err)
		s.setLastError(fmt.Errorf("file change triggers disabled: %w", err))
		return
	}
	w.Ignore(roots...)
	trig.SetWatcher(w)
	s.mu.Lock()
	if s.store != st || s.triggers != nil || s.watcher != nil {
		s.mu.Unlock()
		_ = w.Close()
		return
	}
	s.triggers = trig
	s.watcher = w
	s.mu.Unlock()
}

// closeWatchers stops the file watchers and drops their pending keys.
func (s *Service) closeWatchers() {
	s.mu.Lock()
	w := s.watcher
	s.watcher = nil
	s.triggers = nil
	s.mu.Unlock()
	if w != nil {
		_ = w.Close()
	}
}

// runPairOnChange runs one file-change pair through the service's current
// runner, mirroring RunDue's active-state and cancellation hooks. A run that
// reaches its empty-side tries steps aside and keeps waiting in the
// background, so the trigger loop goes on.
func (s *Service) runPairOnChange(ctx context.Context, pair store.SyncPair) error {
	if s.opts.DisableFolderSync || !s.canStartBackgroundWork() || s.backupBusy() {
		return ErrDeferred
	}
	_, _, runner := s.workers()
	if runner == nil {
		return ErrDeferred
	}
	pairCtx, cancel := context.WithCancelCause(ctx)
	if runner.OnPairStart != nil {
		runner.OnPairStart(pair, cancel)
	}
	// end releases the pair's context and tells the scheduler the pair is
	// done; a stepped-aside run calls it from its own background poller when
	// it finally finishes.
	end := func() {
		cancel(nil)
		if runner.OnPairEnd != nil {
			runner.OnPairEnd(pair)
		}
	}
	stepped, _, runErr := runner.RunBackground(pairCtx, pair, foldersync.Options{Trigger: "fileChange"}, end)
	if !stepped {
		end()
	}
	return runErr
}

// evaluate runs one serialized scheduler round: lease, recovery/resume,
// queue, maintenance and folder sync. All automatic work is skipped while the
// vault is locked or key-off is pending.
func (s *Service) evaluate(ctx context.Context, allowAppOpen bool, forceFolderSync bool) (started int, err error) {
	s.evalMu.Lock()
	defer s.evalMu.Unlock()
	defer crash.Catch("scheduler round", &err)
	s.mu.Lock()
	s.evaluating = true
	s.maintHeld = false
	s.errInRound = false
	s.mu.Unlock()
	defer func() {
		s.mu.Lock()
		s.evaluating = false
		var retired []*vault.Vault
		if !s.busyLocked() {
			retired = s.retiredVaults
			s.retiredVaults = nil
		}
		s.mu.Unlock()
		for _, old := range retired {
			old.Lock()
		}
		s.maybeClearPendingVault()
	}()
	if ctx.Err() != nil {
		return 0, ctx.Err()
	}
	startedBefore := s.startedCount()
	s.mu.Lock()
	hasStore := s.store != nil
	s.mu.Unlock()
	if !hasStore {
		return 0, newError("NOT_CONFIGURED", "service is not configured")
	}
	s.mu.Lock()
	had := s.leaseHeld
	s.mu.Unlock()
	if s.acquireLease() != "held" {
		// A process waiting for scheduler.lock runs no watchers.
		s.closeWatchers()
		return 0, nil
	}
	if !had && s.loopRunning() {
		// The lock came free between two tries of the loop. A single run has no
		// drive and no transfers.
		s.leaseAcquired()
	}
	if s.loopRunning() && ctx.Err() == nil {
		s.ensureWatchers()
		if trig := s.currentTriggers(); trig != nil {
			if err := trig.Reconcile(); err != nil && ctx.Err() == nil {
				s.logf("file triggers: %v", err)
				s.setLastError(fmt.Errorf("file triggers: %w", err))
			}
		}
	}
	s.mu.Lock()
	unlocked := s.vaultUsableLocked()
	v := s.vault
	perm := s.permBlocked
	s.mu.Unlock()
	if !unlocked || v == nil {
		return 0, nil
	}
	if perm {
		// Storage/file access is off: run no automatic work and do not
		// queue more until SetConditions clears the flag.
		return 0, nil
	}
	if err := v.Refresh(); err != nil {
		if errors.Is(err, context.Canceled) {
			return 0, err
		}
		s.setLastError(err)
		return 0, nil
	}
	q, maint, runner := s.workers()
	// The background vault key must be available before recovery/resume.
	s.mu.Lock()
	recoverNeeded := s.needsRecovery
	resumeNeeded := s.pausedResumePending
	s.mu.Unlock()
	// An active row belongs to a dead process only when no process holds the
	// backup slot: a backup in another process would otherwise run twice.
	if recoverNeeded && !s.backupBusy() && !instance.HeldFile(s.opts.DataDir, instance.BackupLockFile) {
		if _, err := s.store.PruneHistory(s.now().Add(-HistoryKept)); err != nil {
			s.logf("clean up the history: %v", err)
		}
		n, err := s.store.RecoverOrphanedSyncJobs()
		if err != nil {
			s.setLastError(err)
			return 0, err
		}
		if n > 0 {
			s.logf("re-queued %d interrupted jobs", n)
		}
		s.mu.Lock()
		s.needsRecovery = false
		s.mu.Unlock()
	}
	if resumeNeeded {
		if err := q.ResumePaused(); err != nil {
			s.setLastError(err)
			return 0, err
		}
		s.mu.Lock()
		s.pausedResumePending = false
		s.mu.Unlock()
	}

	// File changes queued while work was allowed drain as part of the same
	// serialized round, so they share the lease, vault and backup slot rules.
	if s.canStartBackgroundWork() && ctx.Err() == nil {
		if trig := s.currentTriggers(); trig != nil {
			trig.Drain(ctx)
		}
	}
	if ctx.Err() != nil {
		return s.startedCount() - startedBefore, ctx.Err()
	}

	var evalErr error
	if allowAppOpen {
		evalErr = q.Evaluate(ctx)
	} else {
		evalErr = q.EvaluateTriggers(ctx, "scheduled")
	}
	if evalErr != nil {
		if ctx.Err() == nil {
			s.setLastError(evalErr)
		}
		return s.startedCount() - startedBefore, evalErr
	}
	if ctx.Err() != nil {
		return s.startedCount() - startedBefore, ctx.Err()
	}

	// Maintenance and folder sync never run while a backup owns the slot or
	// after key-off cleared/locked the vault during the round.
	if !s.canStartBackgroundWork() {
		// A cleanup the vault or permission state holds back shows no row.
		if maint != nil {
			maint.ClearWaiting()
		}
		return s.startedCount() - startedBefore, nil
	}
	// Maintenance runs in the queue's BeforeNext hook, before each queued job
	// and once more after the last one, so a cleanup goes before a backup that
	// has not started.
	if ctx.Err() != nil {
		return s.startedCount() - startedBefore, ctx.Err()
	}
	// Folder sync does not touch the restic repository, so it takes no
	// backup slot and no backup.lock in either process.
	if !s.opts.DisableFolderSync && runner != nil && !s.backupBusy() && s.canStartBackgroundWork() {
		now := s.now()
		s.mu.Lock()
		full := forceFolderSync || s.lastFolderSync.IsZero() || now.Sub(s.lastFolderSync).Abs() >= s.syncInterval()
		if full {
			s.lastFolderSync = now
		}
		s.mu.Unlock()
		runDue := runner.RunDueIntervals
		if full {
			runDue = runner.RunDue
		}
		RunFolderRound(func() {
			if trig := s.currentTriggers(); trig != nil {
				trig.DrainPairs(ctx)
			}
			_, errs := runDue(ctx, now)
			for _, err := range errs {
				if ctx.Err() == nil && !errors.Is(err, errUserCancelled) {
					s.logf("folder sync %v", err)
				}
			}
		}, s.wakeCh, s.evalInterval(), func() {
			if err := s.backupsBesideFolderSync(ctx); err != nil && ctx.Err() == nil && !errors.Is(err, ErrDeferred) {
				s.setLastError(err)
			}
		})
	}
	s.mu.Lock()
	if !s.errInRound && ctx.Err() == nil {
		s.lastErr = "" // a whole round went well
	}
	s.mu.Unlock()
	return s.startedCount() - startedBefore, nil
}

// HistoryKept is how long finished runs and backup jobs stay in the history.
const HistoryKept = 90 * 24 * time.Hour

// RunFolderRound runs the folder syncs of a round and goes on with backups
// meanwhile, on every wake and at least every interval: a first sync can take
// days, and a due backup must not wait for it.
func RunFolderRound(folderSyncs func(), wake chan struct{}, every time.Duration, backups func()) {
	done := make(chan struct{})
	go func() {
		defer close(done)
		defer crash.Guard("folder sync round")
		folderSyncs()
	}()
	if every <= 0 {
		every = time.Minute
	}
	ticker := time.NewTicker(every)
	defer ticker.Stop()
	woken := false
	for {
		select {
		case <-done:
			if woken {
				// It may need a whole round: a changed pair, for example.
				select {
				case wake <- struct{}{}:
				default:
				}
			}
			return
		case <-wake:
			woken = true
		case <-ticker.C:
		}
		backups()
	}
}

// backupsBesideFolderSync is the backup part of a round.
func (s *Service) backupsBesideFolderSync(ctx context.Context) error {
	v := s.currentVault()
	if ctx.Err() != nil || v == nil || !s.canStartBackgroundWork() {
		return ctx.Err()
	}
	if err := v.Refresh(); err != nil {
		return err
	}
	q, _, _ := s.workers()
	if trig := s.currentTriggers(); trig != nil {
		trig.Drain(ctx)
	}
	return q.EvaluateTriggers(ctx, "scheduled")
}

// runMaintenance holds the shared backup slot for the whole maintenance round
// so a manual backup cannot overlap check/forget/prune on the same repository.
func (s *Service) runMaintenance(ctx context.Context, maint *maintenance.Runner) error {
	release, err := s.acquireSlotWait(ctx, "maintenance", "maintenance")
	if err != nil {
		return err
	}
	defer release()
	return maint.Evaluate(ctx)
}

// maintenanceRound runs one maintenance round and records its failure. A round
// that found the slot taken ran nothing and is not a failure. A Cancel that
// stopped the run holds maintenance until the next round.
func (s *Service) maintenanceRound(ctx context.Context, maint *maintenance.Runner) {
	err := s.runMaintenance(ctx, maint)
	if err == nil || ctx.Err() != nil || errors.Is(err, ErrDeferred) || errors.Is(err, errUserCancelled) {
		return
	}
	if errors.Is(err, context.Canceled) {
		s.mu.Lock()
		s.maintHeld = true
		s.mu.Unlock()
		return
	}
	s.setLastError(err)
}

// runDueCleanupFirst is the queue's BeforeNext hook: a due cleanup runs before
// the next queued backup starts. While a backup holds the slot
// nothing runs and the due cleanups show as waiting.
func (s *Service) runDueCleanupFirst(ctx context.Context) error {
	s.mu.Lock()
	maint := s.maint
	s.mu.Unlock()
	if s.opts.DisableMaintenance || maint == nil || !s.canStartBackgroundWork() {
		return nil
	}
	if s.backupBusy() {
		if err := maint.NoteSlotBusy(); err != nil && ctx.Err() == nil {
			s.setLastError(err)
		}
		return nil
	}
	s.mu.Lock()
	held := s.maintHeld
	s.mu.Unlock()
	if held {
		return nil
	}
	s.maintenanceRound(ctx, maint)
	return ctx.Err()
}

func (s *Service) acquireSlotWait(ctx context.Context, kind, owner string) (func(), error) {
	_, release, err := s.slot.AcquireWait(ctx, kind, owner)
	if err != nil {
		if errors.Is(err, ErrSlotBusy) {
			if ctx.Err() != nil {
				return nil, ctx.Err()
			}
			return nil, ErrDeferred
		}
		if ctx.Err() != nil {
			return nil, ctx.Err()
		}
		return nil, err
	}
	return release, nil
}

func (s *Service) workers() (*Queue, *maintenance.Runner, *foldersync.Runner) {
	s.mu.Lock()
	defer s.mu.Unlock()
	// ensureWorkersLocked unlocks internally while building Ops, so build
	// missing workers outside the lock in the helper.
	s.buildMissingWorkersLocked()
	return s.queue, s.maint, s.runner
}

func (s *Service) buildMissingWorkersLocked() {
	if s.queue == nil {
		q := &Queue{
			Store: s.store,
			Now:   s.now,
			Logf:  s.logf,
			AcquireSlot: func(ctx context.Context, job store.SyncJob) (func(), error) {
				return s.acquireSlotWait(ctx, "scheduled", job.ID)
			},
			OnJobStart: s.onJobStart,
			OnJobEnd:   s.onJobEnd,
			BackupJob:  s.backupJob,
			BeforeNext: s.runDueCleanupFirst,
		}
		s.queue = q
	}
	if s.maint == nil {
		ops := s.opts.MaintenanceOps
		v := s.vault
		if ops == nil {
			ops = maintenance.EngineOps(v)
		}
		s.maint = &maintenance.Runner{
			Store: s.store,
			Ops:   ops,
			Allowed: func(policy json.RawMessage) bool {
				if !s.canStartBackgroundWork() {
					return false
				}
				_, blocked := constraints.FromPolicy(policy).Blocked()
				return !blocked
			},
			Now:     s.now,
			Logf:    s.logf,
			OnStart: s.onMaintenanceStart,
			OnStep:  s.onMaintenanceStep,
			OnEnd:   s.onMaintenanceEnd,
		}
	}
	if s.runner == nil {
		s.runner = &foldersync.Runner{
			Store:       s.store,
			Vault:       s.vault,
			WorkDir:     folderSyncWorkDir(s.opts.DataDir),
			OnRunStart:  s.onFolderRunStart,
			OnProgress:  s.onFolderProgress,
			OnPairStart: s.onFolderPairStart,
			OnPairEnd:   s.onFolderPairEnd,
			Allowed:     func(store.SyncPair) bool { return s.canStartBackgroundWork() },
		}
	}
}

func (s *Service) canStartBackgroundWork() bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.vaultUsableLocked() && !s.permBlocked
}

func (s *Service) startedCount() int {
	s.mu.Lock()
	defer s.mu.Unlock()
	return int(s.jobsStarted)
}

func (s *Service) setLastError(err error) {
	if err == nil {
		return
	}
	s.mu.Lock()
	s.lastErr = err.Error()
	s.errInRound = true
	s.mu.Unlock()
}

func (s *Service) backupBusy() bool {
	if s.slot.Owner() != nil {
		return true
	}
	if s.progress().Running {
		return true
	}
	return false
}

func (s *Service) onSlotChange() {
	// Releasing a slot must not wake the loop: a cancelled maintenance run
	// would otherwise start again on the next tick. Manual release and vault
	// key-off already wake the loop where needed.
	s.maybeClearPendingVault()
}

func (s *Service) maybeClearPendingVault() {
	s.mu.Lock()
	if !s.keyOffPending {
		s.mu.Unlock()
		return
	}
	if s.evaluating || s.busyLocked() {
		s.mu.Unlock()
		return
	}
	if owner := s.slot.Owner(); owner != nil && owner.Kind == "manual" {
		s.mu.Unlock()
		return
	}
	if s.progress().Running {
		s.mu.Unlock()
		return
	}
	if s.vault != nil {
		s.vault.Lock()
	}
	s.vaultUnlocked = false
	s.vaultReason = "vault_locked"
	s.keyOffPending = false
	s.mu.Unlock()
	s.wake()
}

// Stop cancels the loop and active work with an interruption cause, waits for
// the graceful stop, clears the in-memory vault and releases the lease.
func (s *Service) Stop(reason string) (StopResult, error) {
	switch reason {
	case "quit", "shutdown", "background":
	default:
		return StopResult{}, newError("INVALID_INPUT", "reason must be quit, shutdown or background")
	}
	s.lifecycleMu.Lock()
	defer s.lifecycleMu.Unlock()
	s.mu.Lock()
	loopCancel := s.loopCancel
	loopDone := s.loopDone
	runCancel := s.runOnceCancel
	runDone := s.runOnceDone
	s.startNext = nil
	s.mu.Unlock()

	if loopCancel != nil {
		loopCancel(ErrShutdown)
	}
	if runCancel != nil {
		runCancel(ErrShutdown)
	}
	if loopDone != nil {
		<-loopDone
	}
	if runDone != nil {
		<-runDone
	}
	// A folder sync that stepped aside still has to record its end.
	s.folderRuns.Wait()

	s.mu.Lock()
	release := s.leaseRelease
	s.leaseRelease = nil
	s.leaseHeld = false
	s.running = false
	s.loopCancel = nil
	s.loopDone = nil
	s.runOnceCancel = nil
	s.runOnceDone = nil
	s.runOnceRunning = false
	toLock := append([]*vault.Vault{}, s.retiredVaults...)
	s.retiredVaults = nil
	if s.vault != nil {
		toLock = append(toLock, s.vault)
	}
	for _, old := range toLock {
		old.Lock()
	}
	s.vaultUnlocked = false
	s.keyOffPending = false
	if s.vaultSet {
		s.vaultReason = "vault_locked"
	} else {
		s.vaultReason = "not_set"
	}
	s.active = nil
	s.needsRecovery = false
	s.pausedResumePending = false
	s.permBlocked = false
	maint := s.maint
	s.mu.Unlock()

	if maint != nil {
		maint.ClearWaiting()
	}
	constraints.ClearConditions()
	if release != nil {
		release()
	}
	engine.TransfersLeaseReleased()
	engine.DriveLeaseReleased()
	return StopResult{Stopped: true, Reason: reason}, nil
}

// RunOnce performs one evaluation for a worker isolate. See contract.md.
func (s *Service) RunOnce(req RunOnceRequest) (RunOnceResult, error) {
	switch req.Trigger {
	case "worker", "appOpen", "scheduled":
	default:
		return RunOnceResult{}, newError("INVALID_INPUT", "trigger must be worker, appOpen or scheduled")
	}
	if req.DeadlineMs < 0 {
		return RunOnceResult{}, newError("INVALID_INPUT", "deadline_ms must not be negative")
	}
	s.lifecycleMu.Lock()
	s.mu.Lock()
	if s.running || s.runOnceRunning {
		s.mu.Unlock()
		s.lifecycleMu.Unlock()
		return RunOnceResult{Status: "already_running"}, nil
	}
	s.mu.Unlock()
	if runOnceSetupHook != nil {
		runOnceSetupHook()
	}

	if req.Conditions != nil {
		if err := s.applyRunOnceConditions(*req.Conditions); err != nil {
			s.lifecycleMu.Unlock()
			return RunOnceResult{}, err
		}
	}
	if req.DataDir != "" || req.DatabasePath != "" || req.VaultPath != "" || req.CacheDir != "" || req.TempDir != "" {
		if err := s.configurePaths(StartRequest{
			DataDir: req.DataDir, DatabasePath: req.DatabasePath,
			VaultPath: req.VaultPath, CacheDir: req.CacheDir, TempDir: req.TempDir,
		}); err != nil {
			s.lifecycleMu.Unlock()
			return RunOnceResult{}, err
		}
	}
	if err := s.configureEngine(); err != nil {
		s.lifecycleMu.Unlock()
		return RunOnceResult{}, err
	}
	s.mu.Lock()
	err := s.ensureStoreLocked()
	if err != nil {
		s.mu.Unlock()
		s.lifecycleMu.Unlock()
		return RunOnceResult{}, err
	}
	if s.opts.DataDir == "" {
		s.mu.Unlock()
		s.lifecycleMu.Unlock()
		return RunOnceResult{}, newError("NOT_CONFIGURED", "data_dir is required")
	}
	s.mu.Unlock()

	acquiredHere := false
	if !s.leaseHeld {
		if lease := s.acquireLease(); lease != "held" {
			s.lifecycleMu.Unlock()
			return RunOnceResult{Status: "waiting_for_lease"}, nil
		}
		acquiredHere = true
	}
	s.mu.Lock()
	unlocked := s.vaultUsableLocked()
	s.mu.Unlock()
	if !unlocked {
		if acquiredHere {
			s.releaseLease()
		}
		s.lifecycleMu.Unlock()
		return RunOnceResult{Status: "vault_locked"}, nil
	}

	rootCtx, cancelCause := context.WithCancelCause(context.Background())
	workCtx := rootCtx
	var cancelDeadline context.CancelFunc
	if req.DeadlineMs > 0 {
		workCtx, cancelDeadline = context.WithDeadline(rootCtx, time.Now().Add(time.Duration(req.DeadlineMs)*time.Millisecond))
	}
	done := make(chan struct{})
	s.mu.Lock()
	s.runOnceRunning = true
	s.runOnceCancel = cancelCause
	s.runOnceDone = done
	if req.Trigger == "worker" {
		// A job the person paused goes on when they open the app, not because
		// the phone woke a worker.
		s.pausedResumePending = false
	}
	s.mu.Unlock()
	// A running evaluation does not hold lifecycleMu so Stop can cancel it.
	s.lifecycleMu.Unlock()

	var (
		ran    int
		status = "completed"
		reason string
	)
	ran, _ = s.evaluate(workCtx, req.Trigger == "appOpen", false)
	// A folder sync that stepped aside ends with this process, so it gets the
	// rest of the time.
	s.folderRuns.Wait()
	if workCtx.Err() != nil {
		status = "interrupted"
		if errors.Is(context.Cause(workCtx), ErrShutdown) || errors.Is(workCtx.Err(), ErrShutdown) {
			reason = "stop"
		} else if errors.Is(workCtx.Err(), context.DeadlineExceeded) || errors.Is(context.Cause(workCtx), context.DeadlineExceeded) {
			reason = "deadline"
		} else {
			reason = "stop"
		}
	}
	if acquiredHere {
		s.releaseLease()
	}
	if cancelDeadline != nil {
		cancelDeadline()
	}
	cancelCause(nil)
	s.finishRunOnce(done)
	return RunOnceResult{Status: status, Reason: reason, Ran: ran}, nil
}

func (s *Service) finishRunOnce(done chan struct{}) {
	s.mu.Lock()
	var retired []*vault.Vault
	if s.runOnceDone == done {
		s.runOnceRunning = false
		s.runOnceCancel = nil
		s.runOnceDone = nil
		if !s.running && !s.busyLocked() {
			retired = s.retiredVaults
			s.retiredVaults = nil
		}
	}
	next := s.startNext
	s.startNext = nil
	s.mu.Unlock()
	for _, old := range retired {
		old.Lock()
	}
	close(done)
	if next != nil {
		if _, err := s.Start(*next); err != nil {
			s.logf("start after a single run: %v", err)
			s.setLastError(err)
		}
	}
}

// SetVault loads and validates the vault with its 32-byte key under the vault
// file lock, keeps it only in memory, and wakes the loop.
func (s *Service) SetVault(path string, key []byte) error {
	s.mu.Lock()
	if path == "" {
		path = s.opts.VaultPath
	}
	s.mu.Unlock()
	if path == "" {
		return newError("INVALID_INPUT", "vault_path is required")
	}
	// A nil key means the engine's device key for this vault's folder (desktop).
	if key == nil {
		deviceKey, err := devicekey.Read(filepath.Dir(path))
		if err != nil {
			return err
		}
		defer func() {
			for i := range deviceKey {
				deviceKey[i] = 0
			}
		}()
		key = deviceKey
	}
	if len(key) != 32 {
		return newError("INVALID_INPUT", "vault key must be 32 bytes")
	}
	v, err := vault.UnlockWithKey(path, key)
	if err != nil {
		return err
	}
	s.mu.Lock()
	old := s.vault
	s.vault = v
	s.vaultPath = path
	s.opts.VaultPath = path
	s.vaultSet = true
	s.vaultUnlocked = true
	s.vaultReason = ""
	s.keyOffPending = false
	var lockNow *vault.Vault
	if old != nil && old != v {
		// Drop the replaced handle's key and plaintext. A running evaluation
		// may still be using the old vault, so defer that one to its end.
		if !s.running && !s.runOnceRunning && !s.evaluating {
			lockNow = old
		} else {
			s.retiredVaults = append(s.retiredVaults, old)
		}
	}
	// Maintenance/folder-sync workers hold a vault pointer; rebuild them.
	s.maint = nil
	s.runner = nil
	s.mu.Unlock()
	if lockNow != nil {
		lockNow.Lock()
	}
	s.wake()
	return nil
}

// FollowEngineVault gives the service the vault the app has open, now and each
// time the app opens another one. The service keeps its own handle, so locking
// it never locks the app's vault. Without this an app's service has no vault and
// runs nothing.
func (s *Service) FollowEngineVault() {
	engine.OnKeyVault(func(v *vault.Vault) {
		if v == nil {
			s.ClearVault()
			return
		}
		key := v.KeyCopy()
		if key == nil {
			return
		}
		defer clear(key)
		if err := s.SetVault(v.Path, key); err != nil {
			s.setLastError(err)
			s.logf("take the open vault: %v", err)
		}
	})
}

// ClearVault waits for a running backup/folder-sync/maintenance
// job to finish, then drops the key. New work is blocked at once.
func (s *Service) ClearVault() (cleared, pending bool) {
	s.mu.Lock()
	if !s.vaultSet || (!s.vaultUnlocked && !s.keyOffPending) {
		s.mu.Unlock()
		return false, false
	}
	busy := s.busyLocked() || s.slot.Owner() != nil || s.evaluating || s.progress().Running
	if busy {
		s.keyOffPending = true
		if !s.keyOffWatch {
			s.keyOffWatch = true
			go s.watchKeyOffProgress()
		}
		s.mu.Unlock()
		s.wake()
		return false, true
	}
	toLock := append([]*vault.Vault{}, s.retiredVaults...)
	s.retiredVaults = nil
	if s.vault != nil {
		toLock = append(toLock, s.vault)
	}
	for _, old := range toLock {
		old.Lock()
	}
	s.vaultUnlocked = false
	s.vaultReason = "vault_locked"
	s.keyOffPending = false
	s.maint = nil
	s.runner = nil
	s.mu.Unlock()
	s.wake()
	return true, false
}

// watchKeyOffProgress clears a pending key-off once a manual backup that does
// not hold the scheduler's active slot finishes its engine backup.
func (s *Service) watchKeyOffProgress() {
	defer crash.Guard("key off")
	ticker := time.NewTicker(200 * time.Millisecond)
	defer ticker.Stop()
	for range ticker.C {
		s.mu.Lock()
		pending := s.keyOffPending
		s.mu.Unlock()
		if !pending {
			s.mu.Lock()
			s.keyOffWatch = false
			s.mu.Unlock()
			return
		}
		if !s.progress().Running {
			s.maybeClearPendingVault()
		}
	}
}

// State returns a lock-protected snapshot plus cheap SQLite list reads.
func (s *Service) State() State {
	s.mu.Lock()
	state := State{
		Running:           s.running || s.runOnceRunning,
		Lease:             "waiting",
		PermissionBlocked: s.permBlocked,
		LastError:         s.lastErr,
	}
	if s.leaseHeld {
		state.Lease = "held"
	}
	maint := s.maint
	switch {
	case s.vaultUnlocked && s.keyOffPending:
		state.Vault = VaultState{Unlocked: true, Reason: "key_off_pending"}
	case s.vaultUnlocked:
		state.Vault = VaultState{Unlocked: true, Reason: ""}
	default:
		reason := s.vaultReason
		if reason == "" {
			reason = "not_set"
		}
		state.Vault = VaultState{Unlocked: false, Reason: reason}
	}
	if s.active != nil {
		copy := s.active.Active
		state.Active = &copy
	} else {
		for _, entry := range s.folders { // the newest; the engine's own pairs stay hidden
			if !strings.HasPrefix(entry.PairID, store.HiddenPairPrefix) {
				copy := entry.Active
				state.Active = &copy
			}
		}
	}
	st := s.store
	s.mu.Unlock()

	if state.Active == nil {
		if owner := s.slot.Owner(); owner != nil && owner.Kind == "manual" {
			p := s.progress()
			state.Active = &Active{
				Kind:       "backup",
				JobID:      owner.JobID,
				Title:      "",
				Status:     "active",
				Progress:   p.PercentDone,
				FilesDone:  int64(p.FilesDone),
				FilesTotal: int64(p.TotalFiles),
				BytesDone:  int64(p.BytesDone),
				BytesTotal: int64(p.TotalBytes),
			}
		}
	}

	state.Queued = []JobSummary{}
	state.Paused = []JobSummary{}
	state.WaitingCleanups = []maintenance.WaitingCleanup{}
	if maint != nil {
		state.WaitingCleanups = append(state.WaitingCleanups, maint.Waiting()...)
	}
	if st == nil {
		return state
	}
	names := map[string]string{}
	if repos, err := st.Repositories(); err == nil {
		for _, repo := range repos {
			names[repo.ID] = repo.Name
		}
	}
	summarize := func(status string) []JobSummary {
		jobs, err := st.SyncJobsByStatus(status)
		if err != nil {
			return []JobSummary{}
		}
		out := make([]JobSummary, 0, len(jobs))
		for _, job := range jobs {
			out = append(out, JobSummary{
				JobID:          job.ID,
				RepositoryID:   job.RepositoryID,
				RepositoryName: names[job.RepositoryID],
				TriggerType:    job.TriggerType,
				Status:         job.Status,
				Progress:       job.Progress,
				CreatedAt:      job.CreatedAt,
				ErrorMessage:   job.ErrorMessage,
			})
		}
		return out
	}
	state.Queued = summarize("queued")
	state.Paused = summarize("paused")
	return state
}

// Pause pauses one queued/active job or every job. Folder sync and
// maintenance cannot be paused.
func (s *Service) Pause(jobID string, all bool) (map[string]any, error) {
	if all == (jobID != "") {
		return nil, newError("INVALID_INPUT", "give jobId or all:true")
	}
	st, err := s.requireStore()
	if err != nil {
		return nil, err
	}
	if all {
		n, err := st.PauseAllSyncJobs()
		if err != nil {
			return nil, err
		}
		s.mu.Lock()
		activeID := ""
		if s.active != nil && s.active.Kind == "backup" {
			activeID = s.active.JobID
			s.active.Paused = true
			s.active.Status = "paused"
		}
		s.mu.Unlock()
		s.cancelActiveBackup(activeID)
		s.wake()
		return map[string]any{"paused": n}, nil
	}
	ok, err := st.PauseSyncJob(jobID)
	if err != nil {
		return nil, err
	}
	if !ok {
		if _, statErr := st.SyncJobStatus(jobID); errors.Is(statErr, store.ErrNotFound) {
			if s.activeNonBackup(jobID) {
				return nil, newError("NOT_PAUSABLE", "only backups can be paused")
			}
			return nil, newError("NOT_FOUND", "sync job %q was not found", jobID)
		}
		return nil, newError("NOT_PAUSABLE", "sync job %q is not queued or active", jobID)
	}
	s.slot.RemoveWaiter(jobID)
	s.mu.Lock()
	if s.active != nil && s.active.Kind == "backup" && s.active.JobID == jobID {
		s.active.Paused = true
		s.active.Status = "paused"
	}
	s.mu.Unlock()
	s.cancelActiveBackup(jobID)
	s.wake()
	return map[string]any{"paused": true, "jobId": jobID}, nil
}

// activeNonBackup reports whether id names the running folder sync or
// maintenance operation, which cannot be paused.
func (s *Service) activeNonBackup(id string) bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.folderLocked(id) != nil ||
		s.active != nil && s.active.Kind == "maintenance" && (s.active.JobID == id || s.active.RepositoryID == id)
}

func (s *Service) cancelActiveBackup(jobID string) {
	s.mu.Lock()
	var cancel func()
	if s.active != nil && s.active.Kind == "backup" && (jobID == "" || s.active.JobID == jobID) {
		cancel = s.active.cancel
		if jobID != "" {
			jobID = s.active.JobID
		}
	}
	s.mu.Unlock()
	if cancel != nil {
		cancel()
		if jobID != "" {
			engine.CancelBackupJob(jobID)
		}
	}
}

// Resume queues a paused/failed/dead sync job again with a fresh retry budget.
func (s *Service) Resume(jobID string) error {
	if jobID == "" {
		return newError("INVALID_INPUT", "jobId is required")
	}
	st, err := s.requireStore()
	if err != nil {
		return err
	}
	ok, err := st.ResumeSyncJob(jobID)
	if err != nil {
		return err
	}
	if !ok {
		if _, statErr := st.SyncJobStatus(jobID); errors.Is(statErr, store.ErrNotFound) {
			return newError("NOT_FOUND", "sync job %q was not found", jobID)
		}
		return newError("NOT_RESUMABLE", "sync job %q cannot be resumed", jobID)
	}
	s.wake()
	return nil
}

// Cancel marks a sync job cancelled (or cancels the matching active folder
// sync/maintenance run) job-scoped and never resumes it.
func (s *Service) Cancel(jobID string) (string, error) {
	if jobID == "" {
		return "", newError("INVALID_INPUT", "jobId is required")
	}
	st, err := s.requireStore()
	if err != nil {
		return "", err
	}
	status, statErr := st.SyncJobStatus(jobID)
	if statErr == nil {
		ok, err := st.CancelSyncJob(jobID)
		if err != nil {
			return "", err
		}
		if !ok {
			_ = status
			return "", newError("NOT_CANCELLABLE", "sync job %q cannot be cancelled", jobID)
		}
		s.slot.RemoveWaiter(jobID)
		s.cancelActiveBackup(jobID)
		s.wake()
		return "backup", nil
	}
	if !errors.Is(statErr, store.ErrNotFound) {
		return "", statErr
	}

	s.mu.Lock()
	var cancel func()
	kind := ""
	if entry := s.folderLocked(jobID); entry != nil {
		cancel, kind = entry.cancel, "folderSync"
	} else if s.active != nil && s.active.Kind == "maintenance" &&
		(s.active.JobID == jobID || s.active.RepositoryID == jobID) {
		cancel, kind = s.active.cancel, "maintenance"
	}
	s.mu.Unlock()
	if cancel != nil {
		cancel()
		// Do not wake the loop: a cancelled folder sync/maintenance run must
		// not immediately start again on the next evaluation.
		return kind, nil
	}
	return "", newError("NOT_FOUND", "no job or active operation %q was found", jobID)
}

// CancelWaitingCleanup is the × on a cleanup row of the Backup queue. Only that
// cleanup moves; the health check keeps its time. A cleanup step that is
// running stops; a running health check finishes and the cleanup is skipped.
func (s *Service) CancelWaitingCleanup(repositoryID string) error {
	if repositoryID == "" {
		return newError("INVALID_INPUT", "repositoryId is required")
	}
	if _, err := s.requireStore(); err != nil {
		return err
	}
	_, maint, _ := s.workers()
	if _, err := maint.SkipCleanup(repositoryID); err != nil {
		return err
	}
	s.wake()
	return nil
}

// AcquireBackupSlot takes the shared manual/scheduled backup slot. waitMs 0
// means do not wait.
func (s *Service) AcquireBackupSlot(jobID string, waitMs int) (*SlotOwner, error) {
	if jobID == "" {
		return nil, newError("INVALID_INPUT", "jobId is required")
	}
	if waitMs < 0 {
		return nil, newError("INVALID_INPUT", "wait_ms must not be negative")
	}
	var timeout time.Duration
	if waitMs > 0 {
		timeout = time.Duration(waitMs) * time.Millisecond
	}
	owner, _, err := s.slot.Acquire(context.Background(), "manual", jobID, timeout, waitMs > 0)
	if err != nil {
		var busy *SlotBusyError
		if errors.As(err, &busy) {
			return nil, &Error{Code: "BACKUP_BUSY", Message: "a backup is already running", Owner: busy.Owner}
		}
		return nil, err
	}
	return owner, nil
}

// ReleaseBackupSlot releases the manual backup slot if jobID owns it.
func (s *Service) ReleaseBackupSlot(jobID string) error {
	if jobID == "" {
		return newError("INVALID_INPUT", "jobId is required")
	}
	if !s.slot.Release(jobID) {
		return &Error{Code: "NOT_OWNER", Message: "this job does not own the backup slot", Owner: s.slot.Owner()}
	}
	s.maybeClearPendingVault()
	s.wake()
	return nil
}

// SetConditions installs explicit mobile/worker conditions for later rounds.
func (s *Service) SetConditions(c constraints.Conditions, permissionBlocked bool) {
	constraints.SetConditions(c)
	s.mu.Lock()
	s.permBlocked = permissionBlocked
	s.mu.Unlock()
	s.wake()
}

func validateConditionsRequest(batteryPercent *int, charging *bool, network string) (constraints.Conditions, error) {
	if batteryPercent == nil || charging == nil || network == "" {
		return constraints.Conditions{}, newError("INVALID_INPUT", "battery_percent, charging and network are required")
	}
	if *batteryPercent < 0 || *batteryPercent > 100 {
		return constraints.Conditions{}, newError("INVALID_INPUT", "battery_percent must be 0..100")
	}
	switch network {
	case "wifi", "cellular", "ethernet", "offline":
	default:
		return constraints.Conditions{}, newError("INVALID_INPUT", "network must be wifi, cellular, ethernet or offline")
	}
	return constraints.Conditions{
		BatteryPercent: *batteryPercent,
		Charging:       *charging,
		Network:        network,
	}, nil
}

// SetConditionsRequest validates and applies SyncterSchedulerSetConditions.
func (s *Service) SetConditionsRequest(req ConditionsInput) error {
	c, err := validateConditionsRequest(req.BatteryPercent, req.Charging, req.Network)
	if err != nil {
		return err
	}
	perm := false
	if req.PermissionBlocked != nil {
		perm = *req.PermissionBlocked
	}
	s.SetConditions(c, perm)
	return nil
}

func (s *Service) applyRunOnceConditions(req RunOnceConditions) error {
	c, err := validateConditionsRequest(req.BatteryPercent, req.Charging, req.Network)
	if err != nil {
		return err
	}
	perm := false
	if req.PermissionBlocked != nil {
		perm = *req.PermissionBlocked
	}
	s.SetConditions(c, perm)
	return nil
}

func (s *Service) requireStore() (*store.Store, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.store == nil {
		return nil, newError("NOT_CONFIGURED", "service is not configured")
	}
	return s.store, nil
}

// Close stops the service if needed and closes a store it opened itself.
func (s *Service) Close() error {
	s.mu.Lock()
	running := s.running || s.runOnceRunning
	s.mu.Unlock()
	if running {
		_, _ = s.Stop("shutdown")
	}
	// A folder sync that stepped aside into its empty-side wait keeps
	// polling in the background and releases its pair when it ends; wait for
	// it before the store can close. This wait happens outside
	// s.mu, because the pair-end hook takes it.
	s.mu.Lock()
	runner := s.runner
	s.mu.Unlock()
	if runner != nil {
		runner.WaitBackground()
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	for _, old := range s.retiredVaults {
		old.Lock()
	}
	s.retiredVaults = nil
	if s.ownsStore && s.store != nil {
		err := s.store.Close()
		s.store = nil
		s.ownsStore = false
		return err
	}
	return nil
}
