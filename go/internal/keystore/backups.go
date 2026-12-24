package keystore

import (
	"encoding/json"
	"errors"
	"sort"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/vault"
)

// BackupEntry is one backup listed from the account bundles. It holds no key,
// login or password: the list is for choosing a backup to browse or restore.
type BackupEntry struct {
	ID              string      `json:"id"`
	Name            string      `json:"name"`
	OwnerDeviceID   string      `json:"ownerDeviceId"`
	OwnerDeviceName string      `json:"ownerDeviceName"`
	Storage         string      `json:"storage"`
	Path            string      `json:"path"`
	StorageType     string      `json:"storageType"`
	StorageName     string      `json:"storageName"`
	LastStatus      *LastStatus `json:"lastStatus"`
	ThisDevice      bool        `json:"thisDevice"`
	WorkspaceID     string      `json:"workspaceId"`
}

// RecordLastStatus writes a finished run's summary into the backup's settings
// entry. It changes only an entry that exists, and only on the device that owns
// it (other devices are refused with ErrNotOwner).
func (s *Store) RecordLastStatus(backupID string, last LastStatus) error {
	return s.changeSettings(backupID, "", func(old BackupSettings, has bool) (BackupSettings, error) {
		if !has {
			return old, errKeepStored
		}
		old.LastStatus = &last
		return old, nil
	})
}

// ForgetBackup drops a deleted backup's settings entry. With forgetKey it also
// drops the backup's access key. In the account bundle each one becomes a
// deletion marker, so an older copy from another device cannot bring it back.
// Only the owning device may remove the settings entry. The key is kept when
// forgetKey is false, so the backup can be connected again.
func (s *Store) ForgetBackup(backupID string, forgetKey bool) error {
	return s.forgetBackup(backupID, forgetKey, false)
}

// ForgetDeletedBackup drops the settings and key of a backup whose files were
// just deleted at its storage. Any device of the account may do it: nothing is
// left for the owning device to back up to or restore from.
func (s *Store) ForgetDeletedBackup(backupID string) error {
	return s.forgetBackup(backupID, true, true)
}

func (s *Store) forgetBackup(backupID string, forgetKey, anyDevice bool) error {
	if backupID == "" {
		return errors.New("keystore: backup ID is required")
	}
	if src := s.bundle(); src != nil {
		scope, keys, found, err := locate(src, backupID)
		if err != nil || !found {
			return err
		}
		_, hasSettings := liveJSON(keys.BackupSettings, backupID)
		_, hasKey := liveJSON(keys.BackupKeys, backupID)
		dropKey := forgetKey && hasKey
		if hasSettings {
			raw, _ := liveJSON(keys.BackupSettings, backupID)
			if owner := ownerOf(raw); !anyDevice && owner != "" && owner != src.DeviceID() {
				return ErrNotOwner
			}
		}
		if !hasSettings && !dropKey {
			return nil
		}
		return src.Change(scope, func(k *Keys) error {
			if hasSettings {
				k.BackupSettings.Delete(backupID, k.BackupSettings.Next(backupID, time.Now()))
			}
			if dropKey {
				k.BackupKeys.Delete(backupID, k.BackupKeys.Next(backupID, time.Now()))
			}
			return nil
		})
	}
	v, err := s.open()
	if err != nil {
		return err
	}
	return v.EditData(func(d *vault.Data) error {
		all := decodeSettings(d.Settings[settingBackupSettings])
		_, hasSettings := all[backupID]
		_, hasKey := d.BackupKeys[backupID]
		if !hasSettings && !(forgetKey && hasKey) {
			return vault.ErrNoChange
		}
		if hasSettings {
			delete(all, backupID)
			d.Settings[settingBackupSettings] = all
		}
		if forgetKey {
			delete(d.BackupKeys, backupID)
		}
		return nil
	})
}

// ownerOf returns the owner device ID of a settings value, or "" when it has none.
func ownerOf(raw []byte) string {
	var s BackupSettings
	if err := json.Unmarshal(raw, &s); err != nil {
		return ""
	}
	return s.OwnerDeviceID
}

// ListBackups returns every backup with a settings entry in the account bundles
// this device can open, or in the vault when no account is signed in. names maps
// device IDs to device names. This device's backups come first, then the rest
// by ID. The result holds no key or login.
func (s *Store) ListBackups(names map[string]string) ([]BackupEntry, error) {
	return s.listBackups(names, true)
}

// BackupPaths returns the paths of the backups stored with the login storage, by
// any device. A recent copy of the bundles on this device answers.
func (s *Store) BackupPaths(storage string) ([]string, error) {
	list, err := s.listBackups(nil, false)
	if err != nil {
		return nil, err
	}
	var out []string
	for _, b := range list {
		if b.Storage == storage {
			out = append(out, b.Path)
		}
	}
	return out, nil
}

func (s *Store) listBackups(names map[string]string, fresh bool) ([]BackupEntry, error) {
	var out []BackupEntry
	if src := s.bundle(); src != nil {
		me := src.DeviceID()
		scopes := append([]string{""}, src.Workspaces()...)
		sort.Strings(scopes[1:])
		seen := map[string]bool{}
		for _, scope := range scopes {
			k, err := src.Read(scope, fresh)
			if err != nil {
				if scope == "" {
					return nil, err
				}
				continue
			}
			for id, entry := range k.BackupSettings {
				if entry.Deleted || seen[id] {
					continue
				}
				seen[id] = true
				out = append(out, entryFor(id, scope, entry.Value, me, names))
			}
		}
	} else {
		v, err := s.open()
		if err != nil {
			return nil, err
		}
		for id, raw := range decodeSettings(settingOf(v, settingBackupSettings)) {
			out = append(out, entryFor(id, "", raw, "", names))
		}
	}
	sort.SliceStable(out, func(i, j int) bool {
		if out[i].ThisDevice != out[j].ThisDevice {
			return out[i].ThisDevice
		}
		return out[i].ID < out[j].ID
	})
	return out, nil
}

// entryFor builds the list row of one backup from its settings value. A value
// that does not decode gives a row with only the ID.
func entryFor(id, scope string, raw []byte, me string, names map[string]string) BackupEntry {
	e := BackupEntry{ID: id, WorkspaceID: scope, ThisDevice: true}
	var set BackupSettings
	if err := json.Unmarshal(raw, &set); err != nil {
		return e
	}
	e.Name = set.Name
	e.OwnerDeviceID = set.OwnerDeviceID
	e.OwnerDeviceName = names[set.OwnerDeviceID]
	e.Storage = set.Connection
	e.Path = set.Path
	e.StorageType = set.StorageType
	e.StorageName = set.StorageName
	e.LastStatus = set.LastStatus
	e.ThisDevice = set.OwnerDeviceID == "" || set.OwnerDeviceID == me
	return e
}
