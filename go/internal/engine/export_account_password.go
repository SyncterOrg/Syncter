//go:build !js

package engine

import (
	"github.com/SyncterOrg/Syncter/go/internal/account"
)

// ============================================================================
// ACCOUNT EXPORTS — password change and reset
// ============================================================================

// AccountChangePassword sets a new password while signed in. The current
// password is proven by the password copy.
func AccountChangePassword(inputJSON string) string {
	var in struct {
		AccountPassword    string `json:"accountPassword"`
		NewAccountPassword string `json:"newAccountPassword"`
	}
	if err := accountInput(inputJSON, &in); err != nil {
		return accountFail(err)
	}
	if err := accountService().ChangePassword(in.AccountPassword, in.NewAccountPassword); err != nil {
		return accountFail(err)
	}
	return accountOK(map[string]any{"success": true})
}

// AccountSetPasswordAfterNotMe sets a new password on the device that answered
// "This wasn't me". The one-time grant from that answer stands in for the
// current password, and it lasts 15 minutes.
func AccountSetPasswordAfterNotMe(inputJSON string) string {
	var in struct {
		NewAccountPassword string `json:"newAccountPassword"`
	}
	if err := accountInput(inputJSON, &in); err != nil {
		return accountFail(err)
	}
	if err := accountService().SetPasswordAfterNotMe(in.NewAccountPassword); err != nil {
		return accountFail(err)
	}
	return accountOK(map[string]any{"success": true})
}

// AccountRequestPasswordReset emails a reset code. It needs no session.
func AccountRequestPasswordReset(inputJSON string) string {
	var in struct {
		Email     string `json:"email"`
		ServerURL string `json:"serverUrl"`
	}
	if err := accountInput(inputJSON, &in); err != nil {
		return accountFail(err)
	}
	res, err := accountService().RequestPasswordReset(in.Email, accountServerURL(in.ServerURL))
	if err != nil {
		return accountFail(err)
	}
	return accountOK(res)
}

// AccountResetPassword sets a new password after the email code, and the
// second factor when it is on. The password copy is dropped; the keys open
// again by approval or the recovery key.
func AccountResetPassword(inputJSON string) string {
	var in struct {
		Email           string `json:"email"`
		Code            string `json:"code"`
		AccountPassword string `json:"accountPassword"`
		MFAMethod       string `json:"mfaMethod"`
		MFACode         string `json:"mfaCode"`
		ServerURL       string `json:"serverUrl"`
	}
	if err := accountInput(inputJSON, &in); err != nil {
		return accountFail(err)
	}
	err := accountService().ResetPassword(account.ResetPasswordInput{
		Email:     in.Email,
		Code:      in.Code,
		Password:  in.AccountPassword,
		ServerURL: accountServerURL(in.ServerURL),
		MFAMethod: in.MFAMethod,
		MFACode:   in.MFACode,
	})
	if err != nil {
		return accountFail(err)
	}
	return accountOK(map[string]any{"success": true})
}

// AccountSetPasswordCopy makes a password copy after a reset, on a device that
// holds the keys. Pass the password the device signed in with.
func AccountSetPasswordCopy(inputJSON string) string {
	var in struct {
		AccountPassword string `json:"accountPassword"`
	}
	if err := accountInput(inputJSON, &in); err != nil {
		return accountFail(err)
	}
	if err := accountService().SetPasswordCopy(in.AccountPassword); err != nil {
		return accountFail(err)
	}
	return accountOK(map[string]any{"success": true})
}
