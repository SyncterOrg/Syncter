//go:build !js

package engine

import (
	"encoding/json"
	"errors"
	"os"
	"sync"

	"github.com/SyncterOrg/Syncter/go/internal/appdirs"
	"github.com/SyncterOrg/Syncter/go/internal/keystore"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	"github.com/SyncterOrg/Syncter/go/internal/vault"
)

// Every backup gets one extra restic key whose password the recovery key
// derives. The vault keeps each backup's key ID, so a later renew can remove
// the old key. Keys that could not be removed stay in the vault's pending list
// and are removed on a later open.

var errRecoverySlot = errors.New("the recovery key could not be added to a backup")

// The restic key calls. Tests replace them to make a backup fail at a chosen step.
var (
	addBackupKey    = addBackupKeyReal
	removeBackupKey = removeBackupKeyReal
)

// effectiveRemote mirrors session.EffectiveRemote: a local backup has no remote.
func effectiveRemote(r store.Repository) string {
	if r.RemoteName != "" {
		return r.RemoteName
	}
	if r.Type == "local" || r.Type == "" {
		return ""
	}
	return r.Type
}

// backupRepositories lists the backups in the app database.
func backupRepositories() ([]store.Repository, error) {
	driveMu.Lock()
	path := driveDBPath
	driveMu.Unlock()
	if path == "" {
		path = appdirs.DatabasePath()
	}
	// No database yet means no backups; there is nothing to add a key to.
	if _, err := os.Stat(path); os.IsNotExist(err) {
		return nil, nil
	}
	st, err := openDriveStore()
	if err != nil {
		return nil, err
	}
	defer st.Close()
	return st.Repositories()
}

// addRecoverySlot adds the recovery-derived key to one new backup and records
// its key ID. Without a recovery key yet, it does nothing. Once the account's
// recovery key is confirmed, the local one is being retired, so new backups
// don't get it.
func addRecoverySlot(backupID, remote, path string) error {
	if st, err := accountService().Status(); err == nil && st.SignedIn && !st.RecoveryKeyUnconfirmed {
		return nil
	}
	s := keyStore()
	newPw, ok := s.RecoveryPassword()
	if !ok {
		return nil
	}
	pw, err := s.Password(backupID)
	if err != nil {
		return errRecoverySlot
	}
	id, err := addBackupKey(pw, remote, path, newPw)
	if err != nil {
		return err
	}
	return s.SetRecoverySlot(backupID, id)
}

// addBackupKeyReal adds a restic key with newPw to the repository, opened with
// pw, and returns its key ID.
func addBackupKeyReal(pw, remote, path, newPw string) (string, error) {
	req, _ := json.Marshal(map[string]string{"remote": remote, "path": path, "password": pw, "new_password": newPw})
	return responseField(ResticAddKey(string(req)), "id")
}

// removeBackupKeyReal removes the restic key keyID from the repository.
func removeBackupKeyReal(pw, remote, path, keyID string) error {
	req, _ := json.Marshal(map[string]string{"remote": remote, "path": path, "password": pw, "id": keyID})
	if !envelopeOK(ResticRemoveKey(string(req))) {
		// A key that is already gone (replaced access keys remove every other
		// key) counts as removed, so it does not stay pending for ever.
		if gone, err := backupKeyGone(pw, remote, path, keyID); err == nil && gone {
			return nil
		}
		return errRecoverySlot
	}
	return nil
}

// backupKeyGone reports whether the repository no longer holds restic key keyID.
func backupKeyGone(pw, remote, path, keyID string) (bool, error) {
	req, _ := json.Marshal(map[string]string{"remote": remote, "path": path, "password": pw})
	var env struct {
		Success bool `json:"success"`
		Data    struct {
			Keys []struct {
				ID string `json:"id"`
			} `json:"keys"`
		} `json:"data"`
	}
	if err := json.Unmarshal([]byte(ResticListKeys(string(req))), &env); err != nil || !env.Success {
		return false, errRecoverySlot
	}
	for _, k := range env.Data.Keys {
		if k.ID == keyID {
			return false, nil
		}
	}
	return true, nil
}

// commitRecoveryKey makes normalized the recovery key of the open vault v and
// seals v with newKey. The order keeps every failure safe:
//  1. The new recovery key is added to every backup. A failure removes the
//     keys already added, and the vault is not changed.
//  2. The vault is written once with the new recovery key, the new key IDs and
//     the old keys still to remove.
//  3. The old keys are removed. A failure leaves them pending.
func commitRecoveryKey(v *vault.Vault, normalized, newKey []byte) error {
	s := storeFor(v)
	pw := keystore.RecoveryBackupPassword(normalized)
	repos, err := backupRepositories()
	if err != nil {
		return err
	}
	var removals []keystore.PendingRemoval
	for _, r := range repos {
		if old, ok := s.RecoverySlot(r.ID); ok {
			removals = append(removals, keystore.PendingRemoval{
				BackupID: r.ID, KeyID: old, Remote: effectiveRemote(r), Path: r.Path,
			})
		}
	}
	added := make([]keystore.PendingRemoval, 0, len(repos))
	slots := make(map[string]string, len(repos))
	for _, r := range repos {
		backupPw, err := s.Password(r.ID)
		if err != nil {
			rollbackAdded(s, added)
			return errRecoverySlot
		}
		id, err := addBackupKey(backupPw, effectiveRemote(r), r.Path, pw)
		if err != nil {
			rollbackAdded(s, added)
			return errRecoverySlot
		}
		added = append(added, keystore.PendingRemoval{BackupID: r.ID, KeyID: id, Remote: effectiveRemote(r), Path: r.Path})
		slots[r.ID] = id
	}
	rot := keystore.Rotation{Password: pw, Slots: slots, Removals: removals}
	if err := v.RekeyEdit(newKey, keystore.RecoveryKEK(normalized), func(d *vault.Data) {
		keystore.ApplyRotation(d, rot)
	}); err != nil {
		rollbackAdded(s, added)
		return err
	}
	return nil
}

// rollbackAdded removes keys added for a change that did not commit. A key
// that cannot be removed now is kept on the pending list.
func rollbackAdded(s *keystore.Store, added []keystore.PendingRemoval) {
	for _, r := range added {
		if err := removePending(s, r); err != nil {
			_ = s.AddPendingRemovals(r)
		}
	}
}

// removePending removes one pending key from its backup and forgets it on success.
func removePending(s *keystore.Store, r keystore.PendingRemoval) error {
	pw, err := s.Password(r.BackupID)
	if err != nil {
		return err
	}
	if err := removeBackupKey(pw, r.Remote, r.Path, r.KeyID); err != nil {
		return err
	}
	return s.DropPendingRemoval(r.BackupID, r.KeyID)
}

// finishRecoveryRemovals removes the old recovery keys still pending. It
// returns how many remain.
func finishRecoveryRemovals(v *vault.Vault) (int, error) {
	return finishRecoveryRemovalsWith(storeFor(v))
}

// recoveryRemovalsMu lets one run at a time work on the pending removals.
var recoveryRemovalsMu sync.Mutex

// finishRecoveryRemovalsWith is finishRecoveryRemovals on store s. A pending key
// whose backup has no key any more is dropped, since nothing can remove it.
func finishRecoveryRemovalsWith(s *keystore.Store) (int, error) {
	recoveryRemovalsMu.Lock()
	defer recoveryRemovalsMu.Unlock()
	for _, r := range s.PendingRemovals() {
		if _, err := s.Password(r.BackupID); errors.Is(err, keystore.ErrNoKey) {
			if err := s.DropPendingRemoval(r.BackupID, r.KeyID); err != nil {
				return 0, err
			}
			continue
		}
		_ = removePending(s, r)
	}
	return len(s.PendingRemovals()), nil
}

// responseField reads one string field from a success envelope's data.
func responseField(resp, field string) (string, error) {
	var env struct {
		Success bool           `json:"success"`
		Data    map[string]any `json:"data"`
	}
	if err := json.Unmarshal([]byte(resp), &env); err != nil || !env.Success {
		return "", errRecoverySlot
	}
	value, _ := env.Data[field].(string)
	if value == "" {
		return "", errRecoverySlot
	}
	return value, nil
}
