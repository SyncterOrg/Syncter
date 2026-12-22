package main

import (
	"bytes"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"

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
	repoAddConn     string
	repoAddRecovery bool
)

var repoRemoveYes bool
var repoRemoveForgetKey bool

var (
	repoEditExcludePaths    []string
	repoEditExcludePatterns []string
	repoEditFollowGitignore string
	repoEditFollowStignore  string
	repoEditClearExcludes   bool
	repoEditName            string
	repoEditCompression     string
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
		if repoAddRecovery && !repoAddExisting {
			return errors.New("--recovery-key needs --existing")
		}
		if repoAddConn != "" {
			if cmd.Flags().Changed("type") || repoAddRemote != "" || repoAddConfig != "" {
				return errors.New("use --connection without --type, --remote and --rclone-config")
			}
			c, err := loadConnection(repoAddConn)
			if err != nil {
				return err
			}
			// The login of a connection is stored under the connection's ID.
			repoAddConn, repoAddType, repoAddRemote = c.ID, "rclone", c.ID
		}
		if repoAddType == "" {
			repoAddType = "local"
		}
		if repoAddType != "local" && repoAddRemote == "" {
			return errors.New("--remote is required when --type is not local")
		}
		if repoAddType == "local" && (repoAddRemote != "" || repoAddConfig != "") {
			return errors.New("--remote and --rclone-config need --type, such as --type s3")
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

		added, newLogin, configJSON := false, false, ""
		defer func() {
			if newLogin && !added {
				forgetLogin(configJSON)
			}
		}()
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
			cfg = session.FreshConfig(cmd.Context(), st, cfg)
			// The login goes to the key store. The database keeps only what the
			// lists show, and the token that names the login.
			if configJSON, err = storeLogin(remote, cfg, ""); err != nil {
				return err
			}
			newLogin = true
		} else if repoAddType != "local" {
			if configJSON, err = savedLogin(remote); err != nil {
				return err
			}
			if configJSON == "" {
				return fmt.Errorf("no storage login named %q is saved; give one with --rclone-config", remote)
			}
			if _, err := parseEnvelope(engine.RcloneRegisterRemoteByLogin(
				mustJSON(map[string]any{"remoteName": remote}))); err != nil {
				return err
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
			connect, req := engine.KeyStoreConnectBackup, map[string]any{"backupId": id}
			if repoAddRecovery {
				connect = engine.KeyStoreConnectWithRecoveryKey
				req["remote"], req["path"] = remote, path
				req["recoveryKey"], err = readRecoveryKey()
			} else {
				req["password"], err = readSecret("Repository password", "SYNCTER_REPO_PASSWORD")
			}
			if err != nil {
				return err
			}
			if _, err := parseEnvelope(engine.RcloneConnect(remote, path)); err != nil {
				return err
			}
			if _, err := parseEnvelope(connect(mustJSON(req))); err != nil {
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
			ConnectionID: repoAddConn,
			RcloneConfig: configJSON,
		}); err != nil {
			_ = engine.ForgetBackupKey(v, id)
			return err
		}
		added = true
		shareBackupSettings(st, id)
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
		unshareBackupSettings(repo.ID)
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
	Short: "Edit a repository's name, compression and Never back up rules",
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
		if cmd.Flags().Changed("name") {
			name := strings.TrimSpace(repoEditName)
			if name == "" {
				return errors.New("--name must not be empty")
			}
			if other, err := st.Repository(name); err == nil && other.ID != repo.ID {
				return fmt.Errorf("a repository named %q already exists", name)
			} else if err != nil && !errors.Is(err, store.ErrNotFound) {
				return err
			}
			repo.Name = name
		}
		if cmd.Flags().Changed("compression") {
			switch repoEditCompression {
			case "auto", "off", "max":
				repo.DefaultCompression = repoEditCompression
			default:
				return fmt.Errorf("--compression must be auto, off or max, got %q", repoEditCompression)
			}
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
		shareBackupSettings(st, repo.ID)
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
	repoAddCmd.Flags().StringVar(&repoAddConfig, "rclone-config", "", "path to a JSON file with the rclone remote config; write a password as you would type it, not in rclone's hidden form")
	repoAddCmd.Flags().StringVar(&repoAddConn, "connection", "", "put the repository on this connection, by name or id (see: syncter connection list)")
	repoAddCmd.Flags().BoolVar(&repoAddInit, "init", false, "create a new repository with a generated key")
	repoAddCmd.Flags().BoolVar(&repoAddExisting, "existing", false, "connect an existing repository (key from SYNCTER_REPO_PASSWORD)")
	repoAddCmd.Flags().BoolVar(&repoAddRecovery, "recovery-key", false, "with --existing: open it with its recovery key, from the terminal or stdin")
	repoRemoveCmd.Flags().BoolVar(&repoRemoveYes, "yes", false, "confirm removing the repository")
	repoRemoveCmd.Flags().BoolVar(&repoRemoveForgetKey, "forget-key", false, "also drop the repository key from the vault")
	repoEditCmd.Flags().StringVar(&repoEditName, "name", "", "new name")
	repoEditCmd.Flags().StringVar(&repoEditCompression, "compression", "", "compression of new backups: auto, off or max")
	repoEditCmd.Flags().StringArrayVar(&repoEditExcludePaths, "exclude-path", nil, "exclude a file or folder path (repeatable)")
	repoEditCmd.Flags().StringArrayVar(&repoEditExcludePatterns, "exclude-pattern", nil, "exclude a gitignore-style pattern, e.g. \"*.tmp\" or \"build/**\" (repeatable)")
	repoEditCmd.Flags().StringVar(&repoEditFollowGitignore, "follow-gitignore", "", "follow .gitignore rules in the chosen folders: follow or skip (.syncterignore is always followed)")
	repoEditCmd.Flags().StringVar(&repoEditFollowStignore, "follow-stignore", "", "follow .stignore rules in the chosen folders: follow or skip (.syncterignore is always followed)")
	repoEditCmd.Flags().BoolVar(&repoEditClearExcludes, "clear-excludes", false, "clear Never back up entries and both follow answers before applying other flags")
}
