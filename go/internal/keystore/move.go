package keystore

import (
	"encoding/json"

	"github.com/SyncterOrg/Syncter/go/internal/vault"
)

// NoAccountKeys returns what the vault holds for a device without an account:
// backup keys, storage logins and backup settings. The vault keeps no change
// times, so each entry is at time 0. The sign-in move writes them into the
// account bundle, where any change from another device wins.
func NoAccountKeys(v *vault.Vault) Keys {
	k := Keys{BackupKeys: Entries{}, StorageLogins: Entries{}, BackupSettings: Entries{}}
	for id, pw := range v.BackupKeys() {
		raw, _ := json.Marshal(pw)
		k.BackupKeys.Put(id, raw, 0)
	}
	for token, cfg := range decodeLogins(settingOf(v, settingLogins)) {
		raw, _ := json.Marshal(cfg)
		k.StorageLogins.Put(token, raw, 0)
	}
	for id, raw := range decodeSettings(settingOf(v, settingBackupSettings)) {
		k.BackupSettings.Put(id, raw, 0)
	}
	return k
}

// Count returns how many keys, logins and settings k holds.
func Count(k Keys) int {
	return len(k.BackupKeys) + len(k.StorageLogins) + len(k.BackupSettings)
}

// DropMoved removes from the vault the entries that moved into the account
// bundle. It is one write, so a failure leaves every entry in the vault.
func DropMoved(v *vault.Vault, moved Keys) error {
	return v.EditData(func(d *vault.Data) error {
		for id := range moved.BackupKeys {
			delete(d.BackupKeys, id)
		}
		dropIDs(d, settingLogins, moved.StorageLogins)
		dropIDs(d, settingBackupSettings, moved.BackupSettings)
		return nil
	})
}

// dropIDs removes the ids in entries from the map setting key. The setting is
// read through its JSON form, because it may hold generic or typed maps. An
// empty map is removed.
func dropIDs(d *vault.Data, key string, entries Entries) {
	raw, ok := d.Settings[key]
	if !ok {
		return
	}
	encoded, err := json.Marshal(raw)
	if err != nil {
		return
	}
	var m map[string]json.RawMessage
	if err := json.Unmarshal(encoded, &m); err != nil {
		return
	}
	for id := range entries {
		delete(m, id)
	}
	if len(m) == 0 {
		delete(d.Settings, key)
		return
	}
	d.Settings[key] = m
}
