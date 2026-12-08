package main

import (
	"charm.land/lipgloss/v2"
	"github.com/spf13/cobra"
)

var versionCmd = &cobra.Command{
	Use:   "version",
	Short: "Print the syncter version",
	Args:  cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		if jsonFlag {
			return printJSON(map[string]string{"version": version})
		}
		lipgloss.Println(version)
		return nil
	},
}
