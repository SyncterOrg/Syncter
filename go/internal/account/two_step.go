package account

import "strings"

// Two-step settings: the second steps a signed-in device turns on and off for its
// account. Every call goes to the server's MFA routes with this device's session.
// Secrets (the authenticator secret and the backup codes) come back once, to the
// caller that asked for them.

// TwoStepStatus is the account's second steps as the server reports them.
type TwoStepStatus struct {
	Enabled                bool     `json:"enabled"`
	Methods                []string `json:"methods"`
	TOTPEnabled            bool     `json:"totpEnabled"`
	EmailEnabled           bool     `json:"emailEnabled"`
	DeviceEnabled          bool     `json:"deviceEnabled"`
	RecoveryCodesRemaining int64    `json:"recoveryCodesRemaining"`
}

// TOTPSetup is the authenticator secret for a new app. It is shown once.
type TOTPSetup struct {
	Secret     string `json:"secret"`
	OTPAuthURL string `json:"otpauthUrl"`
	Issuer     string `json:"issuer"`
	Account    string `json:"account"`
}

// RecoveryCodes are the one-time backup codes. They are shown once.
type RecoveryCodes struct {
	RecoveryCodes []string `json:"recoveryCodes"`
	Count         int      `json:"count"`
}

// twoStepCall runs one signed-in call on the two-step routes. It needs a session,
// as every other signed-in call does.
func (s *Service) twoStepCall(method, path string, in, out any) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if _, err := s.requireSession(); err != nil {
		return err
	}
	return s.authed(method, path, in, out)
}

// TwoStepStatus reads the account's second steps.
func (s *Service) TwoStepStatus() (TwoStepStatus, error) {
	var out TwoStepStatus
	err := s.twoStepCall("GET", "/auth/mfa", nil, &out)
	return out, err
}

// TwoStepAppSetup starts the authenticator app. Enable it with the first code. code
// is from a second step that is on; while one is, the server answers
// second_step_required without it. The first second step needs none.
func (s *Service) TwoStepAppSetup(code string) (TOTPSetup, error) {
	var out TOTPSetup
	err := s.twoStepCall("POST", "/auth/mfa/totp/setup", map[string]string{"code": strings.TrimSpace(code)}, &out)
	return out, err
}

// TwoStepAppEnable turns on the authenticator app with a code from it.
func (s *Service) TwoStepAppEnable(code string) (TwoStepStatus, error) {
	return s.twoStepWithCode("/auth/mfa/totp/enable", code)
}

// TwoStepAppDisable turns off the authenticator app. A code from it, or a backup
// code, is needed.
func (s *Service) TwoStepAppDisable(code string) (TwoStepStatus, error) {
	return s.twoStepWithCode("/auth/mfa/totp/disable", code)
}

// TwoStepEmailSend emails a code for a change to the second steps.
func (s *Service) TwoStepEmailSend() (CodeSentResult, error) {
	var out CodeSentResult
	err := s.twoStepCall("POST", "/auth/mfa/email/send", map[string]any{}, &out)
	return out, err
}

// TwoStepEmailEnable turns on the email step with the emailed code.
func (s *Service) TwoStepEmailEnable(code string) (TwoStepStatus, error) {
	return s.twoStepWithCode("/auth/mfa/email/enable", code)
}

// TwoStepEmailDisable turns off the email step with a code.
func (s *Service) TwoStepEmailDisable(code string) (TwoStepStatus, error) {
	return s.twoStepWithCode("/auth/mfa/email/disable", code)
}

// TwoStepDeviceEnable turns on "Tap on another device". It needs another signed-in
// device to answer the tap, and a code as in TwoStepAppSetup.
func (s *Service) TwoStepDeviceEnable(code string) (TwoStepStatus, error) {
	var out TwoStepStatus
	err := s.twoStepCall("POST", "/auth/mfa/device/enable", map[string]string{"code": strings.TrimSpace(code)}, &out)
	return out, err
}

// TwoStepDeviceDisable turns off "Tap on another device" with a code from another
// second step.
func (s *Service) TwoStepDeviceDisable(code string) (TwoStepStatus, error) {
	return s.twoStepWithCode("/auth/mfa/device/disable", code)
}

// TwoStepBackupCodes makes new backup codes. The old ones stop working. The code
// must come from a current second step.
func (s *Service) TwoStepBackupCodes(code string) (RecoveryCodes, error) {
	code, err := requireCode(code)
	if err != nil {
		return RecoveryCodes{}, err
	}
	var out RecoveryCodes
	err = s.twoStepCall("POST", "/auth/mfa/recovery-codes/regenerate", map[string]string{"code": code}, &out)
	return out, err
}

func (s *Service) twoStepWithCode(path, code string) (TwoStepStatus, error) {
	code, err := requireCode(code)
	if err != nil {
		return TwoStepStatus{}, err
	}
	var out TwoStepStatus
	err = s.twoStepCall("POST", path, map[string]string{"code": code}, &out)
	return out, err
}

func requireCode(code string) (string, error) {
	trimmed := strings.TrimSpace(code)
	if trimmed == "" {
		return "", fail("code_required")
	}
	return trimmed, nil
}
