package main

import (
	"encoding/json"
	"errors"
	"log"
	"net/http"
	"strings"
	"time"

	"github.com/google/uuid"
	"golang.org/x/crypto/bcrypt"
	"gorm.io/gorm"
)

// accountResetSecondFactorEmail is the second factor that is the reset's own email
// code. It is the backup for a lost 2FA device.
const accountResetSecondFactorEmail = "email"

type passwordChangeRequest struct {
	// CurrentSignInKey may be left out when this device holds a "This wasn't me" grant.
	CurrentSignInKey string    `json:"currentSignInKey"`
	SignInKey        string    `json:"signInKey"`
	KDF              kdfObject `json:"kdf"`
	PasswordCopy     struct {
		WrappedKey string `json:"wrappedKey"`
	} `json:"passwordCopy"`
	// Generation is the key bundle generation the app read. When sent, a different
	// stored generation refuses the change.
	Generation *int64 `json:"generation"`
}

type passwordResetRequest struct {
	Email     string    `json:"email"`
	Code      string    `json:"code"`
	SignInKey string    `json:"signInKey"`
	KDF       kdfObject `json:"kdf"`
	MFAMethod string    `json:"mfaMethod"`
	MFACode   string    `json:"mfaCode"`
}

func (s *SyncServer) registerAccountPasswordRoutes(mux *http.ServeMux) {
	mux.HandleFunc("POST /api/v1/accounts/password/change", s.corsMiddleware(s.requireAuth(s.handlePasswordChange)))
	mux.HandleFunc("POST /api/v1/accounts/password/reset/code", s.corsMiddleware(s.handlePasswordResetCode))
	mux.HandleFunc("POST /api/v1/accounts/password/reset", s.corsMiddleware(s.handlePasswordResetComplete))
}

// handlePasswordChange sets a new sign-in key, KDF and password copy in one
// transaction. The current sign-in key must match, or a "This wasn't me" grant
// given to this device stands in for it. Other devices stay signed in.
func (s *SyncServer) handlePasswordChange(w http.ResponseWriter, r *http.Request) {
	if !s.accountCheckRateLimit("key-write:ip:"+accountRateKey(r), s.keyWriteLimit(), time.Minute) {
		accountWriteError(w, http.StatusTooManyRequests, "rate_limited", "Too many requests")
		return
	}
	user, ok := s.keysAccount(w, r)
	if !ok {
		return
	}
	var req passwordChangeRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "Invalid request")
		return
	}
	if req.Generation == nil {
		accountWriteError(w, http.StatusBadRequest, "generation_required", "generation is required: send the key bundle generation you read")
		return
	}
	useGrant := req.CurrentSignInKey == ""
	var current string
	if !useGrant {
		var valid bool
		current, valid = canonicalSignInKey(req.CurrentSignInKey)
		if !valid {
			accountWriteError(w, http.StatusBadRequest, "sign_in_key_invalid", "currentSignInKey must be a base64 32-byte key")
			return
		}
	}
	next, ok := canonicalSignInKey(req.SignInKey)
	if !ok {
		accountWriteError(w, http.StatusBadRequest, "sign_in_key_invalid", "signInKey must be a base64 32-byte key")
		return
	}
	if !validateKDFObject(req.KDF) {
		accountWriteError(w, http.StatusBadRequest, "kdf_invalid", "kdf settings are outside the accepted range")
		return
	}
	copyRow, ok := s.keyCopyFromRequest(w, user.ID, keyCopyRequest{
		Kind:       keyCopyPassword,
		WrappedKey: req.PasswordCopy.WrappedKey,
		KDF:        &req.KDF,
	})
	if !ok {
		return
	}
	if !useGrant {
		if user.SignInKeyHash == "" {
			accountWriteError(w, http.StatusConflict, "sign_in_key_missing", "This account has no device sign-in key")
			return
		}
		if err := bcrypt.CompareHashAndPassword([]byte(user.SignInKeyHash), []byte(current)); err != nil {
			accountWriteError(w, http.StatusUnauthorized, "invalid_credentials", "The current password is wrong")
			return
		}
	}
	hash, err := bcrypt.GenerateFromPassword([]byte(next), accountSignInKeyCost)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "password_change_failed", "Failed to change password")
		return
	}
	salt, params, err := kdfRecord(req.KDF)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "password_change_failed", "Failed to change password")
		return
	}
	deviceID, _ := r.Context().Value("deviceID").(string)

	var stored int64
	err = s.db.Transaction(func(tx *gorm.DB) error {
		var bundle KeyBundle
		if err := tx.First(&bundle, "user_id = ?", user.ID).Error; err != nil {
			if errors.Is(err, gorm.ErrRecordNotFound) {
				return errBundleMissing
			}
			return err
		}
		stored = bundle.Generation
		if *req.Generation != bundle.Generation {
			return errPasswordGenerationConflict
		}
		// A grant is spent only by a write that goes through: a refused change
		// rolls the spend back with it.
		if useGrant {
			if err := consumePasswordChangeGrant(tx, deviceID, time.Now()); err != nil {
				return err
			}
		}
		// The sign-in key and the password copy change together, or not at all.
		if err := tx.Model(&User{}).Where("id = ?", user.ID).Updates(map[string]any{
			"sign_in_key_hash": string(hash),
			"kdf_salt":         salt,
			"kdf_params":       params,
		}).Error; err != nil {
			return err
		}
		return s.upsertKeyCopy(tx, user.ID, copyRow)
	})
	switch {
	case errors.Is(err, errBundleMissing):
		accountWriteError(w, http.StatusNotFound, "bundle_not_found", "No key bundle exists for this account")
		return
	case errors.Is(err, errPasswordGenerationConflict):
		accountWriteJSON(w, http.StatusConflict, map[string]any{
			"error":      "Key bundle changed; reload it and try again",
			"code":       "generation_conflict",
			"generation": stored,
		})
		return
	case errors.Is(err, errPasswordGrantMissing):
		accountWriteError(w, http.StatusBadRequest, "current_key_required", "currentSignInKey is required")
		return
	case errors.Is(err, errPasswordGrantUsed):
		accountWriteError(w, http.StatusConflict, "grant_used", "This password change link was already used")
		return
	case errors.Is(err, errPasswordGrantExpired):
		accountWriteError(w, http.StatusGone, "grant_expired", "This password change link expired")
		return
	case err != nil:
		accountWriteError(w, http.StatusInternalServerError, "password_change_failed", "Failed to change password")
		return
	}

	s.accountRecordAlert(user.ID, alertPasswordChanged, s.accountSourceForDevice(deviceID))
	s.accountInvalidateMFAChallengesForUser(user.ID)
	s.logAction(user.ID, "password_changed", "Changed the sign-in password")
	accountWriteJSON(w, http.StatusOK, map[string]any{"success": true})
}

// passwordChangeGrantTTL is how long the device that answered "This wasn't me" may
// set a new password without the old one.
const passwordChangeGrantTTL = 15 * time.Minute

var (
	errPasswordGenerationConflict = errors.New("password change generation conflict")
	errPasswordGrantMissing       = errors.New("password change grant missing")
	errPasswordGrantUsed          = errors.New("password change grant used")
	errPasswordGrantExpired       = errors.New("password change grant expired")
)

// issuePasswordChangeGrant replaces a device's grant with a fresh one. It runs in
// the transaction that answers "This wasn't me".
func issuePasswordChangeGrant(tx *gorm.DB, userID, deviceID string, now time.Time) error {
	if err := tx.Delete(&PasswordChangeGrant{}, "device_id = ?", deviceID).Error; err != nil {
		return err
	}
	return tx.Create(&PasswordChangeGrant{
		ID:        uuid.NewString(),
		UserID:    userID,
		DeviceID:  deviceID,
		ExpiresAt: now.Add(passwordChangeGrantTTL),
		CreatedAt: now,
	}).Error
}

// hasPasswordChangeGrant reports whether the device may still set a new password.
func hasPasswordChangeGrant(tx *gorm.DB, deviceID string, now time.Time) (bool, error) {
	var open int64
	err := tx.Model(&PasswordChangeGrant{}).
		Where("device_id = ? AND used_at IS NULL AND expires_at > ?", deviceID, now).
		Count(&open).Error
	return open > 0, err
}

// consumePasswordChangeGrant spends the device's grant. It fails when there is no
// grant, when it was used, or when its 15 minutes have passed.
func consumePasswordChangeGrant(tx *gorm.DB, deviceID string, now time.Time) error {
	var grant PasswordChangeGrant
	err := tx.First(&grant, "device_id = ?", deviceID).Error
	if errors.Is(err, gorm.ErrRecordNotFound) {
		return errPasswordGrantMissing
	}
	if err != nil {
		return err
	}
	if grant.UsedAt != nil {
		return errPasswordGrantUsed
	}
	if !now.Before(grant.ExpiresAt) {
		return errPasswordGrantExpired
	}
	result := tx.Model(&PasswordChangeGrant{}).
		Where("id = ? AND used_at IS NULL", grant.ID).
		Update("used_at", now)
	if result.Error != nil {
		return result.Error
	}
	if result.RowsAffected != 1 {
		return errPasswordGrantUsed
	}
	return nil
}

var errBundleMissing = errors.New("key bundle not found")

// handlePasswordResetCode emails a reset code. It gives the same answer for every
// address, so it does not reveal which accounts exist.
func (s *SyncServer) handlePasswordResetCode(w http.ResponseWriter, r *http.Request) {
	if !s.accountCheckRateLimit("password-reset-code:ip:"+accountRateKey(r), 10, time.Minute) {
		accountWriteError(w, http.StatusTooManyRequests, "rate_limited", "Too many requests")
		return
	}
	var req accountEmailRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "Invalid request")
		return
	}
	email := normalizeAccountEmail(req.Email)
	if email == "" {
		accountWriteError(w, http.StatusBadRequest, "email_required", "email is required")
		return
	}
	if s.refuseIfSSORequiredForEmail(w, email) {
		return
	}

	generic := map[string]any{"success": true, "expiresIn": int(accountOTPTTL.Seconds())}
	user, err := s.accountFindUserByEmail(email)
	if err != nil || !s.accountCanReset(user) {
		accountWriteJSON(w, http.StatusOK, generic)
		return
	}
	if !s.accountCheckCooldown("password-reset-code:"+user.ID, accountOTPSendCooldown) {
		accountWriteJSON(w, http.StatusOK, generic)
		return
	}
	code, err := s.accountCreateOTP(user.ID, accountOTPPurposePasswordReset)
	if err != nil {
		log.Printf("password reset code create failed: %v", err)
		accountWriteJSON(w, http.StatusOK, generic)
		return
	}
	// The answer must not wait for the mail server: the wait would tell which
	// addresses have an account.
	s.inBackground(func() {
		if err := s.accountSendOTP(user.Email, accountOTPPurposePasswordReset, code); err != nil {
			log.Printf("password reset code send failed: %v", err)
		}
	})
	// Anybody can ask for a code. One alert a day is enough: more would push the other
	// alerts out of the list.
	if s.accountCheckRateLimit("recovery-alert:"+user.ID, 1, 24*time.Hour) {
		s.accountRecordAlert(user.ID, alertRecoveryStarted, accountAlertSource{City: s.cityFor(r)})
	}
	accountWriteJSON(w, http.StatusOK, generic)
}

// accountCanReset reports whether a reset may set the account's password. An
// account made with a social provider has no password and signs in there. Every
// other account can: one made by company sign-in, and one whose address was never confirmed, however it was made (the
// person who reads the mailbox must be able to claim it).
func (s *SyncServer) accountCanReset(user *User) bool {
	if user.SignInKeyHash != "" || !user.EmailVerified {
		return true
	}
	var identities int64
	err := s.db.Model(&SocialIdentity{}).Where("user_id = ?", user.ID).Count(&identities).Error
	return err == nil && identities == 0
}

// handlePasswordResetComplete checks the email code and the second factor, then sets
// the new sign-in key and KDF. It drops the old password copy and opens a key
// handover. It does not sign in. When nobody had confirmed the address before, the
// reset is the first proof of who owns it (see proveAddressTx).
func (s *SyncServer) handlePasswordResetComplete(w http.ResponseWriter, r *http.Request) {
	if !s.accountCheckRateLimit("password-reset:ip:"+accountRateKey(r), 20, time.Minute) {
		accountWriteError(w, http.StatusTooManyRequests, "rate_limited", "Too many requests")
		return
	}
	var req passwordResetRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "Invalid request")
		return
	}
	email := normalizeAccountEmail(req.Email)
	if email == "" {
		accountWriteError(w, http.StatusBadRequest, "email_required", "email is required")
		return
	}
	if strings.TrimSpace(req.Code) == "" {
		accountWriteError(w, http.StatusBadRequest, "code_required", "code is required")
		return
	}
	signInKey, ok := canonicalSignInKey(req.SignInKey)
	if !ok {
		accountWriteError(w, http.StatusBadRequest, "sign_in_key_invalid", "signInKey must be a base64 32-byte key")
		return
	}
	if !validateKDFObject(req.KDF) {
		accountWriteError(w, http.StatusBadRequest, "kdf_invalid", "kdf settings are outside the accepted range")
		return
	}
	if s.refuseIfSSORequiredForEmail(w, email) {
		return
	}

	user, err := s.accountFindUserByEmail(email)
	if err != nil || !s.accountCanReset(user) {
		accountWriteError(w, http.StatusBadRequest, "invalid_code", "Invalid or expired code")
		return
	}
	result, err := s.accountVerifyOTP(user.ID, accountOTPPurposePasswordReset, req.Code)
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
		accountWriteError(w, http.StatusBadRequest, "invalid_code", "Invalid or expired code")
		return
	}

	factor, err := s.accountLoadMFAFactor(user.ID)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "mfa_read_failed", "Failed to read MFA status")
		return
	}
	// With email as the only second factor, the reset's email code is that factor.
	passedTwoStep := false
	if factor.TOTPEnabled {
		if status, code, message := s.accountResetSecondFactor(user.ID, req.MFAMethod, req.MFACode); status != 0 {
			s.accountReleaseOTP(user.ID, accountOTPPurposePasswordReset, req.Code)
			accountWriteError(w, status, code, message)
			return
		}
		passedTwoStep = strings.ToLower(strings.TrimSpace(req.MFAMethod)) != accountResetSecondFactorEmail
	}

	hash, err := bcrypt.GenerateFromPassword([]byte(signInKey), accountSignInKeyCost)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "password_reset_failed", "Failed to reset password")
		return
	}
	salt, params, err := kdfRecord(req.KDF)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "password_reset_failed", "Failed to reset password")
		return
	}
	now := time.Now()
	firstProof := !user.EmailVerified
	twoStepRemoved := false
	var handover *KeyHandover
	err = s.db.Transaction(func(tx *gorm.DB) error {
		if firstProof {
			var err error
			if twoStepRemoved, err = proveAddressTx(tx, user.ID, passedTwoStep, now); err != nil {
				return err
			}
		}
		if err := tx.Model(&User{}).Where("id = ?", user.ID).Updates(map[string]any{
			"sign_in_key_hash": string(hash),
			"kdf_salt":         salt,
			"kdf_params":       params,
		}).Error; err != nil {
			return err
		}
		// The old password copy was locked with the old password, so it can never open again.
		if err := tx.Where("user_id = ? AND kind = ? AND subject = ?", user.ID, keyCopyPassword, "").
			Delete(&KeyCopy{}).Error; err != nil {
			return err
		}
		var openErr error
		handover, openErr = openKeyHandover(tx, user.ID, now)
		return openErr
	})
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "password_reset_failed", "Failed to reset password")
		return
	}

	s.accountInvalidateMFAChallengesForUser(user.ID)
	if firstProof {
		s.accountAddressProven(user.ID, s.cityFor(r), twoStepRemoved)
	} else {
		s.accountRecordAlert(user.ID, alertRecoveryFinished, accountAlertSource{City: s.cityFor(r), RefID: handover.ID})
	}
	s.logAction(user.ID, "password_reset", "Password reset with an email code")
	accountWriteJSON(w, http.StatusOK, map[string]any{"success": true})
}

// accountResetSecondFactor checks the second factor of a reset when 2FA is on. An
// empty method refuses. The email method is the reset's own email code, so it
// needs no second code: it is the backup for a lost authenticator, also when the
// email factor itself is off.
func (s *SyncServer) accountResetSecondFactor(userID, method, code string) (int, string, string) {
	method = strings.ToLower(strings.TrimSpace(method))
	if method == "recovery" {
		method = "recovery_code"
	}
	switch method {
	case "":
		return http.StatusUnauthorized, "mfa_required", "A second factor is required to reset the password"
	case accountResetSecondFactorEmail:
		return 0, "", ""
	case "totp", "recovery_code":
		if strings.TrimSpace(code) == "" {
			return http.StatusUnauthorized, "mfa_required", "A second factor is required to reset the password"
		}
		// The verifier answers 200 when the code is right; a reset needs 0 for that.
		status, errCode, message := s.accountVerifyMFAMethod(userID, method, code, true)
		if status == http.StatusOK {
			return 0, "", ""
		}
		return status, errCode, message
	default:
		return http.StatusBadRequest, "invalid_method", "Unsupported MFA method"
	}
}
