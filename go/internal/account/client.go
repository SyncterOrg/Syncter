package account

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strings"
	"time"
)

// Error is a failure with a stable Code. Message is safe to show.
type Error struct {
	Code    string
	Message string
	Status  int
}

func (e *Error) Error() string { return e.Message }

// messages overrides or supplies the text for codes the app shows as-is.
// Other server codes keep the server's text.
var messages = map[string]string{
	"email_taken":                "This email already has an account. Sign in instead.",
	"network_error":              "Could not reach Syncter. Check your connection.",
	"device_wipe_required":       "This device was signed out. Wipe its local data and sign in again.",
	"session_ended":              "This session ended. Sign in again.",
	"not_signed_in":              "Sign in first.",
	"different_account":          "This device still holds the keys of another account. Sign in to that account, or sign out first.",
	"already_signed_in":          "Sign out of this device first.",
	"vault_not_open":             "Open the vault first.",
	"vault_key_invalid":          "The vault key does not open this vault.",
	"bundle_locked":              "Unlock your keys first.",
	"bundle_tampered":            "The encrypted keys could not be read.",
	"bundle_version_unsupported": "A newer version of Syncter saved your keys. Update Syncter on this device to open them.",
	"password_too_short":         "Use at least 12 characters for your Syncter password.",
	"password_required":          "Enter your password.",
	"password_wrong":             "That password is incorrect.",
	"recovery_key_invalid":       "Check the recovery key and try again.",
	"recovery_key_wrong":         "That recovery key does not match this account.",
	"approval_not_found":         "That request is no longer pending.",
	"device_copy_failed":         "Approved, but the device copy did not upload. Try again.",
	"device_name_invalid":        "Use a device name of 1 to 64 characters.",
	"email_invalid":              "Enter a valid email address.",
	"number_invalid":             "Pick one of the three numbers.",
	"invalid_request":            "The request is not valid.",
	"account_failed":             "The account request failed.",
	"server_url_invalid":         "Enter a valid server address.",
	"server_url_insecure":        "Use https:// for your Syncter server. http:// is allowed only for this computer or a private network.",
	"start_over_not_needed":      "Your keys still open on this device, so Start over is not needed.",
	"keys_not_moved":             "Some backups on this device are not in your account yet. Connect to the internet, then sign out.",
	"previous_keys_not_found":    "That recovery key does not open any earlier keys.",
	"workspace_name_invalid":     "Use a workspace name of 1 to 64 characters.",
	"role_name_invalid":          "Use a role name of 1 to 40 characters.",
	"approval_not_required":      "This workspace does not ask for approval before a restore.",
	"approver_missing":           "Nobody can approve restores in this workspace right now. Ask an admin to choose an approver.",
	"approver_key_missing":       "An approver has not set up their account yet.",
	"bundle_not_found":           "Your account has no keys yet. Sign out of this device, then sign in again to make them.",
	"second_step_required":       "Enter a code from a second step to make this change.",
	"too_many_attempts":          "Too many codes. Try again later.",
	"removed_from_workspace":     "An admin removed you from this workspace. Ask for a new invite by email.",
	"workspace_has_members":      "Remove the other members or hand over ownership first.",
	"member_changed":             "Somebody changed this member; reload the list and try again.",
	"policy_changed":             "Somebody changed the policies; reload them and try again.",
	"role_in_use":                "Move the members of this role to another role first, and turn off its open invites.",
	"owner_required":             "Only the Owner can change company sign-in.",
	"key_generation_conflict":    "The team key changed; reload and try again.",
	"team_key_missing":           "This device does not have the workspace key yet. Wait for your team.",
	"not_recipient":              "This account is not one of the readers of that item.",
	"grant_expired":              "The time to set a new password after This wasn't me has passed. Start the password reset again.",
	"grant_used":                 "A new password was already set after This wasn't me. Sign in with that password.",
	"audit_key_missing":          "This device is still waiting for the audit log key. Try again after your team's next sync.",
	"scope_invalid":              "Choose what the restore covers: a restore, a whole backup, a bulk download or a copy out.",
	"no_password":                "This account has no password. Open your keys with another device or your recovery key.",
	"no_sign_in":                 "No sign-in is in progress. Start again.",
	"sign_in_method_invalid":     "Choose Google, Apple, Microsoft, GitHub or company sign-in.",
	"sign_in_failed":             "Couldn't sign in. Try again.",
	"permission_denied":          "Your role in this workspace does not allow that.",
	"password_copy_missing":      "Your password signs in, but it does not open your keys yet. Open them with another device or your recovery key.",
	"passkey_cancelled":          "The passkey prompt was closed. Try again when you are ready.",
	"passkey_prf_missing":        "This passkey cannot open backups. Use your password, another device or your recovery key.",
	"passkey_prf_wrong":          "That passkey did not give the right key for this account.",
	"passkey_copy_missing":       "This passkey cannot open backups. Use your password, another device or your recovery key.",
	"passkey_copy_failed":        "The passkey was added, but its key copy did not save. Remove it and add it again.",
	"passkey_kind_invalid":       "Choose a passkey or a security key.",
	"passkey_name_invalid":       "Use a name of 1 to 64 characters.",
	"passkey_response_invalid":   "The passkey response could not be read. Try again.",
	"passkey_invalid":            "That passkey did not confirm the request. Try again.",
	"passkey_not_found":          "This passkey is not on this account.",
	"passkey_expired":            "This passkey request expired. Start again.",
	"passkey_ceremony_invalid":   "This passkey request is unknown or was already used. Start again.",
	"passkey_exists":             "This passkey is already added.",
	"passkey_method_unavailable": "A passkey is not offered for this sign-in.",
	"passkeys_unavailable":       "Passkeys are not set up on this server.",
	"no_passkey_pending":         "Start the passkey again.",
}

// Fail returns an Error with the default text for code. Callers outside the
// package use it for input errors the engine finds before calling the service.
func Fail(code string) *Error { return fail(code) }

// fail returns an Error with the default text for code.
func fail(code string) *Error {
	msg, ok := messages[code]
	if !ok {
		msg = "The account request failed."
	}
	return &Error{Code: code, Message: msg}
}

// codeOf returns the stable code of err, or "" when err is not an *Error.
func codeOf(err error) string {
	var ae *Error
	if errors.As(err, &ae) {
		return ae.Code
	}
	return ""
}

// transient reports whether a failure is worth a retry: no reply, or a 5xx.
func transient(err error) bool {
	var ae *Error
	if !errors.As(err, &ae) {
		return false
	}
	return ae.Status == 0 || ae.Status >= 500
}

// unreachable reports whether a failure means that the Syncter server gave no answer:
// no reply, a server error, too many requests, or a reply that something in between
// sent (a proxy, or a hotel's sign-in page). Syncter's own refusals carry a code.
// Too large a request is a refusal: it fails the same way each time.
func unreachable(err error) bool {
	var ae *Error
	if !errors.As(err, &ae) {
		return false
	}
	switch {
	case ae.Code == "network_error", ae.Code == "bad_response":
		return true
	case ae.Status == http.StatusTooManyRequests, ae.Status >= 500:
		return true
	}
	return strings.HasPrefix(ae.Code, "http_") && ae.Status != http.StatusRequestEntityTooLarge
}

// api is one server base URL: scheme, host and optional path, without /api/v1.
type api struct {
	base string
	http *http.Client
}

type serverBody struct {
	Error string `json:"error"`
	Code  string `json:"code"`
}

// do sends one JSON request and decodes the JSON reply into out. Bearer is
// the access token, or "" for requests without one.
func (a *api) do(method, path, bearer string, in, out any) error {
	var body io.Reader
	if in != nil {
		raw, err := json.Marshal(in)
		if err != nil {
			return fail("invalid_request")
		}
		body = bytes.NewReader(raw)
	}
	req, err := http.NewRequest(method, a.base+"/api/v1"+path, body)
	if err != nil {
		return fail("server_url_invalid")
	}
	req.Header.Set("Accept", "application/json")
	if in != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	if bearer != "" {
		req.Header.Set("Authorization", "Bearer "+bearer)
	}
	resp, err := a.http.Do(req)
	if err != nil {
		return fail("network_error")
	}
	defer resp.Body.Close()
	raw, err := io.ReadAll(io.LimitReader(resp.Body, 8<<20))
	if err != nil {
		return fail("network_error")
	}
	if resp.StatusCode >= 400 {
		var sb serverBody
		_ = json.Unmarshal(raw, &sb)
		code := sb.Code
		if code == "" {
			code = fmt.Sprintf("http_%d", resp.StatusCode)
		}
		msg, ok := messages[code]
		if !ok {
			msg = sb.Error
		}
		if msg == "" {
			msg = "Syncter returned an error."
		}
		return &Error{Code: code, Message: msg, Status: resp.StatusCode}
	}
	if out != nil {
		if err := json.Unmarshal(raw, out); err != nil {
			return fail("bad_response")
		}
	}
	return nil
}

// escape makes an id safe in a URL path segment.
func escape(id string) string { return url.PathEscape(id) }

// clientTimeout bounds each request. Long-polling is not used.
const clientTimeout = 30 * time.Second
