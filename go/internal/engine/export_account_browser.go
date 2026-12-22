//go:build !js

package engine

import "github.com/SyncterOrg/Syncter/go/internal/account"

// AccountBrowserProviders lists the sign-in methods a browser can use.
func AccountBrowserProviders(inputJSON string) string {
	var in struct {
		ServerURL string `json:"serverUrl"`
	}
	if err := accountInput(inputJSON, &in); err != nil {
		return accountFail(err)
	}
	providers, err := accountService().BrowserProviders(accountServerURL(in.ServerURL))
	if err != nil {
		return accountFail(err)
	}
	return accountOK(map[string]any{"providers": providers})
}

// AccountBrowserSignInStart opens a browser sign-in. The reply holds the
// address the browser opens; the state stays in the engine.
func AccountBrowserSignInStart(inputJSON string) string {
	var in struct {
		Method     string `json:"method"`
		Email      string `json:"email"`
		ReturnTo   string `json:"returnTo"`
		DeviceName string `json:"deviceName"`
		Platform   string `json:"platform"`
		ServerURL  string `json:"serverUrl"`
		DeviceID   string `json:"deviceId"`
	}
	if err := accountInput(inputJSON, &in); err != nil {
		return accountFail(err)
	}
	res, err := accountService().BrowserSignInStart(account.BrowserSignInInput{
		Method:     in.Method,
		Email:      in.Email,
		ReturnTo:   in.ReturnTo,
		DeviceName: in.DeviceName,
		Platform:   in.Platform,
		ServerURL:  accountServerURL(in.ServerURL),
		DeviceID:   in.DeviceID,
	})
	if err != nil {
		return accountFail(err)
	}
	return accountOK(res)
}

// AccountBrowserSignInCancel forgets the browser sign-in in progress.
func AccountBrowserSignInCancel(inputJSON string) string {
	accountService().BrowserSignInCancel()
	return accountOK(map[string]any{"success": true})
}

// AccountBrowserSignInFinish completes the browser sign-in in progress with
// the code the browser brought back, or the error it brought back. The reply
// carries the recovery key once, for a new account.
func AccountBrowserSignInFinish(inputJSON string) string {
	var in struct {
		Code  string `json:"code"`
		Error string `json:"error"`
	}
	if err := accountInput(inputJSON, &in); err != nil {
		return accountFail(err)
	}
	res, err := accountService().BrowserSignInFinish(in.Code, in.Error)
	if err != nil {
		return accountFail(err)
	}
	return accountOK(res)
}
