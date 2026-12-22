package main

import (
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path"
	"path/filepath"
	"time"

	"charm.land/lipgloss/v2"
	"github.com/SyncterOrg/Syncter/go/internal/engine"
	"github.com/spf13/cobra"
)

var (
	exportForce     bool
	copyTo          string
	copyHost        string
	copyTags        []string
	rewriteExcludes []string
)

// followProgress shows on stderr how far a running engine call is. Call the
// returned func when it ends.
func followProgress(read func() (fraction float64, label string)) func() {
	line := newProgressLine()
	stop, stopped := make(chan struct{}), make(chan struct{})
	go func() {
		defer close(stopped)
		tick := time.NewTicker(500 * time.Millisecond)
		defer tick.Stop()
		for {
			select {
			case <-stop:
				line.Done()
				return
			case <-tick.C:
				line.Update(read())
			}
		}
	}()
	return func() {
		close(stop)
		<-stopped
	}
}

func extractProgress() (float64, string) {
	var p struct {
		Files      uint64 `json:"files_finished"`
		FilesTotal uint64 `json:"files_total"`
		Bytes      uint64 `json:"bytes_written"`
		BytesTotal uint64 `json:"bytes_total"`
	}
	data, err := parseEnvelope(engine.RcloneGetExtractProgress())
	if err != nil || json.Unmarshal(data, &p) != nil || p.BytesTotal == 0 {
		return 0, ""
	}
	return float64(p.Bytes) / float64(p.BytesTotal), fmt.Sprintf("%d/%d files, %s", p.Files, p.FilesTotal, humanBytes(p.Bytes))
}

func copyProgress() (float64, string) {
	var p struct {
		Stats struct {
			Bytes  uint64 `json:"bytes"`
			Packs  int    `json:"packs_total"`
			Copied int    `json:"packs_copied"`
		} `json:"stats"`
	}
	data, err := parseEnvelope(engine.ResticCopyProgress())
	if err != nil || json.Unmarshal(data, &p) != nil || p.Stats.Packs == 0 {
		return 0, ""
	}
	return float64(p.Stats.Copied) / float64(p.Stats.Packs), humanBytes(p.Stats.Bytes)
}

var exportCmd = &cobra.Command{
	Use:   "export <snapshot|latest> <file.zip>",
	Short: "Export a whole snapshot as a ZIP file",
	Args:  cobra.ExactArgs(2),
	RunE: func(cmd *cobra.Command, args []string) error {
		defer cancelOnInterrupt()()
		out, err := filepath.Abs(args[1])
		if err != nil {
			return err
		}
		if info, err := os.Stat(out); err == nil && info.IsDir() {
			return fmt.Errorf("%s is a folder; name the ZIP file", args[1])
		} else if err == nil && !exportForce {
			return fmt.Errorf("%s exists; pass --force to overwrite", args[1])
		}
		s, err := openRepo(repoFlag)
		if err != nil {
			return err
		}
		snapshotID, err := s.resolveSnapshot(args[0])
		if err != nil {
			return err
		}
		if err := checkRestoreApproval(approvals, s.Repo.ID, scopeBulkDownload, approvalRequest); err != nil {
			return err
		}
		req := s.target()
		req["snapshot_id"] = snapshotID
		req["output_path"] = out
		stop := followProgress(extractProgress)
		data, err := parseEnvelope(engine.RcloneExportSnapshotArchiveByBackup(mustJSON(req)))
		stop()
		if err != nil {
			return err
		}
		if jsonFlag {
			return printJSON(data)
		}
		lipgloss.Println(okStyle.Render("exported " + shortID(snapshotID) + " to " + out))
		return nil
	},
}

var copyCmd = &cobra.Command{
	Use:   "copy --to <repository> [snapshot...]",
	Short: "Copy snapshots into another backup",
	Long: `Copy snapshots of the selected repository into another one of this computer.
Without snapshots it copies all of them, or those of --host and --tag. Snapshots
that are there already are skipped.`,
	RunE: func(cmd *cobra.Command, args []string) error {
		defer cancelOnInterrupt()()
		if copyTo == "" {
			return errors.New("--to is required (see: syncter repo list)")
		}
		if len(args) > 0 && (copyHost != "" || len(copyTags) > 0) {
			return errors.New("pass snapshot IDs or --host and --tag, not both")
		}
		// The repository opened last is the one the snapshot list comes from.
		to, err := openRepo(copyTo)
		if err != nil {
			return fmt.Errorf("--to: %w", err)
		}
		from, err := openRepo(repoFlag)
		if err != nil {
			return err
		}
		if from.Repo.ID == to.Repo.ID {
			return errors.New("--to names the repository the snapshots are in; name another one")
		}
		ids := make([]string, 0, len(args))
		for _, ref := range args {
			id, err := from.resolveSnapshot(ref)
			if err != nil {
				return err
			}
			ids = append(ids, id)
		}
		if err := checkRestoreApproval(approvals, from.Repo.ID, scopeCopyOut, approvalRequest); err != nil {
			return err
		}
		stop := followProgress(copyProgress)
		data, err := parseEnvelope(engine.ResticCopyByBackups(mustJSON(map[string]any{
			"sourceBackupId": from.Repo.ID, "source_remote": from.Remote, "source_path": from.Repo.Path,
			"destinationBackupId": to.Repo.ID, "destination_remote": to.Remote, "destination_path": to.Repo.Path,
			"snapshot_ids": ids, "host": copyHost, "tags": copyTags,
		})))
		stop()
		if err != nil {
			return err
		}
		var result struct {
			Copied     []json.RawMessage `json:"copied"`
			Skipped    []string          `json:"skipped"`
			Unreadable int               `json:"unreadable_count"`
		}
		if err := json.Unmarshal(data, &result); err != nil {
			return &engineError{Code: "BAD_RESPONSE", Message: "invalid copy result: " + err.Error()}
		}
		if jsonFlag {
			if err := printJSON(data); err != nil {
				return err
			}
		} else {
			lipgloss.Println(okStyle.Render(fmt.Sprintf("copied %d snapshot(s) to %s; %d there already", len(result.Copied), to.Repo.Name, len(result.Skipped))))
		}
		if result.Unreadable > 0 {
			return &silentExitError{code: 3, message: fmt.Sprintf("%d snapshot(s) could not be read and were not copied", result.Unreadable)}
		}
		return nil
	},
}

var rewriteCmd = &cobra.Command{
	Use:   "rewrite <snapshot|latest> --exclude <path>...",
	Short: "Make a copy of a snapshot without some files or folders",
	Long: `Make a copy of a snapshot without some files or folders. The old snapshot stays;
to free its space, remove it with: syncter forget, then: syncter prune.`,
	Args: cobra.ExactArgs(1),
	RunE: func(cmd *cobra.Command, args []string) error {
		defer cancelOnInterrupt()()
		if len(rewriteExcludes) == 0 {
			return errors.New("--exclude is required")
		}
		s, err := openRepo(repoFlag)
		if err != nil {
			return err
		}
		snapshotID, err := s.resolveSnapshot(args[0])
		if err != nil {
			return err
		}
		// The engine takes the full path of each entry and passes over others.
		excludes := make([]string, 0, len(rewriteExcludes))
		for _, p := range rewriteExcludes {
			full := path.Clean("/" + filepath.ToSlash(p))
			if full == "/" {
				return errors.New("--exclude must name a file or folder in the snapshot, not all of it")
			}
			if err := requireInSnapshot(s.target(), snapshotID, full, true); err != nil {
				return err
			}
			excludes = append(excludes, full)
		}
		req := s.target()
		req["snapshot_id"] = snapshotID
		req["exclude_paths"] = excludes
		data, err := parseEnvelope(engine.RcloneRewriteSnapshotByBackup(mustJSON(req)))
		if err != nil {
			return err
		}
		if jsonFlag {
			return printJSON(data)
		}
		var result struct {
			ID string `json:"new_snapshot_id"`
		}
		if err := json.Unmarshal(data, &result); err != nil {
			return &engineError{Code: "BAD_RESPONSE", Message: "invalid rewrite result: " + err.Error()}
		}
		lipgloss.Println(okStyle.Render("made " + shortID(result.ID) + " from " + shortID(snapshotID)))
		return nil
	},
}

func init() {
	exportCmd.Flags().BoolVar(&exportForce, "force", false, "overwrite an existing file")
	copyCmd.Flags().StringVar(&copyTo, "to", "", "repository to copy into, by name or id (required)")
	copyCmd.Flags().StringVar(&copyHost, "host", "", "copy only snapshots of this computer name")
	copyCmd.Flags().StringArrayVar(&copyTags, "tag", nil, "copy only snapshots with this tag (repeatable)")
	rewriteCmd.Flags().StringArrayVar(&rewriteExcludes, "exclude", nil, "full path in the snapshot to leave out (repeatable; see: syncter ls)")
	for _, c := range []*cobra.Command{exportCmd, copyCmd} {
		c.Flags().StringVar(&approvalRequest, "approval", "", "approved restore request ID, required for a workspace backup that needs approval")
	}
}
