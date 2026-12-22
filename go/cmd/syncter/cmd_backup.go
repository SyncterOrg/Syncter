package main

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"time"

	"charm.land/lipgloss/v2"
	"github.com/SyncterOrg/Syncter/go/internal/engine"
	"github.com/SyncterOrg/Syncter/go/internal/ignore"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	"github.com/spf13/cobra"
)

type silentExitError struct {
	code    int
	message string
}

func (e *silentExitError) Error() string { return e.message }
func (e *silentExitError) ExitCode() int { return e.code }
func (e *silentExitError) Silent() bool  { return true }

var (
	backupTags            []string
	backupExcludes        []string
	backupDryRun          bool
	backupSkipIfUnchanged bool
	backupCompression     string
	backupExcludePaths    []string
	backupExcludePatterns []string
	backupFollowGitignore string
	backupFollowStignore  string
)

var backupCmd = &cobra.Command{
	Use:   "backup [paths...]",
	Short: "Create a snapshot of the given paths, or of the saved folders",
	Long: "Create a snapshot of the given paths. Without paths it backs up the folders saved " +
		"for the backup, as \"Back up now\" in the app does; save them with 'syncter policy set --source'.\n\n" +
		"Saved Never back up rules always apply; --exclude-path and --exclude-pattern add to this run only. " +
		".syncterignore files are always followed. .gitignore and .stignore files are followed only when a saved answer or --follow-gitignore/--follow-stignore enables them.",
	Args: cobra.ArbitraryArgs,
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
		var gitAnswer, stAnswer *bool
		if backupFollowGitignore != "" {
			answer, err := parseFollowFlag(backupFollowGitignore, "--follow-gitignore")
			if err != nil {
				return err
			}
			gitAnswer = answer
		}
		if backupFollowStignore != "" {
			answer, err := parseFollowFlag(backupFollowStignore, "--follow-stignore")
			if err != nil {
				return err
			}
			stAnswer = answer
		}
		var flagPaths, flagPatterns []string
		flagPaths = append(flagPaths, backupExcludePaths...)
		flagPatterns = append(flagPatterns, backupExcludePatterns...)
		if err := applyExcludeFlags(&ignore.Rules{}, flagPaths, flagPatterns); err != nil {
			return err
		}
		s, err := openRepo(repoFlag)
		if err != nil {
			return err
		}
		if len(sources) == 0 {
			if sources, err = savedSources(s.Repo); err != nil {
				return err
			}
		}
		rules := ignore.ParseRules([]byte(s.Repo.ExcludeJSON))
		if err := applyExcludeFlags(&rules, flagPaths, flagPatterns); err != nil {
			return err
		}
		if gitAnswer != nil {
			rules.FollowGitignore = gitAnswer
		}
		if stAnswer != nil {
			rules.FollowStignore = stAnswer
		}
		req := s.target()
		req["sources"] = sources
		req["tags"] = backupTags
		req["exclude_patterns"] = backupExcludes
		req["exclude_rules"] = rules
		if s.Remote == "local" {
			// A backup inside a chosen folder must not back itself up.
			req["exclude_paths"] = []string{filepath.ToSlash(filepath.Clean(s.Repo.Path))}
		}
		req["dry_run"] = backupDryRun
		req["skip_if_unchanged"] = backupSkipIfUnchanged
		compression := backupCompression
		if compression == "" {
			compression = s.Repo.DefaultCompression // the app does the same
		}
		req["compression"] = compression

		// Ctrl-C stops the backup cleanly: what is uploaded is saved and the
		// repository lock released. A second Ctrl-C exits at once.
		defer cancelOnInterrupt()()

		prog := newProgressLine()
		rawCh := make(chan string, 1)
		go func() {
			rawCh <- engine.RcloneBackupAdvancedByBackupContext(cmd.Context(), mustJSON(req))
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

		var envelope struct {
			Success  bool            `json:"success"`
			ExitCode int             `json:"exit_code"`
			Code     string          `json:"code"`
			Error    string          `json:"error"`
			Data     json.RawMessage `json:"data"`
		}
		if err := json.Unmarshal([]byte(raw), &envelope); err != nil {
			return fmt.Errorf("invalid engine response: %w", err)
		}
		var result struct {
			SnapshotID      string `json:"snapshot_id"`
			SnapshotSkipped bool   `json:"snapshot_skipped"`
			Message         string `json:"message"`
			SkippedCount    int    `json:"skipped_count"`
			Skipped         []struct {
				Path   string `json:"path"`
				Reason string `json:"reason"`
			} `json:"skipped"`
			EmptySources   []string         `json:"empty_sources"`
			AllExcluded    bool             `json:"all_excluded"`
			IgnoreProblems []ignore.Problem `json:"ignore_problems"`
			Warnings       []string         `json:"warnings"`
		}
		_ = json.Unmarshal(envelope.Data, &result)
		// A saved snapshot is a completed backup, whatever warnings came with it.
		if !envelope.Success && result.SnapshotID == "" {
			if jsonFlag && len(envelope.Data) > 0 && string(envelope.Data) != "null" {
				if err := printJSON(envelope.Data); err != nil {
					return err
				}
			}
			exitCode := envelope.ExitCode
			if exitCode <= 0 {
				exitCode = 1
			}
			return &engineError{Code: envelope.Code, Message: envelope.Error, ExitCode: exitCode}
		}
		filesSkipped := result.SkippedCount > 0 || (envelope.Success && envelope.ExitCode == 3)
		printWarnings := func() {
			for _, problem := range result.IgnoreProblems {
				fmt.Fprintln(os.Stderr, "warning: "+problem.Warning())
			}
			for _, warning := range result.Warnings {
				fmt.Fprintln(os.Stderr, "warning: "+warning)
			}
		}
		if jsonFlag {
			printWarnings()
			if err := printJSON(envelope.Data); err != nil {
				return err
			}
			if filesSkipped {
				return &silentExitError{code: 3, message: "backup completed with files skipped"}
			}
			return nil
		}
		printWarnings()
		if result.SnapshotSkipped {
			lipgloss.Println(result.Message)
		} else {
			lipgloss.Println(okStyle.Render("snapshot " + shortID(result.SnapshotID) + " saved"))
		}
		for _, item := range result.Skipped {
			lipgloss.Println(dimStyle.Render(fmt.Sprintf("skipped %s (%s)", item.Path, item.Reason)))
		}
		if result.SkippedCount > len(result.Skipped) {
			lipgloss.Println(dimStyle.Render(fmt.Sprintf("... and %d more skipped files", result.SkippedCount-len(result.Skipped))))
		}
		if len(result.EmptySources) > 0 && !result.SnapshotSkipped {
			lipgloss.Println(dimStyle.Render("empty folders kept: " + strings.Join(result.EmptySources, ", ")))
		}
		if filesSkipped {
			return &silentExitError{code: 3, message: fmt.Sprintf("%d file(s) skipped", result.SkippedCount)}
		}
		return nil
	},
}

// savedSources are the folders the backup is set up with.
func savedSources(repo store.Repository) ([]string, error) {
	st, err := openStore()
	if err != nil {
		return nil, err
	}
	defer st.Close()
	policy, err := loadPolicy(st, repo)
	if err != nil {
		return nil, err
	}
	sources := policyStrings(policy["syncSources"])
	if len(sources) == 0 {
		return nil, fmt.Errorf("no folders are saved for %s; name them here, or save them with: syncter policy set --source <folder>", repo.Name)
	}
	return sources, nil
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
	backupCmd.Flags().StringArrayVar(&backupExcludePaths, "exclude-path", nil, "exclude a file or folder path (repeatable; adds to this run)")
	backupCmd.Flags().StringArrayVar(&backupExcludePatterns, "exclude-pattern", nil, "exclude a gitignore-style pattern, e.g. \"*.tmp\" or \"build/**\" (repeatable; adds to this run)")
	backupCmd.Flags().StringVar(&backupFollowGitignore, "follow-gitignore", "", "follow .gitignore rules in the chosen folders: follow or skip (default: saved answer; .syncterignore is always followed)")
	backupCmd.Flags().StringVar(&backupFollowStignore, "follow-stignore", "", "follow .stignore rules in the chosen folders: follow or skip (default: saved answer; .syncterignore is always followed)")
}
