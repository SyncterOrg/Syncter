//go:build js && wasm

package main

import (
	"context"
	"errors"
	"sync"

	"github.com/SyncterOrg/Syncter/go/internal/backend"
	"github.com/SyncterOrg/Syncter/go/internal/keystore"
)

// webDeleteRun is the progress of the running web deletion, for accountDeleteProgress.
var webDeleteRun struct {
	mu     sync.Mutex
	active bool
	total  int
	done   int
}

// accountDeleteMethod runs one account deletion export on the web. ok is false when
// method is not one of them. The names are the desktop exports in camelCase.
func accountDeleteMethod(method, payload string) (out string, ok bool) {
	switch method {
	case "accountDeleteCheck":
		blocking, err := browserAccount.BlockingWorkspaces()
		if err != nil {
			return accountFailJSON(err), true
		}
		targets, storages, otherDevices, err := browserKeys.DeletePlan()
		if err != nil {
			return browserKeyFail(err), true
		}
		owned := make([]map[string]string, 0, len(blocking))
		for _, ws := range blocking {
			owned = append(owned, map[string]string{"id": ws.ID, "name": ws.Name})
		}
		return accountOKJSON(map[string]any{
			"ownedWorkspaces":       owned,
			"storages":              storages,
			"backupsAtStorage":      len(targets),
			"backupsOnOtherDevices": otherDevices,
		}, nil), true
	case "accountDelete":
		var in struct {
			DeleteBackups bool `json:"deleteBackups"`
		}
		if err := accountInputJSON(payload, &in); err != nil {
			return encodeResponseJSON(false, nil, "request JSON is invalid", "INVALID_INPUT"), true
		}
		blocking, err := browserAccount.BlockingWorkspaces()
		if err != nil {
			return accountFailJSON(err), true
		}
		if len(blocking) > 0 {
			names := make([]map[string]string, 0, len(blocking))
			for _, ws := range blocking {
				names = append(names, map[string]string{"id": ws.ID, "name": ws.Name})
			}
			return encodeResponseJSON(false, map[string]any{"workspaces": names},
				"Hand over ownership of these workspaces first.", "owns_workspaces"), true
		}
		left, err := browserAccount.KeysOnlyHere()
		if err != nil {
			return accountFailJSON(err), true
		}
		if left > 0 {
			return encodeResponseJSON(false, nil,
				"Some backups on this device are not in your account yet. Connect to the internet, then delete the account.",
				"keys_not_moved"), true
		}
		webDeleteRun.mu.Lock()
		webDeleteRun.active = true
		webDeleteRun.done = 0
		webDeleteRun.total = 0
		webDeleteRun.mu.Unlock()
		defer func() {
			webDeleteRun.mu.Lock()
			webDeleteRun.active = false
			webDeleteRun.mu.Unlock()
		}()
		var targets []keystore.BackupEntry
		if in.DeleteBackups {
			if targets, _, _, err = browserKeys.DeletePlan(); err != nil {
				return browserKeyFail(err), true
			}
			webDeleteRun.mu.Lock()
			webDeleteRun.total = len(targets)
			webDeleteRun.mu.Unlock()
			for i, target := range targets {
				if err := webDeleteBackupAtStorage(target); err != nil {
					return encodeResponseJSON(false, webDeleteLeft(targets, i),
						"Some backups could not be deleted at storage. The account was kept.", "BACKUPS_NOT_DELETED"), true
				}
				webDeleteRun.mu.Lock()
				webDeleteRun.done = i + 1
				webDeleteRun.mu.Unlock()
			}
		}
		if err := browserAccount.DeleteAccount(); err != nil {
			return accountFailJSON(err), true
		}
		return accountOKJSON(map[string]any{"deleted": true, "deletedIds": webDeletedIDs(targets)}, nil), true
	case "accountDeleteProgress":
		webDeleteRun.mu.Lock()
		defer webDeleteRun.mu.Unlock()
		return encodeResponseJSON(true, map[string]any{
			"active": webDeleteRun.active,
			"total":  webDeleteRun.total,
			"done":   webDeleteRun.done,
		}, "", ""), true
	}
	return "", false
}

// webDeleteLeft names the backups a web deletion did not reach, and lists the IDs
// of the ones it deleted.
func webDeleteLeft(targets []keystore.BackupEntry, done int) map[string]any {
	names := make([]string, 0, len(targets)-done)
	for _, t := range targets[done:] {
		names = append(names, t.Name)
	}
	return map[string]any{"names": names, "deletedIds": webDeletedIDs(targets[:done])}
}

func webDeletedIDs(targets []keystore.BackupEntry) []string {
	ids := make([]string, 0, len(targets))
	for _, t := range targets {
		ids = append(ids, t.ID)
	}
	return ids
}

// webDeleteBackupAtStorage deletes one personal backup's repository at its storage,
// then drops the backup from the account, as the desktop does. The remote comes from the backup's login in the key store; the access key too.
func webDeleteBackupAtStorage(target keystore.BackupEntry) error {
	if target.Path == "" {
		return errors.New("backup has no storage path")
	}
	password, err := browserKeys.Password(target.ID)
	if err != nil {
		return err
	}
	cfg, err := browserKeys.Login(target.Storage)
	if err != nil {
		return err
	}
	remote := cfg[keystore.LoginRemoteName]
	if remote == "" {
		return keystore.ErrNoLogin
	}
	if err := registerWebLoginRemote(remote); err != nil {
		return err
	}
	ctx := context.Background()
	be, err := backend.NewRcloneBackend(ctx, remote, target.Path)
	if err != nil {
		return err
	}
	if err := browserAccount.DeleteBackupFiles(ctx, target.ID, be, password); err != nil {
		return err
	}
	return browserKeys.ForgetDeletedBackup(target.ID)
}
