package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"io"
	"os"
	"text/tabwriter"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/engine"
	"github.com/SyncterOrg/Syncter/go/internal/keystore"
	"github.com/SyncterOrg/Syncter/go/internal/session"
	"github.com/spf13/cobra"
)

var backupsCmd = &cobra.Command{
	Use:   "backups",
	Short: "List the backups in your account, including other devices'",
	Long: `List the backups kept in your account. This computer's backups come first,
then the backups of your other devices. Each row shows the last run. The list
holds no keys, passwords or logins.`,
	Args: cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		if _, err := unlockVault(); err != nil {
			return err
		}
		data, err := session.ParseEnvelope(engine.KeyStoreBackupsList("{}"))
		if err != nil {
			return err
		}
		return renderBackups(os.Stdout, data, jsonFlag)
	},
}

// renderBackups writes the list from KeyStoreBackupsList. asJSON writes the
// export's data as indented JSON; otherwise it writes one table per group.
func renderBackups(w io.Writer, data json.RawMessage, asJSON bool) error {
	if asJSON {
		var buf bytes.Buffer
		if err := json.Indent(&buf, data, "", "  "); err != nil {
			return err
		}
		buf.WriteByte('\n')
		_, err := w.Write(buf.Bytes())
		return err
	}
	var out struct {
		Backups []keystore.BackupEntry `json:"backups"`
	}
	if err := json.Unmarshal(data, &out); err != nil {
		return err
	}
	if len(out.Backups) == 0 {
		_, err := fmt.Fprintln(w, "No backups in your account.")
		return err
	}
	var mine, others []keystore.BackupEntry
	for _, b := range out.Backups {
		if b.ThisDevice {
			mine = append(mine, b)
		} else {
			others = append(others, b)
		}
	}
	if len(mine) > 0 {
		if err := writeBackupGroup(w, "This device", mine); err != nil {
			return err
		}
	}
	if len(others) > 0 {
		if err := writeBackupGroup(w, "On other devices", others); err != nil {
			return err
		}
	}
	return nil
}

// writeBackupGroup writes one titled table of backups.
func writeBackupGroup(w io.Writer, title string, list []keystore.BackupEntry) error {
	if _, err := fmt.Fprintln(w, title); err != nil {
		return err
	}
	tw := tabwriter.NewWriter(w, 0, 0, 2, ' ', 0)
	fmt.Fprintln(tw, "NAME\tID\tDEVICE\tSTORAGE\tPATH\tLAST RUN")
	for _, b := range list {
		name := b.Name
		if name == "" {
			name = "(unnamed)"
		}
		fmt.Fprintf(tw, "%s\t%s\t%s\t%s\t%s\t%s\n",
			name, shortID(b.ID), b.OwnerDeviceName, shortID(b.Storage), b.Path, lastRunText(b.LastStatus))
	}
	if err := tw.Flush(); err != nil {
		return err
	}
	_, err := fmt.Fprintln(w)
	return err
}

// lastRunText shows a backup's last run as time and result, or "never".
func lastRunText(st *keystore.LastStatus) string {
	if st == nil {
		return "never"
	}
	return time.UnixMilli(st.At).Local().Format("2006-01-02 15:04") + " " + st.Result
}
