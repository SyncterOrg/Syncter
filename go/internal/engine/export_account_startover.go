//go:build !js

package engine

import (
	"github.com/SyncterOrg/Syncter/go/internal/account"
)

// ============================================================================
// ACCOUNT EXPORTS — Start over and earlier keys
// ============================================================================

// AccountStartOverCode emails the code Start over needs.
func AccountStartOverCode(inputJSON string) string {
	res, err := accountService().StartOverCode()
	if err != nil {
		return accountFail(err)
	}
	return accountOK(res)
}

// AccountStartOver makes fresh keys and a new recovery key. The recovery key
// is shown once. syncter call refuses this method.
func AccountStartOver(inputJSON string) string {
	var in struct {
		Code      string `json:"code"`
		MFAMethod string `json:"mfaMethod"`
		MFACode   string `json:"mfaCode"`
	}
	if err := accountInput(inputJSON, &in); err != nil {
		return accountFail(err)
	}
	res, err := accountService().StartOver(account.StartOverInput{
		Code:      in.Code,
		MFAMethod: in.MFAMethod,
		MFACode:   in.MFACode,
	})
	if err != nil {
		return accountFail(err)
	}
	return accountOK(res)
}

// AccountTryPreviousRecoveryKey checks a recovery key against the keys kept by
// Start over. It reports which earlier bundle opens, never its contents.
func AccountTryPreviousRecoveryKey(inputJSON string) string {
	var in struct {
		RecoveryKey string `json:"recoveryKey"`
	}
	if err := accountInput(inputJSON, &in); err != nil {
		return accountFail(err)
	}
	res, err := accountService().TryPreviousRecoveryKey(in.RecoveryKey)
	if err != nil {
		return accountFail(err)
	}
	return accountOK(res)
}
