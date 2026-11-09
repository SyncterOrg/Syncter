package main

import (
	"errors"
	"log"
	"net/http"
	"strings"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/recoverykms"
	"github.com/google/uuid"
	"gorm.io/gorm"
)

// ============================================================================
// REQUEST / RESPONSE TYPES
// ============================================================================

type recoveryEnrollRequest struct {
	EscrowBlob     string `json:"escrowBlob"`
	DelayHours     int    `json:"delayHours"`
	ConsentVersion string `json:"consentVersion"`
}

type recoveryCreateRequest struct {
	Email string `json:"email"`
}

type recoveryVerifyOTPRequest struct {
	RequestID    string `json:"requestId"`
	RequestToken string `json:"requestToken"`
	OTP          string `json:"otp"`
	DeviceID     string `json:"deviceId"`
}

type recoveryCancelRequest struct {
	RequestID    string `json:"requestId"`
	RequestToken string `json:"requestToken"`
}

type recoveryCompleteRequest struct {
	RequestID                string `json:"requestId"`
	RequestToken             string `json:"requestToken"`
	ClientEphemeralPublicKey string `json:"clientEphemeralPublicKey"`
}

type recoveryEnrollmentResponse struct {
	Enrolled      bool   `json:"enrolled"`
	Enabled       bool   `json:"enabled"`
	DelayHours    int    `json:"delayHours"`
	PolicyVersion string `json:"policyVersion,omitempty"`
}

type recoveryActiveRequestResponse struct {
	RequestID        string `json:"requestId"`
	Status           string `json:"status"`
	RequestedAt      string `json:"requestedAt"`
	ExecuteAfter     string `json:"executeAfter"`
	ExecuteAfterUnix int64  `json:"executeAfterUnix"`
	VerifiedAt       string `json:"verifiedAt,omitempty"`
	DeviceID         string `json:"deviceId,omitempty"`
}

type recoveryStatusResponse struct {
	Enrolled      bool                           `json:"enrolled"`
	DelayHours    int                            `json:"delayHours"`
	PolicyVersion string                         `json:"policyVersion,omitempty"`
	ActiveRequest *recoveryActiveRequestResponse `json:"activeRequest"`
}

// recoveryRequestIssuedResponse deliberately contains no account-specific
// delay or execute-after time. Those are returned only after the email OTP is
// verified, so the public request endpoint cannot be used to infer whether an
// account is enrolled or what delay it uses.
type recoveryRequestIssuedResponse struct {
	Message      string `json:"message"`
	RequestID    string `json:"requestId,omitempty"`
	RequestToken string `json:"requestToken,omitempty"`
	Status       string `json:"status,omitempty"`
}

type recoveryVerifyOTPResponse struct {
	Status           string `json:"status"`
	ExecuteAfter     string `json:"executeAfter"`
	ExecuteAfterUnix int64  `json:"executeAfterUnix"`
	VerifiedAt       string `json:"verifiedAt,omitempty"`
	DeviceID         string `json:"deviceId,omitempty"`
}

type recoveryRequestStatusResponse struct {
	RequestID        string `json:"requestId"`
	Status           string `json:"status"`
	RequestedAt      string `json:"requestedAt"`
	ExecuteAfter     string `json:"executeAfter"`
	ExecuteAfterUnix int64  `json:"executeAfterUnix"`
	VerifiedAt       string `json:"verifiedAt,omitempty"`
	CompletedAt      string `json:"completedAt,omitempty"`
	CancelledAt      string `json:"cancelledAt,omitempty"`
	CanComplete      bool   `json:"canComplete"`
}

type recoveryCompleteResponse struct {
	Status         string `json:"status"`
	EscrowEnvelope string `json:"escrowEnvelope"`
	CompletedAt    string `json:"completedAt"`
}

// ============================================================================
// ROUTES
// ============================================================================

// registerRecoveryRoutes wires the Cloud Recovery API into mux. main.go only
// needs to call this and autoMigrateRecovery; no SyncServer fields are added.
//
// Public routes authenticate with the per-request token returned by
// POST /api/v1/recovery/request. Auth-only enrollment/status routes use the
// existing requireAuth middleware.
func (s *SyncServer) registerRecoveryRoutes(mux *http.ServeMux) {
	if mux == nil {
		return
	}

	// Enrollment management (authenticated).
	mux.HandleFunc("POST /api/v1/recovery/enroll", s.corsMiddleware(s.requireAuth(s.handleRecoveryEnroll)))
	mux.HandleFunc("DELETE /api/v1/recovery/enrollment", s.corsMiddleware(s.requireAuth(s.handleRecoveryUnenroll)))
	mux.HandleFunc("GET /api/v1/recovery/status", s.corsMiddleware(s.requireAuth(s.handleRecoveryStatus)))

	// Public key metadata. This is safe to expose and needed before sign-in.
	mux.HandleFunc("GET /api/v1/recovery/kms/public-key", s.corsMiddleware(s.handleRecoveryPublicKey))

	// Public recovery flow. The request token authorizes status/cancel/verify/
	// complete; cancel additionally accepts a normal authenticated session.
	mux.HandleFunc("POST /api/v1/recovery/request", s.corsMiddleware(s.handleRecoveryRequest))
	mux.HandleFunc("POST /api/v1/recovery/verify-otp", s.corsMiddleware(s.handleRecoveryVerifyOTP))
	mux.HandleFunc("POST /api/v1/recovery/cancel", s.corsMiddleware(s.handleRecoveryCancel))
	mux.HandleFunc("GET /api/v1/recovery/request/{id}/status", s.corsMiddleware(s.handleRecoveryRequestStatus))
	mux.HandleFunc("POST /api/v1/recovery/complete", s.corsMiddleware(s.handleRecoveryComplete))
}

// ============================================================================
// ENROLLMENT
// ============================================================================

func (s *SyncServer) handleRecoveryEnroll(w http.ResponseWriter, r *http.Request) {
	userID, ok := recoveryContextUserID(r)
	if !ok {
		writeRecoveryError(w, http.StatusUnauthorized, "authentication required")
		return
	}

	var request recoveryEnrollRequest
	if !decodeRecoveryJSON(w, r, &request) {
		return
	}

	escrowBlob := strings.TrimSpace(request.EscrowBlob)
	if escrowBlob == "" {
		writeRecoveryError(w, http.StatusBadRequest, "escrowBlob is required")
		return
	}
	if len(escrowBlob) > RecoveryMaxEscrowBlobBytes {
		writeRecoveryError(w, http.StatusRequestEntityTooLarge, "escrowBlob is too large")
		return
	}

	delayHours := clampRecoveryDelayHours(request.DelayHours)
	consentVersion := strings.TrimSpace(request.ConsentVersion)
	if consentVersion == "" {
		consentVersion = "unspecified"
	}
	now := time.Now().UTC()

	var enrollment RecoveryEnrollment
	err := s.db.Where("user_id = ?", userID).First(&enrollment).Error
	switch {
	case errors.Is(err, gorm.ErrRecordNotFound):
		enrollment = RecoveryEnrollment{
			ID:             uuid.NewString(),
			UserID:         userID,
			EscrowBlob:     escrowBlob,
			DelayHours:     delayHours,
			PolicyVersion:  RecoveryPolicyVersion,
			ConsentVersion: consentVersion,
			Enabled:        true,
			CreatedAt:      now,
			UpdatedAt:      now,
		}
		if err := s.db.Create(&enrollment).Error; err != nil {
			log.Printf("[recovery] create enrollment failed user=%s: %v", userID, err)
			writeRecoveryError(w, http.StatusInternalServerError, "Cloud Recovery is temporarily unavailable")
			return
		}
		s.auditRecoveryEvent(userID, "", "enrollment_created", map[string]any{
			"delayHours":    delayHours,
			"policyVersion": RecoveryPolicyVersion,
		})
	case err != nil:
		log.Printf("[recovery] load enrollment failed user=%s: %v", userID, err)
		writeRecoveryError(w, http.StatusInternalServerError, "Cloud Recovery is temporarily unavailable")
		return
	default:
		enrollment.EscrowBlob = escrowBlob
		enrollment.DelayHours = delayHours
		enrollment.PolicyVersion = RecoveryPolicyVersion
		enrollment.ConsentVersion = consentVersion
		enrollment.Enabled = true
		enrollment.UpdatedAt = now
		if err := s.db.Save(&enrollment).Error; err != nil {
			log.Printf("[recovery] update enrollment failed user=%s: %v", userID, err)
			writeRecoveryError(w, http.StatusInternalServerError, "Cloud Recovery is temporarily unavailable")
			return
		}
		s.auditRecoveryEvent(userID, "", "enrollment_updated", map[string]any{
			"delayHours":    delayHours,
			"policyVersion": RecoveryPolicyVersion,
		})
	}

	writeRecoveryJSON(w, http.StatusOK, recoveryEnrollmentResponse{
		Enrolled:      true,
		Enabled:       true,
		DelayHours:    delayHours,
		PolicyVersion: RecoveryPolicyVersion,
	})
}

func (s *SyncServer) handleRecoveryUnenroll(w http.ResponseWriter, r *http.Request) {
	userID, ok := recoveryContextUserID(r)
	if !ok {
		writeRecoveryError(w, http.StatusUnauthorized, "authentication required")
		return
	}

	var enrollment RecoveryEnrollment
	err := s.db.Where("user_id = ?", userID).First(&enrollment).Error
	switch {
	case errors.Is(err, gorm.ErrRecordNotFound):
		writeRecoveryNoContent(w)
		return
	case err != nil:
		log.Printf("[recovery] load enrollment for delete failed user=%s: %v", userID, err)
		writeRecoveryError(w, http.StatusInternalServerError, "Cloud Recovery is temporarily unavailable")
		return
	}

	// Hard-delete the row so the escrow ciphertext is not retained after the
	// account opts out. Audit history is intentionally kept.
	if err := s.db.Where("user_id = ?", userID).Delete(&RecoveryEnrollment{}).Error; err != nil {
		log.Printf("[recovery] delete enrollment failed user=%s: %v", userID, err)
		writeRecoveryError(w, http.StatusInternalServerError, "Cloud Recovery is temporarily unavailable")
		return
	}
	s.auditRecoveryEvent(userID, "", "enrollment_deleted", map[string]any{
		"delayHours": enrollment.DelayHours,
	})
	writeRecoveryNoContent(w)
}

func (s *SyncServer) handleRecoveryStatus(w http.ResponseWriter, r *http.Request) {
	userID, ok := recoveryContextUserID(r)
	if !ok {
		writeRecoveryError(w, http.StatusUnauthorized, "authentication required")
		return
	}

	response := recoveryStatusResponse{}
	var enrollment RecoveryEnrollment
	err := s.db.Where("user_id = ?", userID).First(&enrollment).Error
	switch {
	case err == nil:
		response.DelayHours = clampRecoveryDelayHours(enrollment.DelayHours)
		response.PolicyVersion = enrollment.PolicyVersion
		response.Enrolled = enrollment.Enabled && strings.TrimSpace(enrollment.EscrowBlob) != ""
	case errors.Is(err, gorm.ErrRecordNotFound):
		// Not enrolled; still return the default policy delay for UI copy.
		response.DelayHours = RecoveryDefaultDelayHours
	default:
		log.Printf("[recovery] status load enrollment failed user=%s: %v", userID, err)
		writeRecoveryError(w, http.StatusInternalServerError, "Cloud Recovery is temporarily unavailable")
		return
	}

	var active RecoveryRequest
	err = s.db.Where("user_id = ? AND status IN ?", userID, recoveryActiveStatuses()).
		Order("requested_at DESC").
		First(&active).Error
	switch {
	case err == nil:
		response.ActiveRequest = &recoveryActiveRequestResponse{
			RequestID:        active.ID,
			Status:           active.Status,
			RequestedAt:      recoveryTimeString(active.RequestedAt),
			ExecuteAfter:     recoveryTimeString(active.ExecuteAfter),
			ExecuteAfterUnix: recoveryTimeUnix(active.ExecuteAfter),
			DeviceID:         active.DeviceID,
		}
		if active.VerifiedAt != nil {
			response.ActiveRequest.VerifiedAt = recoveryTimeString(*active.VerifiedAt)
		}
	case errors.Is(err, gorm.ErrRecordNotFound):
		// No active request.
	default:
		log.Printf("[recovery] status load request failed user=%s: %v", userID, err)
		writeRecoveryError(w, http.StatusInternalServerError, "Cloud Recovery is temporarily unavailable")
		return
	}

	writeRecoveryJSON(w, http.StatusOK, response)
}

func (s *SyncServer) handleRecoveryPublicKey(w http.ResponseWriter, r *http.Request) {
	kms, err := s.recoveryKMS()
	if err != nil || kms == nil {
		writeRecoveryError(w, http.StatusServiceUnavailable, "Cloud Recovery is temporarily unavailable")
		return
	}
	writeRecoveryJSON(w, http.StatusOK, map[string]string{"publicKey": kms.PublicKey()})
}

// ============================================================================
// RECOVERY REQUEST
// ============================================================================

func (s *SyncServer) handleRecoveryRequest(w http.ResponseWriter, r *http.Request) {
	if !s.allowRecoveryAction("recovery:request:ip:"+recoveryClientIP(r), recoveryRequestIPLimit, recoveryRateLimitWindow) {
		writeRecoveryError(w, http.StatusTooManyRequests, "too many requests")
		return
	}

	var request recoveryCreateRequest
	if !decodeRecoveryJSON(w, r, &request) {
		return
	}

	email := normalizeRecoveryEmail(request.Email)
	if email == "" {
		writeRecoveryJSON(w, http.StatusAccepted, recoveryRequestIssuedResponse{
			Message: recoveryGenericRequestMessage,
		})
		return
	}

	emailHash := recoveryEmailHash(email)
	if !s.allowRecoveryAction("recovery:request:email:"+emailHash, recoveryRequestEmailLimit, recoveryRateLimitWindow) {
		writeRecoveryError(w, http.StatusTooManyRequests, "too many requests")
		return
	}

	now := time.Now().UTC()

	var user User
	err := s.db.Where("LOWER(email) = ?", email).First(&user).Error
	if err != nil {
		if !errors.Is(err, gorm.ErrRecordNotFound) {
			// Do not reveal database failures or account existence. The
			// decoy response is indistinguishable from a real issued request.
			log.Printf("[recovery] account lookup failed: %v", err)
		}
		writeRecoveryDecoyRequest(w)
		return
	}

	var enrollment RecoveryEnrollment
	err = s.db.Where("user_id = ?", user.ID).First(&enrollment).Error
	if err != nil || !enrollment.Enabled || strings.TrimSpace(enrollment.EscrowBlob) == "" {
		if err != nil && !errors.Is(err, gorm.ErrRecordNotFound) {
			log.Printf("[recovery] enrollment lookup failed user=%s: %v", user.ID, err)
		}
		writeRecoveryDecoyRequest(w)
		return
	}

	delayHours := clampRecoveryDelayHours(enrollment.DelayHours)
	executeAfter := now.Add(time.Duration(delayHours) * time.Hour)

	otp, err := newRecoveryOTP()
	if err != nil {
		log.Printf("[recovery] OTP generation failed: %v", err)
		writeRecoveryError(w, http.StatusInternalServerError, "Cloud Recovery is temporarily unavailable")
		return
	}
	salt, otpHash, err := hashRecoveryOTP(otp)
	if err != nil {
		log.Printf("[recovery] OTP hash failed: %v", err)
		writeRecoveryError(w, http.StatusInternalServerError, "Cloud Recovery is temporarily unavailable")
		return
	}
	requestToken, err := newRecoveryRequestToken()
	if err != nil {
		log.Printf("[recovery] request token generation failed: %v", err)
		writeRecoveryError(w, http.StatusInternalServerError, "Cloud Recovery is temporarily unavailable")
		return
	}

	recoveryRequest := RecoveryRequest{
		ID:               uuid.NewString(),
		UserID:           user.ID,
		EmailHash:        emailHash,
		Email:            email,
		Status:           RecoveryStatusRequested,
		OTPHash:          otpHash,
		OTPSalt:          salt,
		OTPExpiresAt:     now.Add(RecoveryOTPTTL),
		Attempts:         0,
		RequestTokenHash: hashRecoveryRequestToken(requestToken),
		RequestedAt:      now,
		ExecuteAfter:     executeAfter,
	}
	if err := s.db.Create(&recoveryRequest).Error; err != nil {
		log.Printf("[recovery] create request failed user=%s: %v", user.ID, err)
		writeRecoveryError(w, http.StatusInternalServerError, "Cloud Recovery is temporarily unavailable")
		return
	}
	s.auditRecoveryEvent(user.ID, recoveryRequest.ID, "request_created", map[string]any{
		"delayHours": delayHours,
	})

	recipient := strings.TrimSpace(recoveryRequest.Email)
	if recipient == "" {
		recipient = strings.TrimSpace(user.Email)
	}
	if recipient == "" {
		recipient = email
	}
	if err := sendRecoveryOTPEmail(recoveryOTPMessage{
		To:           recipient,
		OTP:          otp,
		DelayHours:   delayHours,
		ExecuteAfter: executeAfter,
		RequestID:    recoveryRequest.ID,
	}); err != nil {
		// Never include the OTP in this log. The request remains unusable
		// without the code, and the generic response is unchanged.
		log.Printf("[recovery] send OTP email failed request=%s: %v", recoveryRequest.ID, err)
		s.auditRecoveryEvent(user.ID, recoveryRequest.ID, "request_email_failed", nil)
	}

	writeRecoveryJSON(w, http.StatusAccepted, recoveryRequestIssuedResponse{
		Message:      recoveryGenericRequestMessage,
		RequestID:    recoveryRequest.ID,
		RequestToken: requestToken,
		Status:       recoveryRequest.Status,
	})
}

// writeRecoveryDecoyRequest returns the same shape and status as a real request
// for unknown or non-enrolled emails. It stores nothing. The decoy token fails
// authorization later exactly like any other unknown request token, so the
// public endpoint does not reveal whether an account exists or is enrolled.
func writeRecoveryDecoyRequest(w http.ResponseWriter) {
	response := recoveryRequestIssuedResponse{
		Message:   recoveryGenericRequestMessage,
		RequestID: uuid.NewString(),
		Status:    RecoveryStatusRequested,
	}
	if token, err := newRecoveryRequestToken(); err == nil {
		response.RequestToken = token
	}
	writeRecoveryJSON(w, http.StatusAccepted, response)
}

// ============================================================================
// VERIFY OTP
// ============================================================================

func (s *SyncServer) handleRecoveryVerifyOTP(w http.ResponseWriter, r *http.Request) {
	if !s.allowRecoveryAction("recovery:verify:ip:"+recoveryClientIP(r), recoveryVerifyIPLimit, recoveryRateLimitWindow) {
		writeRecoveryError(w, http.StatusTooManyRequests, "too many requests")
		return
	}

	var request recoveryVerifyOTPRequest
	if !decodeRecoveryJSON(w, r, &request) {
		return
	}

	recoveryRequest, ok := s.authorizedRecoveryRequest(w, r, request.RequestID, request.RequestToken)
	if !ok {
		return
	}

	now := time.Now().UTC()
	switch recoveryRequest.Status {
	case RecoveryStatusCompleted:
		writeRecoveryError(w, http.StatusConflict, "recovery request is already complete")
		return
	case RecoveryStatusCancelled:
		writeRecoveryError(w, http.StatusGone, "recovery request was cancelled")
		return
	case RecoveryStatusExpired:
		writeRecoveryError(w, http.StatusGone, "recovery request has expired")
		return
	case RecoveryStatusWaiting, RecoveryStatusVerified:
		writeRecoveryError(w, http.StatusConflict, "code has already been verified")
		return
	case RecoveryStatusRequested:
		// Continue below.
	default:
		writeRecoveryError(w, http.StatusConflict, "recovery request is not active")
		return
	}

	if recoveryRequest.OTPExpiresAt.IsZero() || !now.Before(recoveryRequest.OTPExpiresAt) {
		s.expireRequest(recoveryRequest, "otp_expired")
		writeRecoveryError(w, http.StatusGone, "verification code has expired")
		return
	}
	if recoveryRequest.Attempts >= RecoveryMaxOTPAttempts {
		s.expireRequest(recoveryRequest, "otp_attempts_exhausted")
		writeRecoveryError(w, http.StatusGone, "verification code has been locked")
		return
	}

	if !verifyRecoveryOTP(recoveryRequest.OTPSalt, recoveryRequest.OTPHash, request.OTP) {
		// Increment with a SQL expression so concurrent wrong attempts cannot
		// overwrite each other's counter and extend the attempt budget.
		result := s.db.Model(&RecoveryRequest{}).
			Where("id = ? AND status = ?", recoveryRequest.ID, RecoveryStatusRequested).
			Updates(map[string]any{"attempts": gorm.Expr("attempts + 1")})
		if result.Error != nil {
			log.Printf("[recovery] OTP attempt update failed request=%s: %v", recoveryRequest.ID, result.Error)
			writeRecoveryError(w, http.StatusInternalServerError, "Cloud Recovery is temporarily unavailable")
			return
		}
		if result.RowsAffected == 0 {
			writeRecoveryError(w, http.StatusConflict, "recovery request changed; try again")
			return
		}

		var attemptState struct {
			Attempts int
		}
		if err := s.db.Model(&RecoveryRequest{}).
			Select("attempts").
			Where("id = ?", recoveryRequest.ID).
			Scan(&attemptState).Error; err != nil {
			log.Printf("[recovery] OTP attempt read failed request=%s: %v", recoveryRequest.ID, err)
			writeRecoveryError(w, http.StatusInternalServerError, "Cloud Recovery is temporarily unavailable")
			return
		}
		attempts := attemptState.Attempts
		s.auditRecoveryEvent(recoveryRequest.UserID, recoveryRequest.ID, "otp_failed", map[string]any{
			"attempts": attempts,
		})

		if attempts >= RecoveryMaxOTPAttempts {
			if err := s.db.Model(&RecoveryRequest{}).
				Where("id = ? AND status = ?", recoveryRequest.ID, RecoveryStatusRequested).
				Updates(map[string]any{
					"status":         RecoveryStatusExpired,
					"otp_hash":       "",
					"otp_salt":       "",
					"otp_expires_at": nil,
				}).Error; err != nil {
				log.Printf("[recovery] OTP lock update failed request=%s: %v", recoveryRequest.ID, err)
				writeRecoveryError(w, http.StatusInternalServerError, "Cloud Recovery is temporarily unavailable")
				return
			}
			s.auditRecoveryEvent(recoveryRequest.UserID, recoveryRequest.ID, "otp_locked", map[string]any{
				"attempts": attempts,
			})
			writeRecoveryError(w, http.StatusGone, "verification code has been locked")
			return
		}
		writeRecoveryError(w, http.StatusUnauthorized, "invalid or expired code")
		return
	}

	deviceID := sanitizeRecoveryDeviceID(request.DeviceID)
	updates := map[string]any{
		"status":         RecoveryStatusWaiting,
		"verified_at":    now,
		"otp_hash":       "",
		"otp_salt":       "",
		"otp_expires_at": nil,
	}
	if deviceID != "" {
		updates["device_id"] = deviceID
	}
	result := s.db.Model(&RecoveryRequest{}).
		Where("id = ? AND status = ?", recoveryRequest.ID, RecoveryStatusRequested).
		Updates(updates)
	if result.Error != nil {
		log.Printf("[recovery] verify update failed request=%s: %v", recoveryRequest.ID, result.Error)
		writeRecoveryError(w, http.StatusInternalServerError, "Cloud Recovery is temporarily unavailable")
		return
	}
	if result.RowsAffected == 0 {
		writeRecoveryError(w, http.StatusConflict, "recovery request is no longer active")
		return
	}

	s.auditRecoveryEvent(recoveryRequest.UserID, recoveryRequest.ID, "otp_verified", map[string]any{
		"deviceId": deviceID,
	})
	writeRecoveryJSON(w, http.StatusOK, recoveryVerifyOTPResponse{
		Status:           RecoveryStatusWaiting,
		ExecuteAfter:     recoveryTimeString(recoveryRequest.ExecuteAfter),
		ExecuteAfterUnix: recoveryTimeUnix(recoveryRequest.ExecuteAfter),
		VerifiedAt:       recoveryTimeString(now),
		DeviceID:         deviceID,
	})
}

func (s *SyncServer) expireRequest(request *RecoveryRequest, event string) {
	if request == nil {
		return
	}
	now := time.Now().UTC()
	result := s.db.Model(&RecoveryRequest{}).
		Where("id = ? AND status IN ?", request.ID, []string{RecoveryStatusRequested, RecoveryStatusVerified, RecoveryStatusWaiting}).
		Updates(map[string]any{
			"status":         RecoveryStatusExpired,
			"otp_hash":       "",
			"otp_salt":       "",
			"otp_expires_at": nil,
		})
	if result.Error != nil {
		log.Printf("[recovery] expire request failed request=%s: %v", request.ID, result.Error)
		return
	}
	s.auditRecoveryEvent(request.UserID, request.ID, event, map[string]any{
		"expiredAt": now,
	})
}

// ============================================================================
// CANCEL
// ============================================================================

func (s *SyncServer) handleRecoveryCancel(w http.ResponseWriter, r *http.Request) {
	if !s.allowRecoveryAction("recovery:cancel:ip:"+recoveryClientIP(r), recoveryCancelIPLimit, recoveryRateLimitWindow) {
		writeRecoveryError(w, http.StatusTooManyRequests, "too many requests")
		return
	}

	var request recoveryCancelRequest
	if !decodeRecoveryJSON(w, r, &request) {
		return
	}

	token := recoveryRequestTokenFromRequest(r, request.RequestToken)
	authUserID, authenticated := s.recoveryAuthenticatedUserID(r)
	if token == "" && !authenticated {
		writeRecoveryError(w, http.StatusUnauthorized, "authentication or cancellation token required")
		return
	}

	requestID := strings.TrimSpace(request.RequestID)
	if requestID == "" {
		writeRecoveryError(w, http.StatusNotFound, "recovery request not found")
		return
	}

	var recoveryRequest RecoveryRequest
	if err := s.db.Where("id = ?", requestID).First(&recoveryRequest).Error; err != nil {
		if !errors.Is(err, gorm.ErrRecordNotFound) {
			log.Printf("[recovery] cancel lookup failed request=%s: %v", requestID, err)
			writeRecoveryError(w, http.StatusInternalServerError, "Cloud Recovery is temporarily unavailable")
			return
		}
		writeRecoveryError(w, http.StatusNotFound, "recovery request not found")
		return
	}

	tokenAuthorized := recoveryRequestTokenMatches(token, recoveryRequest.RequestTokenHash)
	authAuthorized := authenticated && recoveryRequest.UserID == authUserID
	if !tokenAuthorized && !authAuthorized {
		// Do not distinguish a bad token from a request owned by someone else.
		writeRecoveryError(w, http.StatusNotFound, "recovery request not found")
		return
	}

	switch recoveryRequest.Status {
	case RecoveryStatusCompleted:
		writeRecoveryError(w, http.StatusConflict, "recovery request is already complete")
		return
	case RecoveryStatusCancelled, RecoveryStatusExpired:
		writeRecoveryNoContent(w)
		return
	case RecoveryStatusRequested, RecoveryStatusVerified, RecoveryStatusWaiting:
		// Continue.
	default:
		writeRecoveryError(w, http.StatusConflict, "recovery request is not active")
		return
	}

	now := time.Now().UTC()
	result := s.db.Model(&RecoveryRequest{}).
		Where("id = ? AND status IN ?", recoveryRequest.ID, []string{RecoveryStatusRequested, RecoveryStatusVerified, RecoveryStatusWaiting}).
		Updates(map[string]any{
			"status":         RecoveryStatusCancelled,
			"cancelled_at":   now,
			"otp_hash":       "",
			"otp_salt":       "",
			"otp_expires_at": nil,
		})
	if result.Error != nil {
		log.Printf("[recovery] cancel update failed request=%s: %v", recoveryRequest.ID, result.Error)
		writeRecoveryError(w, http.StatusInternalServerError, "Cloud Recovery is temporarily unavailable")
		return
	}
	if result.RowsAffected == 0 {
		writeRecoveryError(w, http.StatusConflict, "recovery request is no longer active")
		return
	}

	s.auditRecoveryEvent(recoveryRequest.UserID, recoveryRequest.ID, "request_cancelled", map[string]any{
		"authorizedBy": recoveryCancellationActor(tokenAuthorized, authAuthorized),
	})
	writeRecoveryNoContent(w)
}

func recoveryCancellationActor(tokenAuthorized, authAuthorized bool) string {
	switch {
	case tokenAuthorized:
		return "request_token"
	case authAuthorized:
		return "session"
	default:
		return "unknown"
	}
}

// ============================================================================
// STATUS
// ============================================================================

func (s *SyncServer) handleRecoveryRequestStatus(w http.ResponseWriter, r *http.Request) {
	if !s.allowRecoveryAction("recovery:status:ip:"+recoveryClientIP(r), recoveryStatusIPLimit, recoveryRateLimitWindow) {
		writeRecoveryError(w, http.StatusTooManyRequests, "too many requests")
		return
	}

	token := recoveryRequestTokenFromRequest(r, "")
	if token == "" {
		writeRecoveryError(w, http.StatusUnauthorized, "recovery request token required")
		return
	}

	recoveryRequest, ok := s.authorizedRecoveryRequest(w, r, r.PathValue("id"), token)
	if !ok {
		return
	}

	now := time.Now().UTC()
	canComplete := recoveryRequest.VerifiedAt != nil &&
		(recoveryRequest.Status == RecoveryStatusWaiting || recoveryRequest.Status == RecoveryStatusVerified) &&
		!now.Before(recoveryRequest.ExecuteAfter) &&
		!now.After(recoveryRequest.ExecuteAfter.Add(RecoveryCompletionWindow))

	response := recoveryRequestStatusResponse{
		RequestID:        recoveryRequest.ID,
		Status:           recoveryRequest.Status,
		RequestedAt:      recoveryTimeString(recoveryRequest.RequestedAt),
		ExecuteAfter:     recoveryTimeString(recoveryRequest.ExecuteAfter),
		ExecuteAfterUnix: recoveryTimeUnix(recoveryRequest.ExecuteAfter),
		CanComplete:      canComplete,
	}
	if recoveryRequest.VerifiedAt != nil {
		response.VerifiedAt = recoveryTimeString(*recoveryRequest.VerifiedAt)
	}
	if recoveryRequest.CompletedAt != nil {
		response.CompletedAt = recoveryTimeString(*recoveryRequest.CompletedAt)
	}
	if recoveryRequest.CancelledAt != nil {
		response.CancelledAt = recoveryTimeString(*recoveryRequest.CancelledAt)
	}
	writeRecoveryJSON(w, http.StatusOK, response)
}

// ============================================================================
// COMPLETE
// ============================================================================

func (s *SyncServer) handleRecoveryComplete(w http.ResponseWriter, r *http.Request) {
	if !s.allowRecoveryAction("recovery:complete:ip:"+recoveryClientIP(r), recoveryCompleteIPLimit, recoveryRateLimitWindow) {
		writeRecoveryError(w, http.StatusTooManyRequests, "too many requests")
		return
	}

	var request recoveryCompleteRequest
	if !decodeRecoveryJSON(w, r, &request) {
		return
	}

	recoveryRequest, ok := s.authorizedRecoveryRequest(w, r, request.RequestID, request.RequestToken)
	if !ok {
		return
	}

	now := time.Now().UTC()
	switch recoveryRequest.Status {
	case RecoveryStatusCompleted:
		writeRecoveryError(w, http.StatusConflict, "recovery request is already complete")
		return
	case RecoveryStatusCancelled:
		writeRecoveryError(w, http.StatusGone, "recovery request was cancelled")
		return
	case RecoveryStatusExpired:
		writeRecoveryError(w, http.StatusGone, "recovery request has expired")
		return
	case RecoveryStatusWaiting, RecoveryStatusVerified:
		// Continue.
	default:
		writeRecoveryError(w, http.StatusConflict, "recovery request is not ready")
		return
	}

	if recoveryRequest.VerifiedAt == nil {
		writeRecoveryError(w, http.StatusConflict, "recovery request is not verified")
		return
	}
	if now.Before(recoveryRequest.ExecuteAfter) {
		writeRecoveryError(w, http.StatusConflict, "recovery waiting period has not elapsed")
		return
	}
	if now.After(recoveryRequest.ExecuteAfter.Add(RecoveryCompletionWindow)) {
		s.expireRequest(recoveryRequest, "request_expired")
		writeRecoveryError(w, http.StatusGone, "recovery request has expired")
		return
	}

	clientPublicKey := strings.TrimSpace(request.ClientEphemeralPublicKey)
	if clientPublicKey == "" {
		writeRecoveryError(w, http.StatusBadRequest, "clientEphemeralPublicKey is required")
		return
	}

	kms, err := s.recoveryKMS()
	if err != nil || kms == nil {
		s.auditRecoveryEvent(recoveryRequest.UserID, recoveryRequest.ID, "complete_kms_unavailable", nil)
		// Fail closed. The user still has their recovery key / trusted device.
		writeRecoveryError(w, http.StatusServiceUnavailable, "Cloud Recovery is temporarily unavailable")
		return
	}

	var enrollment RecoveryEnrollment
	err = s.db.Where("user_id = ?", recoveryRequest.UserID).First(&enrollment).Error
	if err != nil || !enrollment.Enabled || strings.TrimSpace(enrollment.EscrowBlob) == "" {
		if err != nil && !errors.Is(err, gorm.ErrRecordNotFound) {
			log.Printf("[recovery] complete enrollment lookup failed user=%s: %v", recoveryRequest.UserID, err)
			writeRecoveryError(w, http.StatusInternalServerError, "Cloud Recovery is temporarily unavailable")
			return
		}
		s.auditRecoveryEvent(recoveryRequest.UserID, recoveryRequest.ID, "complete_not_enrolled", nil)
		writeRecoveryError(w, http.StatusConflict, "Cloud Recovery is not enabled for this account")
		return
	}

	vaultKey, err := kms.OpenEscrow(enrollment.EscrowBlob)
	if err != nil {
		// Never log the escrow blob, derived key, or detailed decrypt errors.
		log.Printf("[recovery] escrow decrypt failed request=%s: %v", recoveryRequest.ID, err)
		s.auditRecoveryEvent(recoveryRequest.UserID, recoveryRequest.ID, "complete_decrypt_failed", nil)
		writeRecoveryError(w, http.StatusInternalServerError, "Cloud Recovery is temporarily unavailable")
		return
	}
	defer recoverykms.ZeroizeBytes(vaultKey)

	escrowEnvelope, err := kms.SealToClient(vaultKey, clientPublicKey)
	if err != nil {
		s.auditRecoveryEvent(recoveryRequest.UserID, recoveryRequest.ID, "complete_invalid_client_key", nil)
		writeRecoveryError(w, http.StatusBadRequest, "invalid clientEphemeralPublicKey")
		return
	}

	// Claim the request atomically after sealing. If a concurrent cancel or
	// complete won the race, discard the encrypted envelope and never return
	// a key for a request that is no longer active.
	result := s.db.Model(&RecoveryRequest{}).
		Where("id = ? AND status IN ? AND cancelled_at IS NULL AND completed_at IS NULL", recoveryRequest.ID, []string{RecoveryStatusWaiting, RecoveryStatusVerified}).
		Updates(map[string]any{
			"status":       RecoveryStatusCompleted,
			"completed_at": now,
		})
	if result.Error != nil {
		log.Printf("[recovery] complete update failed request=%s: %v", recoveryRequest.ID, result.Error)
		writeRecoveryError(w, http.StatusInternalServerError, "Cloud Recovery is temporarily unavailable")
		return
	}
	if result.RowsAffected == 0 {
		s.auditRecoveryEvent(recoveryRequest.UserID, recoveryRequest.ID, "complete_race_lost", nil)
		writeRecoveryError(w, http.StatusConflict, "recovery request is no longer active")
		return
	}

	s.auditRecoveryEvent(recoveryRequest.UserID, recoveryRequest.ID, "request_completed", map[string]any{
		"deviceId": recoveryRequest.DeviceID,
	})
	writeRecoveryJSON(w, http.StatusOK, recoveryCompleteResponse{
		Status:         RecoveryStatusCompleted,
		EscrowEnvelope: escrowEnvelope,
		CompletedAt:    recoveryTimeString(now),
	})
}

// ============================================================================
// SHARED HELPERS
// ============================================================================

func recoveryContextUserID(r *http.Request) (string, bool) {
	value := r.Context().Value("userID")
	userID, ok := value.(string)
	if !ok || strings.TrimSpace(userID) == "" {
		return "", false
	}
	return userID, true
}

// authorizedRecoveryRequest loads a request and verifies the per-request token.
// It writes a generic 404 for both unknown IDs and bad tokens to avoid
// revealing which recovery requests exist.
func (s *SyncServer) authorizedRecoveryRequest(w http.ResponseWriter, r *http.Request, requestID, bodyToken string) (*RecoveryRequest, bool) {
	requestID = strings.TrimSpace(requestID)
	if requestID == "" {
		writeRecoveryError(w, http.StatusNotFound, "recovery request not found")
		return nil, false
	}

	var recoveryRequest RecoveryRequest
	err := s.db.Where("id = ?", requestID).First(&recoveryRequest).Error
	if err != nil {
		if !errors.Is(err, gorm.ErrRecordNotFound) {
			log.Printf("[recovery] load request failed request=%s: %v", requestID, err)
			writeRecoveryError(w, http.StatusInternalServerError, "Cloud Recovery is temporarily unavailable")
			return nil, false
		}
		writeRecoveryError(w, http.StatusNotFound, "recovery request not found")
		return nil, false
	}

	token := recoveryRequestTokenFromRequest(r, bodyToken)
	if !recoveryRequestTokenMatches(token, recoveryRequest.RequestTokenHash) {
		writeRecoveryError(w, http.StatusNotFound, "recovery request not found")
		return nil, false
	}
	return &recoveryRequest, true
}
