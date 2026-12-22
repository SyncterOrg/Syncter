package main

import (
	"github.com/SyncterOrg/Syncter/go/internal/engine"
	"github.com/spf13/cobra"
)

var diffCmd = &cobra.Command{
	Use:   "diff <snapshot> <snapshot>",
	Short: "Compare two snapshots",
	Args:  cobra.ExactArgs(2),
	RunE: func(cmd *cobra.Command, args []string) error {
		defer cancelOnInterrupt()()
		s, err := openRepo(repoFlag)
		if err != nil {
			return err
		}
		id1, err := s.resolveSnapshot(args[0])
		if err != nil {
			return err
		}
		id2, err := s.resolveSnapshot(args[1])
		if err != nil {
			return err
		}
		req := s.target()
		req["snapshot_id_1"] = id1
		req["snapshot_id_2"] = id2
		data, err := parseEnvelope(engine.RcloneDiffSnapshotsByBackup(mustJSON(req)))
		if err != nil {
			return err
		}
		return printData(data)
	},
}
