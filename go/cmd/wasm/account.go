//go:build js && wasm

package main

import (
	"encoding/json"
	"errors"
	"strings"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/account"
	"github.com/SyncterOrg/Syncter/go/internal/store"
)

// browserAccount is the web build's account service. Its local state lives in
// memory only: nothing is written to browser storage, and a reload signs out.
var browserAccount = account.NewMemoryService()

// accountFailJSON maps an account error to the response envelope. Only account
// errors pass their text on; anything else gets a fixed message.
func accountFailJSON(err error) string {
	var ae *account.Error
	if errors.As(err, &ae) {
		return encodeResponseJSON(false, nil, ae.Message, ae.Code)
	}
	return encodeResponseJSON(false, nil, "The account request failed.", "account_failed")
}

// accountInputJSON decodes an account export's JSON object. An empty input is {}.
func accountInputJSON(payload string, v any) error {
	if strings.TrimSpace(payload) == "" {
		return nil
	}
	return json.Unmarshal([]byte(payload), v)
}

// accountBadJSON is the response for an input that is not a JSON object.
func accountBadJSON(err error) string {
	return encodeResponseJSON(false, nil, "invalid JSON: "+err.Error(), "INVALID_INPUT")
}

// accountServerURL is the server named by the caller, else the default.
func accountServerURL(given string) string {
	if v := strings.TrimSpace(given); v != "" {
		return v
	}
	return store.DefaultServerURL
}

// accountPasskeyFinishJSON runs a passkey finish call. The input is either the
// WebAuthn result or {"cancelled": true} when the person closed the prompt.
func accountPasskeyFinishJSON(payload string, cancel func() error, run func(credential json.RawMessage) (any, error)) string {
	var in struct {
		Credential json.RawMessage `json:"credential"`
		Cancelled  bool            `json:"cancelled"`
	}
	if err := accountInputJSON(payload, &in); err != nil {
		return accountBadJSON(err)
	}
	if in.Cancelled {
		return accountFailJSON(cancel())
	}
	res, err := run(in.Credential)
	return accountOKJSON(res, err)
}

// accountOKJSON encodes a successful account result.
func accountOKJSON(data any, err error) string {
	if err != nil {
		return accountFailJSON(err)
	}
	return encodeResponseJSON(true, data, "", "")
}

// accountTwoStepCodeJSON runs a two-step call that takes {code}.
func accountTwoStepCodeJSON[T any](payload string, run func(code string) (T, error)) string {
	var in struct {
		Code string `json:"code"`
	}
	if err := accountInputJSON(payload, &in); err != nil {
		return accountBadJSON(err)
	}
	res, err := run(in.Code)
	return accountOKJSON(res, err)
}

// accountMethod runs one account export on the web. ok is false when method is
// not an account export. The names are the desktop exports in camelCase. The
// workspace, audit and restore exports are in account_workspace.go.
func accountMethod(method, payload string) (out string, ok bool) {
	svc := browserAccount
	switch method {
	case "accountStatus":
		st, err := svc.Status()
		return accountOKJSON(st, err), true
	case "accountSignUp":
		var in struct {
			Email           string `json:"email"`
			AccountPassword string `json:"accountPassword"`
			DeviceName      string `json:"deviceName"`
			Platform        string `json:"platform"`
			ServerURL       string `json:"serverUrl"`
		}
		if err := accountInputJSON(payload, &in); err != nil {
			return accountBadJSON(err), true
		}
		res, err := svc.SignUp(account.SignUpInput{Email: in.Email, Password: in.AccountPassword,
			DeviceName: in.DeviceName, Platform: webPlatform(in.Platform), ServerURL: accountServerURL(in.ServerURL)})
		return accountOKJSON(res, err), true
	case "accountConfirmEmail":
		var in struct {
			Code string `json:"code"`
		}
		if err := accountInputJSON(payload, &in); err != nil {
			return accountBadJSON(err), true
		}
		res, err := svc.ConfirmEmail(in.Code)
		return accountOKJSON(res, err), true
	case "accountResendCode":
		res, err := svc.ResendCode()
		return accountOKJSON(res, err), true
	case "accountSignIn":
		var in struct {
			Email           string `json:"email"`
			AccountPassword string `json:"accountPassword"`
			DeviceName      string `json:"deviceName"`
			Platform        string `json:"platform"`
			ServerURL       string `json:"serverUrl"`
			DeviceID        string `json:"deviceId"`
		}
		if err := accountInputJSON(payload, &in); err != nil {
			return accountBadJSON(err), true
		}
		res, err := svc.SignIn(account.SignInInput{Email: in.Email, Password: in.AccountPassword,
			DeviceName: in.DeviceName, Platform: webPlatform(in.Platform), ServerURL: accountServerURL(in.ServerURL),
			DeviceID: in.DeviceID})
		return accountOKJSON(res, err), true
	case "accountSignInMFA":
		var in struct {
			Code   string `json:"code"`
			Method string `json:"method"`
		}
		if err := accountInputJSON(payload, &in); err != nil {
			return accountBadJSON(err), true
		}
		res, err := svc.SignInMFA(in.Code, in.Method)
		return accountOKJSON(res, err), true
	case "accountSignInSendEmailCode":
		res, err := svc.SignInSendEmailCode()
		return accountOKJSON(res, err), true
	case "accountSignInRequestTap":
		res, err := svc.SignInRequestTap()
		return accountOKJSON(res, err), true
	case "accountSignInTapStatus":
		res, err := svc.SignInTapStatus()
		return accountOKJSON(res, err), true
	case "accountTwoStepStatus":
		res, err := svc.TwoStepStatus()
		return accountOKJSON(res, err), true
	case "accountTwoStepAppSetup":
		res, err := svc.TwoStepAppSetup()
		return accountOKJSON(res, err), true
	case "accountTwoStepAppEnable":
		return accountTwoStepCodeJSON(payload, svc.TwoStepAppEnable), true
	case "accountTwoStepAppDisable":
		return accountTwoStepCodeJSON(payload, svc.TwoStepAppDisable), true
	case "accountTwoStepEmailSend":
		res, err := svc.TwoStepEmailSend()
		return accountOKJSON(res, err), true
	case "accountTwoStepEmailEnable":
		return accountTwoStepCodeJSON(payload, svc.TwoStepEmailEnable), true
	case "accountTwoStepEmailDisable":
		return accountTwoStepCodeJSON(payload, svc.TwoStepEmailDisable), true
	case "accountTwoStepDeviceEnable":
		res, err := svc.TwoStepDeviceEnable()
		return accountOKJSON(res, err), true
	case "accountTwoStepDeviceDisable":
		return accountTwoStepCodeJSON(payload, svc.TwoStepDeviceDisable), true
	case "accountTwoStepBackupCodes":
		return accountTwoStepCodeJSON(payload, svc.TwoStepBackupCodes), true
	case "accountBrowserProviders":
		var in struct {
			ServerURL string `json:"serverUrl"`
		}
		if err := accountInputJSON(payload, &in); err != nil {
			return accountBadJSON(err), true
		}
		providers, err := svc.BrowserProviders(accountServerURL(in.ServerURL))
		return accountOKJSON(map[string]any{"providers": providers}, err), true
	case "accountBrowserSignInStart":
		var in struct {
			Method     string `json:"method"`
			Email      string `json:"email"`
			ReturnTo   string `json:"returnTo"`
			DeviceName string `json:"deviceName"`
			Platform   string `json:"platform"`
			ServerURL  string `json:"serverUrl"`
			DeviceID   string `json:"deviceId"`
		}
		if err := accountInputJSON(payload, &in); err != nil {
			return accountBadJSON(err), true
		}
		res, err := svc.BrowserSignInStart(account.BrowserSignInInput{Method: in.Method, Email: in.Email,
			ReturnTo: in.ReturnTo, DeviceName: in.DeviceName, Platform: webPlatform(in.Platform),
			ServerURL: accountServerURL(in.ServerURL), DeviceID: in.DeviceID})
		return accountOKJSON(res, err), true
	case "accountBrowserSignInCancel":
		svc.BrowserSignInCancel()
		return accountOKJSON(map[string]any{"success": true}, nil), true
	case "accountBrowserSignInFinish":
		var in struct {
			Code  string `json:"code"`
			Error string `json:"error"`
		}
		if err := accountInputJSON(payload, &in); err != nil {
			return accountBadJSON(err), true
		}
		res, err := svc.BrowserSignInFinish(in.Code, in.Error)
		return accountOKJSON(res, err), true
	case "accountRefreshSession":
		exp, err := svc.RefreshSession()
		return accountOKJSON(map[string]int64{"accessTokenExpiresAt": exp}, err), true
	case "accountSignOutThisDevice":
		serverSignedOut, err := svc.SignOutThisDevice()
		return accountOKJSON(map[string]any{"success": true, "serverSignedOut": serverSignedOut}, err), true
	case "accountSignOutCheck":
		signedIn, stopping, err := webSignOutCheck()
		left := 0
		if signedIn && err == nil {
			left, err = svc.KeysOnlyHere()
		}
		return accountOKJSON(map[string]any{"signedIn": signedIn, "backupsStopping": stopping, "keysNotMoved": left}, err), true
	case "accountListDevices":
		devices, err := svc.ListDevices()
		if devices == nil {
			devices = []account.Device{}
		}
		return accountOKJSON(map[string]any{"devices": devices}, err), true
	case "accountRenameDevice":
		var in struct {
			DeviceID string `json:"deviceId"`
			Name     string `json:"name"`
		}
		if err := accountInputJSON(payload, &in); err != nil {
			return accountBadJSON(err), true
		}
		dev, err := svc.RenameDevice(in.DeviceID, in.Name)
		return accountOKJSON(map[string]any{"device": dev}, err), true
	case "accountSignOutDevice":
		var in struct {
			DeviceID string `json:"deviceId"`
		}
		if err := accountInputJSON(payload, &in); err != nil {
			return accountBadJSON(err), true
		}
		id, err := svc.SignOutDevice(in.DeviceID)
		return accountOKJSON(map[string]any{"success": true, "deviceId": id}, err), true
	case "accountOpenVault":
		// The web build has no vault to open; its keys come from the sign-in.
		return accountFailJSON(account.Fail("vault_not_open")), true
	case "accountUnlock":
		err := svc.Unlock()
		return accountOKJSON(map[string]bool{"bundleOpen": true}, err), true
	case "accountUnlockWithPassword":
		var in struct {
			AccountPassword string `json:"accountPassword"`
		}
		if err := accountInputJSON(payload, &in); err != nil {
			return accountBadJSON(err), true
		}
		err := svc.UnlockWithPassword(in.AccountPassword)
		return accountOKJSON(map[string]bool{"bundleOpen": true}, err), true
	case "accountUnlockWithRecoveryKey":
		var in struct {
			RecoveryKey string `json:"recoveryKey"`
		}
		if err := accountInputJSON(payload, &in); err != nil {
			return accountBadJSON(err), true
		}
		err := svc.UnlockWithRecoveryKey(in.RecoveryKey)
		return accountOKJSON(map[string]bool{"bundleOpen": true}, err), true
	case "accountPasskeyRegisterBegin":
		var in struct {
			Kind string `json:"kind"`
			Name string `json:"name"`
		}
		if err := accountInputJSON(payload, &in); err != nil {
			return accountBadJSON(err), true
		}
		res, err := svc.PasskeyRegisterBegin(in.Kind, in.Name)
		return accountOKJSON(res, err), true
	case "accountPasskeyRegisterFinish":
		return accountPasskeyFinishJSON(payload, svc.PasskeyCancelled, func(credential json.RawMessage) (any, error) {
			return svc.PasskeyRegisterFinish(credential)
		}), true
	case "accountPasskeyList":
		res, err := svc.PasskeyList()
		if res == nil {
			res = []account.PasskeyView{}
		}
		return accountOKJSON(map[string]any{"passkeys": res}, err), true
	case "accountPasskeyRename":
		var in struct {
			ID   string `json:"id"`
			Name string `json:"name"`
		}
		if err := accountInputJSON(payload, &in); err != nil {
			return accountBadJSON(err), true
		}
		res, err := svc.PasskeyRename(in.ID, in.Name)
		return accountOKJSON(map[string]any{"passkey": res}, err), true
	case "accountPasskeyRemove":
		var in struct {
			ID   string `json:"id"`
			Code string `json:"code"`
		}
		if err := accountInputJSON(payload, &in); err != nil {
			return accountBadJSON(err), true
		}
		err := svc.PasskeyRemove(in.ID, in.Code)
		return accountOKJSON(map[string]any{"success": true, "id": in.ID}, err), true
	case "accountPasskeyUnlockBegin":
		res, err := svc.PasskeyUnlockBegin()
		return accountOKJSON(res, err), true
	case "accountPasskeyUnlockFinish":
		return accountPasskeyFinishJSON(payload, svc.PasskeyCancelled, func(credential json.RawMessage) (any, error) {
			if err := svc.PasskeyUnlockFinish(credential); err != nil {
				return nil, err
			}
			return map[string]bool{"bundleOpen": true}, nil
		}), true
	case "accountSignInPasskeyBegin":
		res, err := svc.SignInPasskeyBegin()
		return accountOKJSON(res, err), true
	case "accountSignInPasskeyFinish":
		return accountPasskeyFinishJSON(payload, svc.PasskeyCancelled, func(credential json.RawMessage) (any, error) {
			return svc.SignInPasskeyFinish(credential)
		}), true
	case "accountConfirmRecoveryKeySaved":
		err := svc.ConfirmRecoveryKeySaved()
		return accountOKJSON(map[string]bool{"recoveryKeyUnconfirmed": false}, err), true
	case "accountRenewRecoveryKey":
		key, err := svc.RenewRecoveryKey()
		return accountOKJSON(map[string]any{"recoveryKey": key, "recoveryKeyUnconfirmed": true}, err), true
	case "accountLock":
		svc.Lock()
		return encodeResponseJSON(true, map[string]bool{"bundleOpen": false}, "", ""), true
	case "accountRequestApproval":
		res, err := svc.RequestApproval()
		return accountOKJSON(res, err), true
	case "accountApprovalStatus":
		var in struct {
			ApprovalID string `json:"approvalId"`
		}
		if err := accountInputJSON(payload, &in); err != nil {
			return accountBadJSON(err), true
		}
		res, err := svc.ApprovalStatus(in.ApprovalID)
		return accountOKJSON(res, err), true
	case "accountApprovalList":
		list, err := svc.ApprovalList()
		if list == nil {
			list = []account.Approval{}
		}
		return accountOKJSON(map[string]any{"approvals": list}, err), true
	case "accountApprovalRespond":
		var in struct {
			ApprovalID string `json:"approvalId"`
			Number     string `json:"number"`
			NotMe      bool   `json:"notMe"`
		}
		if err := accountInputJSON(payload, &in); err != nil {
			return accountBadJSON(err), true
		}
		status, err := svc.ApprovalRespond(in.ApprovalID, in.Number, in.NotMe)
		return accountOKJSON(map[string]any{"status": status}, err), true
	case "accountAccessToken":
		tok, err := svc.AccessToken()
		if ae, isAccount := err.(*account.Error); isAccount && ae.Code == "not_signed_in" {
			return encodeResponseJSON(false, nil, ae.Message, "NOT_SIGNED_IN"), true
		}
		return accountOKJSON(tok, err), true
	case "accountPass":
		res, err := svc.Pass()
		return accountOKJSON(res, err), true
	case "accountAlertsList":
		list, err := svc.Alerts()
		return accountOKJSON(list, err), true
	case "accountAlertsRead":
		var in struct {
			IDs []string `json:"ids"`
		}
		if err := accountInputJSON(payload, &in); err != nil {
			return accountBadJSON(err), true
		}
		n, err := svc.MarkAlertsRead(in.IDs)
		return accountOKJSON(map[string]any{"success": true, "marked": n}, err), true
	case "accountReportBackupKeyExport":
		err := svc.ReportBackupKeyExport()
		return accountOKJSON(map[string]bool{"success": true}, err), true
	case "accountChangePassword":
		var in struct {
			AccountPassword    string `json:"accountPassword"`
			NewAccountPassword string `json:"newAccountPassword"`
		}
		if err := accountInputJSON(payload, &in); err != nil {
			return accountBadJSON(err), true
		}
		err := svc.ChangePassword(in.AccountPassword, in.NewAccountPassword)
		return accountOKJSON(map[string]bool{"success": true}, err), true
	case "accountSetPasswordAfterNotMe":
		var in struct {
			NewAccountPassword string `json:"newAccountPassword"`
		}
		if err := accountInputJSON(payload, &in); err != nil {
			return accountBadJSON(err), true
		}
		err := svc.SetPasswordAfterNotMe(in.NewAccountPassword)
		return accountOKJSON(map[string]bool{"success": true}, err), true
	case "accountSetPasswordCopy":
		var in struct {
			AccountPassword string `json:"accountPassword"`
		}
		if err := accountInputJSON(payload, &in); err != nil {
			return accountBadJSON(err), true
		}
		err := svc.SetPasswordCopy(in.AccountPassword)
		return accountOKJSON(map[string]bool{"success": true}, err), true
	case "accountRequestPasswordReset":
		var in struct {
			Email     string `json:"email"`
			ServerURL string `json:"serverUrl"`
		}
		if err := accountInputJSON(payload, &in); err != nil {
			return accountBadJSON(err), true
		}
		res, err := svc.RequestPasswordReset(in.Email, accountServerURL(in.ServerURL))
		return accountOKJSON(res, err), true
	case "accountResetPassword":
		var in struct {
			Email           string `json:"email"`
			Code            string `json:"code"`
			AccountPassword string `json:"accountPassword"`
			MFAMethod       string `json:"mfaMethod"`
			MFACode         string `json:"mfaCode"`
			ServerURL       string `json:"serverUrl"`
		}
		if err := accountInputJSON(payload, &in); err != nil {
			return accountBadJSON(err), true
		}
		err := svc.ResetPassword(account.ResetPasswordInput{Email: in.Email, Code: in.Code,
			Password: in.AccountPassword, MFAMethod: in.MFAMethod, MFACode: in.MFACode, ServerURL: accountServerURL(in.ServerURL)})
		return accountOKJSON(map[string]bool{"success": true}, err), true
	case "accountStartOverCode":
		res, err := svc.StartOverCode()
		return accountOKJSON(res, err), true
	case "accountStartOver":
		var in struct {
			Code      string `json:"code"`
			MFAMethod string `json:"mfaMethod"`
			MFACode   string `json:"mfaCode"`
		}
		if err := accountInputJSON(payload, &in); err != nil {
			return accountBadJSON(err), true
		}
		res, err := svc.StartOver(account.StartOverInput{Code: in.Code, MFAMethod: in.MFAMethod, MFACode: in.MFACode})
		return accountOKJSON(res, err), true
	case "accountTryPreviousRecoveryKey":
		var in struct {
			RecoveryKey string `json:"recoveryKey"`
		}
		if err := accountInputJSON(payload, &in); err != nil {
			return accountBadJSON(err), true
		}
		res, err := svc.TryPreviousRecoveryKey(in.RecoveryKey)
		return accountOKJSON(res, err), true
	case "accountHandoverNotMe":
		var in struct {
			HandoverID string `json:"handoverId"`
		}
		if err := accountInputJSON(payload, &in); err != nil {
			return accountBadJSON(err), true
		}
		id, err := svc.HandoverNotMe(in.HandoverID)
		return accountOKJSON(map[string]any{"success": true, "deviceId": id}, err), true
	case "accountDocumentGet":
		var in struct {
			Key string `json:"key"`
		}
		if err := accountInputJSON(payload, &in); err != nil {
			return accountBadJSON(err), true
		}
		value, ok, err := svc.DocumentGet(in.Key)
		if err != nil {
			return accountFailJSON(err), true
		}
		if !ok {
			return accountOKJSON(map[string]any{"exists": false}, nil), true
		}
		return accountOKJSON(map[string]any{"exists": true, "value": value}, nil), true
	case "accountDocumentSet":
		var in struct {
			Key   string          `json:"key"`
			Value json.RawMessage `json:"value"`
		}
		if err := accountInputJSON(payload, &in); err != nil {
			return accountBadJSON(err), true
		}
		err := svc.DocumentSet(in.Key, in.Value, time.Now())
		return accountOKJSON(map[string]bool{"success": true}, err), true
	}
	return workspaceAccountMethod(method, payload)
}

// webSignOutCheck says what signing out does in this browser. The web keeps
// its keys in memory only, so a backup's keys leave the browser with the
// session. The check reads the real sign-in state and counts this device's
// backups that hold a key here.
func webSignOutCheck() (signedIn bool, backupsStopping int, err error) {
	st, err := browserAccount.Status()
	if err != nil {
		return false, 0, err
	}
	if !st.SignedIn {
		return false, 0, nil
	}
	// With the bundle closed no key is in memory, so the count stays 0.
	list, err := browserKeys.ListBackups(nil)
	if err != nil {
		return true, 0, nil
	}
	stopping := 0
	for _, b := range list {
		if b.ThisDevice && browserKeys.Has(b.ID) {
			stopping++
		}
	}
	return true, stopping, nil
}

// webPlatform names the web build when the caller gives no platform.
func webPlatform(given string) string {
	if v := strings.TrimSpace(given); v != "" {
		return v
	}
	return "web"
}
