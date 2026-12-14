package main

import (
	"context"
	"encoding/json"
	"errors"
	"log"
	"os"
	"os/signal"
	"path/filepath"
	"syscall"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/appdirs"
	"github.com/SyncterOrg/Syncter/go/internal/constraints"
	"github.com/SyncterOrg/Syncter/go/internal/foldersync"
	"github.com/SyncterOrg/Syncter/go/internal/instance"
	"github.com/SyncterOrg/Syncter/go/internal/maintenance"
	"github.com/SyncterOrg/Syncter/go/internal/scheduler"
	"github.com/SyncterOrg/Syncter/go/internal/session"
	"github.com/SyncterOrg/Syncter/go/internal/watch"
	"github.com/spf13/cobra"
)

var (
	daemonOnce           bool
	daemonBackupInterval time.Duration
	daemonSyncInterval   time.Duration
)

var daemonCmd = &cobra.Command{
	Use:   "daemon",
	Short: "Run scheduled backups and folder syncs without the app",
	Long: `Run scheduled backups and folder syncs without the desktop app.

Only one process runs schedules: the daemon waits while the Syncter app
holds the scheduler lock, and the app leaves schedules to a running daemon.
The vault password comes from SYNCTER_VAULT_PASSWORD, --vault-password-file
or a prompt at start.`,
	Args: cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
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

		dir := appdirs.DataDir()
		release, err := waitForSchedulerLock(ctx, dir, logger)
		if err != nil {
			return err
		}
		defer release()

		queue := &scheduler.Queue{Store: st, Backup: scheduler.EngineBackup(st, v), Logf: logger.Printf}
		runner := &foldersync.Runner{Store: st, Vault: v}
		maint := &maintenance.Runner{
			Store: st,
			Ops:   maintenance.EngineOps(st, v),
			Allowed: func(policy json.RawMessage) bool {
				_, blocked := constraints.FromPolicy(policy).Blocked()
				return !blocked
			},
			Logf: logger.Printf,
		}
		// File-change triggers: created unless --once, where one round
		// runs and exits. A failed watcher only disables the triggers —
		// the periodic round stays the fallback.
		var trig *triggers
		var wake <-chan struct{}
		if !daemonOnce {
			trig = newTriggers(st, queue, runner, logger.Printf)
			w, err := watch.New(trig.onChange, logger.Printf)
			if err != nil {
				logger.Printf("file change triggers disabled: %v", err)
				trig = nil
			} else {
				defer w.Close()
				home, _ := os.UserHomeDir()
				w.Ignore(
					appdirs.DataDir(),
					appdirs.CacheDir(),
					filepath.Join(os.TempDir(), "syncter-restic"),
					// The macOS app's container holds its own caches.
					filepath.Join(home, "Library/Containers", appdirs.AppID),
				)
				trig.watcher = w
				wake = trig.wake
			}
		}

		var lastSync time.Time
		// An absolute deadline: a wake runs an extra round but never
		// postpones the periodic one.
		nextRound := time.Now().Add(daemonBackupInterval)
		for {
			// Keys the app added or removed since the last round must be
			// watched; pending changes run right away.
			if trig != nil {
				if err := trig.reconcile(); err != nil && ctx.Err() == nil {
					logger.Printf("file triggers: %v", err)
				}
				trig.drain(ctx)
			}
			// The daemon's own jobs are never 'active' between rounds, so an
			// active job left while the app is closed was orphaned by a crash.
			if !instance.Held(dir) {
				if n, err := st.RecoverOrphanedSyncJobs(); err != nil {
					logger.Printf("recover orphaned jobs: %v", err)
				} else if n > 0 {
					logger.Printf("re-queued %d interrupted jobs", n)
				}
			}
			// Keys the app added since the last round must be visible.
			if err := v.Refresh(); err != nil {
				return err
			}
			if err := queue.Evaluate(ctx); err != nil && ctx.Err() == nil {
				logger.Printf("scheduled backups: %v", err)
			}
			if err := maint.Evaluate(ctx); err != nil && ctx.Err() == nil {
				logger.Printf("maintenance: %v", err)
			}
			if now := time.Now(); now.Sub(lastSync) >= daemonSyncInterval {
				lastSync = now
				ran, errs := runner.RunDue(ctx, now)
				for _, err := range errs {
					logger.Printf("folder sync %v", err)
				}
				if ran > 0 {
					logger.Printf("ran %d folder syncs", ran)
				}
			}
			if daemonOnce {
				return nil
			}
			select {
			case <-ctx.Done():
				logger.Print("stopping")
				return nil
			case <-wake:
				trig.drain(ctx)
			case <-time.After(time.Until(nextRound)):
				nextRound = time.Now().Add(daemonBackupInterval)
			}
		}
	},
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
	daemonCmd.Flags().BoolVar(&daemonOnce, "once", false, "run due work once and exit (for cron or systemd timers)")
	daemonCmd.Flags().DurationVar(&daemonBackupInterval, "interval", time.Minute, "how often to check for due work")
	daemonCmd.Flags().DurationVar(&daemonSyncInterval, "sync-interval", 15*time.Minute, "how often to run due folder syncs")
}
