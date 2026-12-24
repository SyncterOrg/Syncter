package main

import (
	"encoding/json"

	"github.com/SyncterOrg/Syncter/go/internal/engine"
	"github.com/spf13/cobra"
)

var lsCmd = &cobra.Command{
	Use:   "ls <snapshot|latest> [dir]",
	Short: "List a directory inside a snapshot",
	Args:  cobra.RangeArgs(1, 2),
	RunE: func(cmd *cobra.Command, args []string) error {
		dir := "/"
		if len(args) == 2 {
			dir = snapshotPath(args[1])
		}
		s, err := openRepo(repoFlag)
		if err != nil {
			return err
		}
		snapshotID, err := s.resolveSnapshot(args[0])
		if err != nil {
			return err
		}
		data, err := parseEnvelope(engine.RcloneListDirByBackup(snapshotID, dir, s.Repo.ID))
		if err != nil {
			return err
		}
		if jsonFlag {
			return printJSON(data)
		}
		var listing struct {
			Entries []struct {
				Name  string `json:"name"`
				Type  string `json:"type"`
				Size  uint64 `json:"size"`
				Mtime string `json:"mtime"`
			} `json:"entries"`
		}
		if err := json.Unmarshal(data, &listing); err != nil {
			return &engineError{
				Code:    "BAD_RESPONSE",
				Message: "invalid directory listing: " + err.Error(),
			}
		}
		rows := make([][]string, 0, len(listing.Entries))
		for _, e := range listing.Entries {
			size := ""
			name := e.Name
			if e.Type == "dir" {
				name += "/"
			} else {
				size = humanBytes(e.Size)
			}
			rows = append(rows, []string{e.Type, size, e.Mtime, name})
		}
		printTable([]string{"TYPE", "SIZE", "MODIFIED", "NAME"}, rows)
		return nil
	},
}
