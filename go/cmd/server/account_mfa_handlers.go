package main

import (
	"encoding/json"
	"errors"
	"io"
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

func (s *SyncServer) accountSaveMFAFactor(factor *MFAFactor) error {
	if factor.ID == "" {
		factor.ID = uuid.NewString()
		return s.db.Create(factor).Error
	}
	return s.db.Save(factor).Error
}

func (s *SyncServer) accountMFAMethods(userID string, factor *MFAFactor) []string {
	methods := make([]string, 0, 3)
	if factor.TOTPEnabled {
		methods = append(methods, "totp")
	}
	if factor.EmailEnabled {
		methods = append(methods, "email")
	}
	if factor.DeviceEnabled {
		methods = append(methods, "device")
	}
	if s.accountHasPasskeys(userID) {
		methods = append(methods, "passkey")
	}
	if s.accountTwoStepOn(userID, factor) && s.accountCountRecoveryCodes(userID) > 0 {
		methods = append(methods, "recovery_code")
	}
	return methods
}

// accountSignInMFAMethods lists the second steps a sign-in offers. The device step
// is listed only when another device of the account could answer it. When it would
// be the only step and no device can answer, the emailed code is offered instead
// (decision 253).
func (s *SyncServer) accountSignInMFAMethods(userID string, factor *MFAFactor) []string {
	methods := s.accountMFAMethods(userID, factor)
	if !factor.DeviceEnabled || s.accountDeviceCanAnswer(userID, "") {
		return methods
	}
	kept := make([]string, 0, len(methods))
	for _, method := range methods {
		if method != "device" {
			kept = append(kept, method)
		}
	}
	if len(kept) == 0 {
		return []string{"email"}
	}
	return kept
}

// accountDeviceCanAnswer reports whether a device of the account, other than
// exceptDeviceID, is signed in and not a browser session, and is not waiting to be
// wiped or revoked.
func (s *SyncServer) accountDeviceCanAnswer(userID, exceptDeviceID string) bool {
	var count int64
	err := s.db.Model(&Device{}).
		Where("user_id = ? AND id <> ? AND platform <> ? AND revoked = ? AND wipe_pending = ? AND refresh_token_hash <> ''",
			userID, exceptDeviceID, "web", false, false).
		Count(&count).Error
	return err == nil && count > 0
}

// accountEmailFactorUsable reports whether the emailed code may be used as a second
// step. It is the backup for a lost device or authenticator (decision 253), so the
// device step also makes it usable.
func accountEmailFactorUsable(factor *MFAFactor) bool {
	return factor.EmailEnabled || factor.DeviceEnabled
}

func (s *SyncServer) accountMFAStatus(userID string, factor *MFAFactor) mfaStatusResponse {
	return mfaStatusResponse{
		Enabled:                s.accountTwoStepOn(userID, factor),
		Methods:                s.accountMFAMethods(userID, factor),
		TOTPEnabled:            factor.TOTPEnabled,
		EmailEnabled:           factor.EmailEnabled,
		DeviceEnabled:          factor.DeviceEnabled,
		RecoveryCodesRemaining: s.accountCountRecoveryCodes(userID),
	}
}

func (s *SyncServer) handleMFAStatus(w http.ResponseWriter, r *http.Request) {
	userID, _ := r.Context().Value("userID").(string)
	factor, err := s.accountLoadMFAFactor(userID)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "mfa_read_failed", "Failed to read MFA status")
		return
	}
	accountWriteJSON(w, http.StatusOK, s.accountMFAStatus(userID, factor))
}

func (s *SyncServer) handleMFATOTPSetup(w http.ResponseWriter, r *http.Request) {
	userID, _ := r.Context().Value("userID").(string)
	var user User
	if err := s.db.First(&user, "id = ?", userID).Error; err != nil {
		accountWriteError(w, http.StatusUnauthorized, "unauthorized", "Missing or invalid token")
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
	factor.TOTPEnabled = false
	if err := s.accountSaveMFAFactor(factor); err != nil {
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
	if err := s.accountSaveMFAFactor(factor); err != nil {
		accountWriteError(w, http.StatusInternalServerError, "totp_enable_failed", "Failed to enable TOTP")
		return
	}
	s.logAction(userID, accountClientIP(r), "mfa_totp_enabled", "TOTP MFA enabled")
	s.accountRecordAlert(userID, alertTwoFactorChanged, accountAlertSourceWithState(s.accountSourceForDevice(accountRequestDeviceID(r)), "on"))
	accountWriteJSON(w, http.StatusOK, s.accountMFAStatus(userID, factor))
}

func (s *SyncServer) handleMFATOTPDisable(w http.ResponseWriter, r *http.Request) {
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
	if !factor.TOTPEnabled {
		accountWriteError(w, http.StatusBadRequest, "totp_not_enabled", "TOTP is not enabled")
		return
	}

	valid := false
	if factor.TOTPSecretEncrypted != "" {
		if secret, decryptErr := s.decryptString(factor.TOTPSecretEncrypted); decryptErr == nil {
			valid = totp.Validate(strings.TrimSpace(req.Code), secret)
		}
	}
	if !valid {
		// A recovery code may also authorize disabling a lost authenticator.
		valid, err = s.accountConsumeRecoveryCode(userID, req.Code)
		if err != nil {
			accountWriteError(w, http.StatusInternalServerError, "mfa_disable_failed", "Failed to verify code")
			return
		}
	}
	if !valid {
		accountWriteError(w, http.StatusUnauthorized, "invalid_code", "Invalid TOTP or recovery code")
		return
	}

	factor.TOTPEnabled = false
	factor.TOTPSecretEncrypted = ""
	if err := s.accountSaveMFAFactor(factor); err != nil {
		accountWriteError(w, http.StatusInternalServerError, "mfa_disable_failed", "Failed to disable TOTP")
		return
	}
	if !s.accountTwoStepOn(userID, factor) {
		// No MFA method remains, so recovery codes would be a backdoor.
		s.db.Where("user_id = ?", userID).Delete(&MFARecoveryCode{})
	}
	s.logAction(userID, accountClientIP(r), "mfa_totp_disabled", "TOTP MFA disabled")
	s.accountRecordAlert(userID, alertTwoFactorChanged, accountAlertSourceWithState(s.accountSourceForDevice(accountRequestDeviceID(r)), "off"))
	accountWriteJSON(w, http.StatusOK, s.accountMFAStatus(userID, factor))
}

func (s *SyncServer) handleMFAEmailSend(w http.ResponseWriter, r *http.Request) {
	var req mfaEmailSendRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil && !errors.Is(err, io.EOF) {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "Invalid request")
		return
	}

	var user *User
	challengeOnly := false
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
		challengeOnly = true
	} else {
		accountWriteError(w, http.StatusUnauthorized, "unauthorized", "Missing or invalid token")
		return
	}

	if challengeOnly {
		factor, err := s.accountLoadMFAFactor(user.ID)
		if err != nil || !accountEmailFactorUsable(factor) {
			accountWriteError(w, http.StatusBadRequest, "email_mfa_not_enabled", "Email MFA is not enabled")
			return
		}
	}

	if !s.accountCheckRateLimit("mfa-email-send:ip:"+accountClientIP(r), 10, time.Minute) {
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

	factor, err := s.accountLoadMFAFactor(userID)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "mfa_read_failed", "Failed to read MFA status")
		return
	}
	factor.EmailEnabled = true
	if err := s.accountSaveMFAFactor(factor); err != nil {
		accountWriteError(w, http.StatusInternalServerError, "mfa_enable_failed", "Failed to enable email MFA")
		return
	}
	s.logAction(userID, accountClientIP(r), "mfa_email_enabled", "Email OTP MFA enabled")
	s.accountRecordAlert(userID, alertTwoFactorChanged, accountAlertSourceWithState(s.accountSourceForDevice(accountRequestDeviceID(r)), "on"))
	accountWriteJSON(w, http.StatusOK, s.accountMFAStatus(userID, factor))
}

func (s *SyncServer) handleMFAEmailDisable(w http.ResponseWriter, r *http.Request) {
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
	if !factor.EmailEnabled {
		accountWriteError(w, http.StatusBadRequest, "email_not_enabled", "Email MFA is not enabled")
		return
	}

	valid := false
	if factor.TOTPEnabled && factor.TOTPSecretEncrypted != "" {
		if secret, decryptErr := s.decryptString(factor.TOTPSecretEncrypted); decryptErr == nil {
			valid = totp.Validate(strings.TrimSpace(req.Code), secret)
		}
	}
	if !valid {
		valid, err = s.accountConsumeRecoveryCode(userID, req.Code)
		if err != nil {
			accountWriteError(w, http.StatusInternalServerError, "mfa_disable_failed", "Failed to verify code")
			return
		}
	}
	if !valid {
		result, verifyErr := s.accountVerifyOTP(userID, accountOTPPurposeMFAEmail, req.Code)
		if verifyErr != nil {
			accountWriteError(w, http.StatusInternalServerError, "otp_verify_failed", "Failed to verify code")
			return
		}
		valid = result == accountOTPValid
	}
	if !valid {
		accountWriteError(w, http.StatusUnauthorized, "invalid_code", "Invalid code")
		return
	}

	factor.EmailEnabled = false
	if err := s.accountSaveMFAFactor(factor); err != nil {
		accountWriteError(w, http.StatusInternalServerError, "mfa_disable_failed", "Failed to disable email MFA")
		return
	}
	if !s.accountTwoStepOn(userID, factor) {
		s.db.Where("user_id = ?", userID).Delete(&MFARecoveryCode{})
	}
	s.logAction(userID, accountClientIP(r), "mfa_email_disabled", "Email OTP MFA disabled")
	s.accountRecordAlert(userID, alertTwoFactorChanged, accountAlertSourceWithState(s.accountSourceForDevice(accountRequestDeviceID(r)), "off"))
	accountWriteJSON(w, http.StatusOK, s.accountMFAStatus(userID, factor))
}

func (s *SyncServer) handleMFARecoveryCodesRegenerate(w http.ResponseWriter, r *http.Request) {
	userID, _ := r.Context().Value("userID").(string)
	factor, err := s.accountLoadMFAFactor(userID)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "mfa_read_failed", "Failed to read MFA status")
		return
	}
	if !s.accountTwoStepOn(userID, factor) {
		accountWriteError(w, http.StatusBadRequest, "mfa_not_enabled", "Enable an MFA method before generating recovery codes")
		return
	}
	// The app sends no code. The settings screens send a current second-step code,
	// and it is checked here before any new code is made.
	var req accountCodeRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil && !errors.Is(err, io.EOF) {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "Invalid request")
		return
	}
	if strings.TrimSpace(req.Code) != "" {
		status, code, message := s.accountVerifyMFAMethod(userID, "totp", req.Code)
		if status != http.StatusOK && factor.EmailEnabled {
			status, code, message = s.accountVerifyMFAMethod(userID, "email", req.Code)
		}
		if status != http.StatusOK {
			if status == http.StatusUnauthorized {
				code, message = "invalid_code", "Invalid code"
			}
			accountWriteError(w, status, code, message)
			return
		}
	}

	codes, err := s.accountCreateRecoveryCodes(userID)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "recovery_codes_failed", "Failed to generate recovery codes")
		return
	}
	s.logAction(userID, accountClientIP(r), "mfa_recovery_codes_regenerated", "MFA recovery codes regenerated")
	accountWriteJSON(w, http.StatusOK, mfaRecoveryCodesResponse{
		RecoveryCodes: codes,
		Count:         len(codes),
	})
}

func (s *SyncServer) accountVerifyMFAMethod(userID, method, code string) (int, string, string) {
	factor, err := s.accountLoadMFAFactor(userID)
	if err != nil {
		return http.StatusInternalServerError, "mfa_read_failed", "Failed to read MFA status"
	}

	switch method {
	case "totp":
		if !factor.TOTPEnabled || factor.TOTPSecretEncrypted == "" {
			return http.StatusBadRequest, "totp_not_enabled", "TOTP is not enabled"
		}
		secret, err := s.decryptString(factor.TOTPSecretEncrypted)
		if err != nil {
			return http.StatusInternalServerError, "totp_decrypt_failed", "Failed to read TOTP setup"
		}
		if !totp.Validate(strings.TrimSpace(code), secret) {
			return http.StatusUnauthorized, "invalid_code", "Invalid TOTP code"
		}
		return http.StatusOK, "", ""
	case "email":
		if !accountEmailFactorUsable(factor) {
			return http.StatusBadRequest, "email_mfa_not_enabled", "Email MFA is not enabled"
		}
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
	factor.DeviceEnabled = true
	if err := s.accountSaveMFAFactor(factor); err != nil {
		accountWriteError(w, http.StatusInternalServerError, "mfa_enable_failed", "Failed to enable device approval")
		return
	}
	s.logAction(userID, accountClientIP(r), "mfa_device_enabled", "Tap on another device enabled")
	s.accountRecordAlert(userID, alertTwoFactorChanged, accountAlertSourceWithState(s.accountSourceForDevice(deviceID), "on"))
	accountWriteJSON(w, http.StatusOK, s.accountMFAStatus(userID, factor))
}

// handleMFADeviceDisable turns off "Tap on another device". The change needs a code
// from another second step, as turning off the other methods does.
func (s *SyncServer) handleMFADeviceDisable(w http.ResponseWriter, r *http.Request) {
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
	if !factor.DeviceEnabled {
		accountWriteError(w, http.StatusBadRequest, "device_not_enabled", "Tap on another device is not enabled")
		return
	}

	valid := false
	if factor.TOTPEnabled && factor.TOTPSecretEncrypted != "" {
		if secret, decryptErr := s.decryptString(factor.TOTPSecretEncrypted); decryptErr == nil {
			valid = totp.Validate(strings.TrimSpace(req.Code), secret)
		}
	}
	if !valid {
		valid, err = s.accountConsumeRecoveryCode(userID, req.Code)
		if err != nil {
			accountWriteError(w, http.StatusInternalServerError, "mfa_disable_failed", "Failed to verify code")
			return
		}
	}
	if !valid && accountEmailFactorUsable(factor) {
		result, verifyErr := s.accountVerifyOTP(userID, accountOTPPurposeMFAEmail, req.Code)
		if verifyErr != nil {
			accountWriteError(w, http.StatusInternalServerError, "otp_verify_failed", "Failed to verify code")
			return
		}
		valid = result == accountOTPValid
	}
	if !valid {
		accountWriteError(w, http.StatusUnauthorized, "invalid_code", "Invalid code")
		return
	}

	factor.DeviceEnabled = false
	if err := s.accountSaveMFAFactor(factor); err != nil {
		accountWriteError(w, http.StatusInternalServerError, "mfa_disable_failed", "Failed to disable device approval")
		return
	}
	if !s.accountTwoStepOn(userID, factor) {
		s.db.Where("user_id = ?", userID).Delete(&MFARecoveryCode{})
	}
	s.logAction(userID, accountClientIP(r), "mfa_device_disabled", "Tap on another device disabled")
	s.accountRecordAlert(userID, alertTwoFactorChanged, accountAlertSourceWithState(s.accountSourceForDevice(accountRequestDeviceID(r)), "off"))
	accountWriteJSON(w, http.StatusOK, s.accountMFAStatus(userID, factor))
}
