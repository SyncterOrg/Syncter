//go:build !js

package engine

import (
	"github.com/SyncterOrg/Syncter/go/internal/account"
	"github.com/SyncterOrg/Syncter/go/internal/keystore"
)

// RetireLocalRecoveryKey removes the local recovery key from every backup once
// the account's recovery key is confirmed saved. The key stops working for the
// person's backups at that point (decision 419). The old restic keys are listed
// as pending before their slots are forgotten, so an interrupted run removes
// them on the next call. It does nothing until the account is signed in, its
// recovery key is confirmed and this device can open the account's keys.
func RetireLocalRecoveryKey() error {
	v := currentKeyVault()
	if v == nil || !v.Unlocked() {
		return nil
	}
	st, err := accountService().Status()
	if err != nil || !st.SignedIn || st.RecoveryKeyUnconfirmed {
		return err
	}
	if !account.KeySource(accountService()).Available() {
		return nil
	}
	return retireLocalRecoveryKeys(storeFor(v))
}

// retireLocalRecoveryKeys does the removal once the account allows it. Each
// step is saved before the next, so an interrupted call resumes on the next one.
func retireLocalRecoveryKeys(s *keystore.Store) error {
	if slots := s.RecoverySlots(); len(slots) > 0 {
		repos, err := backupRepositories()
		if err != nil {
			return err
		}
		var pending []keystore.PendingRemoval
		for _, r := range repos {
			keyID, ok := slots[r.ID]
			if !ok {
				continue
			}
			pending = append(pending, keystore.PendingRemoval{
				BackupID: r.ID, KeyID: keyID, Remote: effectiveRemote(r), Path: r.Path,
			})
		}
		if len(pending) > 0 {
			if err := s.AddPendingRemovals(pending...); err != nil {
				return err
			}
		}
		// A slot with no backup row cannot be reached, so it is forgotten here.
		for id := range slots {
			if err := s.ClearRecoverySlot(id); err != nil {
				return err
			}
		}
	}
	remaining, err := finishRecoveryRemovalsWith(s)
	if err != nil || remaining > 0 {
		return err
	}
	return s.RetireRecoveryPassword()
}

// KeyStoreLocalRecoveryKeyStatus reports whether the local recovery key still
// opens backups, so the app can tell the person when it stops working.
// Input: {}. Output: {"working": bool, "pendingRemovals": int}.
func KeyStoreLocalRecoveryKeyStatus(inputJSON string) string {
	v := currentKeyVault()
	if v == nil || !v.Unlocked() {
		return keyFail(keystore.ErrNoVault)
	}
	s := keyStore()
	return encodeResponse(true, map[string]any{
		"working":         s.LocalRecoveryWorking(),
		"pendingRemovals": len(s.PendingRemovals()),
	}, "", "")
}
