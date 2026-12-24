package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"os"
	"os/signal"
	"path/filepath"
	"syscall"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/appdirs"
	"github.com/SyncterOrg/Syncter/go/internal/constraints"
	"github.com/SyncterOrg/Syncter/go/internal/engine"
	"github.com/SyncterOrg/Syncter/go/internal/foldersync"
	"github.com/SyncterOrg/Syncter/go/internal/instance"
	"github.com/SyncterOrg/Syncter/go/internal/maintenance"
	"github.com/SyncterOrg/Syncter/go/internal/scheduler"
	"github.com/SyncterOrg/Syncter/go/internal/session"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	"github.com/SyncterOrg/Syncter/go/internal/vault"
	"github.com/SyncterOrg/Syncter/go/internal/watch"
	"github.com/spf13/cobra"
)

const (
	alreadyRunningMenuBar          = "Syncter is already running. Open it from the menu bar."
	alreadyRunningNotificationArea = "Syncter is already running. Open it from the notification area."
)

var (
	daemonOnce           bool
	daemonHeadless       bool
	daemonBackupInterval time.Duration
	daemonSyncInterval   time.Duration
)

var daemonCmd = &cobra.Command{
	Use:   "daemon",
	Short: "Run scheduled backups and folder syncs without the app",
	Long: `Start the Syncter app hidden, or run scheduled backups and folder syncs headlessly.

With the desktop app installed, 'syncter daemon' starts it hidden in the menu
bar/notification area and exits; the app runs the schedules. Use
'syncter daemon --headless' on computers without the app or without a display.
--once, --interval, --sync-interval and --data-dir work only with --headless.
Only one process runs schedules: the daemon waits while the Syncter app holds
the scheduler lock, and the app leaves schedules to a running daemon.
The vault opens with this device's key.`,
	Args: cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		if !daemonHeadless {
			// The app has its own data folder and its own clock, so these flags
			// would do nothing there.
			for _, name := range []string{"once", "interval", "sync-interval", "data-dir"} {
				if cmd.Flags().Changed(name) {
					return fmt.Errorf("--%s needs --headless; without it this command only starts the Syncter app", name)
				}
			}
			return launchAppHidden(appdirs.DataDir())
		}
		if daemonBackupInterval < time.Second {
			return fmt.Errorf("--interval must be one second or more (got %s)", daemonBackupInterval)
		}
		logger := log.New(os.Stderr, "syncter daemon: ", log.LstdFlags)
		session.Warnf = func(format string, args ...any) { logger.Printf("warning: "+format, args...) }

		sigCtx, stop := signal.NotifyContext(cmd.Context(), os.Interrupt, syscall.SIGTERM)
		defer stop()
		// The first signal stops the running backup or sync cleanly (its
		// repository lock is released) and marks it interrupted, so it
		// resumes on the next start. A second signal exits at once.
		ctx, shutdown := context.WithCancelCause(cmd.Context())
		defer shutdown(nil)
		go func() {
			<-sigCtx.Done()
			shutdown(foldersync.ErrShutdown)
			stop()
		}()

		v, err := unlockVault()
		if err != nil {
			return err
		}
		st, err := openStore()
		if err != nil {
			return err
		}
		defer st.Close()
		if err := configureEngine(); err != nil {
			return err
		}

		// The account session is kept fresh by this process, so a signed-in
		// computer stays signed in across daemon restarts.
		accountSvc := engine.AccountService()
		dir := appdirs.DataDir()
		release, err := waitForSchedulerLock(ctx, dir, logger)
		if err != nil {
			if ctx.Err() != nil {
				logger.Print("stopping")
				return nil
			}
			return err
		}
		defer release()
		// The desktop drive is served by whichever process holds the scheduler
		// lock; --once runs no server.
		if !daemonOnce {
			engine.DriveLeaseAcquired(dir, appdirs.DatabasePath(), func() *vault.Vault { return v })
			defer engine.DriveLeaseReleased()
			engine.TransfersLeaseAcquired()
			defer engine.TransfersLeaseReleased()
		}

		// The headless daemon and the app share backup.lock through a Slot, so
		// a manual backup in the app never overlaps headless backups,
		// maintenance or folder sync.
		slot := &scheduler.Slot{LockDir: dir}
		queue := &scheduler.Queue{
			Store: st,
			BackupJob: scheduler.ProgressBackupJob(st, 0, nil,
				scheduler.EngineBackupJob(v)),
			AcquireSlot: func(ctx context.Context, job store.SyncJob) (func(), error) {
				return slot.Wait(ctx, "scheduled", job.ID)
			},
			Logf: logger.Printf,
		}
		// Jobs the user paused resume on this start, as they do in the app.
		if err := queue.ResumePaused(); err != nil {
			return err
		}
		if _, err := st.PruneHistory(time.Now().Add(-scheduler.HistoryKept)); err != nil {
			logger.Printf("clean up the history: %v", err)
		}
		runner := &foldersync.Runner{Store: st, Vault: v}
		// A folder sync that stepped aside into its empty-side wait keeps
		// polling in the background; it must finish before the store closes
		// Registered after st.Close, so it runs first.
		defer runner.WaitBackground()
		maint := &maintenance.Runner{
			Store: st,
			Ops:   maintenance.EngineOps(v),
			Allowed: func(policy json.RawMessage) bool {
				_, blocked := constraints.FromPolicy(policy).Blocked()
				return !blocked
			},
			Logf: logger.Printf,
		}
		// File-change triggers: created unless --once, where one round
		// runs and exits. A failed watcher only disables the triggers —
		// the periodic round stays the fallback.
		var trig *scheduler.Triggers
		var wake chan struct{}
		if !daemonOnce && scheduler.FileWatchersSupported() {
			wakeCh := make(chan struct{}, 1)
			notify := func() {
				select {
				case wakeCh <- struct{}{}:
				default: // a wake is already pending
				}
			}
			trig = scheduler.NewTriggers(st, queue, runner, logger.Printf, notify)
			w, err := watch.NewWithChanges(trig.OnChange, logger.Printf)
			if err != nil {
				logger.Printf("file change triggers disabled: %v", err)
				trig = nil
			} else {
				defer w.Close()
				home, _ := os.UserHomeDir()
				w.Ignore(
					appdirs.DataDir(),
					appdirs.CacheDir(),
					engine.TempDir(),
					// The macOS app's container holds its own caches.
					filepath.Join(home, "Library/Containers", appdirs.AppID),
				)
				trig.SetWatcher(w)
				wake = wakeCh
			}
		}

		// failed counts what went wrong outside the jobs that count their own failures.
		failed, recovered := 0, false
		var lastSync time.Time
		var lastAccountRefresh time.Time
		var lastTeamSync time.Time
		// An absolute deadline: a wake runs an extra round but never
		// postpones the periodic one.
		nextRound := time.Now().Add(daemonBackupInterval)
		// waitRound sleeps until the next round. It is false when the daemon stops.
		waitRound := func() bool {
			select {
			case <-ctx.Done():
				logger.Print("stopping")
				return false
			case <-wake:
				trig.Drain(ctx)
			case <-time.After(time.Until(nextRound)):
				nextRound = time.Now().Add(daemonBackupInterval)
			}
			return true
		}
		for {
			// Keys the app added or removed since the last round must be
			// watched; pending changes run right away.
			if trig != nil {
				if err := trig.Reconcile(); err != nil && ctx.Err() == nil {
					logger.Printf("file triggers: %v", err)
				}
				trig.Drain(ctx)
			}
			recoverOrphans(dir, st, &recovered, logger.Printf)
			// Keys the app added since the last round must be visible.
			if err := v.Refresh(); err != nil {
				if daemonOnce {
					return err
				}
				// One failed read must not end the scheduled work for good.
				logger.Printf("read the vault: %v; trying again on the next round", err)
				if !waitRound() {
					return nil
				}
				continue
			}
			if time.Since(lastAccountRefresh) >= accountRefreshEvery {
				lastAccountRefresh = time.Now()
				refreshAccountSession(accountSvc, logger.Printf)
			}
			if now := time.Now(); accountPassDue(lastTeamSync, now) {
				lastTeamSync = now
				syncAccountPass(accountSvc, logger.Printf)
			}
			if err := queue.Evaluate(ctx); err != nil && ctx.Err() == nil {
				failed++
				logger.Printf("scheduled backups: %v", err)
			}
			if err := runDaemonMaintenance(ctx, slot, maint); err != nil {
				if ctx.Err() == nil && !errors.Is(err, scheduler.ErrDeferred) {
					failed++
					logger.Printf("maintenance: %v", err)
				}
			}
			runDue, now := runner.RunDueIntervals, time.Now()
			if now.Sub(lastSync) >= daemonSyncInterval {
				lastSync, runDue = now, runner.RunDue
			}
			// Folder sync does not touch the restic repository and takes no
			// backup slot, matching the app's in-process folder sync. Due
			// backups go on beside it.
			ran, errs := 0, []error(nil)
			scheduler.RunFolderRound(func() {
				if trig != nil {
					trig.DrainPairs(ctx)
				}
				ran, errs = runDue(ctx, now)
			}, wake, daemonBackupInterval, func() {
				if ctx.Err() != nil || v.Refresh() != nil {
					return
				}
				if trig != nil {
					trig.Drain(ctx)
				}
				if err := queue.EvaluateTriggers(ctx, "scheduled"); err != nil && ctx.Err() == nil {
					failed++
					logger.Printf("scheduled backups: %v", err)
				}
			})
			for _, err := range errs {
				logger.Printf("folder sync %v", err)
			}
			if ran > 0 {
				logger.Printf("ran %d folder syncs", ran)
			}
			if daemonOnce {
				// cron and systemd only see the exit code. A stop is not a failure.
				failed += len(errs) + runner.WaitBackground() + queue.Failed + maint.Failed
				if failed > 0 && ctx.Err() == nil {
					return fmt.Errorf("%d of the scheduled runs failed; the lines above say why", failed)
				}
				return nil
			}
			if !waitRound() {
				return nil
			}
		}
	},
}

// runDaemonMaintenance holds the backup slot around maintenance so an app
// manual backup cannot overlap check/forget/prune on the same repository. The
// release is deferred so a panic cannot leak the lock.
func runDaemonMaintenance(ctx context.Context, slot *scheduler.Slot, maint *maintenance.Runner) error {
	release, err := slot.Wait(ctx, "maintenance", "maintenance")
	if err != nil {
		return err
	}
	defer release()
	return maint.Evaluate(ctx)
}

// waitForSchedulerLock takes scheduler.lock, waiting while the app or
// another daemon holds it. With --once a held lock is an error instead.
func waitForSchedulerLock(ctx context.Context, dir string, logger *log.Logger) (func(), error) {
	waiting := false
	for {
		release, err := instance.AcquireFile(dir, instance.SchedulerLockFile)
		if err == nil {
			if waiting {
				logger.Print("scheduler lock acquired")
			}
			return release, nil
		}
		if !errors.Is(err, instance.ErrHeld) {
			return nil, err
		}
		if daemonOnce {
			return nil, errors.New("the Syncter app or another daemon is running schedules now")
		}
		if !waiting {
			logger.Print("the Syncter app or another daemon runs schedules; waiting")
			waiting = true
		}
		select {
		case <-ctx.Done():
			return nil, ctx.Err()
		case <-time.After(30 * time.Second):
		}
	}
}

func init() {
	daemonCmd.Flags().BoolVar(&daemonHeadless, "headless", false, "run without the app (servers, SSH, or no desktop app installed)")
	daemonCmd.Flags().BoolVar(&daemonOnce, "once", false, "run due work once and exit, with code 1 when a run failed (for cron or systemd timers)")
	daemonCmd.Flags().DurationVar(&daemonBackupInterval, "interval", time.Minute, "how often to check for due work")
	daemonCmd.Flags().DurationVar(&daemonSyncInterval, "sync-interval", 15*time.Minute, "how often to check folder pairs that sync when files change")
}

// recoverOrphans queues jobs again that a crash left 'active'; they would hold
// back every later backup of their location. The daemon's own jobs are never
// active between rounds. While the app is open one may be the app's, so then
// only the first round after a start recovers, and only when no process holds
// the backup slot. done remembers that.
func recoverOrphans(dir string, st *store.Store, done *bool, logf func(format string, args ...any)) {
	if instance.Held(dir) && (*done || instance.HeldFile(dir, instance.BackupLockFile)) {
		return
	}
	n, err := st.RecoverOrphanedSyncJobs()
	if err != nil {
		logf("recover orphaned jobs: %v", err)
		return
	}
	*done = true
	if n > 0 {
		logf("re-queued %d interrupted jobs", n)
	}
}
