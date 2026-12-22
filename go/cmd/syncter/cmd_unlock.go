package main

import (
	"encoding/json"
	"fmt"

	"charm.land/lipgloss/v2"
	"github.com/SyncterOrg/Syncter/go/internal/engine"
	"github.com/spf13/cobra"
)

var (
	unlockRemoveAll bool
	unlockYes       bool
)

var unlockCmd = &cobra.Command{
	Use:   "unlock",
	Short: "Remove stale locks from the repository",
	Args:  cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		defer cancelOnInterrupt()()
		if unlockRemoveAll {
			if err := confirmFlag(unlockYes,
				"--remove-all also removes locks held by running operations"); err != nil {
				return err
			}
		}
		s, err := openRepo(repoFlag)
		if err != nil {
			return err
		}
		req := s.target()
		req["remove_all"] = unlockRemoveAll
		req["confirm"] = unlockRemoveAll && unlockYes
		data, err := parseEnvelope(engine.ResticUnlockByBackup(mustJSON(req)))
		if err != nil {
			return err
		}
		if jsonFlag {
			return printJSON(data)
		}
		var result struct {
			Removed uint   `json:"removed"`
			Mode    string `json:"mode"`
		}
		if err := json.Unmarshal(data, &result); err != nil {
			return &engineError{
				Code:    "BAD_RESPONSE",
				Message: "invalid unlock result: " + err.Error(),
			}
		}
		lipgloss.Println(okStyle.Render(
			fmt.Sprintf("removed %d %s lock(s)", result.Removed, result.Mode)))
		return nil
	},
}

func init() {
	unlockCmd.Flags().BoolVar(&unlockRemoveAll, "remove-all", false, "also remove locks held by running operations")
	unlockCmd.Flags().BoolVar(&unlockYes, "yes", false, "confirm removing all locks")
}
