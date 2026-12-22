//go:build !js

package engine

import (
	"github.com/SyncterOrg/Syncter/go/internal/account"
	"github.com/SyncterOrg/Syncter/go/internal/keystore"
)

// KeyStoreOpenBackup gives the target of a backup by its ID. For a backup on
// remote storage, the remote is registered from the connection's login, so
// another device needs no secret. The app then passes {remote, path} to the
// ...ByBackup exports, which work on that repository and leave the current
// connection unchanged. A backup on this device's own disk gives remote "local".
// Input: {"backupId"}. Output: {"remote", "path", "thisDevice"}.
func KeyStoreOpenBackup(inputJSON string) string {
	var in struct {
		BackupID string `json:"backupId"`
	}
	if err := keyInput(inputJSON, &in); err != nil || in.BackupID == "" {
		return encodeResponse(false, nil, "backupId is required", "INVALID_INPUT")
	}
	s := keyStore()
	settings, found, err := s.Settings(in.BackupID)
	if err != nil {
		return keyFail(err)
	}
	if !found {
		return encodeResponse(false, nil, "This backup is not in your account.", "BACKUP_NOT_FOUND")
	}
	thisDevice := settings.OwnerDeviceID == "" || settings.OwnerDeviceID == account.KeySource(accountService()).DeviceID()
	// No connection and no storage type (or local) is a folder on the owner's disk.
	// No connection with a cloud or server type has lost its login: nothing to open.
	local := settings.Connection == "" && (settings.StorageType == "" || settings.StorageType == "local")
	if settings.Connection == "" && !local {
		return keyFail(keystore.ErrNoLogin)
	}
	if local && !thisDevice {
		return encodeResponse(false, nil, "This backup is stored on another device.", "BACKUP_ON_OTHER_DEVICE")
	}
	if settings.Path == "" {
		return encodeResponse(false, nil, "This backup has no storage path yet.", "BACKUP_NOT_FOUND")
	}
	if !s.Has(in.BackupID) {
		return keyFail(keystore.ErrNoKey)
	}
	remote := "local"
	if !local {
		if remote, err = connectLoginRemote(settings.Connection); err != nil {
			return keyFail(err)
		}
	}
	return encodeResponse(true, map[string]any{
		"remote":     remote,
		"path":       settings.Path,
		"thisDevice": thisDevice,
	}, "", "")
}
