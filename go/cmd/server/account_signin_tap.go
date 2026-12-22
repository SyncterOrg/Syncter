package main

import (
	"encoding/json"
	"net/http"
	"strings"
	"time"

	"github.com/google/uuid"
)

// "Tap on another device" is a second step for a sign-in.
// The new device asks for a tap: it shows a 2-digit number, and the account's other
// devices list the request with three numbers. The right number approves it once.
// Nothing is handed over: a tap never carries keys.
const (
	signInTapTTL               = 5 * time.Minute
	signInTapMaxPerChallenge   = 3
	signInTapMaxPerAccountHour = 10
	// Per address and minute. A waiting device polls its status every few seconds.
	signInTapRequestLimit = 20
	signInTapStatusLimit  = 240

	signInTapStatusWaiting  = "waiting"
	signInTapStatusApproved = "approved"
	signInTapStatusDenied   = "denied"
	signInTapStatusExpired  = "expired"

	signInTapStored    = "pending"
	signInTapUsed      = "used"
	signInTapKind      = "sign_in"
	deviceApprovalKind = "device"
)

type signInTapRequest struct {
	ChallengeToken string             `json:"challengeToken"`
	Device         deviceRegistration `json:"device"`
}

type signInTapStatusRequest struct {
	ChallengeToken string `json:"challengeToken"`
}

func (s *SyncServer) registerSignInTapRoutes(mux *http.ServeMux) {
	mux.HandleFunc("POST /api/v1/accounts/login/tap", s.corsMiddleware(s.handleRequestSignInTap))
	mux.HandleFunc("POST /api/v1/accounts/login/tap/{id}/status", s.corsMiddleware(s.handleSignInTapStatus))
}

// handleRequestSignInTap starts a tap for a sign-in challenge. The answer holds the
// number the new device shows; the request id stays with the device.
func (s *SyncServer) handleRequestSignInTap(w http.ResponseWriter, r *http.Request) {
	if !s.accountCheckRateLimit("sign-in-tap:ip:"+accountRateKey(r), signInTapRequestLimit, time.Minute) {
		accountWriteError(w, http.StatusTooManyRequests, "rate_limited", "Too many requests")
		return
	}
	var req signInTapRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "Invalid request")
		return
	}
	token := strings.TrimSpace(req.ChallengeToken)
	deviceName, message := validateDeviceRegistration(req.Device)
	if message != "" {
		accountWriteDeviceError(w, message)
		return
	}
	challenge, ok := s.mfaChallengeRow(token)
	if !ok {
		accountWriteError(w, http.StatusUnauthorized, "invalid_challenge", "Invalid or expired challenge")
		return
	}
	// The sign-in shows the offered methods already; the answer reveals nothing more.
	if !accountContainsString(challenge.Methods, "device") {
		accountWriteError(w, http.StatusBadRequest, "device_method_unavailable", "Tap on another device is not offered for this sign-in")
		return
	}

	challengeID := sessionHashToken(token)
	now := time.Now()
	var perChallenge, perAccount int64
	if err := s.db.Model(&SignInTap{}).Where("challenge_id = ?", challengeID).Count(&perChallenge).Error; err != nil {
		accountWriteError(w, http.StatusInternalServerError, "tap_failed", "Failed to start the sign-in tap")
		return
	}
	if err := s.db.Model(&SignInTap{}).Where("user_id = ? AND created_at > ?", challenge.UserID, now.Add(-time.Hour)).
		Count(&perAccount).Error; err != nil {
		accountWriteError(w, http.StatusInternalServerError, "tap_failed", "Failed to start the sign-in tap")
		return
	}
	if perChallenge >= signInTapMaxPerChallenge || perAccount >= signInTapMaxPerAccountHour {
		accountWriteError(w, http.StatusTooManyRequests, "too_many_taps", "Too many sign-in taps. Try again later.")
		return
	}

	number, choices, err := deviceApprovalNumbers()
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "tap_failed", "Failed to start the sign-in tap")
		return
	}
	encodedChoices, err := json.Marshal(choices)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "tap_failed", "Failed to start the sign-in tap")
		return
	}
	row := SignInTap{
		ID:            uuid.NewString(),
		UserID:        challenge.UserID,
		ChallengeID:   challengeID,
		DeviceKeyHash: sessionHashToken(req.Device.SigningPublicKey),
		DeviceName:    deviceName,
		Platform:      req.Device.Platform,
		City:          s.cityFor(r),
		Number:        number,
		Choices:       string(encodedChoices),
		Status:        signInTapStored,
		ExpiresAt:     now.Add(signInTapTTL),
		CreatedAt:     now,
	}
	// Taps older than the account's hour window are no longer counted.
	s.db.Where("created_at < ?", now.Add(-time.Hour)).Delete(&SignInTap{})
	if err := s.db.Create(&row).Error; err != nil {
		accountWriteError(w, http.StatusInternalServerError, "tap_failed", "Failed to start the sign-in tap")
		return
	}
	s.logAction(challenge.UserID, "sign_in_tap", "Sign-in tap requested")
	accountWriteJSON(w, http.StatusCreated, map[string]any{
		"requestId": row.ID,
		"number":    number,
		"expiresIn": int(signInTapTTL.Seconds()),
	})
}

// handleSignInTapStatus is the new device's poll. It returns only the status of its
// own tap, found with its challenge.
func (s *SyncServer) handleSignInTapStatus(w http.ResponseWriter, r *http.Request) {
	if !s.accountCheckRateLimit("sign-in-tap-status:ip:"+accountRateKey(r), signInTapStatusLimit, time.Minute) {
		accountWriteError(w, http.StatusTooManyRequests, "rate_limited", "Too many requests")
		return
	}
	var req signInTapStatusRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "Invalid request")
		return
	}
	token := strings.TrimSpace(req.ChallengeToken)
	if token == "" {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "challengeToken is required")
		return
	}
	var row SignInTap
	if err := s.db.First(&row, "id = ? AND challenge_id = ?", r.PathValue("id"), sessionHashToken(token)).Error; err != nil {
		accountWriteError(w, http.StatusNotFound, "tap_not_found", "Sign-in tap not found")
		return
	}
	accountWriteJSON(w, http.StatusOK, map[string]any{"status": signInTapStatusOf(&row, time.Now())})
}

// signInTapStatusOf maps the stored state to what the new device sees. A used tap
// has already completed the sign-in, so it reads as approved.
func signInTapStatusOf(row *SignInTap, now time.Time) string {
	switch row.Status {
	case deviceApprovalApproved, signInTapUsed:
		return signInTapStatusApproved
	case deviceApprovalDenied:
		return signInTapStatusDenied
	}
	if now.After(row.ExpiresAt) {
		return signInTapStatusExpired
	}
	return signInTapStatusWaiting
}

// respondSignInTap answers a tap from another device. It reports false when id is
// not a tap of this account, so the caller can answer for a device approval.
func (s *SyncServer) respondSignInTap(w http.ResponseWriter, r *http.Request, user *User, id string, req deviceApprovalRespondRequest) bool {
	var tap SignInTap
	if err := s.db.First(&tap, "id = ? AND user_id = ?", id, user.ID).Error; err != nil {
		return false
	}
	if tap.Status != signInTapStored {
		accountWriteError(w, http.StatusConflict, "approval_resolved", "This request has already been answered")
		return true
	}
	if time.Now().After(tap.ExpiresAt) {
		accountWriteError(w, http.StatusGone, "approval_expired", "This request has expired. Ask for a new one on the new device.")
		return true
	}

	status := deviceApprovalDenied
	if !req.NotMe && req.Number != nil && accountSecretsEqual(*req.Number, tap.Number) {
		status = deviceApprovalApproved
	}
	result := s.db.Model(&SignInTap{}).
		Where("id = ? AND status = ?", tap.ID, signInTapStored).
		Update("status", status)
	if result.Error != nil {
		accountWriteError(w, http.StatusInternalServerError, "approval_write_failed", "Failed to answer approval request")
		return true
	}
	if result.RowsAffected != 1 {
		accountWriteError(w, http.StatusConflict, "approval_resolved", "This request has already been answered")
		return true
	}
	// A wrong number or "not me" is recorded like a refused device approval. The
	// number itself is never logged.
	if status == deviceApprovalDenied {
		s.logAction(user.ID, "device_approval", "Answered a new device's approval request")
	}
	accountWriteJSON(w, http.StatusOK, map[string]any{"status": status})
	return true
}

// accountVerifySignInTap spends an approved tap for this challenge. Only the device
// whose signing key was sent with the tap can spend it, and only once.
func (s *SyncServer) accountVerifySignInTap(challengeID string, reg deviceRegistration) (int, string, string) {
	result := s.db.Model(&SignInTap{}).
		Where("challenge_id = ? AND device_key_hash = ? AND status = ? AND expires_at > ?",
			challengeID, sessionHashToken(reg.SigningPublicKey), deviceApprovalApproved, time.Now()).
		Update("status", signInTapUsed)
	if result.Error != nil {
		return http.StatusInternalServerError, "tap_failed", "Failed to check the approval"
	}
	if result.RowsAffected != 1 {
		return http.StatusUnauthorized, "tap_not_approved", "This sign-in was not approved on another device."
	}
	return http.StatusOK, "", ""
}

// accountPendingSignInTaps lists the taps of the account that the other devices
// can answer. Each one carries the new device's name, platform and city.
func (s *SyncServer) accountPendingSignInTaps(userID string, now time.Time) []SignInTap {
	var rows []SignInTap
	s.db.Where("user_id = ? AND status = ? AND expires_at > ?", userID, signInTapStored, now).
		Order("created_at ASC").Find(&rows)
	return rows
}
