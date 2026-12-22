package main

import (
	"encoding/json"
	"fmt"
	"io"
	"os"
	"path/filepath"

	"charm.land/lipgloss/v2"
	"github.com/SyncterOrg/Syncter/go/internal/engine"
	"github.com/spf13/cobra"
)

var (
	dumpOut   string
	dumpForce bool
)

var dumpCmd = &cobra.Command{
	Use:   "dump <snapshot> <path-in-snapshot>",
	Short: "Extract one file from a snapshot",
	Args:  cobra.ExactArgs(2),
	RunE: func(cmd *cobra.Command, args []string) error {
		defer cancelOnInterrupt()()
		out := dumpOut
		if out == "" {
			out = filepath.Base(args[1])
		}
		s, err := openRepo(repoFlag)
		if err != nil {
			return err
		}
		if err := checkRestoreApproval(engineRestoreAccount{}, s.Repo.ID, scopeCopyOut, approvalRequest); err != nil {
			return err
		}
		snapshotID, err := s.resolveSnapshot(args[0])
		if err != nil {
			return err
		}
		data, err := parseEnvelope(engine.RcloneExtractFileByBackup(snapshotID, args[1], s.Repo.ID))
		if err != nil {
			return err
		}
		var extracted struct {
			LocalPath string `json:"local_path"`
		}
		if err := json.Unmarshal(data, &extracted); err != nil {
			return &engineError{
				Code:    "BAD_RESPONSE",
				Message: "invalid extract result: " + err.Error(),
			}
		}
		src, err := os.Open(extracted.LocalPath)
		if err != nil {
			return fmt.Errorf("open extracted file: %w", err)
		}
		defer src.Close()

		if out == "-" {
			if _, err := io.Copy(os.Stdout, src); err != nil {
				return fmt.Errorf("write to stdout: %w", err)
			}
			return nil
		}
		if _, err := os.Stat(out); err == nil && !dumpForce {
			return fmt.Errorf("%s exists; pass --force to overwrite", out)
		}
		dst, err := os.OpenFile(out, os.O_WRONLY|os.O_CREATE|os.O_TRUNC, 0o600)
		if err != nil {
			return fmt.Errorf("create %s: %w", out, err)
		}
		if _, err := io.Copy(dst, src); err != nil {
			dst.Close()
			return fmt.Errorf("write %s: %w", out, err)
		}
		if err := dst.Close(); err != nil {
			return fmt.Errorf("write %s: %w", out, err)
		}
		if err := os.Chmod(out, 0o644); err != nil {
			return fmt.Errorf("chmod %s: %w", out, err)
		}
		if jsonFlag {
			return printJSON(map[string]string{"path": out})
		}
		lipgloss.Println(okStyle.Render("wrote " + out))
		return nil
	},
}

func init() {
	dumpCmd.Flags().StringVar(&dumpOut, "out", "", `destination file, "-" for stdout (default: the file's base name)`)
	dumpCmd.Flags().BoolVar(&dumpForce, "force", false, "overwrite an existing destination")
	dumpCmd.Flags().StringVar(&approvalRequest, "approval", "", "approved restore request ID, required for a workspace backup that needs approval")
}
