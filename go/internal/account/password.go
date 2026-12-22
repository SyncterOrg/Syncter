package account

import (
	"strings"
)

// ChangePassword sets a new account password on a signed-in device. The old
// password is proven by opening the password copy, so the copy's key is the
// bundle key. The sign-in key, its KDF and the password copy change in one
// server write.
func (s *Service) ChangePassword(current, next string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	st, err := s.requireSession()
	if err != nil {
		return err
	}
	if st.NoPassword {
		return fail("no_password")
	}
	if current == "" {
		return fail("password_required")
	}
	if err := checkPassword(next); err != nil {
		return err
	}
	cp, err := s.getCopy(st, "password", "")
	if err != nil {
		if codeOf(err) == "copy_not_found" {
			return fail("password_copy_missing")
		}
		return err
	}
	if cp.KDF == nil {
		return fail("kdf_invalid")
	}
	oldSign, oldCopy, err := derivePasswordKeys(current, *cp.KDF)
	if err != nil {
		return err
	}
	defer zero(oldSign)
	defer zero(oldCopy)
	key, err := openAEAD(oldCopy, aadPasswordCopy, cp.WrappedKey)
	if err != nil {
		return fail("password_wrong")
	}
	defer zero(key)

	kdf, err := signUpKDF()
	if err != nil {
		return err
	}
	newSign, newCopy, err := derivePasswordKeys(next, kdf)
	if err != nil {
		return err
	}
	defer zero(newSign)
	defer zero(newCopy)
	wrapped, err := sealAEAD(newCopy, aadPasswordCopy, key)
	if err != nil {
		return err
	}
	return s.postPasswordChange(st, map[string]any{
		"currentSignInKey": b64(oldSign),
		"signInKey":        b64(newSign),
		"kdf":              kdf,
		"passwordCopy":     map[string]string{"wrappedKey": wrapped},
	})
}

// SetPasswordAfterNotMe sets a new password on the device that answered "This
// wasn't me" for a handover. The server gives this device a one-time grant for
// 15 minutes, so no current password is needed: the reset replaced the one this
// device knew. The bundle key is kept, so the password copy is made from it.
func (s *Service) SetPasswordAfterNotMe(next string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	st, err := s.requireSession()
	if err != nil {
		return err
	}
	if st.NoPassword {
		return fail("no_password")
	}
	if err := checkPassword(next); err != nil {
		return err
	}
	key, err := s.bundleKeyFor(st)
	if err != nil {
		return err
	}
	defer zero(key)
	kdf, err := signUpKDF()
	if err != nil {
		return err
	}
	newSign, newCopy, err := derivePasswordKeys(next, kdf)
	if err != nil {
		return err
	}
	defer zero(newSign)
	defer zero(newCopy)
	wrapped, err := sealAEAD(newCopy, aadPasswordCopy, key)
	if err != nil {
		return err
	}
	return s.postPasswordChange(st, map[string]any{
		"signInKey":    b64(newSign),
		"kdf":          kdf,
		"passwordCopy": map[string]string{"wrappedKey": wrapped},
	})
}

// postPasswordChange sends a password change with the bundle generation the
// server holds. A conflict means the bundle changed since it was read: read it
// again and send once more. A refused change does not spend a grant.
func (s *Service) postPasswordChange(st *state, body map[string]any) error {
	for attempt := 0; ; attempt++ {
		var cur bundleResp
		if err := s.authedWith(st, "GET", "/accounts/keys", nil, &cur); err != nil {
			return err
		}
		body["generation"] = cur.Bundle.Generation
		err := s.authedWith(st, "POST", "/accounts/password/change", body, nil)
		if codeOf(err) != "generation_conflict" || attempt > 0 {
			return err
		}
	}
}

// CodeSentResult reports a code sent by email.
type CodeSentResult struct {
	ExpiresIn int `json:"expiresIn"`
}

// RequestPasswordReset emails a reset code. It needs no session: a person who
// forgot the password may have no signed-in device. The server answers the
// same for unknown addresses.
func (s *Service) RequestPasswordReset(email, serverURL string) (CodeSentResult, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	email, err := normalizeEmail(email)
	if err != nil {
		return CodeSentResult{}, err
	}
	root, err := s.serverRoot(serverURL)
	if err != nil {
		return CodeSentResult{}, err
	}
	var resp CodeSentResult
	if err := s.api(root).do("POST", "/accounts/password/reset/code", "", map[string]string{"email": email}, &resp); err != nil {
		return CodeSentResult{}, err
	}
	return resp, nil
}

// ResetPasswordInput is the reset request. MFAMethod and MFACode are sent when
// two-factor sign-in is on for the account.
type ResetPasswordInput struct {
	Email, Code, Password, ServerURL string
	MFAMethod, MFACode               string
}

// ResetPassword sets a new sign-in key after the email code (and the second
// factor, when on). The server drops the password copy, because it was locked
// with the old password. The keys open again by approval or by the recovery
// key, and SetPasswordCopy then makes a new password copy.
func (s *Service) ResetPassword(in ResetPasswordInput) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	email, err := normalizeEmail(in.Email)
	if err != nil {
		return err
	}
	code := strings.TrimSpace(in.Code)
	if code == "" {
		return fail("code_required")
	}
	if err := checkPassword(in.Password); err != nil {
		return err
	}
	root, err := s.serverRoot(in.ServerURL)
	if err != nil {
		return err
	}
	kdf, err := signUpKDF()
	if err != nil {
		return err
	}
	signIn, copyKey, err := derivePasswordKeys(in.Password, kdf)
	if err != nil {
		return err
	}
	defer zero(signIn)
	defer zero(copyKey)
	body := map[string]any{
		"email":     email,
		"code":      code,
		"signInKey": b64(signIn),
		"kdf":       kdf,
	}
	if in.MFAMethod != "" {
		body["mfaMethod"] = in.MFAMethod
	}
	if in.MFACode != "" {
		body["mfaCode"] = strings.TrimSpace(in.MFACode)
	}
	return s.api(root).do("POST", "/accounts/password/reset", "", body, nil)
}

// SetPasswordCopy makes a password copy under the given password, for a device
// that holds the bundle key. Use it only after ResetPassword, with the password
// the sign-in key was made from: the server cannot check the copy against it.
func (s *Service) SetPasswordCopy(password string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	st, err := s.requireSession()
	if err != nil {
		return err
	}
	if st.NoPassword {
		return fail("no_password")
	}
	if err := checkPassword(password); err != nil {
		return err
	}
	key, err := s.bundleKeyFor(st)
	if err != nil {
		return err
	}
	defer zero(key)
	// The copy uses the account KDF the server holds for sign-in, so that sign-in
	// derives the same copy key.
	var pre struct {
		KDF KDF `json:"kdf"`
	}
	if err := s.api(st.ServerURL).do("POST", "/accounts/kdf", "", map[string]string{"email": st.Email}, &pre); err != nil {
		return err
	}
	kdf := pre.KDF
	_, copyKey, err := derivePasswordKeys(password, kdf)
	if err != nil {
		return err
	}
	defer zero(copyKey)
	wrapped, err := sealAEAD(copyKey, aadPasswordCopy, key)
	if err != nil {
		return err
	}
	return s.authedWith(st, "PUT", "/accounts/keys/copies", map[string]any{
		"kind":       "password",
		"wrappedKey": wrapped,
		"kdf":        kdf,
	}, nil)
}
