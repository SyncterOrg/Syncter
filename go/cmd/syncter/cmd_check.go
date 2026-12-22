package main

import (
	"encoding/json"
	"errors"
	"fmt"

	"charm.land/lipgloss/v2"
	"github.com/SyncterOrg/Syncter/go/internal/engine"
	"github.com/spf13/cobra"
)

var checkReadData bool

var checkCmd = &cobra.Command{
	Use:   "check",
	Short: "Verify repository consistency",
	Args:  cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		defer cancelOnInterrupt()()
		s, err := openRepo(repoFlag)
		if err != nil {
			return err
		}
		req := s.target()
		req["read_data"] = checkReadData
		data, err := parseEnvelope(engine.ResticCheckAdvancedByBackup(mustJSON(req)))
		if err != nil {
			return err
		}
		var result struct {
			Healthy bool     `json:"healthy"`
			Errors  []string `json:"errors"`
			Hints   []string `json:"hints"`
		}
		if err := json.Unmarshal(data, &result); err != nil {
			return &engineError{
				Code:    "BAD_RESPONSE",
				Message: "invalid check result: " + err.Error(),
			}
		}
		if jsonFlag {
			if err := printJSON(data); err != nil {
				return err
			}
			if !result.Healthy {
				return &silentExitError{code: 1, message: "check found problems"}
			}
			return nil
		}
		if result.Healthy {
			lipgloss.Println(okStyle.Render("repository is healthy"))
			for _, line := range result.Hints {
				lipgloss.Println(dimStyle.Render(line))
			}
			return nil
		}
		lipgloss.Println(errorStyle.Render("repository has errors"))
		for _, line := range result.Errors {
			fmt.Println(line)
		}
		return errors.New("check found problems")
	},
}

func init() {
	checkCmd.Flags().BoolVar(&checkReadData, "read-data", false, "read all pack data, not only metadata")
}
