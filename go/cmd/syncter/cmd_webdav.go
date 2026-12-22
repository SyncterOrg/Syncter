package main

import (
	"context"
	"encoding/json"
	"fmt"
	"net/url"
	"os"

	"charm.land/lipgloss/v2"
	"github.com/SyncterOrg/Syncter/go/internal/engine"
	"github.com/spf13/cobra"
)

var webdavCmd = &cobra.Command{
	Use:   "webdav",
	Short: "Browse the snapshots of a repository over WebDAV, until Ctrl-C",
	Long: `Browse the snapshots of a repository over WebDAV. Only this computer can open the
address, and nobody can change files there. The address holds a token that opens
the backup: keep it to yourself. The server stops with the command.`,
	Args: cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		ctx, stop := interruptContext(cmd.Context())
		defer stop()
		s, err := openRepo(repoFlag)
		if err != nil {
			return err
		}
		// Every file of the backup can be copied from there.
		if err := checkRestoreApproval(approvals, s.Repo.ID, scopeWholeBackup, approvalRequest); err != nil {
			return err
		}
		return serveWebDAV(ctx, s)
	},
}

// serveWebDAV serves the snapshots of s and prints the address until ctx ends.
func serveWebDAV(ctx context.Context, s *repoSession) error {
	data, err := parseEnvelope(engine.WebDAVStartByBackup(mustJSON(s.target())))
	if err != nil {
		return err
	}
	defer engine.WebDAVStop()
	var started struct {
		URL   string `json:"url"`
		Token string `json:"token"`
	}
	if err := json.Unmarshal(data, &started); err != nil {
		return &engineError{Code: "BAD_RESPONSE", Message: "invalid WebDAV address"}
	}
	address := started.URL + "?token=" + url.QueryEscape(started.Token)
	if jsonFlag {
		if err := printJSON(map[string]string{"url": address}); err != nil {
			return err
		}
	} else {
		fmt.Println(address)
		lipgloss.Fprintln(os.Stderr, dimStyle.Render("Press Ctrl-C to stop."))
	}
	<-ctx.Done()
	return nil
}

func init() {
	webdavCmd.Flags().StringVar(&approvalRequest, "approval", "", "approved restore request ID, required for a workspace backup that needs approval")
}
