package main

import (
	"time"

	"github.com/spf13/cobra"
)

var connectionCmd = &cobra.Command{
	Use:   "connection",
	Short: "Inspect cloud connections",
}

var connectionListCmd = &cobra.Command{
	Use:     "list",
	Aliases: []string{"ls"},
	Short:   "List cloud connections",
	Args:    cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		st, err := openStore()
		if err != nil {
			return err
		}
		defer st.Close()
		conns, err := st.Connections()
		if err != nil {
			return err
		}
		if jsonFlag {
			return printJSON(conns)
		}
		rows := make([][]string, 0, len(conns))
		for _, c := range conns {
			rows = append(rows, []string{
				c.ID,
				c.DisplayName,
				c.Provider,
				formatMillis(c.CreatedAt),
				formatMillis(c.UpdatedAt),
			})
		}
		printTable([]string{"ID", "NAME", "PROVIDER", "CREATED", "UPDATED"}, rows)
		return nil
	},
}

// formatMillis formats a Unix millisecond timestamp; 0 means unset.
func formatMillis(ms int64) string {
	if ms == 0 {
		return "-"
	}
	return time.UnixMilli(ms).Format("2006-01-02 15:04")
}

func init() {
	connectionCmd.AddCommand(connectionListCmd)
}
