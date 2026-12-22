//go:build !js

package engine

import (
	"context"
	"errors"

	"github.com/SyncterOrg/Syncter/go/internal/backend"
	"github.com/SyncterOrg/Syncter/go/internal/keystore"
)

// openBackupStorage opens a personal backup's repository for the account pass
// that replaces access keys. An own-disk backup opens from this disk. Another
// backup opens through the login for its storage, which this device registers
// as an rclone remote. Without the login the error says so, and the backup waits
// for a device that has it.
func openBackupStorage(ctx context.Context, set keystore.BackupSettings) (*backend.RcloneBackend, error) {
	if set.Path == "" {
		return nil, errors.New("backup has no storage path")
	}
	remote := "local"
	if set.Connection != "" {
		name, err := connectLoginRemote(set.Connection)
		if err != nil {
			return nil, err
		}
		remote = name
	} else if set.StorageType != "" && set.StorageType != "local" {
		return nil, errors.New("backup has no storage login")
	}
	return backend.NewRcloneBackend(ctx, remote, set.Path)
}
