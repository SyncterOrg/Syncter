//go:build js && wasm

package main

import (
	"encoding/json"
	"errors"

	"github.com/SyncterOrg/Syncter/go/internal/account"
	"github.com/SyncterOrg/Syncter/go/internal/keystore"
	"github.com/SyncterOrg/Syncter/go/internal/logins"
	"github.com/SyncterOrg/Syncter/go/internal/vault"
)

// browserKeys is the web build's key store. It reads and writes through the
// in-memory account bundle while the browser is signed in. It has no vault, so
// signed out every key call fails with NOT_SIGNED_IN.
var browserKeys = keystore.NewWithSource(func() *vault.Vault { return nil }, account.KeySource(browserAccount))

// browserKeyFail maps a key store error to the response envelope. The
// messages never name a key or a backup ID.
func browserKeyFail(err error) string {
	if errors.Is(err, keystore.ErrPasswordField) {
		return encodeResponseJSON(false, nil, "Name the backup by backupId; send no password.", "INVALID_INPUT")
	}
	if errors.Is(err, keystore.ErrNoKey) {
		return encodeResponseJSON(false, nil, "This backup has no access key on this device.", "KEY_NOT_FOUND")
	}
	if errors.Is(err, keystore.ErrKeyExists) {
		return encodeResponseJSON(false, nil, "This backup already has an access key.", "KEY_EXISTS")
	}
	if errors.Is(err, keystore.ErrNoVault) {
		return encodeResponseJSON(false, nil, "Sign in first.", "NOT_SIGNED_IN")
	}
	if errors.Is(err, keystore.ErrOffline) {
		return encodeResponseJSON(false, nil, "Could not reach Syncter, and this device has no saved copy of the keys.", "KEYS_OFFLINE")
	}
	if errors.Is(err, keystore.ErrNotOwner) {
		return encodeResponseJSON(false, nil, "Another device owns these backup settings.", "NOT_OWNER")
	}
	if errors.Is(err, keystore.ErrNoLogin) {
		return encodeResponseJSON(false, nil, "This connection has no saved login on this device.", "LOGIN_NOT_FOUND")
	}
	if errors.Is(err, keystore.ErrLoginOtherSpace) {
		return encodeResponseJSON(false, nil, "A backup uses only a storage login from its own workspace or from your personal space.", "LOGIN_OTHER_SPACE")
	}
	if errors.Is(err, keystore.ErrNeedsAccount) {
		return encodeResponseJSON(false, nil, "Sign in first.", "NOT_SIGNED_IN")
	}
	var loginErr *keystore.WorkspaceLoginError
	if errors.As(err, &loginErr) {
		return encodeResponseJSON(false, nil, loginErr.Error(), "LOGIN_NOT_ALLOWED")
	}
	var aerr *account.Error
	if errors.As(err, &aerr) {
		return encodeResponseJSON(false, nil, aerr.Message, aerr.Code)
	}
	var appErr *logins.OwnAppError
	if errors.As(err, &appErr) {
		return encodeResponseJSON(false, nil, appErr.Message, appErr.Code)
	}
	return encodeResponseJSON(false, nil, "The key could not be used.", "KEY_ERROR")
}

// browserCheckLoginRight refuses a change to a workspace's storage login when the
// account's role may not manage that workspace's storage (the desktop rule).
func browserCheckLoginRight(token string) error {
	space, err := browserKeys.LoginSpace(token)
	if errors.Is(err, keystore.ErrNoLogin) {
		return nil
	}
	if err != nil || space == "" {
		return err
	}
	return browserAccount.CheckWorkspaceStorage(space)
}

// browserKeyConnect stores a backup's access key, typed once. With workspaceId the key
// goes to that workspace; empty means Personal.
// Input: {"backupId", "password", "workspaceId"?}. Output: {"stored": true}.
func browserKeyConnect(payload string) string {
	var in struct {
		BackupID    string `json:"backupId"`
		Password    string `json:"password"`
		WorkspaceID string `json:"workspaceId"`
	}
	if err := json.Unmarshal([]byte(payload), &in); err != nil || in.BackupID == "" {
		return encodeResponseJSON(false, nil, "backupId and password are required", "INVALID_INPUT")
	}
	if err := browserKeys.PutPasswordIn(in.BackupID, in.Password, in.WorkspaceID); err != nil {
		return browserKeyFail(err)
	}
	return encodeResponseJSON(true, map[string]bool{"stored": true}, "", "")
}

// browserVaultStatus reports that the web build has no local vault. Its keys
// come from the signed-in account.
func browserVaultStatus() string {
	return encodeResponseJSON(true, map[string]any{
		"exists":                 false,
		"open":                   false,
		"deviceKeyPresent":       false,
		"recoveryKeyUnconfirmed": nil,
		"pendingRemovals":        nil,
	}, "", "")
}

// browserLocalRecoveryKeyStatus reports that the web build never had a local
// recovery key: it keeps keys in memory only.
func browserLocalRecoveryKeyStatus() string {
	return encodeResponseJSON(true, map[string]any{"working": false, "pendingRemovals": 0}, "", "")
}

// browserKeyOpenBackup opens another device's backup from its settings: it
// registers the backup's storage from its login and returns the target. The web
// build keeps no backup on this browser's disk, so thisDevice is always false.
// Input: {"backupId"}. Output: {"remote", "path", "thisDevice"}.
func browserKeyOpenBackup(payload string) string {
	var in struct {
		BackupID string `json:"backupId"`
	}
	if err := json.Unmarshal([]byte(payload), &in); err != nil || in.BackupID == "" {
		return encodeResponseJSON(false, nil, "backupId is required", "INVALID_INPUT")
	}
	settings, found, err := browserKeys.Settings(in.BackupID)
	if err != nil {
		return browserKeyFail(err)
	}
	if !found {
		return encodeResponseJSON(false, nil, "This backup is not in your account.", "BACKUP_NOT_FOUND")
	}
	if settings.Connection == "" || settings.StorageType == "local" {
		return encodeResponseJSON(false, nil, "This backup is stored on another device.", "BACKUP_ON_OTHER_DEVICE")
	}
	if settings.Path == "" {
		return encodeResponseJSON(false, nil, "This backup has no storage path yet.", "BACKUP_NOT_FOUND")
	}
	if !browserKeys.Has(in.BackupID) {
		return browserKeyFail(keystore.ErrNoKey)
	}
	cfg, err := browserKeys.Login(settings.Connection)
	if err != nil {
		return browserKeyFail(err)
	}
	remote := cfg[keystore.LoginRemoteName]
	if remote == "" {
		return browserKeyFail(keystore.ErrNoLogin)
	}
	if err := registerWebLoginRemote(remote); err != nil {
		return browserKeyFail(err)
	}
	return encodeResponseJSON(true, map[string]any{"remote": remote, "path": settings.Path, "thisDevice": false}, "", "")
}

// browserBackupSettingsGet returns one backup's settings entry from the memory
// key store. Input: {"backupId"}. Output: {"found", "settings"}.
func browserBackupSettingsGet(payload string) string {
	var in struct {
		BackupID string `json:"backupId"`
	}
	if err := json.Unmarshal([]byte(payload), &in); err != nil || in.BackupID == "" {
		return encodeResponseJSON(false, nil, "backupId is required", "INVALID_INPUT")
	}
	settings, found, err := browserKeys.Settings(in.BackupID)
	if err != nil {
		return browserKeyFail(err)
	}
	if !found {
		return encodeResponseJSON(true, map[string]any{"found": false, "settings": nil}, "", "")
	}
	return encodeResponseJSON(true, map[string]any{"found": true, "settings": settings}, "", "")
}

// browserBackupSettingsPut stores one backup's settings entry in the memory key
// store. Input: {"backupId", "settings"}. Output: {"stored": true}.
func browserBackupSettingsPut(payload string) string {
	var in struct {
		BackupID string          `json:"backupId"`
		Settings json.RawMessage `json:"settings"`
	}
	if err := json.Unmarshal([]byte(payload), &in); err != nil || in.BackupID == "" || len(in.Settings) == 0 {
		return encodeResponseJSON(false, nil, "backupId and settings are required", "INVALID_INPUT")
	}
	var settings keystore.BackupSettings
	if err := json.Unmarshal(in.Settings, &settings); err != nil {
		return encodeResponseJSON(false, nil, "settings must be an object", "INVALID_INPUT")
	}
	if err := browserKeys.PutSettings(in.BackupID, settings); err != nil {
		return browserKeyFail(err)
	}
	return encodeResponseJSON(true, map[string]bool{"stored": true}, "", "")
}

// browserBackupSettingsDelete forgets one backup in the memory key store.
// Input: {"backupId", "forgetKey"?}. Output: {"deleted": true}.
func browserBackupSettingsDelete(payload string) string {
	var in struct {
		BackupID  string `json:"backupId"`
		ForgetKey bool   `json:"forgetKey"`
	}
	if err := json.Unmarshal([]byte(payload), &in); err != nil || in.BackupID == "" {
		return encodeResponseJSON(false, nil, "backupId is required", "INVALID_INPUT")
	}
	if err := browserKeys.ForgetBackup(in.BackupID, in.ForgetKey); err != nil {
		return browserKeyFail(err)
	}
	return encodeResponseJSON(true, map[string]bool{"deleted": true}, "", "")
}

// browserBackupsList lists the backups in the memory key store. The web build
// has no account bundle yet, so this is the device's own list.
func browserBackupsList() string {
	list, err := browserKeys.ListBackups(nil)
	if err != nil {
		return browserKeyFail(err)
	}
	if list == nil {
		list = []keystore.BackupEntry{}
	}
	return encodeResponseJSON(true, map[string]any{"backups": list}, "", "")
}

// browserLoginDisplay returns the non-secret parts of a login from the memory
// key store. Input: {"token"}. Output: {"login"}.
func browserLoginDisplay(payload string) string {
	var in struct {
		Token string `json:"token"`
	}
	if err := json.Unmarshal([]byte(payload), &in); err != nil || in.Token == "" {
		return encodeResponseJSON(false, nil, "token is required", "INVALID_INPUT")
	}
	cfg, err := browserKeys.Login(in.Token)
	if err != nil {
		return browserKeyFail(err)
	}
	return encodeResponseJSON(true, map[string]any{"login": keystore.DisplayFields(cfg)}, "", "")
}

// browserLoginUpdate changes the fields of a login in the memory key store.
// Input: {"token", "config"}. Output: {"updated": true}.
func browserLoginUpdate(payload string) string {
	var in struct {
		Token  string            `json:"token"`
		Config map[string]string `json:"config"`
	}
	if err := json.Unmarshal([]byte(payload), &in); err != nil || in.Token == "" || len(in.Config) == 0 {
		return encodeResponseJSON(false, nil, "token and config are required", "INVALID_INPUT")
	}
	if err := browserCheckLoginRight(in.Token); err != nil {
		return browserKeyFail(err)
	}
	if err := browserKeys.UpdateLogin(in.Token, in.Config); err != nil {
		return browserKeyFail(err)
	}
	// A remote registered from the login takes the new fields now.
	if remote := webLoginRemoteFor(in.Token); remote != "" {
		_ = registerWebLoginRemote(remote)
	}
	return encodeResponseJSON(true, map[string]bool{"updated": true}, "", "")
}

// browserForgetLogin removes a storage login no backup uses, in the memory key store.
// Input: {"token"}. Output: {"success": true}.
func browserForgetLogin(payload string) string {
	var in struct {
		Token string `json:"token"`
	}
	if err := json.Unmarshal([]byte(payload), &in); err != nil || in.Token == "" {
		return encodeResponseJSON(false, nil, "token is required", "INVALID_INPUT")
	}
	if err := browserCheckLoginRight(in.Token); err != nil {
		return browserKeyFail(err)
	}
	if err := browserKeys.ForgetLogin(in.Token); err != nil {
		return browserKeyFail(err)
	}
	return encodeResponseJSON(true, map[string]any{"success": true}, "", "")
}
