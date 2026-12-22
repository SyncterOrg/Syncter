package main

import (
	"errors"
	"fmt"
	"path/filepath"

	"charm.land/lipgloss/v2"
	"github.com/SyncterOrg/Syncter/go/internal/engine"
	"github.com/spf13/cobra"
)

var (
	restoreTarget    string
	restoreOverwrite string
	restoreDryRun    bool
	restoreDelete    bool
	restoreYes       bool
	restoreSparse    bool
)

var restoreCmd = &cobra.Command{
	Use:   "restore <snapshot|latest>",
	Short: "Restore a snapshot into a directory",
	Args:  cobra.ExactArgs(1),
	RunE: func(cmd *cobra.Command, args []string) error {
		defer cancelOnInterrupt()()
		switch restoreOverwrite {
		case "always", "if-changed", "if-newer", "never":
		default:
			return fmt.Errorf(
				"invalid --overwrite %q: use always, if-changed, if-newer or never",
				restoreOverwrite)
		}
		if restoreDelete && !restoreYes {
			return errors.New(
				"--delete removes files in the target that are not in the snapshot; pass --yes to confirm")
		}
		if restoreTarget == "" {
			return errors.New("--target is required")
		}
		dest, err := filepath.Abs(restoreTarget)
		if err != nil {
			return fmt.Errorf("--target: %w", err)
		}
		s, err := openRepo(repoFlag)
		if err != nil {
			return err
		}
		if !restoreDryRun {
			if err := checkRestoreApproval(engineRestoreAccount{}, s.Repo.ID, scopeWholeBackup, approvalRequest); err != nil {
				return err
			}
		}
		snapshotID, err := s.resolveSnapshot(args[0])
		if err != nil {
			return err
		}
		req := s.target()
		req["snapshot_id"] = snapshotID
		req["destination"] = dest
		req["overwrite"] = restoreOverwrite
		req["dry_run"] = restoreDryRun
		req["delete"] = restoreDelete
		req["confirm_delete"] = restoreDelete && restoreYes
		req["sparse"] = restoreSparse
		data, err := parseEnvelope(engine.RcloneRestoreAdvancedByBackup(mustJSON(req)))
		if err != nil {
			return err
		}
		if jsonFlag {
			return printJSON(data)
		}
		lipgloss.Println(okStyle.Render("restored " + shortID(snapshotID) + " to " + dest))
		return nil
	},
}

func init() {
	restoreCmd.Flags().StringVar(&restoreTarget, "target", "", "directory to restore into (required)")
	restoreCmd.Flags().StringVar(&restoreOverwrite, "overwrite", "if-changed", "overwrite policy: always, if-changed, if-newer, never")
	restoreCmd.Flags().BoolVar(&restoreDryRun, "dry-run", false, "show what would be restored")
	restoreCmd.Flags().BoolVar(&restoreDelete, "delete", false, "delete files in the target that are not in the snapshot")
	restoreCmd.Flags().BoolVar(&restoreYes, "yes", false, "confirm destructive operations")
	restoreCmd.Flags().BoolVar(&restoreSparse, "sparse", false, "restore sparse files efficiently")
	restoreCmd.Flags().StringVar(&approvalRequest, "approval", "", "approved restore request ID, required for a workspace backup that needs approval")
}
