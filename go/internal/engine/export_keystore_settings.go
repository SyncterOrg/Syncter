//go:build !js

package engine

import (
	"encoding/json"

	"github.com/SyncterOrg/Syncter/go/internal/keystore"
)

// KeyStoreBackupSettingsDelete forgets a deleted backup: its settings entry
// becomes a deletion marker. With forgetKey true its access key is dropped too.
// The app sends forgetKey only when the backup's storage data was deleted, so a
// backup whose data remains can be connected again. Only the owning device may
// remove the settings (NOT_OWNER otherwise).
// Input: {"backupId", "forgetKey"?: bool}. Output: {"deleted": true}.
func KeyStoreBackupSettingsDelete(inputJSON string) string {
	var in struct {
		BackupID  string `json:"backupId"`
		ForgetKey bool   `json:"forgetKey"`
	}
	if err := keyInput(inputJSON, &in); err != nil || in.BackupID == "" {
		return encodeResponse(false, nil, "backupId is required", "INVALID_INPUT")
	}
	if err := keyStore().ForgetBackup(in.BackupID, in.ForgetKey); err != nil {
		return keyFail(err)
	}
	return encodeResponse(true, map[string]any{"deleted": true}, "", "")
}

// KeyStoreBackupsList lists every backup with settings in the account bundles
// this device can open, other devices' included. It holds no key, password or
// login. Device names come from the account's device list, or the last names
// kept when the server is unreachable.
// Input: {}. Output: {"backups": [{id, name, ownerDeviceId, ownerDeviceName,
// storage, lastStatus, thisDevice, workspaceId}]}.
func KeyStoreBackupsList(inputJSON string) string {
	list, err := keyStore().ListBackups(accountService().DeviceNames())
	if err != nil {
		return keyFail(err)
	}
	if list == nil {
		list = []keystore.BackupEntry{}
	}
	return encodeResponse(true, map[string]any{"backups": list}, "", "")
}

// KeyStoreBackupSettingsGet returns one backup's settings entry. The owning
// device writes it; other devices read it here.
// Input: {"backupId"}. Output: {"found": bool, "settings": BackupSettings | null}.
func KeyStoreBackupSettingsGet(inputJSON string) string {
	var in struct {
		BackupID string `json:"backupId"`
	}
	if err := keyInput(inputJSON, &in); err != nil || in.BackupID == "" {
		return encodeResponse(false, nil, "backupId is required", "INVALID_INPUT")
	}
	settings, found, err := keyStore().Settings(in.BackupID)
	if err != nil {
		return keyFail(err)
	}
	if !found {
		return encodeResponse(true, map[string]any{"found": false, "settings": nil}, "", "")
	}
	return encodeResponse(true, map[string]any{"found": true, "settings": settings}, "", "")
}

// KeyStoreBackupSettingsPut writes one backup's settings entry. A new entry is
// owned by this device. Fields the settings type does not name are dropped, so
// no key or login can be stored this way. A workspace backup names its
// workspace in settings.workspaceId when it is first written.
// Input: {"backupId", "settings": BackupSettings}. Output: {"stored": true}.
func KeyStoreBackupSettingsPut(inputJSON string) string {
	var in struct {
		BackupID string          `json:"backupId"`
		Settings json.RawMessage `json:"settings"`
	}
	if err := keyInput(inputJSON, &in); err != nil || in.BackupID == "" || len(in.Settings) == 0 {
		return encodeResponse(false, nil, "backupId and settings are required", "INVALID_INPUT")
	}
	var settings keystore.BackupSettings
	if err := json.Unmarshal(in.Settings, &settings); err != nil {
		return encodeResponse(false, nil, "settings must be an object", "INVALID_INPUT")
	}
	if err := keyStore().PutSettings(in.BackupID, settings); err != nil {
		return keyFail(err)
	}
	return encodeResponse(true, map[string]any{"stored": true}, "", "")
}

// KeyStoreForgetLogin removes a storage login that no backup uses, in any space.
// A login a backup still uses stays and the answer is LOGIN_IN_USE. Cancelling
// the folder picker leaves such a login behind; this removes it.
// Input: {"token"}. Output: {"success": true}.
func KeyStoreForgetLogin(inputJSON string) string {
	var in struct {
		Token string `json:"token"`
	}
	if err := keyInput(inputJSON, &in); err != nil || in.Token == "" {
		return encodeResponse(false, nil, "token is required", "INVALID_INPUT")
	}
	if err := checkLoginRight(in.Token); err != nil {
		return keyFail(err)
	}
	if err := keyStore().ForgetLogin(in.Token); err != nil {
		return keyFail(err)
	}
	return encodeResponse(true, map[string]any{"success": true}, "", "")
}
