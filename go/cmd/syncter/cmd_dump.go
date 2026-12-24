package main

import (
	"encoding/json"
	"fmt"
	"io"
	"os"
	"path"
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
		snapshotID, err := s.resolveSnapshot(args[0])
		if err != nil {
			return err
		}
		if out != "-" && !dumpForce {
			if _, err := os.Stat(out); err == nil {
				return fmt.Errorf("%s exists; pass --force to overwrite", out)
			}
		}
		if approvalRequest != "" {
			if err := requireInSnapshot(s.target(), snapshotID, args[1], false); err != nil {
				return err
			}
		}
		if err := checkRestoreApproval(approvals, s.Repo.ID, scopeCopyOut, approvalRequest); err != nil {
			return err
		}
		data, err := parseEnvelope(engine.RcloneExtractFileByBackup(snapshotID, snapshotPath(args[1]), s.Repo.ID))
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
		// The engine extracts to a temporary folder. The plain copy goes with the
		// command; the folder only when nothing else is in it.
		defer func() {
			_ = os.Remove(extracted.LocalPath)
			_ = os.Remove(filepath.Dir(extracted.LocalPath))
		}()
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
		if jsonFlag {
			return printJSON(map[string]string{"path": out})
		}
		lipgloss.Println(okStyle.Render("wrote " + out))
		return nil
	},
}

// snapshotPath returns the path of file in a snapshot. On Windows a person types
// C:\Users\me, and a snapshot has /C/Users/me.
func snapshotPath(file string) string {
	if volume := filepath.VolumeName(file); len(volume) == 2 && volume[1] == ':' {
		file = volume[:1] + file[2:]
	}
	return path.Clean("/" + filepath.ToSlash(file))
}

// requireInSnapshot checks that a file is in a snapshot of the backup target
// names, so a mistyped path does not use up an approval. folders accepts a folder
// too.
func requireInSnapshot(target map[string]any, snapshotID, file string, folders bool) error {
	full := snapshotPath(file)
	if full == "/" && folders {
		return requireSnapshot(target, snapshotID)
	}
	dir, name := path.Split(full)
	data, err := parseEnvelope(engine.RcloneListDirAdvancedByBackup(mustJSON(map[string]any{
		"backupId": target["backupId"], "remote": target["remote"], "path": target["path"],
		"snapshot_id": snapshotID, "browse_dir": path.Clean(dir),
	})))
	if err != nil {
		return err
	}
	var listing struct {
		Entries []struct {
			Name string `json:"name"`
			Type string `json:"type"`
		} `json:"entries"`
	}
	if err := json.Unmarshal(data, &listing); err != nil {
		return &engineError{Code: "BAD_RESPONSE", Message: "invalid directory listing: " + err.Error()}
	}
	for _, e := range listing.Entries {
		if e.Name == name && (folders || e.Type == "file") {
			return nil
		}
	}
	if folders {
		return fmt.Errorf("no file or folder %q in this snapshot", file)
	}
	return fmt.Errorf("no file %q in this snapshot", file)
}

// requireSnapshot checks that the backup target names has a snapshot.
func requireSnapshot(target map[string]any, snapshotID string) error {
	_, err := parseEnvelope(engine.RcloneGetSnapshotAdvancedByBackup(mustJSON(map[string]any{
		"backupId": target["backupId"], "remote": target["remote"], "path": target["path"], "snapshot_id": snapshotID,
	})))
	return err
}

func init() {
	dumpCmd.Flags().StringVar(&dumpOut, "out", "", `destination file, "-" for stdout (default: the file's base name)`)
	dumpCmd.Flags().BoolVar(&dumpForce, "force", false, "overwrite an existing destination")
	dumpCmd.Flags().StringVar(&approvalRequest, "approval", "", "approved restore request ID, required for a workspace backup that needs approval")
}
