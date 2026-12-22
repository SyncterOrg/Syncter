package main

import (
	"errors"
	"fmt"
	"os"

	"github.com/SyncterOrg/Syncter/go/internal/appdirs"
	"github.com/SyncterOrg/Syncter/go/internal/instance"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	"github.com/spf13/cobra"
)

// statusInfo is the machine form of `syncter status`. Error says why the
// database could not be read; Repositories is 0 then.
type statusInfo struct {
	DataDir      string `json:"dataDir"`
	Database     string `json:"database"`
	Repositories int    `json:"repositories"`
	Vault        string `json:"vault"`
	AppRunning   bool   `json:"appRunning"`
	Version      string `json:"version"`
	Error        string `json:"error,omitempty"`
}

var statusCmd = &cobra.Command{
	Use:   "status",
	Short: "Show local Syncter status",
	Args:  cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		info := collectStatus()
		if jsonFlag {
			if err := printJSON(info); err != nil {
				return err
			}
			if info.Error != "" {
				return &silentExitError{code: 1, message: info.Error}
			}
			return nil
		}
		repositories := fmt.Sprint(info.Repositories)
		if info.Error != "" {
			repositories = "unknown"
		}
		printKV([][2]string{
			{"data dir", info.DataDir},
			{"database", info.Database},
			{"repositories", repositories},
			{"vault", info.Vault},
			{"app running", yesNo(info.AppRunning)},
			{"version", info.Version},
		})
		if info.Error != "" {
			return errors.New(info.Error)
		}
		return nil
	},
}

// collectStatus inspects the local files only: no vault unlock, no engine.
func collectStatus() statusInfo {
	info := statusInfo{
		DataDir: appdirs.DataDir(),
		Version: version,
	}
	// store.Open never makes a database, and nothing is written here.
	if _, err := os.Stat(appdirs.DatabasePath()); err != nil {
		info.Database = "missing"
	} else {
		info.Database = "present"
		st, err := store.Open(appdirs.DatabasePath())
		if err == nil {
			var repos []store.Repository
			repos, err = st.Repositories()
			info.Repositories = len(repos)
			st.Close()
		}
		if err != nil {
			info.Error = err.Error()
		}
	}
	if _, err := os.Stat(appdirs.VaultPath()); err == nil {
		info.Vault = "present"
	} else {
		info.Vault = "missing"
	}
	info.AppRunning = instance.Held(info.DataDir)
	return info
}
