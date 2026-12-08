package main

import (
	"fmt"
	"os"
	"strings"
	"time"

	"charm.land/lipgloss/v2"
	"github.com/spf13/cobra"
)

var snapshotsCmd = &cobra.Command{
	Use:   "snapshots",
	Short: "List snapshots of the selected repository",
	Args:  cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		s, err := openRepo(repoFlag)
		if err != nil {
			return err
		}
		ids, err := s.snapshotIDs()
		if err != nil {
			return err
		}
		sums, err := s.summaries(ids)
		if err != nil {
			return err
		}
		if sums == nil {
			sums = []snapshotSummary{}
		}
		if jsonFlag {
			return printJSON(sums)
		}
		rows := make([][]string, 0, len(sums))
		for _, sum := range sums {
			rows = append(rows, []string{
				shortID(sum.ID),
				formatSnapshotTime(sum.Time),
				sum.Hostname,
				strings.Join(sum.Paths, ", "),
				strings.Join(sum.Tags, ", "),
			})
		}
		printTable([]string{"ID", "TIME", "HOST", "PATHS", "TAGS"}, rows)
		if stderrIsTTY() {
			lipgloss.Fprintln(os.Stderr,
				dimStyle.Render(fmt.Sprintf("%d snapshots", len(sums))))
		}
		return nil
	},
}

// formatSnapshotTime renders an RFC3339 timestamp in local time; unparseable
// input is shown as-is.
func formatSnapshotTime(raw string) string {
	t, err := time.Parse(time.RFC3339, raw)
	if err != nil {
		return raw
	}
	return t.Local().Format("2006-01-02 15:04")
}
