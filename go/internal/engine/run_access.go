//go:build !js

package engine

import (
	"encoding/json"
	"errors"
	"strings"

	"github.com/SyncterOrg/Syncter/go/internal/store"
	"github.com/SyncterOrg/Syncter/go/internal/vault"
)

// AccessError is a key or a storage login that work could not get, with the
// stable code of the engine envelope.
type AccessError struct {
	Code    string
	Message string
}

func (e *AccessError) Error() string { return e.Message + " (" + e.Code + ")" }

// accessError gives err the code and text the key exports answer with.
func accessError(err error) error {
	return envelopeError(keyFail(err))
}

// envelopeError is the failure of an engine envelope, or nil for a success.
func envelopeError(resp string) error {
	var env struct {
		Success bool   `json:"success"`
		Error   string `json:"error"`
		Code    string `json:"code"`
	}
	if err := json.Unmarshal([]byte(resp), &env); err != nil {
		return err
	}
	if env.Success {
		return nil
	}
	return &AccessError{Code: env.Code, Message: env.Error}
}

// accessFail answers an export with err.
func accessFail(err error) string {
	var ae *AccessError
	if errors.As(err, &ae) {
		return encodeResponse(false, nil, ae.Message, ae.Code)
	}
	return keyFail(err)
}

// adoptVault makes v the key store's vault when the process opened no vault for
// it: a scheduler that runs without the app hands its own vault in.
func adoptVault(v *vault.Vault) {
	if v == nil || !v.Unlocked() {
		return
	}
	if cur := currentKeyVault(); cur == nil || !cur.Unlocked() {
		setKeyVault(v)
	}
}

// BackupKey returns the access key of a backup for work that runs beside the
// app: schedules, clean-ups, the CLI and the drive. It reads the account's keys
// first, as every export that takes a backup ID does: signing in moves the keys
// there and takes them out of the vault. A key only the vault v holds still counts.
func BackupKey(v *vault.Vault, backupID string) (string, error) {
	adoptVault(v)
	key, err := keyStore().Password(backupID)
	if err == nil {
		return key, nil
	}
	if v != nil {
		if key, ok := v.BackupKey(backupID); ok && key != "" {
			return key, nil
		}
	}
	return "", accessError(err)
}

// ForgetBackupKey drops the access key of a backup from the account and from
// the vault v. A backup without a key is fine. The key of a workspace's backup
// stays: every member opens the backup with it.
func ForgetBackupKey(v *vault.Vault, backupID string) error {
	adoptVault(v)
	settings, _, err := keyStore().Settings(backupID)
	if err != nil {
		return accessError(err)
	}
	if settings.WorkspaceID != "" {
		return &AccessError{Code: "WORKSPACE_KEY", Message: "the backup belongs to a workspace, whose members need its key"}
	}
	if err := keyStore().Remove(backupID); err != nil {
		return accessError(err)
	}
	if v != nil {
		return v.RemoveBackupKey(backupID)
	}
	return nil
}

// StoredLoginRemote registers remote in rclone from the login the key store
// keeps under token, and returns its name. An empty remote takes the name saved
// with the login. renew asks for a new cloud sign-in even when the stored one
// still looks valid, after the storage refused it.
func StoredLoginRemote(v *vault.Vault, remote, token string, renew bool) (string, error) {
	adoptVault(v)
	cfg, err := keyStore().Login(token)
	if err != nil {
		return "", accessError(err)
	}
	if remote == "" {
		if remote, err = savedRemoteName(token, cfg); err != nil {
			return "", accessError(err)
		}
	}
	if err := ensureLoginRemote(remote, token, cfg, renew); err != nil {
		return "", err
	}
	return remote, nil
}

// registerRowLogin registers the storage of a repository row from its stored
// login. A local repository has none.
func registerRowLogin(v *vault.Vault, repo store.Repository) error {
	remote := repo.RemoteName
	if remote == "" || remote == "local" {
		return nil
	}
	var row struct {
		LoginToken string `json:"loginToken"`
	}
	// A row that cannot be read names no login, and that is the error.
	_ = json.Unmarshal([]byte(repo.RcloneConfig), &row)
	_, err := StoredLoginRemote(v, remote, strings.TrimSpace(row.LoginToken), false)
	return err
}
