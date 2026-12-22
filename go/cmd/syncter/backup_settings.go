package main

import (
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"strings"

	"github.com/SyncterOrg/Syncter/go/internal/appdirs"
	"github.com/SyncterOrg/Syncter/go/internal/engine"
	"github.com/SyncterOrg/Syncter/go/internal/ignore"
	"github.com/SyncterOrg/Syncter/go/internal/locations"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	"github.com/SyncterOrg/Syncter/go/internal/vault"
)

// loginTokenField names the key-store login in a connection's or a backup's
// stored config. The app writes the same field; the token is not a secret.
const loginTokenField = "loginToken"

// savedLogin is the stored config of the login a remote name already has, or
// "" when it has none. A login belongs to its remote name.
func savedLogin(remote string) (string, error) {
	cfg, err := displayConfig(locations.ConnectionToken(remote))
	var ee *engineError
	if errors.As(err, &ee) && ee.Code == "LOGIN_NOT_FOUND" {
		return "", nil
	}
	return cfg, err
}

// storeLogin registers a storage login and keeps it in the key store. It
// returns the config the database keeps: the fields the lists show and the
// token, never a secret. workspaceID is "" for a login of one's own. It never
// replaces a saved login, which other backups may sign in with.
func storeLogin(remote string, cfg map[string]string, workspaceID string) (string, error) {
	if saved, err := savedLogin(remote); err != nil {
		return "", err
	} else if saved != "" {
		return "", fmt.Errorf("a storage login named %q is saved already; leave out --rclone-config to use it, or choose another --remote name", remote)
	}
	data, err := parseEnvelope(engine.KeyStoreRegisterLogin(mustJSON(map[string]any{
		"remoteName": remote, "config": cfg, "workspaceId": workspaceID,
	})))
	if err != nil {
		return "", err
	}
	var registered struct {
		Token string `json:"token"`
	}
	if err := json.Unmarshal(data, &registered); err != nil {
		return "", err
	}
	return displayConfig(registered.Token)
}

// forgetLogin removes the login a stored config names, unless a backup uses it.
func forgetLogin(configJSON string) {
	var cfg map[string]any
	if json.Unmarshal([]byte(configJSON), &cfg) != nil {
		return
	}
	if token := policyString(cfg, loginTokenField, ""); token != "" {
		_ = engine.KeyStoreForgetLogin(mustJSON(map[string]string{"token": token}))
	}
}

// displayConfig is the stored config of the login under token.
func displayConfig(token string) (string, error) {
	data, err := parseEnvelope(engine.KeyStoreLoginDisplay(mustJSON(map[string]string{"token": token})))
	if err != nil {
		return "", err
	}
	var shown struct {
		Login map[string]string `json:"login"`
	}
	if err := json.Unmarshal(data, &shown); err != nil {
		return "", err
	}
	if shown.Login == nil {
		shown.Login = map[string]string{}
	}
	shown.Login[loginTokenField] = token
	return mustJSON(shown.Login), nil
}

// shareBackupSettings puts a backup's name, folders, schedule, keep counts and
// rules where the account's other devices read them, as the app does after each
// change. The change is already saved on this computer, so a failure is a warning.
func shareBackupSettings(st *store.Store, repoID string) {
	if !hasKeyStore() {
		return
	}
	if err := putBackupSettings(st, repoID); err != nil {
		fmt.Fprintf(os.Stderr, "Saved on this computer, but your account did not take the change: %v\n", err)
	}
}

// unshareBackupSettings takes a removed backup out of the lists of the
// account's other devices. Its access key stays.
func unshareBackupSettings(repoID string) {
	if !hasKeyStore() {
		return
	}
	_, err := unlockVault()
	if err == nil {
		_, err = parseEnvelope(engine.KeyStoreBackupSettingsDelete(mustJSON(map[string]any{"backupId": repoID})))
	}
	if err != nil {
		fmt.Fprintf(os.Stderr, "Removed on this computer, but your account did not take the change: %v\n", err)
	}
}

// hasKeyStore reports whether this computer has a vault that opens without a
// question. A vault that still has a password holds no account.
func hasKeyStore() bool {
	rec, err := vault.Load(appdirs.VaultPath())
	return err == nil && rec.Passwordless
}

func putBackupSettings(st *store.Store, repoID string) error {
	repo, err := st.Repository(repoID)
	if err != nil {
		return err
	}
	policy, err := loadPolicy(st, repo)
	if err != nil {
		return err
	}
	if _, err := unlockVault(); err != nil {
		return err
	}
	// Fields this command does not know, such as the workspace, stay as they are.
	data, err := parseEnvelope(engine.KeyStoreBackupSettingsGet(mustJSON(map[string]string{"backupId": repo.ID})))
	if err != nil {
		return err
	}
	var saved struct {
		Settings map[string]any `json:"settings"`
	}
	if err := json.Unmarshal(data, &saved); err != nil {
		return err
	}
	settings := saved.Settings
	if settings == nil {
		settings = map[string]any{}
	}
	login := map[string]any{}
	if strings.TrimSpace(repo.RcloneConfig) != "" {
		_ = json.Unmarshal([]byte(repo.RcloneConfig), &login)
	}
	ret := policyRetentionOf(policy)
	patterns := []string{}
	for _, entry := range ignore.ParseRules(repo.ExcludeJSON).Entries {
		patterns = append(patterns, entry.Value)
	}
	sources := policyStrings(policy["syncSources"])
	if sources == nil {
		sources = []string{}
	}
	settings["name"] = repo.Name
	settings["connection"] = policyString(login, loginTokenField, "")
	settings["path"] = repo.Path
	settings["sourceFolders"] = sources
	settings["schedule"] = map[string]any{
		"trigger":        policyString(policy, "trigger", "manual"),
		"cronExpression": policy["cronExpression"],
	}
	settings["retention"] = map[string]any{
		"hourly":             policyInt(ret["hourly"], 24),
		"daily":              policyInt(ret["daily"], 7),
		"weekly":             policyInt(ret["weekly"], 4),
		"monthly":            policyInt(ret["monthly"], 6),
		"yearly":             policyInt(ret["yearly"], 2),
		"autoCleanup":        policyBool(ret, "autoCleanup", false),
		"autoCheck":          policyBool(ret, "autoCheck", true),
		"checkIntervalHours": policyInt(ret["checkIntervalHours"], 168),
	}
	settings["excludeRules"] = patterns
	settings["storageType"] = policyString(login, "type", repo.Type)
	settings["storageName"] = repo.RemoteName
	_, err = parseEnvelope(engine.KeyStoreBackupSettingsPut(mustJSON(map[string]any{
		"backupId": repo.ID, "settings": settings,
	})))
	return err
}
