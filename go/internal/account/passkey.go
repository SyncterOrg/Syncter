package account

import (
	"encoding/base64"
	"encoding/json"
	"strings"
)

// Passkeys and security keys. A passkey is a second sign-in step. One that returns the WebAuthn PRF output can also open the keys:
// the engine locks a copy of the bundle key with a key derived from that output.
// The PRF output and the derived key never leave the engine. The server gets the
// WebAuthn JSON with the PRF result taken out.

const (
	passkeyRegister = "register"
	passkeyUnlock   = "unlock"
	// passkeyPRFSaltLength is the random PRF salt the engine makes for each
	// registration. The copy keeps it, so an unlock evaluates the same input.
	passkeyPRFSaltLength = 32
	passkeyPRFOutputSize = 32
)

// pendingPasskey is a passkey ceremony this engine started and has not finished.
type pendingPasskey struct {
	mode       string
	ceremonyID string
	kind, name string
	salt       []byte
}

// PasskeyOptions carries the WebAuthn options the platform's prompt takes, as the
// server gave them.
type PasskeyOptions struct {
	Options json.RawMessage `json:"options"`
}

// PasskeyView is one passkey as the account's devices see it. PRFCopy says the
// passkey can open the keys.
type PasskeyView struct {
	ID         string  `json:"id"`
	Kind       string  `json:"kind"`
	Name       string  `json:"name"`
	Provider   string  `json:"provider,omitempty"`
	PRFCopy    bool    `json:"prfCopy"`
	CreatedAt  string  `json:"createdAt"`
	LastUsedAt *string `json:"lastUsedAt"`
}

// PasskeyRegisterResult is the passkey made. PRFSupported is false when the
// platform gave no PRF output: the passkey is then a second step only.
type PasskeyRegisterResult struct {
	Passkey      PasskeyView `json:"passkey"`
	PRFSupported bool        `json:"prfSupported"`
}

// splitPRF takes the PRF result out of a WebAuthn response. It returns the response
// without that result, and the 32-byte output, or nil when the platform gave none.
// The caller wipes the output after use.
func splitPRF(credential json.RawMessage) (json.RawMessage, []byte, error) {
	var doc map[string]any
	if err := json.Unmarshal(credential, &doc); err != nil || doc == nil {
		return nil, nil, fail("passkey_response_invalid")
	}
	var output []byte
	if ext, ok := doc["clientExtensionResults"].(map[string]any); ok {
		if prf, ok := ext["prf"].(map[string]any); ok {
			if results, ok := prf["results"].(map[string]any); ok {
				if first, _ := results["first"].(string); first != "" {
					raw, err := base64.RawURLEncoding.DecodeString(strings.TrimRight(first, "="))
					if err != nil || len(raw) != passkeyPRFOutputSize {
						return nil, nil, fail("passkey_response_invalid")
					}
					output = raw
				}
			}
		}
		delete(ext, "prf")
	}
	clean, err := json.Marshal(doc)
	if err != nil {
		zero(output)
		return nil, nil, fail("passkey_response_invalid")
	}
	return clean, output, nil
}

// passkeyKindOK checks the kind a passkey is added as.
func passkeyKindOK(kind string) bool {
	return kind == "passkey" || kind == "security_key"
}

// PasskeyRegisterBegin starts adding a passkey or security key. The engine makes
// the PRF salt and keeps it until the passkey is finished. code is as in
// TwoStepAppSetup: a passkey is a second step too.
func (s *Service) PasskeyRegisterBegin(kind, name, code string) (PasskeyOptions, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	st, err := s.requireSession()
	if err != nil {
		return PasskeyOptions{}, err
	}
	kind = strings.TrimSpace(kind)
	if !passkeyKindOK(kind) {
		return PasskeyOptions{}, fail("passkey_kind_invalid")
	}
	name = strings.TrimSpace(name)
	if name == "" || len([]rune(name)) > 64 {
		return PasskeyOptions{}, fail("passkey_name_invalid")
	}
	salt, err := randomBytes(passkeyPRFSaltLength)
	if err != nil {
		return PasskeyOptions{}, err
	}
	var resp struct {
		CeremonyID string          `json:"ceremonyId"`
		Options    json.RawMessage `json:"options"`
	}
	err = s.authedWith(st, "POST", "/accounts/passkeys/register/begin", map[string]any{
		"kind":    kind,
		"name":    name,
		"prfSalt": b64(salt),
		"code":    strings.TrimSpace(code),
	}, &resp)
	if err != nil {
		zero(salt)
		return PasskeyOptions{}, err
	}
	s.clearPasskeyLocked()
	s.passkey = &pendingPasskey{mode: passkeyRegister, ceremonyID: resp.CeremonyID, kind: kind, name: name, salt: salt}
	return PasskeyOptions{Options: resp.Options}, nil
}

// PasskeyRegisterFinish adds the passkey the platform made. With PRF output, it
// also stores this passkey's copy of the bundle key. The output is checked before
// the server is called, so a locked bundle adds nothing.
func (s *Service) PasskeyRegisterFinish(credential json.RawMessage) (PasskeyRegisterResult, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	st, err := s.requireSession()
	if err != nil {
		return PasskeyRegisterResult{}, err
	}
	p := s.passkey
	if p == nil || p.mode != passkeyRegister {
		return PasskeyRegisterResult{}, fail("no_passkey_pending")
	}
	defer s.clearPasskeyLocked()
	clean, prf, err := splitPRF(credential)
	if err != nil {
		return PasskeyRegisterResult{}, err
	}
	defer zero(prf)
	var bundleKey []byte
	if prf != nil {
		if bundleKey, err = s.bundleKeyFor(st); err != nil {
			return PasskeyRegisterResult{}, err
		}
		defer zero(bundleKey)
	}
	var resp struct {
		Passkey PasskeyView `json:"passkey"`
	}
	err = s.authedWith(st, "POST", "/accounts/passkeys/register/finish", map[string]any{
		"ceremonyId": p.ceremonyID,
		"credential": clean,
	}, &resp)
	if err != nil {
		return PasskeyRegisterResult{}, err
	}
	result := PasskeyRegisterResult{Passkey: resp.Passkey}
	if prf == nil {
		return result, nil
	}
	if err := s.putPasskeyCopy(st, p.kind, resp.Passkey.ID, prf, p.salt, bundleKey); err != nil {
		return PasskeyRegisterResult{}, fail("passkey_copy_failed")
	}
	result.Passkey.PRFCopy = true
	result.PRFSupported = true
	return result, nil
}

// putPasskeyCopy stores the copy of the bundle key that this passkey opens.
func (s *Service) putPasskeyCopy(st *state, kind, id string, prf, salt, bundleKey []byte) error {
	wrapped, err := sealPasskeyCopy(prf, id, bundleKey)
	if err != nil {
		return err
	}
	return s.authedWith(st, "PUT", "/accounts/keys/copies", map[string]any{
		"kind":       kind,
		"subject":    id,
		"wrappedKey": wrapped,
		"salt":       b64(salt),
	}, nil)
}

// sealPasskeyCopy wraps the bundle key under the key that one passkey's PRF
// output derives. The derived key is wiped before it returns.
func sealPasskeyCopy(prf []byte, credentialID string, bundleKey []byte) (string, error) {
	ck, err := passkeyCopyKey(prf, credentialID)
	if err != nil {
		return "", err
	}
	defer zero(ck)
	return sealAEAD(ck, aadPasskeyCopy, bundleKey)
}

// openPasskeyCopy unwraps the bundle key. A PRF output or credential ID that does
// not match the copy fails with passkey_prf_wrong. The derived key is wiped before
// it returns; the caller wipes the returned key.
func openPasskeyCopy(prf []byte, credentialID, wrapped string) ([]byte, error) {
	ck, err := passkeyCopyKey(prf, credentialID)
	if err != nil {
		return nil, err
	}
	defer zero(ck)
	key, err := openAEAD(ck, aadPasskeyCopy, wrapped)
	if err != nil {
		return nil, fail("passkey_prf_wrong")
	}
	return key, nil
}

// PasskeyList reads the account's passkeys.
func (s *Service) PasskeyList() ([]PasskeyView, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	st, err := s.requireSession()
	if err != nil {
		return nil, err
	}
	var resp struct {
		Passkeys []PasskeyView `json:"passkeys"`
	}
	if err := s.authedWith(st, "GET", "/accounts/passkeys", nil, &resp); err != nil {
		return nil, err
	}
	return resp.Passkeys, nil
}

// PasskeyRename gives a passkey a new name.
func (s *Service) PasskeyRename(id, name string) (PasskeyView, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	st, err := s.requireSession()
	if err != nil {
		return PasskeyView{}, err
	}
	name = strings.TrimSpace(name)
	if name == "" || len([]rune(name)) > 64 {
		return PasskeyView{}, fail("passkey_name_invalid")
	}
	var resp struct {
		Passkey PasskeyView `json:"passkey"`
	}
	if err := s.authedWith(st, "PATCH", "/accounts/passkeys/"+escape(id), map[string]string{"name": name}, &resp); err != nil {
		return PasskeyView{}, err
	}
	return resp.Passkey, nil
}

// PasskeyRemove removes a passkey and its key copy. code is from a second step; the
// server answers second_step_required without it.
func (s *Service) PasskeyRemove(id, code string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	st, err := s.requireSession()
	if err != nil {
		return err
	}
	return s.authedWith(st, "DELETE", "/accounts/passkeys/"+escape(id), map[string]string{"code": strings.TrimSpace(code)}, nil)
}

// PasskeyUnlockBegin starts opening the keys with a passkey that has a copy.
func (s *Service) PasskeyUnlockBegin() (PasskeyOptions, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	st, err := s.requireSession()
	if err != nil {
		return PasskeyOptions{}, err
	}
	var resp struct {
		CeremonyID string          `json:"ceremonyId"`
		Options    json.RawMessage `json:"options"`
	}
	if err := s.authedWith(st, "POST", "/accounts/passkeys/unlock/begin", map[string]any{}, &resp); err != nil {
		return PasskeyOptions{}, err
	}
	s.clearPasskeyLocked()
	s.passkey = &pendingPasskey{mode: passkeyUnlock, ceremonyID: resp.CeremonyID}
	return PasskeyOptions{Options: resp.Options}, nil
}

// PasskeyUnlockFinish opens the bundle with the passkey's copy, then makes this
// device's own copy, as the recovery key does. The passkey is checked in every case,
// also when the keys are open already: they then stay as they are.
func (s *Service) PasskeyUnlockFinish(credential json.RawMessage) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	st, err := s.requireSession()
	if err != nil {
		return err
	}
	p := s.passkey
	if p == nil || p.mode != passkeyUnlock {
		return fail("no_passkey_pending")
	}
	defer s.clearPasskeyLocked()
	clean, prf, err := splitPRF(credential)
	if err != nil {
		return err
	}
	defer zero(prf)
	if prf == nil {
		return fail("passkey_prf_missing")
	}
	var done struct {
		ID   string `json:"id"`
		Kind string `json:"kind"`
	}
	err = s.authedWith(st, "POST", "/accounts/passkeys/unlock/finish", map[string]any{
		"ceremonyId": p.ceremonyID,
		"credential": clean,
	}, &done)
	if err != nil {
		return err
	}
	var bundle bundleResp
	if err := s.authedWith(st, "GET", "/accounts/keys", nil, &bundle); err != nil {
		return err
	}
	cp, err := s.getCopy(st, done.Kind, done.ID)
	if err != nil {
		if codeOf(err) == "copy_not_found" {
			return fail("passkey_copy_missing")
		}
		return err
	}
	key, err := openPasskeyCopy(prf, done.ID, cp.WrappedKey)
	if err != nil {
		return err
	}
	return s.unlockedWith(st, key, bundle)
}

// SignInPasskeyBegin starts the passkey step of the pending sign-in.
func (s *Service) SignInPasskeyBegin() (PasskeyOptions, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if _, err := s.openedVault(); err != nil {
		return PasskeyOptions{}, err
	}
	if s.pending == nil {
		return PasskeyOptions{}, fail("no_mfa_pending")
	}
	p := s.pending
	var resp struct {
		Options json.RawMessage `json:"options"`
	}
	if err := s.api(p.root).do("POST", "/accounts/login/passkey", "", map[string]any{
		"challengeToken": p.challenge,
	}, &resp); err != nil {
		return PasskeyOptions{}, err
	}
	return PasskeyOptions{Options: resp.Options}, nil
}

// SignInPasskeyFinish completes the sign-in with the passkey. A passkey that is
// refused keeps the sign-in, so another passkey can be tried.
func (s *Service) SignInPasskeyFinish(credential json.RawMessage) (SignInResult, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if _, err := s.openedVault(); err != nil {
		return SignInResult{}, err
	}
	if s.pending == nil {
		return SignInResult{}, fail("no_mfa_pending")
	}
	clean, prf, err := splitPRF(credential)
	if err != nil {
		return SignInResult{}, err
	}
	// A sign-in does not open the keys with the passkey, so the output is dropped.
	zero(prf)
	p := s.pending
	req := map[string]any{
		"challengeToken": p.challenge,
		"credential":     clean,
		"device":         p.keys.registration(p.name, p.platform),
		"deviceId":       p.deviceID,
	}
	var resp loginResp
	err = s.api(p.root).do("POST", "/accounts/login/passkey/finish", "", req, &resp)
	switch c := codeOf(err); {
	case err == nil:
	case c == "passkey_invalid" || c == "passkey_not_found" || transient(err):
		return SignInResult{}, err
	default:
		s.pending = nil
		zero(p.copyKey)
		p.keys.wipe()
		return SignInResult{}, err
	}
	s.pending = nil
	if resp.Session == nil {
		zero(p.copyKey)
		p.keys.wipe()
		return SignInResult{}, fail("bad_response")
	}
	if p.browser {
		return s.finishBrowserSignIn(p.root, *resp.Session, p.keys)
	}
	return s.finishSignIn(p.root, *resp.Session, p.keys, p.copyKey, p.kdf)
}

// PasskeyCancelled ends a passkey prompt the person closed. A registration or
// unlock in progress is dropped; a pending sign-in stays, so the person can try
// again.
func (s *Service) PasskeyCancelled() error {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.clearPasskeyLocked()
	return fail("passkey_cancelled")
}

// clearPasskeyLocked forgets the passkey ceremony in progress and wipes its salt.
// The caller holds s.mu.
func (s *Service) clearPasskeyLocked() {
	if s.passkey != nil {
		zero(s.passkey.salt)
		s.passkey = nil
	}
}
