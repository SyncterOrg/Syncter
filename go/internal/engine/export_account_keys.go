//go:build !js

package engine

import (
	"github.com/SyncterOrg/Syncter/go/internal/account"
)

// ============================================================================
// ACCOUNT EXPORTS — key bundle, lock and device approval
// ============================================================================

// AccountUnlock opens the bundle with the cached bundle key, else this
// device's device copy.
func AccountUnlock(inputJSON string) string {
	if err := accountService().Unlock(); err != nil {
		return accountFail(err)
	}
	return accountOK(map[string]any{"bundleOpen": true})
}

// AccountUnlockWithPassword opens the bundle with the password copy and makes
// this device's device copy.
func AccountUnlockWithPassword(inputJSON string) string {
	var in struct {
		AccountPassword string `json:"accountPassword"`
	}
	if err := accountInput(inputJSON, &in); err != nil {
		return accountFail(err)
	}
	if err := accountService().UnlockWithPassword(in.AccountPassword); err != nil {
		return accountFail(err)
	}
	return accountOK(map[string]any{"bundleOpen": true})
}

// AccountUnlockWithRecoveryKey opens the bundle with the recovery key and
// makes this device's device copy.
func AccountUnlockWithRecoveryKey(inputJSON string) string {
	var in struct {
		RecoveryKey string `json:"recoveryKey"`
	}
	if err := accountInput(inputJSON, &in); err != nil {
		return accountFail(err)
	}
	if err := accountService().UnlockWithRecoveryKey(in.RecoveryKey); err != nil {
		return accountFail(err)
	}
	return accountOK(map[string]any{"bundleOpen": true})
}

// AccountLock drops the decrypted bundle from engine memory.
func AccountLock(inputJSON string) string {
	accountService().Lock()
	return accountOK(map[string]any{"bundleOpen": false})
}

// AccountRequestApproval asks the other devices to approve this one. The
// number shown here is the only copy the device gets.
func AccountRequestApproval(inputJSON string) string {
	req, err := accountService().RequestApproval()
	if err != nil {
		return accountFail(err)
	}
	return accountOK(req)
}

// AccountApprovalStatus polls a request from the new device. On approval with
// a delivered device copy it opens the bundle.
func AccountApprovalStatus(inputJSON string) string {
	var in struct {
		ApprovalID string `json:"approvalId"`
	}
	if err := accountInput(inputJSON, &in); err != nil {
		return accountFail(err)
	}
	res, err := accountService().ApprovalStatus(in.ApprovalID)
	if err != nil {
		return accountFail(err)
	}
	return accountOK(res)
}

// AccountApprovalList lists pending requests from the account's other devices.
// It never says which of the three numbers is right.
func AccountApprovalList(inputJSON string) string {
	list, err := accountService().ApprovalList()
	if err != nil {
		return accountFail(err)
	}
	if list == nil {
		list = []account.Approval{}
	}
	return accountOK(map[string]any{"approvals": list})
}

// AccountApprovalRespond answers a request. On approval it seals the bundle
// key to the new device and uploads its device copy.
func AccountApprovalRespond(inputJSON string) string {
	var in struct {
		ApprovalID string `json:"approvalId"`
		Number     string `json:"number"`
		NotMe      bool   `json:"notMe"`
	}
	if err := accountInput(inputJSON, &in); err != nil {
		return accountFail(err)
	}
	status, err := accountService().ApprovalRespond(in.ApprovalID, in.Number, in.NotMe)
	if err != nil {
		return accountFail(err)
	}
	return accountOK(map[string]any{"status": status})
}

// AccountConfirmRecoveryKeySaved records that the person saved the recovery
// key. Until it runs, Status reports the key as unconfirmed.
func AccountConfirmRecoveryKeySaved(inputJSON string) string {
	if err := accountService().ConfirmRecoveryKeySaved(); err != nil {
		return accountFail(err)
	}
	// The local recovery key stops working for backups now. A failure here is
	// retried at the next account pass, so the confirmation still succeeds.
	_ = RetireLocalRecoveryKey()
	return accountOK(map[string]any{"recoveryKeyUnconfirmed": false})
}

// AccountRenewRecoveryKey makes a new recovery key, replaces the recovery copy
// and returns the key once. syncter call refuses this method.
func AccountRenewRecoveryKey(inputJSON string) string {
	key, err := accountService().RenewRecoveryKey()
	if err != nil {
		return accountFail(err)
	}
	return accountOK(map[string]any{"recoveryKey": key, "recoveryKeyUnconfirmed": true})
}
