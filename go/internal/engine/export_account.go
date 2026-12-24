//go:build !js

package engine

import (
	"encoding/base64"
	"encoding/json"
	"os"
	"strings"
	"sync"

	"github.com/SyncterOrg/Syncter/go/internal/account"
	"github.com/SyncterOrg/Syncter/go/internal/appdirs"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	"github.com/SyncterOrg/Syncter/go/internal/vault"
)

// ============================================================================
// ACCOUNT EXPORTS
// ============================================================================

// The account service is one per process. Its keys live in the vault and in
// memory only; exports return non-secret results.
var (
	accountMu  sync.Mutex
	accountSvc *account.Service
)

// accountService returns the process's account service, made on first use.
func accountService() *account.Service {
	accountMu.Lock()
	defer accountMu.Unlock()
	if accountSvc == nil {
		accountSvc = account.NewService(nil)
		accountSvc.SetBackupStorage(openBackupStorage)
		accountSvc.SetOnWiped(closeBackupsOfAccount)
	}
	return accountSvc
}

// accountOK encodes a successful account result.
func accountOK(data any) string {
	return encodeResponseWithExitCode(true, data, "", "", 0)
}

// accountFail encodes a failed account result. Only account errors pass their
// text on; any other error gets a fixed message, so internal detail stays out.
func accountFail(err error) string {
	if ae, ok := err.(*account.Error); ok {
		return encodeResponseWithExitCode(false, nil, ae.Message, ae.Code, 1)
	}
	return encodeResponseWithExitCode(false, nil, "The account request failed.", "account_failed", 1)
}

// accountInput decodes an export's JSON object. An empty input is {}.
func accountInput(inputJSON string, v any) error {
	if strings.TrimSpace(inputJSON) == "" {
		return nil
	}
	if err := json.Unmarshal([]byte(inputJSON), v); err != nil {
		return account.Fail("invalid_request")
	}
	return nil
}

// accountServerURL is the server for sign-up and sign-in when the caller gives
// none. The app always passes its own; the engine cannot read the app's saved
// server without importing the session package.
func accountServerURL(given string) string {
	if v := strings.TrimSpace(given); v != "" {
		return v
	}
	if v := strings.TrimSpace(os.Getenv("SYNCTER_SERVER_URL")); v != "" {
		return v
	}
	return store.DefaultServerURL
}

// AccountOpenVault unlocks the vault with its key for the account exports. The
// key comes from the OS secure storage (or the Linux key file) and is wiped
// after use.
func AccountOpenVault(inputJSON string) string {
	var in struct {
		VaultPath   string `json:"vaultPath"`
		VaultKeyB64 string `json:"vaultKeyB64"`
	}
	if err := accountInput(inputJSON, &in); err != nil {
		return accountFail(err)
	}
	key, err := base64.StdEncoding.DecodeString(in.VaultKeyB64)
	if err != nil || len(key) != 32 {
		return accountFail(account.Fail("vault_key_invalid"))
	}
	defer func() {
		for i := range key {
			key[i] = 0
		}
	}()
	path := in.VaultPath
	if path == "" {
		path = appdirs.VaultPath()
	}
	v, err := vault.UnlockWithKey(path, key)
	if err != nil {
		return keyFail(err)
	}
	accountService().SetVault(v)
	setKeyVault(v)
	return accountOK(map[string]any{"opened": true})
}

// AccountStatus reports non-secret account state.
func AccountStatus(inputJSON string) string {
	st, err := accountService().Status()
	if err != nil {
		return accountFail(err)
	}
	return accountOK(st)
}

// AccountSignUp creates the account and this device's keys. The password copy
// key stays pending until the email is confirmed.
func AccountSignUp(inputJSON string) string {
	var in struct {
		Email           string `json:"email"`
		AccountPassword string `json:"accountPassword"`
		DeviceName      string `json:"deviceName"`
		Platform        string `json:"platform"`
		ServerURL       string `json:"serverUrl"`
	}
	if err := accountInput(inputJSON, &in); err != nil {
		return accountFail(err)
	}
	res, err := accountService().SignUp(account.SignUpInput{
		Email:      in.Email,
		Password:   in.AccountPassword,
		DeviceName: in.DeviceName,
		Platform:   in.Platform,
		ServerURL:  accountServerURL(in.ServerURL),
	})
	if err != nil {
		return accountFail(err)
	}
	return accountOK(res)
}

// AccountConfirmEmail confirms the sign-up code and finishes setup. Its output
// has the recovery key once; syncter call refuses this method.
func AccountConfirmEmail(inputJSON string) string {
	var in struct {
		Code string `json:"code"`
	}
	if err := accountInput(inputJSON, &in); err != nil {
		return accountFail(err)
	}
	res, err := accountService().ConfirmEmail(in.Code)
	if err != nil {
		return accountFail(err)
	}
	return accountOK(res)
}

// AccountResendCode asks the server for a new sign-up code.
func AccountResendCode(inputJSON string) string {
	res, err := accountService().ResendCode()
	if err != nil {
		return accountFail(err)
	}
	return accountOK(res)
}

// AccountSignIn signs this device in with the password. The result is either
// signed in, or an MFA step to finish with AccountSignInMFA.
func AccountSignIn(inputJSON string) string {
	var in struct {
		Email           string `json:"email"`
		AccountPassword string `json:"accountPassword"`
		DeviceName      string `json:"deviceName"`
		Platform        string `json:"platform"`
		ServerURL       string `json:"serverUrl"`
	}
	if err := accountInput(inputJSON, &in); err != nil {
		return accountFail(err)
	}
	res, err := accountService().SignIn(account.SignInInput{
		Email:      in.Email,
		Password:   in.AccountPassword,
		DeviceName: in.DeviceName,
		Platform:   in.Platform,
		ServerURL:  accountServerURL(in.ServerURL),
	})
	if err != nil {
		return accountFail(err)
	}
	return accountOK(res)
}

// AccountSignInMFA completes a pending MFA sign-in.
func AccountSignInMFA(inputJSON string) string {
	var in struct {
		Code   string `json:"code"`
		Method string `json:"method"`
	}
	if err := accountInput(inputJSON, &in); err != nil {
		return accountFail(err)
	}
	res, err := accountService().SignInMFA(in.Code, in.Method)
	if err != nil {
		return accountFail(err)
	}
	return accountOK(res)
}

// AccountRefreshSession rotates the refresh token now.
func AccountRefreshSession(inputJSON string) string {
	exp, err := accountService().RefreshSession()
	if err != nil {
		return accountFail(err)
	}
	return accountOK(map[string]any{"accessTokenExpiresAt": exp})
}

// AccountSignOutThisDevice signs this device out and removes its keys, even
// when the server cannot be reached.
func AccountSignOutThisDevice(inputJSON string) string {
	serverSignedOut, err := accountService().SignOutThisDevice()
	if err != nil {
		return accountFail(err)
	}
	closeBackupsOfAccount()
	return accountOK(map[string]any{"success": true, "serverSignedOut": serverSignedOut})
}

// AccountListDevices lists the account's devices.
func AccountListDevices(inputJSON string) string {
	devices, err := accountService().ListDevices()
	if err != nil {
		return accountFail(err)
	}
	if devices == nil {
		devices = []account.Device{}
	}
	return accountOK(map[string]any{"devices": devices})
}

// AccountRenameDevice renames one of the account's devices.
func AccountRenameDevice(inputJSON string) string {
	var in struct {
		DeviceID string `json:"deviceId"`
		Name     string `json:"name"`
	}
	if err := accountInput(inputJSON, &in); err != nil {
		return accountFail(err)
	}
	dev, err := accountService().RenameDevice(in.DeviceID, in.Name)
	if err != nil {
		return accountFail(err)
	}
	return accountOK(map[string]any{"device": dev})
}

// AccountSignOutDevice signs another device of this account out.
func AccountSignOutDevice(inputJSON string) string {
	var in struct {
		DeviceID string `json:"deviceId"`
	}
	if err := accountInput(inputJSON, &in); err != nil {
		return accountFail(err)
	}
	id, err := accountService().SignOutDevice(in.DeviceID)
	if err != nil {
		return accountFail(err)
	}
	return accountOK(map[string]any{"success": true, "deviceId": id})
}

// AccountAccessToken returns a valid session access token for the server routes
// the app still calls itself, refreshed here when it expires. The refresh token
// stays in the engine. Output: {accessToken, serverUrl, expiresAt}; signed out
// it fails with NOT_SIGNED_IN.
func AccountAccessToken(inputJSON string) string {
	tok, err := accountService().AccessToken()
	if ae, ok := err.(*account.Error); ok && ae.Code == "not_signed_in" {
		return encodeResponseWithExitCode(false, nil, ae.Message, "NOT_SIGNED_IN", 1)
	}
	if err != nil {
		return accountFail(err)
	}
	return accountOK(tok)
}
