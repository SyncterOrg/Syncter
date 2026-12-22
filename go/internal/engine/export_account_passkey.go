//go:build !js

package engine

import (
	"encoding/json"

	"github.com/SyncterOrg/Syncter/go/internal/account"
)

// ============================================================================
// ACCOUNT EXPORTS — passkeys and security keys
// ============================================================================
//
// The platform's WebAuthn prompt runs outside the engine. The app passes the
// options from a begin call to the prompt, and the JSON result to a finish call.
// Either finish takes {"cancelled": true} when the person closed the prompt.

// passkeyFinishInput is the credential a finish call takes.
type passkeyFinishInput struct {
	Credential json.RawMessage `json:"credential"`
	Cancelled  bool            `json:"cancelled"`
}

// AccountPasskeyRegisterBegin starts adding a passkey or security key. Input:
// {kind: "passkey"|"security_key", name, code}. Output: {options}. code is from a
// second step. It may be missing while none is on; else the server answers
// second_step_required.
func AccountPasskeyRegisterBegin(inputJSON string) string {
	var in struct {
		Kind string `json:"kind"`
		Name string `json:"name"`
		Code string `json:"code"`
	}
	if err := accountInput(inputJSON, &in); err != nil {
		return accountFail(err)
	}
	res, err := accountService().PasskeyRegisterBegin(in.Kind, in.Name, in.Code)
	if err != nil {
		return accountFail(err)
	}
	return accountOK(res)
}

// AccountPasskeyRegisterFinish adds the passkey the prompt made. Input:
// {credential} or {cancelled: true}. Output: {passkey, prfSupported}.
func AccountPasskeyRegisterFinish(inputJSON string) string {
	var in passkeyFinishInput
	if err := accountInput(inputJSON, &in); err != nil {
		return accountFail(err)
	}
	if in.Cancelled {
		return accountFail(accountService().PasskeyCancelled())
	}
	res, err := accountService().PasskeyRegisterFinish(in.Credential)
	if err != nil {
		return accountFail(err)
	}
	return accountOK(res)
}

// AccountPasskeyList lists the account's passkeys. Output: {passkeys}.
func AccountPasskeyList(inputJSON string) string {
	if err := accountInput(inputJSON, &struct{}{}); err != nil {
		return accountFail(err)
	}
	list, err := accountService().PasskeyList()
	if err != nil {
		return accountFail(err)
	}
	if list == nil {
		list = []account.PasskeyView{}
	}
	return accountOK(map[string]any{"passkeys": list})
}

// AccountPasskeyRename gives a passkey a new name. Input: {id, name}. Output:
// {passkey}.
func AccountPasskeyRename(inputJSON string) string {
	var in struct {
		ID   string `json:"id"`
		Name string `json:"name"`
	}
	if err := accountInput(inputJSON, &in); err != nil {
		return accountFail(err)
	}
	res, err := accountService().PasskeyRename(in.ID, in.Name)
	if err != nil {
		return accountFail(err)
	}
	return accountOK(map[string]any{"passkey": res})
}

// AccountPasskeyRemove removes a passkey and its key copy. Input: {id, code}; code
// is from a second step. Without one the server answers second_step_required.
func AccountPasskeyRemove(inputJSON string) string {
	var in struct {
		ID   string `json:"id"`
		Code string `json:"code"`
	}
	if err := accountInput(inputJSON, &in); err != nil {
		return accountFail(err)
	}
	if err := accountService().PasskeyRemove(in.ID, in.Code); err != nil {
		return accountFail(err)
	}
	return accountOK(map[string]any{"success": true, "id": in.ID})
}

// AccountPasskeyUnlockBegin starts opening the keys with a passkey that has a
// copy. Output: {options}.
func AccountPasskeyUnlockBegin(inputJSON string) string {
	if err := accountInput(inputJSON, &struct{}{}); err != nil {
		return accountFail(err)
	}
	res, err := accountService().PasskeyUnlockBegin()
	if err != nil {
		return accountFail(err)
	}
	return accountOK(res)
}

// AccountPasskeyUnlockFinish opens the keys with the passkey's result. Input:
// {credential} or {cancelled: true}. Output: {bundleOpen}.
func AccountPasskeyUnlockFinish(inputJSON string) string {
	var in passkeyFinishInput
	if err := accountInput(inputJSON, &in); err != nil {
		return accountFail(err)
	}
	if in.Cancelled {
		return accountFail(accountService().PasskeyCancelled())
	}
	if err := accountService().PasskeyUnlockFinish(in.Credential); err != nil {
		return accountFail(err)
	}
	return accountOK(map[string]any{"bundleOpen": true})
}

// AccountSignInPasskeyBegin starts the passkey step of the pending sign-in.
// Output: {options}.
func AccountSignInPasskeyBegin(inputJSON string) string {
	if err := accountInput(inputJSON, &struct{}{}); err != nil {
		return accountFail(err)
	}
	res, err := accountService().SignInPasskeyBegin()
	if err != nil {
		return accountFail(err)
	}
	return accountOK(res)
}

// AccountSignInPasskeyFinish completes the sign-in with the passkey. Input:
// {credential} or {cancelled: true}. Output: the sign-in result.
func AccountSignInPasskeyFinish(inputJSON string) string {
	var in passkeyFinishInput
	if err := accountInput(inputJSON, &in); err != nil {
		return accountFail(err)
	}
	if in.Cancelled {
		return accountFail(accountService().PasskeyCancelled())
	}
	res, err := accountService().SignInPasskeyFinish(in.Credential)
	if err != nil {
		return accountFail(err)
	}
	return accountOK(res)
}
