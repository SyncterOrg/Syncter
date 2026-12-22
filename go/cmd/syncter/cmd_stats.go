package main

import (
	"github.com/SyncterOrg/Syncter/go/internal/engine"
	"github.com/spf13/cobra"
)

var statsCmd = &cobra.Command{
	Use:   "stats",
	Short: "Show repository statistics",
	Args:  cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		defer cancelOnInterrupt()()
		s, err := openRepo(repoFlag)
		if err != nil {
			return err
		}
		data, err := parseEnvelope(engine.RcloneGetRepoStatsByBackup(mustJSON(s.target())))
		if err != nil {
			return err
		}
		return printData(data)
	},
}
