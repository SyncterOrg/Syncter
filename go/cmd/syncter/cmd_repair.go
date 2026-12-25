package main

import (
	"github.com/SyncterOrg/Syncter/go/internal/engine"
	"github.com/spf13/cobra"
)

var (
	repairReadAllPacks bool
	repairYes          bool
	repairForget       bool
	repairDryRun       bool
)

var repairCmd = &cobra.Command{
	Use:   "repair",
	Short: "Repair the repository index or snapshots",
}

var repairIndexCmd = &cobra.Command{
	Use:   "index",
	Short: "Rebuild the repository index",
	Args:  cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		defer cancelOnInterrupt()()
		if err := confirmFlag(repairYes, "repair index rewrites the repository index"); err != nil {
			return err
		}
		s, err := openRepo(repoFlag)
		if err != nil {
			return err
		}
		req := s.target()
		req["read_all_packs"] = repairReadAllPacks
		req["confirm"] = repairYes
		data, err := parseEnvelope(engine.ResticRepairIndexByBackup(mustJSON(req)))
		if err != nil {
			return err
		}
		return printData(data)
	},
}

var repairSnapshotsCmd = &cobra.Command{
	Use:   "snapshots <snapshot...>",
	Short: "Repair damaged snapshots",
	Args:  cobra.MinimumNArgs(1),
	RunE: func(cmd *cobra.Command, args []string) error {
		defer cancelOnInterrupt()()
		if !repairDryRun {
			what := "repair snapshots rewrites snapshot data"
			if repairForget {
				what += " and removes the damaged originals"
			}
			if err := confirmFlag(repairYes, what); err != nil {
				return err
			}
		}
		s, err := openRepo(repoFlag)
		if err != nil {
			return err
		}
		ids := make([]string, 0, len(args))
		for _, ref := range args {
			id, err := s.resolveSnapshot(ref)
			if err != nil {
				return err
			}
			ids = append(ids, id)
		}
		req := s.target()
		req["snapshot_ids"] = ids
		req["dry_run"] = repairDryRun
		req["forget"] = repairForget
		req["confirm"] = repairYes
		data, err := parseEnvelope(engine.ResticRepairSnapshotsByBackup(mustJSON(req)))
		if err != nil {
			return err
		}
		return printData(data)
	},
}

func init() {
	repairCmd.AddCommand(repairIndexCmd, repairSnapshotsCmd)
	repairIndexCmd.Flags().BoolVar(&repairReadAllPacks, "read-all-packs", false, "read all packs instead of trusting the index")
	repairIndexCmd.Flags().BoolVar(&repairYes, "yes", false, "confirm rewriting the index")
	repairSnapshotsCmd.Flags().BoolVar(&repairForget, "forget", false, "remove the damaged originals too: repaired ones after their new copy is saved, and those that cannot be repaired")
	repairSnapshotsCmd.Flags().BoolVar(&repairDryRun, "dry-run", false, "show what repairing would change")
	repairSnapshotsCmd.Flags().BoolVar(&repairYes, "yes", false, "confirm rewriting snapshot data")
}
