package main

import (
	"encoding/json"
	"log"
	"net/http"
	"strings"
	"time"

	"golang.org/x/crypto/bcrypt"
)

type accountCodeRequest struct {
	Code string `json:"code"`
}

type accountEmailRequest struct {
	Email string `json:"email"`
}

type accountPasswordResetRequest struct {
	Email    string `json:"email"`
	Code     string `json:"code"`
	Password string `json:"password"`
}

type accountGenericResponse struct {
	Success         bool   `json:"success"`
	Message         string `json:"message,omitempty"`
	ExpiresIn       int    `json:"expiresIn,omitempty"`
	AlreadyVerified bool   `json:"alreadyVerified,omitempty"`
	Verified        bool   `json:"verified,omitempty"`
	Email           string `json:"email,omitempty"`
}

func (s *SyncServer) registerAccountEmailRoutes(mux *http.ServeMux) {
	mux.HandleFunc("GET /api/v1/auth/email", s.corsMiddleware(s.requireAuth(s.handleEmailStatus)))
	mux.HandleFunc("POST /api/v1/auth/email/verify/send", s.corsMiddleware(s.requireAuth(s.handleEmailVerifySend)))
	mux.HandleFunc("POST /api/v1/auth/email/verify", s.corsMiddleware(s.requireAuth(s.handleEmailVerify)))
	mux.HandleFunc("POST /api/v1/auth/password/reset/request", s.corsMiddleware(s.handlePasswordResetRequest))
	mux.HandleFunc("POST /api/v1/auth/password/reset", s.corsMiddleware(s.handlePasswordReset))
}

func (s *SyncServer) handleEmailStatus(w http.ResponseWriter, r *http.Request) {
	userID, _ := r.Context().Value("userID").(string)
	var user User
	if err := s.db.First(&user, "id = ?", userID).Error; err != nil {
		accountWriteError(w, http.StatusUnauthorized, "unauthorized", "Missing or invalid token")
		return
	}
	accountWriteJSON(w, http.StatusOK, map[string]any{
		"email":      user.Email,
		"verified":   user.EmailVerified,
		"verifiedAt": user.EmailVerifiedAt,
	})
}

func (s *SyncServer) handleEmailVerifySend(w http.ResponseWriter, r *http.Request) {
	userID, _ := r.Context().Value("userID").(string)
	var user User
	if err := s.db.First(&user, "id = ?", userID).Error; err != nil {
		accountWriteError(w, http.StatusUnauthorized, "unauthorized", "Missing or invalid token")
		return
	}

	if user.EmailVerified {
		accountWriteJSON(w, http.StatusOK, accountGenericResponse{
			Success:         true,
			AlreadyVerified: true,
		})
		return
	}

	if !s.accountCheckRateLimit("email-verify-send:ip:"+accountClientIP(r), 10, time.Minute) {
		accountWriteError(w, http.StatusTooManyRequests, "rate_limited", "Too many requests")
		return
	}
	if !s.accountCheckCooldown("email-verify-send:"+userID, accountOTPSendCooldown) {
		accountWriteError(w, http.StatusTooManyRequests, "rate_limited", "Please wait before requesting another code")
		return
	}

	code, err := s.accountCreateOTP(userID, accountOTPPurposeEmailVerify)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "otp_create_failed", "Failed to create verification code")
		return
	}
	if err := s.accountSendOTP(user.Email, accountOTPPurposeEmailVerify, code); err != nil {
		// The error is an SMTP/config failure, never the code.
		log.Printf("email verification send failed: %v", err)
		accountWriteError(w, http.StatusServiceUnavailable, "email_delivery_failed", "Email delivery is not configured")
		return
	}

	accountWriteJSON(w, http.StatusOK, accountGenericResponse{
		Success:   true,
		ExpiresIn: int(accountOTPTTL.Seconds()),
	})
}

func (s *SyncServer) handleEmailVerify(w http.ResponseWriter, r *http.Request) {
	userID, _ := r.Context().Value("userID").(string)
	var user User
	if err := s.db.First(&user, "id = ?", userID).Error; err != nil {
		accountWriteError(w, http.StatusUnauthorized, "unauthorized", "Missing or invalid token")
		return
	}
	if user.EmailVerified {
		accountWriteJSON(w, http.StatusOK, accountGenericResponse{
			Success:         true,
			Verified:        true,
			AlreadyVerified: true,
			Email:           user.Email,
		})
		return
	}

	var req accountCodeRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "Invalid request")
		return
	}
	if strings.TrimSpace(req.Code) == "" {
		accountWriteError(w, http.StatusBadRequest, "code_required", "code is required")
		return
	}

	result, err := s.accountVerifyOTP(userID, accountOTPPurposeEmailVerify, req.Code)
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

	now := time.Now()
	if err := s.db.Model(&User{}).Where("id = ?", userID).Updates(map[string]any{
		"email_verified":    true,
		"email_verified_at": now,
	}).Error; err != nil {
		accountWriteError(w, http.StatusInternalServerError, "email_verify_failed", "Failed to verify email")
		return
	}
	s.logAction(userID, accountClientIP(r), "email_verified", "Email address verified")
	accountWriteJSON(w, http.StatusOK, accountGenericResponse{
		Success:  true,
		Verified: true,
		Email:    user.Email,
	})
}

func (s *SyncServer) handlePasswordResetRequest(w http.ResponseWriter, r *http.Request) {
	if !s.accountCheckRateLimit("password-reset-request:ip:"+accountClientIP(r), 10, time.Minute) {
		accountWriteError(w, http.StatusTooManyRequests, "rate_limited", "Too many requests")
		return
	}

	var req accountEmailRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "Invalid request")
		return
	}
	email := strings.TrimSpace(req.Email)
	if email == "" {
		accountWriteError(w, http.StatusBadRequest, "email_required", "email is required")
		return
	}

	generic := accountGenericResponse{
		Success: true,
		Message: "If an account exists for that email, a reset code has been sent.",
	}

	user, err := s.accountFindUserByEmail(email)
	if err != nil || user == nil {
		// Always return the same response for unknown addresses.
		accountWriteJSON(w, http.StatusOK, generic)
		return
	}
	if !s.accountCheckCooldown("password-reset:"+strings.ToLower(email), accountOTPSendCooldown) {
		accountWriteJSON(w, http.StatusOK, generic)
		return
	}

	code, err := s.accountCreateOTP(user.ID, accountOTPPurposePasswordReset)
	if err != nil {
		log.Printf("password reset OTP create failed: %v", err)
		accountWriteJSON(w, http.StatusOK, generic)
		return
	}
	if err := s.accountSendOTP(user.Email, accountOTPPurposePasswordReset, code); err != nil {
		// Do not reveal delivery failures or the code for this public endpoint.
		log.Printf("password reset email send failed: %v", err)
	}
	accountWriteJSON(w, http.StatusOK, generic)
}

func (s *SyncServer) handlePasswordReset(w http.ResponseWriter, r *http.Request) {
	var req accountPasswordResetRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "Invalid request")
		return
	}
	email := strings.TrimSpace(req.Email)
	if email == "" || strings.TrimSpace(req.Code) == "" || req.Password == "" {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "email, code, and password are required")
		return
	}
	if err := accountValidatePassword(req.Password); err != nil {
		accountWriteError(w, http.StatusBadRequest, "weak_password", err.Error())
		return
	}

	user, err := s.accountFindUserByEmail(email)
	if err != nil || user == nil {
		// Same shape as a wrong code, so this endpoint cannot enumerate users.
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

	hashed, err := bcrypt.GenerateFromPassword([]byte(req.Password), bcrypt.DefaultCost)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "password_reset_failed", "Failed to reset password")
		return
	}
	if err := s.db.Model(&User{}).Where("id = ?", user.ID).Update("password", string(hashed)).Error; err != nil {
		accountWriteError(w, http.StatusInternalServerError, "password_reset_failed", "Failed to reset password")
		return
	}

	// A challenge issued before the reset must not survive it.
	s.accountInvalidateMFAChallengesForUser(user.ID)
	s.logAction(user.ID, accountClientIP(r), "password_reset", "Sign-in password reset via email code")

	accountWriteJSON(w, http.StatusOK, accountGenericResponse{
		Success: true,
		Message: "Password updated. Sign in with your new password.",
	})
}
