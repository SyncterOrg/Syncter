package main

import (
	"os"

	"github.com/spf13/cobra"
)

// Persistent flag values, shared by every command.
var (
	jsonFlag          bool
	dataDirFlag       string
	repoFlag          string
	vaultPasswordFile string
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
	root.PersistentFlags().StringVar(&vaultPasswordFile, "vault-password-file", "", "read the vault password from this file (used only to convert a vault made with a password)")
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
		installCmd,
	)
	return root
}
