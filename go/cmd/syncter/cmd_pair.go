package main

import (
	"fmt"
	"os"
	"os/signal"
	"strings"
	"syscall"
	"time"

	"charm.land/lipgloss/v2"
	"github.com/SyncterOrg/Syncter/go/internal/foldersync"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	"github.com/spf13/cobra"
)

var pairLimit int

var pairCmd = &cobra.Command{
	Use:   "pair",
	Short: "Inspect and run folder sync pairs",
}

var pairListCmd = &cobra.Command{
	Use:   "list",
	Short: "List sync pairs",
	Args:  cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		st, err := openStore()
		if err != nil {
			return err
		}
		defer st.Close()
		pairs, err := st.SyncPairs()
		if err != nil {
			return err
		}
		if jsonFlag {
			return printJSON(pairs)
		}
		rows := make([][]string, 0, len(pairs))
		for _, p := range pairs {
			rows = append(rows, []string{
				p.Name,
				shortID(p.ID),
				p.Mode,
				pairSchedule(p),
				yesNo(p.Enabled),
				p.Status,
			})
		}
		printTable([]string{"NAME", "ID", "MODE", "SCHEDULE", "ENABLED", "STATUS"}, rows)
		return nil
	},
}

var pairShowCmd = &cobra.Command{
	Use:   "show <pair>",
	Short: "Show one sync pair",
	Args:  cobra.ExactArgs(1),
	RunE: func(cmd *cobra.Command, args []string) error {
		st, err := openStore()
		if err != nil {
			return err
		}
		defer st.Close()
		p, err := st.SyncPair(args[0])
		if err != nil {
			return err
		}
		if jsonFlag {
			return printJSON(p)
		}
		printKV([][2]string{
			{"ID", p.ID},
			{"Name", p.Name},
			{"Repository", p.RepositoryID},
			{"Mode", p.Mode},
			{"Enabled", yesNo(p.Enabled)},
			{"Schedule", pairSchedule(p)},
			{"Status", p.Status},
			{"Sources", compactJSON(p.Sources)},
			{"Destinations", compactJSON(p.Destinations)},
			{"Last run", p.LastRunID},
			{"Updated", time.UnixMilli(p.UpdatedAt).Format("2006-01-02 15:04")},
		})
		return nil
	},
}

var pairRunsCmd = &cobra.Command{
	Use:   "runs <pair>",
	Short: "List recent runs of a sync pair",
	Args:  cobra.ExactArgs(1),
	RunE: func(cmd *cobra.Command, args []string) error {
		st, err := openStore()
		if err != nil {
			return err
		}
		defer st.Close()
		p, err := st.SyncPair(args[0])
		if err != nil {
			return err
		}
		runs, err := st.SyncRuns(p.ID, pairLimit)
		if err != nil {
			return err
		}
		if jsonFlag {
			return printJSON(runs)
		}
		rows := make([][]string, 0, len(runs))
		for _, r := range runs {
			rows = append(rows, []string{
				time.UnixMilli(r.StartedAt).Format("2006-01-02 15:04"),
				r.Status,
				r.TriggerType,
				r.Mode,
				yesNo(r.DryRun),
				r.ErrorMessage,
			})
		}
		printTable([]string{"STARTED", "STATUS", "TRIGGER", "MODE", "DRY-RUN", "ERROR"}, rows)
		return nil
	},
}

var pairEnableCmd = &cobra.Command{
	Use:   "enable <pair>",
	Short: "Enable a sync pair",
	Args:  cobra.ExactArgs(1),
	RunE:  setPairEnabled(true),
}

var pairDisableCmd = &cobra.Command{
	Use:   "disable <pair>",
	Short: "Disable a sync pair",
	Args:  cobra.ExactArgs(1),
	RunE:  setPairEnabled(false),
}

// setPairEnabled builds the RunE for enable and disable.
func setPairEnabled(enabled bool) func(*cobra.Command, []string) error {
	verb := "disabled"
	if enabled {
		verb = "enabled"
	}
	return func(cmd *cobra.Command, args []string) error {
		st, err := openStore()
		if err != nil {
			return err
		}
		defer st.Close()
		p, err := st.SyncPair(args[0])
		if err != nil {
			return err
		}
		if err := st.SetSyncPairEnabled(p.ID, enabled); err != nil {
			return err
		}
		if jsonFlag {
			return printJSON(map[string]any{"id": p.ID, "enabled": enabled})
		}
		lipgloss.Println(okStyle.Render(verb + " " + p.Name))
		return nil
	}
}

var (
	pairRunDryRun     bool
	pairRunResync     bool
	pairRunResyncMode string
)

var pairRunCmd = &cobra.Command{
	Use:   "run <pair>",
	Short: "Run a sync pair now and wait for it to finish",
	Args:  cobra.ExactArgs(1),
	RunE: func(cmd *cobra.Command, args []string) error {
		ctx, stop := signal.NotifyContext(cmd.Context(), os.Interrupt, syscall.SIGTERM)
		defer stop()
		st, err := openStore()
		if err != nil {
			return err
		}
		defer st.Close()
		p, err := st.SyncPair(args[0])
		if err != nil {
			return err
		}
		if err := configureEngine(); err != nil {
			return err
		}
		runner := &foldersync.Runner{Store: st}
		// Only encrypted destinations need the vault (for the crypt key).
		if strings.ToLower(strings.TrimSpace(p.EncryptionMode)) != "none" {
			v, err := unlockVault()
			if err != nil {
				return err
			}
			runner.Vault = v
		}
		prog := newProgressLine()
		runner.OnProgress = func(_ store.SyncRun, data map[string]any) {
			done, _ := data["bytesDone"].(float64)
			total, _ := data["totalBytes"].(float64)
			phase, _ := data["phase"].(string)
			fraction := 0.0
			if total > 0 {
				fraction = done / total
			}
			prog.Update(fraction, phase)
		}
		run, err := runner.Run(ctx, p.ID, foldersync.Options{
			DryRun:     pairRunDryRun,
			Resync:     pairRunResync,
			ResyncMode: pairRunResyncMode,
		})
		prog.Done()
		if err != nil {
			return err
		}
		if jsonFlag {
			if err := printJSON(run); err != nil {
				return err
			}
		} else if run.Status == "success" {
			lipgloss.Println(okStyle.Render("synced " + p.Name))
		} else {
			lipgloss.Println(errorStyle.Render(p.Name + ": " + run.Status))
			if run.ErrorMessage != "" {
				lipgloss.Println(run.ErrorMessage)
			}
		}
		if run.Status != "success" {
			return &engineError{Code: "SYNC_" + strings.ToUpper(run.Status), Message: "sync " + run.Status, ExitCode: 1}
		}
		return nil
	},
}

// pairSchedule is the schedule column: the type, plus " every Nm" for an
// interval schedule.
func pairSchedule(p store.SyncPair) string {
	if p.ScheduleType == "interval" {
		return fmt.Sprintf("%s every %dm", p.ScheduleType, p.IntervalMinutes)
	}
	return p.ScheduleType
}

func init() {
	pairCmd.AddCommand(pairListCmd, pairShowCmd, pairRunCmd, pairRunsCmd, pairEnableCmd, pairDisableCmd)
	pairRunCmd.Flags().BoolVar(&pairRunDryRun, "dry-run", false, "show what would change without changing anything")
	pairRunCmd.Flags().BoolVar(&pairRunResync, "resync", false, "two-way only: rebuild the sync state (needed for the first run)")
	pairRunCmd.Flags().StringVar(&pairRunResyncMode, "resync-mode", "newer", "two-way resync: which side wins when both differ")
	pairRunsCmd.Flags().IntVar(&pairLimit, "limit", 10, "maximum number of runs to show")
}
