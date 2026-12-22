package main

import (
	"encoding/json"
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
	restoreInclude   []string
)

var restoreCmd = &cobra.Command{
	Use:   "restore <snapshot|latest>",
	Short: "Restore a snapshot, or chosen files and folders of it, into a directory",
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
		snapshotID, err := s.resolveSnapshot(args[0])
		if err != nil {
			return err
		}
		scope := scopeWholeBackup
		if len(restoreInclude) > 0 {
			scope = scopeItems
		}
		for _, p := range restoreInclude {
			if err := requireInSnapshot(s.target(), snapshotID, p, true); err != nil {
				return err
			}
		}
		if !restoreDryRun {
			if err := checkRestoreApproval(approvals, s.Repo.ID, scope, approvalRequest); err != nil {
				return err
			}
		}
		req := s.target()
		req["snapshot_id"] = snapshotID
		req["destination"] = dest
		req["overwrite"] = restoreOverwrite
		req["dry_run"] = restoreDryRun
		req["delete"] = restoreDelete
		req["confirm_delete"] = restoreDelete && restoreYes
		req["sparse"] = restoreSparse
		req["include_paths"] = restoreInclude
		data, err := parseEnvelope(engine.RcloneRestoreAdvancedByBackup(mustJSON(req)))
		if err != nil {
			return err
		}
		verb := "restored "
		if restoreDryRun {
			verb = "would restore "
		}
		return printRestored(data, verb+shortID(snapshotID)+" to "+dest)
	},
}

// printRestored prints the result of a restore. One that could not write every
// file never reads as restored: it lists the files and exits 3.
func printRestored(data json.RawMessage, done string) error {
	var result struct {
		Status      string `json:"status"`
		FailedCount int    `json:"failed_count"`
		FailedFiles []struct {
			Path   string `json:"path"`
			Reason string `json:"reason"`
		} `json:"failed_files"`
	}
	_ = json.Unmarshal(data, &result)
	incomplete := result.Status == "incomplete"
	if jsonFlag {
		if err := printJSON(data); err != nil {
			return err
		}
	} else if !incomplete {
		lipgloss.Println(okStyle.Render(done))
	} else {
		lipgloss.Println(errorStyle.Render(fmt.Sprintf("%d file(s) could not be restored", result.FailedCount)))
		for _, file := range result.FailedFiles {
			lipgloss.Println(dimStyle.Render(fmt.Sprintf("not restored %s (%s)", file.Path, file.Reason)))
		}
		if more := result.FailedCount - len(result.FailedFiles); more > 0 {
			lipgloss.Println(dimStyle.Render(fmt.Sprintf("... and %d more", more)))
		}
	}
	if incomplete {
		return &silentExitError{code: 3, message: fmt.Sprintf("%d file(s) not restored", result.FailedCount)}
	}
	return nil
}

func init() {
	restoreCmd.Flags().StringVar(&restoreTarget, "target", "", "directory to restore into (required)")
	restoreCmd.Flags().StringArrayVar(&restoreInclude, "include", nil, "restore only this file or folder of the snapshot (repeatable; see: syncter ls)")
	restoreCmd.Flags().StringVar(&restoreOverwrite, "overwrite", "if-changed", "overwrite policy: always, if-changed, if-newer, never")
	restoreCmd.Flags().BoolVar(&restoreDryRun, "dry-run", false, "show what would be restored")
	restoreCmd.Flags().BoolVar(&restoreDelete, "delete", false, "delete files in the target that are not in the snapshot")
	restoreCmd.Flags().BoolVar(&restoreYes, "yes", false, "confirm destructive operations")
	restoreCmd.Flags().BoolVar(&restoreSparse, "sparse", false, "restore sparse files efficiently")
	restoreCmd.Flags().StringVar(&approvalRequest, "approval", "", "approved restore request ID, required for a workspace backup that needs approval")
}
