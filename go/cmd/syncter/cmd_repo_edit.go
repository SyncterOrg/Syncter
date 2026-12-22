package main

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"

	"charm.land/lipgloss/v2"
	"github.com/SyncterOrg/Syncter/go/internal/engine"
	"github.com/SyncterOrg/Syncter/go/internal/ignore"
	"github.com/SyncterOrg/Syncter/go/internal/session"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	"github.com/google/uuid"
	"github.com/spf13/cobra"
)

var (
	repoAddName     string
	repoAddPath     string
	repoAddType     string
	repoAddRemote   string
	repoAddConfig   string
	repoAddInit     bool
	repoAddExisting bool
)

var repoRemoveYes bool
var repoRemoveForgetKey bool

var (
	repoEditExcludePaths    []string
	repoEditExcludePatterns []string
	repoEditFollowGitignore string
	repoEditFollowStignore  string
	repoEditClearExcludes   bool
)

var repoAddCmd = &cobra.Command{
	Use:   "add",
	Short: "Add a repository to Syncter",
	Args:  cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		if repoAddName == "" {
			return errors.New("--name is required")
		}
		if repoAddPath == "" {
			return errors.New("--path is required")
		}
		if repoAddInit == repoAddExisting {
			return errors.New("pass exactly one of --init or --existing")
		}
		if repoAddType == "" {
			repoAddType = "local"
		}
		if repoAddType != "local" && repoAddRemote == "" {
			return errors.New("--remote is required when --type is not local")
		}
		path := repoAddPath
		if repoAddType == "local" {
			abs, err := filepath.Abs(path)
			if err != nil {
				return fmt.Errorf("--path: %w", err)
			}
			path = abs
		}

		st, err := openStore()
		if err != nil {
			return err
		}
		defer st.Close()
		if _, err := st.Repository(repoAddName); err == nil {
			return fmt.Errorf("a repository named %q already exists", repoAddName)
		} else if !errors.Is(err, store.ErrNotFound) {
			return err
		}

		v, err := unlockVault()
		if err != nil {
			return err
		}
		if err := configureEngine(); err != nil {
			return err
		}
		remote := "local"
		if repoAddType != "local" {
			remote = repoAddRemote
		}

		configJSON := ""
		if repoAddConfig != "" {
			content, err := os.ReadFile(repoAddConfig)
			if err != nil {
				return fmt.Errorf("read rclone config: %w", err)
			}
			trimmed := bytes.TrimSpace(content)
			if len(trimmed) == 0 || trimmed[0] != '{' {
				return errors.New("--rclone-config must contain a JSON object")
			}
			cfg, err := remoteConfigMap(string(content))
			if err != nil {
				return err
			}
			refreshed := ""
			if cfg, err = session.FreshConfig(cmd.Context(), st, cfg, false,
				func(raw string) error { refreshed = raw; return nil }); err != nil {
				return err
			}
			if err := session.RegisterRemote(remote, cfg); err != nil {
				return err
			}
			var compact bytes.Buffer
			switch {
			case refreshed != "":
				configJSON = refreshed
			case json.Compact(&compact, trimmed) == nil:
				configJSON = compact.String()
			default:
				configJSON = string(trimmed)
			}
		}

		// The key is stored before the repository is used, so a failed store can
		// never leave a repository whose only key is lost. The engine makes
		// the key for --init and stores it under the backup ID.
		id := uuid.NewString()
		if repoAddInit {
			if _, err := parseEnvelope(engine.RcloneInitForBackup(remote, path, id)); err != nil {
				return err
			}
		} else {
			key, err := readSecret("Repository password", "SYNCTER_REPO_PASSWORD")
			if err != nil {
				return err
			}
			if _, err := parseEnvelope(engine.RcloneConnect(remote, path)); err != nil {
				return err
			}
			if _, err := parseEnvelope(engine.KeyStoreConnectBackup(
				mustJSON(map[string]any{"backupId": id, "password": key}))); err != nil {
				return err
			}
			if _, err := parseEnvelope(engine.RclonePrepareRepositoryByBackup(id)); err != nil {
				_ = engine.ForgetBackupKey(v, id)
				return err
			}
		}
		if err := st.UpsertRepository(store.Repository{
			ID:           id,
			Name:         repoAddName,
			Path:         path,
			Type:         repoAddType,
			RemoteName:   remote,
			RcloneConfig: configJSON,
		}); err != nil {
			_ = engine.ForgetBackupKey(v, id)
			return err
		}
		if err := st.SetPreference("selected_repository_id", id); err != nil {
			return err
		}
		if jsonFlag {
			return printJSON(map[string]string{"id": id, "name": repoAddName})
		}
		lipgloss.Println(okStyle.Render(
			fmt.Sprintf("added %s (%s)", repoAddName, shortID(id))))
		return nil
	},
}

var repoRemoveCmd = &cobra.Command{
	Use:   "remove <repo>",
	Short: "Remove a repository from Syncter, keeping its data",
	Args:  cobra.ExactArgs(1),
	RunE: func(cmd *cobra.Command, args []string) error {
		if err := confirmFlag(repoRemoveYes, "remove deletes the repository from Syncter"); err != nil {
			return err
		}
		st, err := openStore()
		if err != nil {
			return err
		}
		defer st.Close()
		repo, err := st.Repository(args[0])
		if err != nil {
			return err
		}
		if err := st.DeleteRepository(repo.ID); err != nil {
			return err
		}
		if selected, err := st.Preference("selected_repository_id"); err == nil && selected == repo.ID {
			remaining, err := st.Repositories()
			if err != nil {
				return err
			}
			if len(remaining) == 0 {
				if err := st.DeletePreference("selected_repository_id"); err != nil {
					return err
				}
			} else {
				if err := st.SetPreference("selected_repository_id", remaining[0].ID); err != nil {
					return err
				}
			}
		}

		keyNote := "; its key stays in the vault"
		if repoRemoveForgetKey {
			v, err := unlockVault()
			if err != nil {
				return err
			}
			if err := engine.ForgetBackupKey(v, repo.ID); err != nil {
				return fmt.Errorf("removed %s, but its key was kept: %w", repo.Name, err)
			}
			keyNote = ""
		}
		if jsonFlag {
			return printJSON(map[string]any{
				"id":              repo.ID,
				"name":            repo.Name,
				"path":            repo.Path,
				"keyStaysInVault": !repoRemoveForgetKey,
			})
		}
		lipgloss.Println(okStyle.Render(fmt.Sprintf(
			"removed %s; data at %s was kept%s", repo.Name, repo.Path, keyNote)))
		return nil
	},
}

var repoEditCmd = &cobra.Command{
	Use:   "edit <repo>",
	Short: "Edit a repository's Never back up rules",
	Args:  cobra.ExactArgs(1),
	RunE: func(cmd *cobra.Command, args []string) error {
		paths := repoEditExcludePaths
		patterns := repoEditExcludePatterns
		followGitignore := repoEditFollowGitignore
		followStignore := repoEditFollowStignore
		clear := repoEditClearExcludes
		repoEditExcludePaths = nil
		repoEditExcludePatterns = nil
		repoEditFollowGitignore = ""
		repoEditFollowStignore = ""
		repoEditClearExcludes = false
		for _, name := range []string{"exclude-path", "exclude-pattern", "follow-gitignore", "follow-stignore", "clear-excludes"} {
			if fl := cmd.Flags().Lookup(name); fl != nil {
				fl.Changed = false
			}
		}

		st, err := openStore()
		if err != nil {
			return err
		}
		defer st.Close()
		repo, err := st.Repository(args[0])
		if err != nil {
			return err
		}
		rules := ignore.ParseRules(repo.ExcludeJSON)
		if clear {
			rules = ignore.EmptyRules()
		}
		if err := applyExcludeFlags(&rules, paths, patterns); err != nil {
			return err
		}
		if followGitignore != "" {
			answer, err := parseFollowFlag(followGitignore, "--follow-gitignore")
			if err != nil {
				return err
			}
			rules.FollowGitignore = answer
		}
		if followStignore != "" {
			answer, err := parseFollowFlag(followStignore, "--follow-stignore")
			if err != nil {
				return err
			}
			rules.FollowStignore = answer
		}
		repo.ExcludeJSON = rulesJSON(rules)
		if err := st.UpsertRepository(repo); err != nil {
			return err
		}
		if jsonFlag {
			return printJSON(map[string]string{"id": repo.ID, "name": repo.Name})
		}
		lipgloss.Println(okStyle.Render("updated " + repo.Name))
		return nil
	},
}

func init() {
	repoCmd.AddCommand(repoAddCmd, repoRemoveCmd, repoEditCmd)
	repoAddCmd.Flags().StringVar(&repoAddName, "name", "", "repository name (required)")
	repoAddCmd.Flags().StringVar(&repoAddPath, "path", "", "repository path (required)")
	repoAddCmd.Flags().StringVar(&repoAddType, "type", "local", "repository type: local or the rclone remote type")
	repoAddCmd.Flags().StringVar(&repoAddRemote, "remote", "", "rclone remote name (required unless --type local)")
	repoAddCmd.Flags().StringVar(&repoAddConfig, "rclone-config", "", "path to a JSON file with the rclone remote config")
	repoAddCmd.Flags().BoolVar(&repoAddInit, "init", false, "create a new repository with a generated key")
	repoAddCmd.Flags().BoolVar(&repoAddExisting, "existing", false, "connect an existing repository (key from SYNCTER_REPO_PASSWORD)")
	repoRemoveCmd.Flags().BoolVar(&repoRemoveYes, "yes", false, "confirm removing the repository")
	repoRemoveCmd.Flags().BoolVar(&repoRemoveForgetKey, "forget-key", false, "also drop the repository key from the vault")
	repoEditCmd.Flags().StringArrayVar(&repoEditExcludePaths, "exclude-path", nil, "exclude a file or folder path (repeatable)")
	repoEditCmd.Flags().StringArrayVar(&repoEditExcludePatterns, "exclude-pattern", nil, "exclude a gitignore-style pattern, e.g. \"*.tmp\" or \"build/**\" (repeatable)")
	repoEditCmd.Flags().StringVar(&repoEditFollowGitignore, "follow-gitignore", "", "follow .gitignore rules in the chosen folders: follow or skip (.syncterignore is always followed)")
	repoEditCmd.Flags().StringVar(&repoEditFollowStignore, "follow-stignore", "", "follow .stignore rules in the chosen folders: follow or skip (.syncterignore is always followed)")
	repoEditCmd.Flags().BoolVar(&repoEditClearExcludes, "clear-excludes", false, "clear Never back up entries and both follow answers before applying other flags")
}
