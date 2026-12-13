package main

import (
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"os/signal"
	"path/filepath"
	"syscall"
	"time"

	"charm.land/lipgloss/v2"
	"github.com/SyncterOrg/Syncter/go/internal/engine"
	"github.com/spf13/cobra"
)

var (
	backupTags            []string
	backupExcludes        []string
	backupDryRun          bool
	backupSkipIfUnchanged bool
	backupCompression     string
)

var backupCmd = &cobra.Command{
	Use:   "backup [paths...]",
	Short: "Create a snapshot of the given paths",
	Args:  cobra.MinimumNArgs(1),
	RunE: func(cmd *cobra.Command, args []string) error {
		switch backupCompression {
		case "", "auto", "off", "max":
		default:
			return fmt.Errorf(
				"invalid --compression %q: use \"\", auto, off or max", backupCompression)
		}
		sources := make([]string, 0, len(args))
		for _, p := range args {
			abs, err := filepath.Abs(p)
			if err != nil {
				return fmt.Errorf("path %q: %w", p, err)
			}
			if _, err := os.Stat(abs); err != nil {
				return fmt.Errorf("source %q: %w", p, err)
			}
			sources = append(sources, abs)
		}
		s, err := openRepo(repoFlag)
		if err != nil {
			return err
		}
		req := s.target()
		req["sources"] = sources
		req["tags"] = backupTags
		req["exclude_patterns"] = backupExcludes
		req["dry_run"] = backupDryRun
		req["skip_if_unchanged"] = backupSkipIfUnchanged
		compression := backupCompression
		if compression == "" {
			compression = s.Repo.DefaultCompression // the app does the same
		}
		req["compression"] = compression

		// Ctrl-C stops the backup cleanly (the repository lock is released);
		// a second Ctrl-C exits at once.
		ctx, stop := signal.NotifyContext(cmd.Context(), os.Interrupt, syscall.SIGTERM)
		defer stop()
		go func() { <-ctx.Done(); stop() }()

		prog := newProgressLine()
		rawCh := make(chan string, 1)
		go func() {
			rawCh <- engine.RcloneBackupAdvancedContext(ctx, mustJSON(req))
		}()
		ticker := time.NewTicker(500 * time.Millisecond)
		defer ticker.Stop()
		var raw string
	loop:
		for {
			select {
			case raw = <-rawCh:
				break loop
			case <-ticker.C:
				updateBackupProgress(prog)
			}
		}
		prog.Done()

		data, err := parseEnvelope(raw)
		var ee *engineError
		if errors.As(err, &ee) && ee.Code == "CANCELLED" && !jsonFlag {
			lipgloss.Fprintln(os.Stderr, dimStyle.Render(
				"Run the same command again to resume: most data already uploaded is reused."))
		}
		if err != nil {
			return err
		}
		if jsonFlag {
			return printJSON(data)
		}
		var result struct {
			SnapshotID      string `json:"snapshot_id"`
			SnapshotSkipped bool   `json:"snapshot_skipped"`
			Message         string `json:"message"`
		}
		_ = json.Unmarshal(data, &result)
		if result.SnapshotSkipped {
			lipgloss.Println(result.Message)
			return nil
		}
		lipgloss.Println(okStyle.Render("snapshot " + shortID(result.SnapshotID) + " saved"))
		return nil
	},
}

// updateBackupProgress samples the engine's backup progress and redraws the
// progress line.
func updateBackupProgress(prog *progressLine) {
	data, err := parseEnvelope(engine.RcloneGetBackupProgress())
	if err != nil {
		return
	}
	var st struct {
		PercentDone float64 `json:"percent_done"`
		TotalFiles  uint64  `json:"total_files"`
		FilesDone   uint64  `json:"files_done"`
		TotalBytes  uint64  `json:"total_bytes"`
		BytesDone   uint64  `json:"bytes_done"`
	}
	if err := json.Unmarshal(data, &st); err != nil {
		return
	}
	prog.Update(st.PercentDone, fmt.Sprintf("%s/%s  %d/%d files",
		humanBytes(st.BytesDone), humanBytes(st.TotalBytes),
		st.FilesDone, st.TotalFiles))
}

func init() {
	backupCmd.Flags().StringArrayVar(&backupTags, "tag", nil, "snapshot tag (repeatable)")
	backupCmd.Flags().StringArrayVar(&backupExcludes, "exclude", nil, "exclude pattern (repeatable)")
	backupCmd.Flags().BoolVar(&backupDryRun, "dry-run", false, "show what would be backed up")
	backupCmd.Flags().BoolVar(&backupSkipIfUnchanged, "skip-if-unchanged", false, "skip the snapshot when nothing changed")
	backupCmd.Flags().StringVar(&backupCompression, "compression", "", "compression mode: auto, off or max")
}
