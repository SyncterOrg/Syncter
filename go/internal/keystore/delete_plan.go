package keystore

import "sort"

// ThisDeviceStorage names this device's own disk among a deletion's storages.
const ThisDeviceStorage = "This device"

// OnOwnDisk reports whether the backup lies on its owner device's own disk: it
// has no connection and no cloud or server type.
func (e BackupEntry) OnOwnDisk() bool {
	return e.Storage == "" && (e.StorageType == "" || e.StorageType == "local")
}

// DeletePlan lists the personal backups that deleting the account can delete:
// every one at a storage, and those on this device's own disk. otherDevices
// counts the ones on another device's own disk, which this device cannot reach.
// Team backups belong to their workspace and are left out.
func (s *Store) DeletePlan() (targets []BackupEntry, storages []string, otherDevices int, err error) {
	entries, err := s.ListBackups(nil)
	if err != nil {
		return nil, nil, 0, err
	}
	names := map[string]bool{}
	for _, e := range entries {
		if e.WorkspaceID != "" {
			continue
		}
		if e.OnOwnDisk() && !e.ThisDevice {
			otherDevices++
			continue
		}
		targets = append(targets, e)
		switch {
		case e.OnOwnDisk():
			names[ThisDeviceStorage] = true
		case e.StorageName != "":
			names[e.StorageName] = true
		default:
			names[e.StorageType] = true
		}
	}
	storages = make([]string, 0, len(names))
	for name := range names {
		storages = append(storages, name)
	}
	sort.Strings(storages)
	return targets, storages, otherDevices, nil
}
