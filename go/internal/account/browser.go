package account

import (
	"encoding/json"
	"errors"
	"strings"
)

// A browser sign-in (Google, Apple, Microsoft, GitHub or company) is bound to
// the app that started it. The app keeps the state the server returns from
// start; the browser brings back a one-time code, which the app gives to
// finish together with that state. The state never leaves this service: it is
// not returned, logged or saved.

// browserSocialProviders are the social providers the browser sign-in offers.
var browserSocialProviders = map[string]bool{"google": true, "apple": true, "microsoft": true, "github": true}

// browserErrorTexts are the texts the app shows for the codes a browser sign-in
// can end with (the server's contract, step 11).
var browserErrorTexts = map[string]string{
	"sso_denied":               "Company sign-in was cancelled or refused.",
	"sso_expired":              "This sign-in expired. Start again.",
	"sso_state_invalid":        "This sign-in is unknown or already used.",
	"sso_not_configured":       "Company sign-in was turned off.",
	"sso_provider_unavailable": "Company sign-in is unavailable right now.",
	"sso_code_invalid":         "The provider did not accept this sign-in.",
	"sso_token_invalid":        "The provider's identity could not be verified.",
	"sso_nonce_invalid":        "The provider's identity does not match this sign-in.",
	"sso_email_missing":        "The provider sent no email address.",
	"sso_email_unverified":     "The provider has not verified this email address.",
	"sso_domain_mismatch":      "This email address is not in a verified domain of this workspace.",
	"social_denied":            "Social sign-in was cancelled or refused.",
	"social_expired":           "This sign-in expired. Start again.",
	"social_state_invalid":     "This sign-in is unknown or already used.",
	"provider_unavailable":     "Social sign-in is unavailable right now.",
	"provider_error":           "Social sign-in failed.",
}

// browserKeepCodes are the refusals after which the same sign-in can still
// finish: the server keeps its flow open for them.
var browserKeepCodes = map[string]bool{
	"sso_state_invalid":    true,
	"social_state_invalid": true,
	"device_limit_reached": true,
	"web_app_blocked":      true,
	"email_unconfirmed":    true,
}

// browserSignIn is a browser sign-in in progress. Keys are made at start, so
// the finish call can register them.
type browserSignIn struct {
	root, method, state string
	name, platform      string
	deviceID            string
	keys                deviceKeys
}

// BrowserSignInInput starts a browser sign-in. Method is google, apple,
// microsoft, github or company (company needs Email).
type BrowserSignInInput struct {
	Method, Email, ReturnTo string
	DeviceName, Platform    string
	ServerURL, DeviceID     string
}

// BrowserSignInStarted is the address the browser opens.
type BrowserSignInStarted struct {
	AuthorizationURL string `json:"authorizationUrl"`
	ExpiresIn        int    `json:"expiresIn"`
}

// BrowserSignInResult is the sign-in result plus the company sign-in's auto-join.
type BrowserSignInResult struct {
	SignInResult
	AutoJoin json.RawMessage `json:"autoJoin"`
}

// BrowserProviders lists the sign-in methods a browser can use: the social
// providers the server has configured, then company sign-in. Company sign-in
// has no server-wide setting; the server refuses it at start for an email that
// does not use it.
func (s *Service) BrowserProviders(serverURL string) ([]string, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	root, err := s.serverRoot(serverURL)
	if err != nil {
		return nil, err
	}
	var resp struct {
		Providers []string `json:"providers"`
	}
	if err := s.api(root).do("GET", "/accounts/social/providers", "", nil, &resp); err != nil {
		return nil, err
	}
	providers := append([]string{}, resp.Providers...)
	return append(providers, "company"), nil
}

// BrowserSignInStart starts a browser sign-in and keeps its state in memory.
// A new start replaces the sign-in in progress.
func (s *Service) BrowserSignInStart(in BrowserSignInInput) (BrowserSignInStarted, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if _, err := s.openedVault(); err != nil {
		return BrowserSignInStarted{}, err
	}
	if st, err := s.loadState(); err != nil {
		return BrowserSignInStarted{}, err
	} else if st != nil && st.RefreshToken != "" {
		return BrowserSignInStarted{}, fail("already_signed_in")
	}
	s.dropBrowserLocked()

	method := strings.ToLower(strings.TrimSpace(in.Method))
	returnTo := strings.TrimSpace(in.ReturnTo)
	if returnTo == "" {
		return BrowserSignInStarted{}, fail("invalid_request")
	}
	name, err := checkDeviceName(in.DeviceName)
	if err != nil {
		return BrowserSignInStarted{}, err
	}
	root, err := s.serverRoot(in.ServerURL)
	if err != nil {
		return BrowserSignInStarted{}, err
	}
	platform := in.Platform
	if platform == "" {
		platform = defaultPlatform()
	}
	var path string
	var body map[string]string
	switch {
	case browserSocialProviders[method]:
		path = "/accounts/social/start"
		body = map[string]string{"provider": method, "returnTo": returnTo}
	case method == "company":
		email, err := normalizeEmail(in.Email)
		if err != nil {
			return BrowserSignInStarted{}, err
		}
		path = "/accounts/sso/start"
		body = map[string]string{"email": email, "returnTo": returnTo}
	default:
		return BrowserSignInStarted{}, fail("sign_in_method_invalid")
	}

	keys, err := newDeviceKeys()
	if err != nil {
		return BrowserSignInStarted{}, err
	}
	var resp struct {
		State            string `json:"state"`
		AuthorizationURL string `json:"authorizationUrl"`
		ExpiresIn        int    `json:"expiresIn"`
	}
	if err := s.api(root).do("POST", path, "", body, &resp); err != nil {
		keys.wipe()
		return BrowserSignInStarted{}, browserFailure(err)
	}
	if resp.State == "" || resp.AuthorizationURL == "" {
		keys.wipe()
		return BrowserSignInStarted{}, fail("bad_response")
	}
	s.browser = &browserSignIn{
		root: root, method: method, state: resp.State,
		name: name, platform: platform, deviceID: strings.TrimSpace(in.DeviceID),
		keys: keys,
	}
	return BrowserSignInStarted{AuthorizationURL: resp.AuthorizationURL, ExpiresIn: resp.ExpiresIn}, nil
}

// BrowserSignInCancel forgets the browser sign-in in progress. It is a no-op
// when none is in progress.
func (s *Service) BrowserSignInCancel() {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.dropBrowserLocked()
}

// BrowserSignInFinish completes the browser sign-in in progress. errorCode is
// the error the browser brought back, and then no code is sent. Without a
// sign-in in progress it answers no_sign_in and sends nothing.
func (s *Service) BrowserSignInFinish(code, errorCode string) (BrowserSignInResult, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	b := s.browser
	if b == nil {
		return BrowserSignInResult{}, fail("no_sign_in")
	}
	if errorCode = strings.TrimSpace(errorCode); errorCode != "" {
		s.dropBrowserLocked()
		return BrowserSignInResult{}, browserErrorFail(errorCode)
	}
	code = strings.TrimSpace(code)
	if code == "" {
		return BrowserSignInResult{}, fail("code_required")
	}

	path := "/accounts/social/complete"
	if b.method == "company" {
		path = "/accounts/sso/complete"
	}
	var resp struct {
		Session        *session        `json:"session"`
		AutoJoin       json.RawMessage `json:"autoJoin"`
		MFARequired    bool            `json:"mfaRequired"`
		ChallengeToken string          `json:"challengeToken"`
		Methods        []string        `json:"methods"`
		ExpiresIn      int             `json:"expiresIn"`
	}
	err := s.api(b.root).do("POST", path, "", map[string]any{
		"state":    b.state,
		"code":     code,
		"device":   b.keys.registration(b.name, b.platform),
		"deviceId": b.deviceID,
	}, &resp)
	if err != nil {
		if transient(err) || browserKeepCodes[codeOf(err)] {
			return BrowserSignInResult{}, browserFailure(err)
		}
		s.dropBrowserLocked()
		return BrowserSignInResult{}, browserFailure(err)
	}

	// The sign-in is used up. Its keys go on to the session, or to the two-step
	// wait, below.
	s.browser = nil
	keys := b.keys
	if resp.MFARequired {
		if s.pending != nil {
			zero(s.pending.copyKey)
			s.pending.keys.wipe()
		}
		s.pending = &pendingSignIn{
			root: b.root, name: b.name, platform: b.platform, deviceID: b.deviceID,
			challenge: resp.ChallengeToken, keys: keys, browser: true,
		}
		return BrowserSignInResult{SignInResult: SignInResult{
			Status: "mfa_required", Methods: resp.Methods, ExpiresIn: resp.ExpiresIn,
		}}, nil
	}
	if resp.Session == nil {
		keys.wipe()
		return BrowserSignInResult{}, fail("bad_response")
	}
	res, err := s.finishBrowserSignIn(b.root, *resp.Session, keys)
	if err != nil {
		return BrowserSignInResult{}, err
	}
	// Social sign-in sends no auto-join; the reply still carries the field, as null.
	autoJoin := resp.AutoJoin
	if len(autoJoin) == 0 {
		autoJoin = json.RawMessage("null")
	}
	return BrowserSignInResult{SignInResult: res, AutoJoin: autoJoin}, nil
}

// finishBrowserSignIn stores the session of a browser sign-in and opens the
// keys. It takes ownership of keys. An account whose email is not verified
// gets its keys when the code is confirmed (AccountConfirmEmail).
func (s *Service) finishBrowserSignIn(root string, sess session, keys deviceKeys) (SignInResult, error) {
	defer keys.wipe()
	st := newState(root, sess, keys)
	// Until the keys open, the account is taken as having no password. The
	// keys' check below replaces it.
	st.NoPassword = true
	if err := s.saveState(st); err != nil {
		return SignInResult{}, err
	}
	s.access = sess.AccessToken
	s.accessExp = sess.AccessTokenExpiresAt

	res := SignInResult{Status: "signed_in", DeviceID: st.DeviceID}
	open := false
	if sess.EmailVerified {
		var err error
		open, res.RecoveryKey, err = s.openBrowserKeys(st)
		if err != nil {
			return SignInResult{}, err
		}
	}
	res.BundleOpen = &open
	if open {
		// A failed move is retried at the next pass, so sign-in itself still succeeds.
		res.BackupsMoved, _ = s.moveVaultKeysLocked(st)
	}
	return res, nil
}

// openBrowserKeys opens the keys of a verified account on this device. A new
// account gets its keys and recovery key here. An existing one opens with this
// device's copy; otherwise approval, the recovery key or start over is needed.
// It also records whether the account has a password copy.
func (s *Service) openBrowserKeys(st *state) (open bool, recovery string, err error) {
	var resp bundleResp
	err = s.authedWith(st, "GET", "/accounts/keys", nil, &resp)
	if codeOf(err) == "bundle_not_found" {
		st.NoPassword = true
		if err := s.saveState(st); err != nil {
			return false, "", err
		}
		recovery, done, err := s.finishSetup(st)
		return done, recovery, err
	}
	if err != nil {
		return false, "", err
	}
	if _, err := s.getCopy(st, "password", ""); err != nil {
		if codeOf(err) != "copy_not_found" {
			return false, "", err
		}
		st.NoPassword = true
	} else {
		st.NoPassword = false
	}
	if err := s.saveState(st); err != nil {
		return false, "", err
	}
	open, err = s.openForNewDevice(st, nil, KDF{})
	return open, "", err
}

// dropBrowserLocked forgets the browser sign-in and wipes its keys.
func (s *Service) dropBrowserLocked() {
	if s.browser != nil {
		s.browser.keys.wipe()
		s.browser = nil
	}
}

// browserFailure keeps the server's code and gives it the browser text when
// the contract has one.
func browserFailure(err error) error {
	var ae *Error
	if errors.As(err, &ae) {
		if text, ok := browserErrorTexts[ae.Code]; ok {
			return &Error{Code: ae.Code, Message: text, Status: ae.Status}
		}
	}
	return err
}

// browserErrorFail is the failure for an error the browser brought back.
// Codes the contract does not name get the general text.
func browserErrorFail(code string) error {
	if text, ok := browserErrorTexts[code]; ok {
		return &Error{Code: code, Message: text}
	}
	return fail("sign_in_failed")
}
