package main

import (
	"fmt"
	"os"

	"github.com/SyncterOrg/Syncter/go/internal/appdirs"
	"github.com/SyncterOrg/Syncter/go/internal/instance"
	"github.com/spf13/cobra"
)

// statusInfo is the machine form of `syncter status`. Repositories holds the
// count as an int, or the error text when the database could not be read.
type statusInfo struct {
	DataDir      string `json:"dataDir"`
	Database     string `json:"database"`
	Repositories any    `json:"repositories"`
	Vault        string `json:"vault"`
	AppRunning   bool   `json:"appRunning"`
	Version      string `json:"version"`
}

var statusCmd = &cobra.Command{
	Use:   "status",
	Short: "Show local Syncter status",
	Args:  cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		info := collectStatus()
		if jsonFlag {
			return printJSON(info)
		}
		printKV([][2]string{
			{"data dir", info.DataDir},
			{"database", info.Database},
			{"repositories", fmt.Sprintf("%v", info.Repositories)},
			{"vault", info.Vault},
			{"app running", yesNo(info.AppRunning)},
			{"version", info.Version},
		})
		return nil
	},
}

// collectStatus inspects the local files only: no vault unlock, no engine.
func collectStatus() statusInfo {
	info := statusInfo{
		DataDir: appdirs.DataDir(),
		Version: version,
	}
	if _, err := os.Stat(appdirs.DatabasePath()); err == nil {
		info.Database = "present"
	} else {
		info.Database = "missing"
	}
	if st, err := openStore(); err != nil {
		info.Repositories = err.Error()
	} else {
		repos, listErr := st.Repositories()
		st.Close()
		if listErr != nil {
			info.Repositories = listErr.Error()
		} else {
			info.Repositories = len(repos)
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
