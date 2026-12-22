package main

import (
	"github.com/SyncterOrg/Syncter/go/internal/engine"
	"github.com/spf13/cobra"
)

var (
	pruneMaxUnused    string
	pruneDryRun       bool
	pruneRepackUncomp bool
)

var pruneCmd = &cobra.Command{
	Use:   "prune",
	Short: "Reclaim unused space in the repository",
	Args:  cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		defer cancelOnInterrupt()()
		s, err := openRepo(repoFlag)
		if err != nil {
			return err
		}
		req := s.target()
		req["unused_percent"] = pruneMaxUnused
		req["dry_run"] = pruneDryRun
		req["repack_uncompressed"] = pruneRepackUncomp
		data, err := parseEnvelope(engine.ResticPruneAdvancedByBackup(mustJSON(req)))
		if err != nil {
			return err
		}
		return printData(data)
	},
}

func init() {
	pruneCmd.Flags().StringVar(&pruneMaxUnused, "max-unused", "", `max unused space after pruning, e.g. "5%"`)
	pruneCmd.Flags().BoolVar(&pruneDryRun, "dry-run", false, "show what pruning would do")
	pruneCmd.Flags().BoolVar(&pruneRepackUncomp, "repack-uncompressed", false, "repack uncompressed data")
}
