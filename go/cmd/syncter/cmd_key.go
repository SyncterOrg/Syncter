package main

import (
	"encoding/json"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/engine"
	"github.com/spf13/cobra"
)

var (
	keyUser string
	keyHost string
	keyYes  bool
)

var keyCmd = &cobra.Command{
	Use:   "key",
	Short: "Manage repository password keys",
	Long: `Manage the repository's restic password keys.

Adding a key creates an extra password that can unlock the repository; it
adds a restic key, and the app keeps using its own key.`,
}

var keyListCmd = &cobra.Command{
	Use:   "list",
	Short: "List repository password keys",
	Args:  cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		s, err := openRepo(repoFlag)
		if err != nil {
			return err
		}
		data, err := parseEnvelope(engine.ResticListKeysByBackup(mustJSON(s.target())))
		if err != nil {
			return err
		}
		if jsonFlag {
			return printJSON(data)
		}
		var wrapped struct {
			Keys []keyInfo `json:"keys"`
		}
		if err := json.Unmarshal(data, &wrapped); err == nil && wrapped.Keys != nil {
			return printKeyTable(wrapped.Keys)
		}
		var flat []keyInfo
		if err := json.Unmarshal(data, &flat); err == nil && flat != nil {
			return printKeyTable(flat)
		}
		return printData(data)
	},
}

var keyAddCmd = &cobra.Command{
	Use:   "add",
	Short: "Add a new repository password key",
	Long: `Add a new repository password key.

Adding a key adds a restic key; the app keeps using its own key.`,
	Args: cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		newPassword, err := readNewSecret("New repository password", "SYNCTER_NEW_REPO_PASSWORD")
		if err != nil {
			return err
		}
		s, err := openRepo(repoFlag)
		if err != nil {
			return err
		}
		// The new password opens the whole backup outside Syncter.
		if err := checkRestoreApproval(approvals, s.Repo.ID, scopeWholeBackup, approvalRequest); err != nil {
			return err
		}
		req := s.target()
		req["new_password"] = newPassword
		req["username"] = keyUser
		req["hostname"] = keyHost
		data, err := parseEnvelope(engine.ResticAddKeyByBackup(mustJSON(req)))
		if err != nil {
			return err
		}
		return printData(data)
	},
}

var keyRemoveCmd = &cobra.Command{
	Use:   "remove <id>",
	Short: "Remove a repository password key",
	Args:  cobra.ExactArgs(1),
	RunE: func(cmd *cobra.Command, args []string) error {
		if err := confirmFlag(keyYes, "removing a key deletes it from the repository"); err != nil {
			return err
		}
		s, err := openRepo(repoFlag)
		if err != nil {
			return err
		}
		req := s.target()
		req["id"] = args[0]
		data, err := parseEnvelope(engine.ResticRemoveKeyByBackup(mustJSON(req)))
		if err != nil {
			return err
		}
		return printData(data)
	},
}

// keyInfo is one row of ResticListKeys, in the repository's own field names.
type keyInfo struct {
	ID       string `json:"id"`
	Current  bool   `json:"current"`
	Username string `json:"username"`
	Hostname string `json:"hostname"`
	Created  string `json:"created"`
}

// printKeyTable renders the key list as a table; created timestamps are
// shown in local time when they parse.
func printKeyTable(keys []keyInfo) error {
	rows := make([][]string, 0, len(keys))
	for _, k := range keys {
		created := k.Created
		if t, err := time.Parse(time.RFC3339Nano, k.Created); err == nil {
			created = t.Local().Format("2006-01-02 15:04")
		}
		current := ""
		if k.Current {
			current = "*"
		}
		rows = append(rows, []string{shortID(k.ID), k.Username, k.Hostname, created, current})
	}
	printTable([]string{"ID", "USER", "HOST", "CREATED", "CURRENT"}, rows)
	return nil
}

func init() {
	keyCmd.AddCommand(keyListCmd, keyAddCmd, keyRemoveCmd)
	keyAddCmd.Flags().StringVar(&keyUser, "user", "", "username stored with the key")
	keyAddCmd.Flags().StringVar(&keyHost, "host", "", "hostname stored with the key")
	keyAddCmd.Flags().StringVar(&approvalRequest, "approval", "", "approved restore request ID, required for a workspace backup that needs approval")
	keyRemoveCmd.Flags().BoolVar(&keyYes, "yes", false, "confirm removing the key")
}
