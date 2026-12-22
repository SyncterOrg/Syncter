//go:build !js

package engine

import (
	"context"
	"errors"
	"sync"

	"github.com/SyncterOrg/Syncter/go/internal/account"
	"github.com/SyncterOrg/Syncter/go/internal/backend"
	"github.com/SyncterOrg/Syncter/go/internal/keystore"
)

// accountDeleteKind is the cancel kind of an account deletion. CancelOperation
// with this kind stops it before the next backup and leaves the account.
const accountDeleteKind = "account_delete"

// accountDeleteRun is the progress of the running deletion, for AccountDeleteProgress.
var accountDeleteRun struct {
	mu     sync.Mutex
	active bool
	total  int
	done   int
}

// AccountDeleteCheck says what deleting the account touches, for the review
// screen. Input: {}. Output: {"ownedWorkspaces": [{id, name}], "storages": [name],
// "backupsAtStorage": int, "backupsOnOtherDevices": int}. ownedWorkspaces lists
// the workspaces that must be handed over first.
func AccountDeleteCheck(inputJSON string) string {
	blocking, err := accountService().BlockingWorkspaces()
	if err != nil {
		return accountFail(err)
	}
	targets, storages, otherDevices, err := keyStore().DeletePlan()
	if err != nil {
		return keyFail(err)
	}
	owned := make([]map[string]string, 0, len(blocking))
	for _, ws := range blocking {
		owned = append(owned, map[string]string{"id": ws.ID, "name": ws.Name})
	}
	return accountOK(map[string]any{
		"ownedWorkspaces":       owned,
		"storages":              storages,
		"backupsAtStorage":      len(targets),
		"backupsOnOtherDevices": otherDevices,
	})
}

// AccountDelete deletes the account. With deleteBackups, the personal backups'
// data at storage is deleted first, one by one, and only then the account. If one
// backup cannot be deleted, the account stays and the answer is BACKUPS_NOT_DELETED
// with the names of the backups still there. Every answer lists the deleted backups
// in deletedIds. Input: {"deleteBackups": bool}.
// Output: {"deleted": true, "deletedIds": [id]}. Cancel with CancelOperation("account_delete").
func AccountDelete(inputJSON string) (out string) {
	var in struct {
		DeleteBackups bool `json:"deleteBackups"`
	}
	if err := accountInput(inputJSON, &in); err != nil {
		return encodeResponse(false, nil, "request JSON is invalid", "INVALID_INPUT")
	}
	svc := accountService()
	blocking, err := svc.BlockingWorkspaces()
	if err != nil {
		return accountFail(err)
	}
	if len(blocking) > 0 {
		names := make([]map[string]string, 0, len(blocking))
		for _, ws := range blocking {
			names = append(names, map[string]string{"id": ws.ID, "name": ws.Name})
		}
		return encodeResponse(false, map[string]any{"workspaces": names},
			"Hand over ownership of these workspaces first.", "owns_workspaces")
	}
	if v := currentKeyVault(); v != nil && v.Unlocked() && keystore.Count(keystore.NoAccountKeys(v)) > 0 {
		return encodeResponse(false, nil,
			"Some backups on this device are not in your account yet. Connect to the internet, then delete the account.",
			"keys_not_moved")
	}

	ctx, done := operation(accountDeleteKind)
	defer func() { out = done(out) }()
	accountDeleteRun.mu.Lock()
	accountDeleteRun.active = true
	accountDeleteRun.done = 0
	accountDeleteRun.total = 0
	accountDeleteRun.mu.Unlock()
	defer func() {
		accountDeleteRun.mu.Lock()
		accountDeleteRun.active = false
		accountDeleteRun.mu.Unlock()
	}()

	var targets []keystore.BackupEntry
	if in.DeleteBackups {
		if targets, _, _, err = keyStore().DeletePlan(); err != nil {
			return keyFail(err)
		}
		accountDeleteRun.mu.Lock()
		accountDeleteRun.total = len(targets)
		accountDeleteRun.mu.Unlock()
		for i, target := range targets {
			if ctx.Err() != nil {
				return encodeResponseWithExitCode(false, accountDeleteLeft(targets, i), "account deletion cancelled", "CANCELLED", 1)
			}
			if err := deleteBackupAtStorage(ctx, target); err != nil {
				if ctx.Err() != nil {
					return encodeResponseWithExitCode(false, accountDeleteLeft(targets, i), "account deletion cancelled", "CANCELLED", 1)
				}
				return encodeResponse(false, accountDeleteLeft(targets, i),
					"Some backups could not be deleted at storage. The account was kept.", "BACKUPS_NOT_DELETED")
			}
			accountDeleteRun.mu.Lock()
			accountDeleteRun.done = i + 1
			accountDeleteRun.mu.Unlock()
		}
	}

	if err := svc.DeleteAccount(); err != nil {
		return accountFail(err)
	}
	if v := currentKeyVault(); v != nil && v.Unlocked() {
		// The account's keys were in the bundle; a wipe leaves nothing behind here.
		_ = keystore.DropMoved(v, keystore.NoAccountKeys(v))
	}
	return accountOK(map[string]any{"deleted": true, "deletedIds": deletedIDs(targets)})
}

// accountDeleteLeft names the backups a deletion did not reach, and lists the IDs
// of the ones it deleted, which the app then takes off its own list.
func accountDeleteLeft(targets []keystore.BackupEntry, done int) map[string]any {
	names := make([]string, 0, len(targets)-done)
	for _, t := range targets[done:] {
		names = append(names, t.Name)
	}
	return map[string]any{"names": names, "deletedIds": deletedIDs(targets[:done])}
}

func deletedIDs(targets []keystore.BackupEntry) []string {
	ids := make([]string, 0, len(targets))
	for _, t := range targets {
		ids = append(ids, t.ID)
	}
	return ids
}

// AccountDeleteProgress reports the running account deletion. Input: {}. Output: {"active",
// "total", "done"}: done counts the backups deleted so far, out of total.
func AccountDeleteProgress(inputJSON string) string {
	accountDeleteRun.mu.Lock()
	defer accountDeleteRun.mu.Unlock()
	return encodeResponse(true, map[string]any{
		"active": accountDeleteRun.active,
		"total":  accountDeleteRun.total,
		"done":   accountDeleteRun.done,
	}, "", "")
}

// deleteBackupAtStorage deletes one personal backup's repository, then drops the
// backup from the account, so a deletion that stops at a later backup leaves no
// entry without data. The remote comes from the backup's login, or is this
// device's own disk, and the access key comes from the account.
func deleteBackupAtStorage(ctx context.Context, target keystore.BackupEntry) error {
	if target.Path == "" {
		return errors.New("backup has no storage path")
	}
	password, err := keyStore().Password(target.ID)
	if err != nil {
		return err
	}
	remote := "local"
	if !target.OnOwnDisk() {
		if remote, err = connectLoginRemote(target.Storage); err != nil {
			return err
		}
	}
	be, err := backend.NewRcloneBackend(ctx, remote, target.Path)
	if err != nil {
		return err
	}
	if err := account.DeleteRepositoryFiles(ctx, be, password); err != nil {
		return err
	}
	return keyStore().ForgetDeletedBackup(target.ID)
}
