package main

import (
	"fmt"
	"time"

	"charm.land/lipgloss/v2"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	"github.com/spf13/cobra"
)

var pairLimit int

var pairCmd = &cobra.Command{
	Use:   "pair",
	Short: "Inspect scheduled sync pairs",
	Long: `Inspect the configured sync pairs.

Running a pair from the CLI is not available yet; the app runs pairs.`,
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
		if err := requireAppClosed(); err != nil {
			return err
		}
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

// pairSchedule is the schedule column: the type, plus " every Nm" for an
// interval schedule.
func pairSchedule(p store.SyncPair) string {
	if p.ScheduleType == "interval" {
		return fmt.Sprintf("%s every %dm", p.ScheduleType, p.IntervalMinutes)
	}
	return p.ScheduleType
}

func init() {
	pairCmd.AddCommand(pairListCmd, pairShowCmd, pairRunsCmd, pairEnableCmd, pairDisableCmd)
	pairRunsCmd.Flags().IntVar(&pairLimit, "limit", 10, "maximum number of runs to show")
}
