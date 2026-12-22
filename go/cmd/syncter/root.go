package main

import (
	"os"

	"github.com/spf13/cobra"
)

// Persistent flag values, shared by every command.
var (
	jsonFlag    bool
	dataDirFlag string
	repoFlag    string
)

func newRootCmd() *cobra.Command {
	root := &cobra.Command{
		Use:           "syncter",
		Short:         "Control Syncter backups from the terminal",
		SilenceUsage:  true,
		SilenceErrors: true,
	}
	root.PersistentFlags().BoolVar(&jsonFlag, "json", false, "print machine-readable JSON")
	root.PersistentFlags().StringVar(&dataDirFlag, "data-dir", "", "Syncter data directory (default: the desktop app's)")
	root.PersistentFlags().StringVarP(&repoFlag, "repo", "r", "", "repository name or id")
	root.PersistentPreRunE = func(cmd *cobra.Command, args []string) error {
		if dataDirFlag != "" {
			return os.Setenv("SYNCTER_DATA_DIR", dataDirFlag)
		}
		return nil
	}
	root.AddCommand(
		versionCmd,
		statusCmd,
		repoCmd,
		snapshotsCmd,
		backupCmd,
		backupsCmd,
		restoreCmd,
		lsCmd,
		callCmd,
		forgetCmd,
		pruneCmd,
		checkCmd,
		unlockCmd,
		statsCmd,
		diffCmd,
		dumpCmd,
		exportCmd,
		copyCmd,
		rewriteCmd,
		webdavCmd,
		keyCmd,
		repairCmd,
		prefsCmd,
		policyCmd,
		pairCmd,
		connectionCmd,
		vaultCmd,
		daemonCmd,
		accountCmd,
		workspaceCmd,
		jobsCmd,
		filesCmd,
		shareCmd,
		installCmd,
	)
	return root
}
