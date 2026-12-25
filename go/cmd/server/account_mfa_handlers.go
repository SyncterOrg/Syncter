package main

import (
	"encoding/json"
	"errors"
	"io"
	"log"
	"net/http"
	"strings"
	"time"

	"github.com/google/uuid"
	"github.com/pquerna/otp"
	"github.com/pquerna/otp/totp"
	"gorm.io/gorm"
)

const (
	mfaChallengeTTL         = 5 * time.Minute
	mfaChallengeMaxAttempts = 5

	// Codes sent for a change to the second steps, per account.
	mfaSettingsCodeLimit  = 10
	mfaSettingsCodeWindow = 15 * time.Minute
)

type mfaLoginChallenge struct {
	UserID    string
	Email     string
	Methods   []string
	ExpiresAt time.Time
	Attempts  int
}

type mfaStatusResponse struct {
	Enabled                bool     `json:"enabled"`
	Methods                []string `json:"methods"`
	TOTPEnabled            bool     `json:"totpEnabled"`
	EmailEnabled           bool     `json:"emailEnabled"`
	DeviceEnabled          bool     `json:"deviceEnabled"`
	RecoveryCodesRemaining int64    `json:"recoveryCodesRemaining"`
}

type mfaChallengeResponse struct {
	MFARequired    bool     `json:"mfaRequired"`
	ChallengeToken string   `json:"challengeToken"`
	Methods        []string `json:"methods"`
	ExpiresIn      int      `json:"expiresIn"`
}

type mfaEmailSendRequest struct {
	ChallengeToken string `json:"challengeToken"`
}

type mfaSetupResponse struct {
	Secret     string `json:"secret"`
	OTPAuthURL string `json:"otpauthUrl"`
	Issuer     string `json:"issuer"`
	Account    string `json:"account"`
}

type mfaRecoveryCodesResponse struct {
	RecoveryCodes []string `json:"recoveryCodes"`
	Count         int      `json:"count"`
}

func (s *SyncServer) registerAccountMFARoutes(mux *http.ServeMux) {
	mux.HandleFunc("GET /api/v1/auth/mfa", s.corsMiddleware(s.requireAuth(s.handleMFAStatus)))
	mux.HandleFunc("POST /api/v1/auth/mfa/totp/setup", s.corsMiddleware(s.requireAuth(s.handleMFATOTPSetup)))
	mux.HandleFunc("POST /api/v1/auth/mfa/totp/enable", s.corsMiddleware(s.requireAuth(s.handleMFATOTPEnable)))
	mux.HandleFunc("POST /api/v1/auth/mfa/totp/disable", s.corsMiddleware(s.requireAuth(s.handleMFATOTPDisable)))
	mux.HandleFunc("POST /api/v1/auth/mfa/email/send", s.corsMiddleware(s.handleMFAEmailSend))
	mux.HandleFunc("POST /api/v1/auth/mfa/email/enable", s.corsMiddleware(s.requireAuth(s.handleMFAEmailEnable)))
	mux.HandleFunc("POST /api/v1/auth/mfa/email/disable", s.corsMiddleware(s.requireAuth(s.handleMFAEmailDisable)))
	mux.HandleFunc("POST /api/v1/auth/mfa/recovery-codes/regenerate", s.corsMiddleware(s.requireAuth(s.handleMFARecoveryCodesRegenerate)))
	mux.HandleFunc("POST /api/v1/auth/mfa/device/enable", s.corsMiddleware(s.requireAuth(s.handleMFADeviceEnable)))
	mux.HandleFunc("POST /api/v1/auth/mfa/device/disable", s.corsMiddleware(s.requireAuth(s.handleMFADeviceDisable)))
}

func (s *SyncServer) accountLoadMFAFactor(userID string) (*MFAFactor, error) {
	var factor MFAFactor
	err := s.db.Where("user_id = ?", userID).First(&factor).Error
	if errors.Is(err, gorm.ErrRecordNotFound) {
		return &MFAFactor{UserID: userID}, nil
	}
	if err != nil {
		return nil, err
	}
	return &factor, nil
}

// The columns of each second step, for accountSaveMFAFactor.
var (
	mfaTOTPColumns   = []string{"totp_secret_encrypted", "totp_secret_proven", "totp_enabled"}
	mfaEmailColumns  = []string{"email_enabled"}
	mfaDeviceColumns = []string{"device_enabled"}
)

// accountSaveMFAFactor saves only columns of a row that exists, so that a change made
// to another second step at the same moment stays.
func (s *SyncServer) accountSaveMFAFactor(factor *MFAFactor, columns []string) error {
	if factor.ID == "" {
		factor.ID = uuid.NewString()
		return s.db.Create(factor).Error
	}
	return s.db.Model(factor).Select(columns).Updates(factor).Error
}

// accountMFAMethods lists the second steps that are on, for the settings screens.
func (s *SyncServer) accountMFAMethods(userID string, factor *MFAFactor) ([]string, error) {
	methods := make([]string, 0, 5)
	if factor.TOTPEnabled {
		methods = append(methods, "totp")
	}
	if factor.EmailEnabled {
		methods = append(methods, "email")
	}
	if factor.DeviceEnabled {
		methods = append(methods, "device")
	}
	passkeys, err := s.accountHasPasskeys(userID)
	if err != nil {
		return nil, err
	}
	if passkeys {
		methods = append(methods, "passkey")
	}
	if len(methods) > 0 && s.accountCountRecoveryCodes(userID) > 0 {
		methods = append(methods, "recovery_code")
	}
	return methods, nil
}

// accountSignInMFAMethods lists the second steps a sign-in offers. The device step
// is listed only when another device of the account could answer it. The emailed code
// is always offered, as the last choice, also when it is not turned on: it is the way
// back in for a person who lost the authenticator, the passkey or the other device.
func (s *SyncServer) accountSignInMFAMethods(userID string, factor *MFAFactor) ([]string, error) {
	on, err := s.accountMFAMethods(userID, factor)
	if err != nil {
		return nil, err
	}
	methods := make([]string, 0, len(on)+1)
	for _, method := range on {
		if method == "email" || (method == "device" && !s.accountDeviceCanAnswer(userID, "")) {
			continue
		}
		methods = append(methods, method)
	}
	return append(methods, "email"), nil
}

// accountDeviceCanAnswer reports whether a device of the account, other than
// exceptDeviceID, is signed in and not a browser session, and is not waiting to be
// wiped or revoked. A device whose session ran out cannot answer.
func (s *SyncServer) accountDeviceCanAnswer(userID, exceptDeviceID string) bool {
	var count int64
	err := s.db.Model(&Device{}).
		Where("user_id = ? AND id <> ? AND platform <> ? AND revoked = ? AND wipe_pending = ? AND refresh_token_hash <> '' AND refresh_expires_at > ?",
			userID, exceptDeviceID, "web", false, false, time.Now()).
		Count(&count).Error
	return err == nil && count > 0
}

// writeMFAStatus answers with the account's second steps.
func (s *SyncServer) writeMFAStatus(w http.ResponseWriter, userID string, factor *MFAFactor) {
	methods, err := s.accountMFAMethods(userID, factor)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "mfa_read_failed", "Failed to read MFA status")
		return
	}
	accountWriteJSON(w, http.StatusOK, mfaStatusResponse{
		Enabled:                len(methods) > 0,
		Methods:                methods,
		TOTPEnabled:            factor.TOTPEnabled,
		EmailEnabled:           factor.EmailEnabled,
		DeviceEnabled:          factor.DeviceEnabled,
		RecoveryCodesRemaining: s.accountCountRecoveryCodes(userID),
	})
}

// accountTOTPStep returns the 30-second step an authenticator code belongs to, or 0
// when the code is wrong or not valid now.
func (s *SyncServer) accountTOTPStep(factor *MFAFactor, code string) (int64, error) {
	secret, err := s.decryptString(factor.TOTPSecretEncrypted)
	if err != nil {
		return 0, err
	}
	const period = 30
	now := time.Now().Unix() / period
	for step := now - 1; step <= now+1; step++ {
		want, err := totp.GenerateCode(secret, time.Unix(step*period, 0))
		if err != nil {
			return 0, err
		}
		if accountSecretsEqual(want, strings.TrimSpace(code)) {
			return step, nil
		}
	}
	return 0, nil
}

// accountCheckTOTP checks an authenticator code and uses it up. A code stays valid
// for more than a minute, so without this somebody who saw it once could use it again.
func (s *SyncServer) accountCheckTOTP(factor *MFAFactor, code string) (bool, error) {
	step, err := s.accountTOTPStep(factor, code)
	if err != nil || step == 0 {
		return false, err
	}
	result := s.db.Model(&MFAFactor{}).
		Where("id = ? AND totp_last_step < ?", factor.ID, step).
		Update("totp_last_step", step)
	if result.RowsAffected == 1 {
		factor.TOTPLastStep = step
	}
	return result.RowsAffected == 1, result.Error
}

// accountCheckSecondStep checks the code that a change to the second steps needs:
// adding another one, turning one off, removing a passkey, or making new recovery
// codes. It takes a code from the authenticator app, a recovery code or an emailed
// code, whichever step is being changed, so a person who lost one step can use
// another. It writes the answer itself when the change must not go on.
func (s *SyncServer) accountCheckSecondStep(w http.ResponseWriter, userID string, factor *MFAFactor, code string) bool {
	if strings.TrimSpace(code) == "" {
		methods := make([]string, 0, 3)
		if factor.TOTPEnabled {
			methods = append(methods, "totp")
		}
		if s.accountCountRecoveryCodes(userID) > 0 {
			methods = append(methods, "recovery_code")
		}
		accountWriteJSON(w, http.StatusForbidden, map[string]any{
			"error":   "Enter a code from a second step to make this change",
			"code":    "second_step_required",
			"methods": append(methods, "email"),
		})
		return false
	}
	if !s.accountCheckRateLimit("second-step:"+userID, mfaSettingsCodeLimit, mfaSettingsCodeWindow) {
		accountWriteError(w, http.StatusTooManyRequests, "too_many_attempts", "Too many codes. Try again later.")
		return false
	}
	valid := false
	var err error
	if factor.TOTPEnabled {
		valid, err = s.accountCheckTOTP(factor, code)
	}
	if err == nil && !valid {
		valid, err = s.accountConsumeRecoveryCode(userID, code)
	}
	if err == nil && !valid {
		var result accountOTPResult
		result, err = s.accountVerifyOTP(userID, accountOTPPurposeMFAEmail, code)
		valid = result == accountOTPValid
	}
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "code_check_failed", "Failed to verify code")
		return false
	}
	if !valid {
		accountWriteError(w, http.StatusUnauthorized, "invalid_code", "Invalid code")
	}
	return valid
}

// accountCheckAnotherStep checks the code that adding a second step needs. The first
// one needs none; another one does, so a person at an open device cannot add a step of
// their own. on reports whether two-step is on, and with ok the code was right. Without
// ok it has written the answer.
func (s *SyncServer) accountCheckAnotherStep(w http.ResponseWriter, userID string, factor *MFAFactor, code string) (on, ok bool) {
	on, err := s.accountTwoStepOn(userID, factor)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "mfa_read_failed", "Failed to read MFA status")
		return false, false
	}
	return on, !on || s.accountCheckSecondStep(w, userID, factor, code)
}

// accountDropSpareRecoveryCodes deletes the recovery codes when no second step is left
// that they could stand in for. It reports whether two-step is off now.
func (s *SyncServer) accountDropSpareRecoveryCodes(userID string, factor *MFAFactor) bool {
	on, err := s.accountTwoStepOn(userID, factor)
	if err == nil && !on {
		err = s.db.Where("user_id = ?", userID).Delete(&MFARecoveryCode{}).Error
	}
	if err != nil {
		log.Printf("[mfa] delete spare recovery codes failed: %v", err)
	}
	return err == nil && !on
}

// mfaTurnOff turns one second step off, after a code from a second step.
func (s *SyncServer) mfaTurnOff(w http.ResponseWriter, r *http.Request, isOn func(*MFAFactor) bool, turnOff func(*MFAFactor), columns []string, offCode, offMessage, action, detail string) {
	userID, _ := r.Context().Value("userID").(string)
	var req accountCodeRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "Invalid request")
		return
	}
	factor, err := s.accountLoadMFAFactor(userID)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "mfa_read_failed", "Failed to read MFA status")
		return
	}
	if !isOn(factor) {
		accountWriteError(w, http.StatusBadRequest, offCode, offMessage)
		return
	}
	if !s.accountCheckSecondStep(w, userID, factor, req.Code) {
		return
	}
	turnOff(factor)
	if err := s.accountSaveMFAFactor(factor, columns); err != nil {
		accountWriteError(w, http.StatusInternalServerError, "mfa_disable_failed", "Failed to turn off this second step")
		return
	}
	s.accountDropSpareRecoveryCodes(userID, factor)
	s.logAction(userID, action, detail)
	s.accountRecordAlert(userID, alertTwoFactorChanged, accountAlertSourceWithState(s.accountSourceForDevice(accountRequestDeviceID(r)), "off"))
	s.writeMFAStatus(w, userID, factor)
}

func (s *SyncServer) handleMFAStatus(w http.ResponseWriter, r *http.Request) {
	userID, _ := r.Context().Value("userID").(string)
	factor, err := s.accountLoadMFAFactor(userID)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "mfa_read_failed", "Failed to read MFA status")
		return
	}
	s.writeMFAStatus(w, userID, factor)
}

func (s *SyncServer) handleMFATOTPSetup(w http.ResponseWriter, r *http.Request) {
	user, ok := s.callingAccount(w, r)
	if !ok {
		return
	}
	userID := user.ID
	var req accountCodeRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil && !errors.Is(err, io.EOF) {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "Invalid request")
		return
	}

	factor, err := s.accountLoadMFAFactor(userID)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "mfa_read_failed", "Failed to read MFA status")
		return
	}
	if factor.TOTPEnabled {
		accountWriteError(w, http.StatusConflict, "totp_already_enabled", "TOTP is already enabled")
		return
	}
	on, ok := s.accountCheckAnotherStep(w, userID, factor, req.Code)
	if !ok {
		return
	}

	key, err := totp.Generate(totp.GenerateOpts{
		Issuer:      "Syncter",
		AccountName: user.Email,
		Period:      30,
		Digits:      otp.DigitsSix,
		SecretSize:  20,
	})
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "totp_setup_failed", "Failed to create TOTP secret")
		return
	}
	encrypted, err := s.encryptString(key.Secret())
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "totp_setup_failed", "Failed to protect TOTP secret")
		return
	}

	factor.TOTPSecretEncrypted = encrypted
	factor.TOTPSecretProven = on
	factor.TOTPEnabled = false
	if err := s.accountSaveMFAFactor(factor, mfaTOTPColumns); err != nil {
		accountWriteError(w, http.StatusInternalServerError, "totp_setup_failed", "Failed to save TOTP setup")
		return
	}

	// The secret is returned exactly once, for the authenticator app. It is
	// never logged or returned by any other endpoint.
	accountWriteJSON(w, http.StatusOK, mfaSetupResponse{
		Secret:     key.Secret(),
		OTPAuthURL: key.URL(),
		Issuer:     "Syncter",
		Account:    user.Email,
	})
}

func (s *SyncServer) handleMFATOTPEnable(w http.ResponseWriter, r *http.Request) {
	userID, _ := r.Context().Value("userID").(string)
	var req accountCodeRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "Invalid request")
		return
	}
	if strings.TrimSpace(req.Code) == "" {
		accountWriteError(w, http.StatusBadRequest, "code_required", "code is required")
		return
	}

	factor, err := s.accountLoadMFAFactor(userID)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "mfa_read_failed", "Failed to read MFA status")
		return
	}
	if factor.TOTPEnabled {
		accountWriteError(w, http.StatusConflict, "totp_already_enabled", "TOTP is already enabled")
		return
	}
	if factor.TOTPSecretEncrypted == "" {
		accountWriteError(w, http.StatusBadRequest, "totp_setup_required", "Start TOTP setup first")
		return
	}
	// The setup may be from before another second step was turned on.
	if !factor.TOTPSecretProven {
		on, err := s.accountTwoStepOn(userID, factor)
		if err != nil {
			accountWriteError(w, http.StatusInternalServerError, "mfa_read_failed", "Failed to read MFA status")
			return
		}
		if on {
			accountWriteError(w, http.StatusBadRequest, "totp_setup_required", "Start TOTP setup again")
			return
		}
	}
	secret, err := s.decryptString(factor.TOTPSecretEncrypted)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "totp_decrypt_failed", "Failed to read TOTP setup")
		return
	}
	if !totp.Validate(strings.TrimSpace(req.Code), secret) {
		accountWriteError(w, http.StatusUnauthorized, "invalid_code", "Invalid TOTP code")
		return
	}

	factor.TOTPEnabled = true
	if err := s.accountSaveMFAFactor(factor, mfaTOTPColumns); err != nil {
		accountWriteError(w, http.StatusInternalServerError, "totp_enable_failed", "Failed to enable TOTP")
		return
	}
	s.logAction(userID, "mfa_totp_enabled", "TOTP MFA enabled")
	s.accountRecordAlert(userID, alertTwoFactorChanged, accountAlertSourceWithState(s.accountSourceForDevice(accountRequestDeviceID(r)), "on"))
	s.writeMFAStatus(w, userID, factor)
}

func (s *SyncServer) handleMFATOTPDisable(w http.ResponseWriter, r *http.Request) {
	s.mfaTurnOff(w, r,
		func(f *MFAFactor) bool { return f.TOTPEnabled },
		func(f *MFAFactor) { f.TOTPEnabled, f.TOTPSecretEncrypted = false, "" }, mfaTOTPColumns,
		"totp_not_enabled", "TOTP is not enabled", "mfa_totp_disabled", "TOTP MFA disabled")
}

func (s *SyncServer) handleMFAEmailSend(w http.ResponseWriter, r *http.Request) {
	var req mfaEmailSendRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil && !errors.Is(err, io.EOF) {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "Invalid request")
		return
	}

	var user *User
	if authed := s.accountUserFromRequest(r); authed != nil {
		user = authed
	} else if strings.TrimSpace(req.ChallengeToken) != "" {
		challenge, ok := s.accountPeekMFAChallenge(strings.TrimSpace(req.ChallengeToken))
		if !ok || !accountContainsString(challenge.Methods, "email") {
			accountWriteError(w, http.StatusUnauthorized, "invalid_challenge", "Invalid or expired challenge")
			return
		}
		var err error
		user, err = s.accountLoadUserByID(challenge.UserID)
		if err != nil {
			accountWriteError(w, http.StatusUnauthorized, "invalid_challenge", "Invalid or expired challenge")
			return
		}
	} else {
		accountWriteError(w, http.StatusUnauthorized, "unauthorized", "Missing or invalid token")
		return
	}

	if !s.accountCheckRateLimit("mfa-email-send:ip:"+accountRateKey(r), 10, time.Minute) {
		accountWriteError(w, http.StatusTooManyRequests, "rate_limited", "Too many requests")
		return
	}
	if !s.accountCheckCooldown("mfa-email-send:"+user.ID, accountOTPSendCooldown) {
		accountWriteError(w, http.StatusTooManyRequests, "rate_limited", "Please wait before requesting another code")
		return
	}

	code, err := s.accountCreateOTP(user.ID, accountOTPPurposeMFAEmail)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "otp_create_failed", "Failed to create sign-in code")
		return
	}
	if err := s.accountSendOTP(user.Email, accountOTPPurposeMFAEmail, code); err != nil {
		accountWriteError(w, http.StatusServiceUnavailable, "email_delivery_failed", "Email delivery is not configured")
		return
	}
	accountWriteJSON(w, http.StatusOK, accountGenericResponse{
		Success:   true,
		ExpiresIn: int(accountOTPTTL.Seconds()),
	})
}

// handleMFAEmailEnable turns the email step on with an emailed code. That code is also
// one that accountCheckSecondStep takes for every other change, so an account with
// another second step needs no further one; it only shares that check's limit.
func (s *SyncServer) handleMFAEmailEnable(w http.ResponseWriter, r *http.Request) {
	userID, _ := r.Context().Value("userID").(string)
	var req accountCodeRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "Invalid request")
		return
	}
	if strings.TrimSpace(req.Code) == "" {
		accountWriteError(w, http.StatusBadRequest, "code_required", "code is required")
		return
	}
	factor, err := s.accountLoadMFAFactor(userID)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "mfa_read_failed", "Failed to read MFA status")
		return
	}
	on, err := s.accountTwoStepOn(userID, factor)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "mfa_read_failed", "Failed to read MFA status")
		return
	}
	if on && !s.accountCheckRateLimit("second-step:"+userID, mfaSettingsCodeLimit, mfaSettingsCodeWindow) {
		accountWriteError(w, http.StatusTooManyRequests, "too_many_attempts", "Too many codes. Try again later.")
		return
	}

	result, err := s.accountVerifyOTP(userID, accountOTPPurposeMFAEmail, req.Code)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "otp_verify_failed", "Failed to verify code")
		return
	}
	switch result {
	case accountOTPExpired:
		accountWriteError(w, http.StatusBadRequest, "code_expired", "Code has expired")
		return
	case accountOTPTooMany:
		accountWriteError(w, http.StatusTooManyRequests, "too_many_attempts", "Too many incorrect attempts")
		return
	case accountOTPInvalid:
		accountWriteError(w, http.StatusBadRequest, "invalid_code", "Invalid code")
		return
	}

	factor.EmailEnabled = true
	if err := s.accountSaveMFAFactor(factor, mfaEmailColumns); err != nil {
		accountWriteError(w, http.StatusInternalServerError, "mfa_enable_failed", "Failed to enable email MFA")
		return
	}
	s.logAction(userID, "mfa_email_enabled", "Email OTP MFA enabled")
	s.accountRecordAlert(userID, alertTwoFactorChanged, accountAlertSourceWithState(s.accountSourceForDevice(accountRequestDeviceID(r)), "on"))
	s.writeMFAStatus(w, userID, factor)
}

func (s *SyncServer) handleMFAEmailDisable(w http.ResponseWriter, r *http.Request) {
	s.mfaTurnOff(w, r,
		func(f *MFAFactor) bool { return f.EmailEnabled },
		func(f *MFAFactor) { f.EmailEnabled = false }, mfaEmailColumns,
		"email_not_enabled", "Email MFA is not enabled", "mfa_email_disabled", "Email OTP MFA disabled")
}

// handleMFARecoveryCodesRegenerate replaces the recovery codes. They can stand in for
// every second step, so making new ones needs a code like turning a step off.
func (s *SyncServer) handleMFARecoveryCodesRegenerate(w http.ResponseWriter, r *http.Request) {
	userID, _ := r.Context().Value("userID").(string)
	factor, err := s.accountLoadMFAFactor(userID)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "mfa_read_failed", "Failed to read MFA status")
		return
	}
	on, err := s.accountTwoStepOn(userID, factor)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "mfa_read_failed", "Failed to read MFA status")
		return
	}
	if !on {
		accountWriteError(w, http.StatusBadRequest, "mfa_not_enabled", "Enable an MFA method before generating recovery codes")
		return
	}
	var req accountCodeRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil && !errors.Is(err, io.EOF) {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "Invalid request")
		return
	}
	if !s.accountCheckSecondStep(w, userID, factor, req.Code) {
		return
	}

	codes, err := s.accountCreateRecoveryCodes(userID)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "recovery_codes_failed", "Failed to generate recovery codes")
		return
	}
	s.logAction(userID, "mfa_recovery_codes_regenerated", "MFA recovery codes regenerated")
	accountWriteJSON(w, http.StatusOK, mfaRecoveryCodesResponse{
		RecoveryCodes: codes,
		Count:         len(codes),
	})
}

// accountVerifyMFAMethod checks one second step. withEmailCode says that the request
// also spent an emailed code, as a reset does. An authenticator code is then not used
// up: nobody can send the request again, and the person signs in right after it, while
// the authenticator still shows the same code.
func (s *SyncServer) accountVerifyMFAMethod(userID, method, code string, withEmailCode bool) (int, string, string) {
	factor, err := s.accountLoadMFAFactor(userID)
	if err != nil {
		return http.StatusInternalServerError, "mfa_read_failed", "Failed to read MFA status"
	}

	switch method {
	case "totp":
		if !factor.TOTPEnabled || factor.TOTPSecretEncrypted == "" {
			return http.StatusBadRequest, "totp_not_enabled", "TOTP is not enabled"
		}
		var valid bool
		if withEmailCode {
			var step int64
			step, err = s.accountTOTPStep(factor, code)
			valid = step != 0
		} else {
			valid, err = s.accountCheckTOTP(factor, code)
		}
		if err != nil {
			return http.StatusInternalServerError, "totp_check_failed", "Failed to check the code"
		}
		if !valid {
			return http.StatusUnauthorized, "invalid_code", "Invalid TOTP code"
		}
		return http.StatusOK, "", ""
	case "email":
		result, err := s.accountVerifyOTP(userID, accountOTPPurposeMFAEmail, code)
		if err != nil {
			return http.StatusInternalServerError, "otp_verify_failed", "Failed to verify code"
		}
		switch result {
		case accountOTPExpired:
			return http.StatusBadRequest, "code_expired", "Code has expired"
		case accountOTPTooMany:
			return http.StatusTooManyRequests, "too_many_attempts", "Too many incorrect attempts"
		case accountOTPInvalid:
			return http.StatusUnauthorized, "invalid_code", "Invalid email code"
		default:
			return http.StatusOK, "", ""
		}
	case "recovery_code":
		used, err := s.accountConsumeRecoveryCode(userID, code)
		if err != nil {
			return http.StatusInternalServerError, "recovery_code_failed", "Failed to verify recovery code"
		}
		if !used {
			return http.StatusUnauthorized, "invalid_code", "Invalid recovery code"
		}
		return http.StatusOK, "", ""
	default:
		return http.StatusBadRequest, "invalid_method", "Unsupported MFA method"
	}
}

func (s *SyncServer) accountLoadUserByID(userID string) (*User, error) {
	var user User
	if err := s.db.First(&user, "id = ?", userID).Error; err != nil {
		return nil, err
	}
	return &user, nil
}

// accountCreateMFAChallenge stores a sign-in challenge in the database and returns
// its token. Expired rows are removed here.
func (s *SyncServer) accountCreateMFAChallenge(user *User, methods []string) (string, error) {
	token, err := randomURLSafeToken(32)
	if err != nil {
		return "", err
	}
	now := time.Now()
	raw, err := json.Marshal(methods)
	if err != nil {
		return "", err
	}
	if err := s.db.Where("expires_at < ?", now).Delete(&MFAChallenge{}).Error; err != nil {
		return "", err
	}
	row := MFAChallenge{
		ID:        sessionHashToken(token),
		UserID:    user.ID,
		Email:     user.Email,
		Methods:   string(raw),
		ExpiresAt: now.Add(mfaChallengeTTL),
		CreatedAt: now,
	}
	if err := s.db.Create(&row).Error; err != nil {
		return "", err
	}
	return token, nil
}

// mfaChallengeRow loads an unexpired challenge by its token.
func (s *SyncServer) mfaChallengeRow(token string) (*mfaLoginChallenge, bool) {
	var row MFAChallenge
	if err := s.db.First(&row, "id = ?", sessionHashToken(token)).Error; err != nil {
		return nil, false
	}
	if time.Now().After(row.ExpiresAt) {
		return nil, false
	}
	var methods []string
	if err := json.Unmarshal([]byte(row.Methods), &methods); err != nil {
		return nil, false
	}
	return &mfaLoginChallenge{
		UserID:    row.UserID,
		Email:     row.Email,
		Methods:   methods,
		ExpiresAt: row.ExpiresAt,
		Attempts:  row.Attempts,
	}, true
}

func (s *SyncServer) accountPeekMFAChallenge(token string) (*mfaLoginChallenge, bool) {
	return s.mfaChallengeRow(token)
}

// accountBeginMFAChallenge counts one attempt in a single UPDATE, so two requests
// on different instances cannot both use the last attempt.
func (s *SyncServer) accountBeginMFAChallenge(token string) (*mfaLoginChallenge, bool) {
	id := sessionHashToken(token)
	now := time.Now()
	result := s.db.Model(&MFAChallenge{}).
		Where("id = ? AND expires_at > ? AND attempts < ?", id, now, mfaChallengeMaxAttempts).
		Update("attempts", gorm.Expr("attempts + ?", 1))
	if result.Error != nil || result.RowsAffected != 1 {
		s.db.Delete(&MFAChallenge{}, "id = ? AND (expires_at <= ? OR attempts >= ?)", id, now, mfaChallengeMaxAttempts)
		return nil, false
	}
	return s.mfaChallengeRow(token)
}

func (s *SyncServer) accountFailMFAChallenge(token string, challenge *mfaLoginChallenge) {
	if challenge.Attempts < mfaChallengeMaxAttempts {
		return
	}
	s.db.Delete(&MFAChallenge{}, "id = ?", sessionHashToken(token))
}

func (s *SyncServer) accountCompleteMFAChallenge(token string) {
	s.db.Delete(&MFAChallenge{}, "id = ?", sessionHashToken(token))
}

func (s *SyncServer) accountInvalidateMFAChallengesForUser(userID string) {
	s.db.Delete(&MFAChallenge{}, "user_id = ?", userID)
}

func accountContainsString(values []string, target string) bool {
	for _, value := range values {
		if value == target {
			return true
		}
	}
	return false
}

// handleMFADeviceEnable turns on "Tap on another device". It needs a second device
// that could answer, so the step is never on with nobody to tap.
func (s *SyncServer) handleMFADeviceEnable(w http.ResponseWriter, r *http.Request) {
	userID, _ := r.Context().Value("userID").(string)
	var req accountCodeRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil && !errors.Is(err, io.EOF) {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "Invalid request")
		return
	}
	deviceID := accountRequestDeviceID(r)
	if !s.accountDeviceCanAnswer(userID, deviceID) {
		accountWriteError(w, http.StatusConflict, "second_device_required", "Sign in on another device first.")
		return
	}
	factor, err := s.accountLoadMFAFactor(userID)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "mfa_read_failed", "Failed to read MFA status")
		return
	}
	if _, ok := s.accountCheckAnotherStep(w, userID, factor, req.Code); !ok {
		return
	}
	factor.DeviceEnabled = true
	if err := s.accountSaveMFAFactor(factor, mfaDeviceColumns); err != nil {
		accountWriteError(w, http.StatusInternalServerError, "mfa_enable_failed", "Failed to enable device approval")
		return
	}
	s.logAction(userID, "mfa_device_enabled", "Tap on another device enabled")
	s.accountRecordAlert(userID, alertTwoFactorChanged, accountAlertSourceWithState(s.accountSourceForDevice(deviceID), "on"))
	s.writeMFAStatus(w, userID, factor)
}

// handleMFADeviceDisable turns off "Tap on another device".
func (s *SyncServer) handleMFADeviceDisable(w http.ResponseWriter, r *http.Request) {
	s.mfaTurnOff(w, r,
		func(f *MFAFactor) bool { return f.DeviceEnabled },
		func(f *MFAFactor) { f.DeviceEnabled = false }, mfaDeviceColumns,
		"device_not_enabled", "Tap on another device is not enabled", "mfa_device_disabled", "Tap on another device disabled")
}
