package account

import (
	"encoding/json"

	"github.com/SyncterOrg/Syncter/go/internal/keystore"
)

// moveVaultKeysLocked moves the backup keys, storage logins and backup settings
// this device keeps without an account into the account bundle. It returns how
// many backups moved. The bundle is written first and the vault keeps its copies
// until that write succeeds, so a failed or interrupted move leaves the vault as
// it was. The next sign-in, account pass or sign-out retries it.
func (s *Service) moveVaultKeysLocked(st *state) (int, error) {
	if _, err := s.openedVault(); err != nil {
		return 0, err
	}
	// The web build has no device vault, so it has no keys to move.
	dv := s.vaultOrNil()
	if dv == nil {
		return 0, nil
	}
	moved := keystore.NoAccountKeys(dv)
	if keystore.Count(moved) == 0 {
		return 0, nil
	}
	key, err := s.bundleKeyLocked(st)
	if err != nil {
		return 0, err
	}
	// Settings written before sign-in have no owner. This device is the owner
	// now, so no other device can change them.
	for id, entry := range moved.BackupSettings {
		var bs keystore.BackupSettings
		if json.Unmarshal(entry.Value, &bs) != nil || bs.OwnerDeviceID != "" {
			continue
		}
		bs.OwnerDeviceID = st.DeviceID
		raw, err := json.Marshal(bs)
		if err != nil {
			return 0, err
		}
		moved.BackupSettings.Put(id, raw, 0)
	}
	saved, err := s.casBundleLocked(st, key, mergeInto(Bundle{
		BackupKeys:     moved.BackupKeys,
		StorageLogins:  moved.StorageLogins,
		BackupSettings: moved.BackupSettings,
	}))
	if err != nil {
		return 0, err
	}
	// The server has the keys. A failed copy save only costs offline reads.
	_ = s.rememberPersonalLocked(saved, false)
	if err := keystore.DropMoved(dv, moved); err != nil {
		return 0, err
	}
	return backupsIn(moved), nil
}

// backupsIn counts the distinct backups that have a key or settings in k.
func backupsIn(k keystore.Keys) int {
	ids := map[string]bool{}
	for id := range k.BackupKeys {
		ids[id] = true
	}
	for id := range k.BackupSettings {
		ids[id] = true
	}
	return len(ids)
}

// vaultHoldsNoAccountKeys reports whether the vault still keeps keys, logins or
// settings that are not in the account bundle.
func (s *Service) vaultHoldsNoAccountKeys() (int, error) {
	if _, err := s.openedVault(); err != nil {
		return 0, err
	}
	dv := s.vaultOrNil()
	if dv == nil {
		return 0, nil
	}
	return keystore.Count(keystore.NoAccountKeys(dv)), nil
}
