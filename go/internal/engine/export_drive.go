//go:build !js

package engine

import (
	"encoding/json"
	"errors"
	"sync"

	"github.com/SyncterOrg/Syncter/go/internal/appdirs"
	"github.com/SyncterOrg/Syncter/go/internal/debuglog"
	"github.com/SyncterOrg/Syncter/go/internal/drive"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	"github.com/SyncterOrg/Syncter/go/internal/vault"
)

// ============================================================================
// DESKTOP DRIVE
// ============================================================================

// The drive is one per process. Its server runs only while this process holds
// the scheduler lock, so two processes never serve it at once.
var (
	driveMu      sync.Mutex
	driveSingle  *drive.Drive
	driveVaultFn func() *vault.Vault
	// driveDataDir and driveDBPath are the folder and database the scheduler
	// runs on. They are empty until it takes the lock; the app defaults apply then.
	driveDataDir string
	driveDBPath  string
	// driveSecretsFor makes the drive's secure storage. Tests replace it so the
	// real keychain and key file are never touched.
	driveSecretsFor = drive.NewSecrets
)

// openDriveStore opens the app database for the drive's reads and writes.
func openDriveStore() (*store.Store, error) {
	driveMu.Lock()
	path := driveDBPath
	driveMu.Unlock()
	if path == "" {
		path = appdirs.DatabasePath()
	}
	return store.Open(path)
}

// currentDriveVault returns the open vault the drive reads backup passwords
// from, or nil when the lock holder gave none.
func currentDriveVault() *vault.Vault {
	driveMu.Lock()
	fn := driveVaultFn
	driveMu.Unlock()
	if fn == nil {
		return nil
	}
	return fn()
}

// driveInstance returns the process's drive, made on first use.
func driveInstance() *drive.Drive {
	driveMu.Lock()
	defer driveMu.Unlock()
	if driveSingle == nil {
		dir := driveFolderLocked()
		driveSingle = drive.New(drive.Options{
			DataDir: dir,
			Open:    openDriveStore,
			Key:     driveVaultPassword,
			Files:   driveFiles{},
			List:    driveSnapshotList,
			Secrets: driveSecretsFor(dir),

			WorkspaceBackup: isWorkspaceBackup,
		})
	}
	return driveSingle
}

// isWorkspaceBackup reports whether a backup's settings name a workspace. A
// backup whose settings cannot be read is left off the drive too.
func isWorkspaceBackup(backupID string) bool {
	settings, found, err := keyStore().Settings(backupID)
	if err != nil {
		return true
	}
	return found && settings.WorkspaceID != ""
}

// driveFolderLocked is driveFolder for callers that hold driveMu.
func driveFolderLocked() string {
	if driveDataDir != "" {
		return driveDataDir
	}
	return appdirs.DataDir()
}

// DriveLeaseAcquired runs when this process takes the scheduler lock. The drive
// serves here when it is on. dataDir and databasePath are the scheduler's paths
// (empty for the app defaults); vaultFn gives the open vault for backup passwords.
func DriveLeaseAcquired(dataDir, databasePath string, vaultFn func() *vault.Vault) {
	driveMu.Lock()
	driveVaultFn = vaultFn
	if dataDir != "" {
		driveDataDir = dataDir
	}
	if databasePath != "" {
		driveDBPath = databasePath
	}
	driveMu.Unlock()
	driveInstance().SetLease(true)
}

// DriveLeaseReleased runs when this process gives up the scheduler lock.
func DriveLeaseReleased() {
	driveInstance().SetLease(false)
}

// driveFailure encodes a drive error with its stable code.
func driveFailure(err error) string {
	var de *drive.Error
	if errors.As(err, &de) {
		return encodeResponse(false, nil, de.Message, de.Code)
	}
	debuglog.Printf("[Drive] %v", err)
	return encodeResponse(false, nil, "the drive settings could not be read or saved", "STORE_ERROR")
}

// DriveStatus reports whether the drive is on, serving and where.
func DriveStatus() string {
	status, err := driveInstance().Status()
	if err != nil {
		return driveFailure(err)
	}
	return encodeResponse(true, status, "", "")
}

// DriveStart turns the drive on and makes its secret when none is stored.
func DriveStart() string {
	status, err := driveInstance().Start()
	if err != nil {
		return driveFailure(err)
	}
	return encodeResponse(true, status, "", "")
}

// DriveRename saves the drive name the desktop shows. Input: {"name": "..."}.
// A running drive keeps serving; the mount moves on the next DriveMount.
func DriveRename(inputJSON string) string {
	var req struct {
		Name string `json:"name"`
	}
	if err := json.Unmarshal([]byte(inputJSON), &req); err != nil {
		return encodeResponse(false, nil, "invalid JSON: "+err.Error(), "INVALID_INPUT")
	}
	status, err := driveInstance().Rename(req.Name)
	if err != nil {
		return driveFailure(err)
	}
	return encodeResponse(true, status, "", "")
}

// DriveStop turns the drive off and removes its secret and mount entries.
func DriveStop() string {
	status, err := driveInstance().Stop()
	if err != nil {
		return driveFailure(err)
	}
	return encodeResponse(true, status, "", "")
}

// DriveMount adds the drive to the desktop's sidebar or drive list.
func DriveMount() string {
	result, err := driveInstance().Mount()
	if err != nil {
		return driveFailure(err)
	}
	return encodeResponse(true, result, "", "")
}

// DriveWindowsLimit reads the WebClient file size limit (Windows only).
func DriveWindowsLimit() string {
	limit, err := drive.WindowsFileSizeLimit()
	if err != nil {
		return driveFailure(err)
	}
	return encodeResponse(true, map[string]any{
		"limit_bytes": limit,
		"fixed":       limit >= drive.FixedLimitBytes,
	}, "", "")
}

// DriveWindowsLimitFix raises the WebClient limit after an administrator prompt
// (Windows only). The result is done, cancelled or failed.
func DriveWindowsLimitFix() string {
	result, err := drive.FixWindowsFileSizeLimit()
	if err != nil {
		return driveFailure(err)
	}
	return encodeResponse(true, map[string]string{"result": result}, "", "")
}
