package main

import (
	"crypto/ed25519"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"errors"
	"net/http"
	"strings"
	"time"

	"github.com/golang-jwt/jwt/v4"
	"gorm.io/gorm"
)

// Device sessions: a 15-minute access token bound to a device, and a refresh
// token that only works with a fresh signature from that device's Ed25519 key.
const (
	sessionAccessTTL    = 15 * time.Minute
	sessionRefreshTTL   = 30 * 24 * time.Hour
	sessionChallengeTTL = 60 * time.Second

	// sessionRefreshRetryWindow keeps a just-replaced refresh token working for the
	// device that held it. A retry after a lost response, or a second program of the
	// device that renews at the same time, gets a fresh pair. Using the token does not
	// prolong the window. Later reuse ends the session.
	sessionRefreshRetryWindow = time.Minute
	// sessionRefreshTries bounds how often a renewal starts again after another one of
	// the same device was faster.
	sessionRefreshTries = 5
	// sessionRefreshHistoryMax bounds how many replaced refresh tokens a device
	// keeps for reuse detection. Older tokens are refused without ending the session.
	sessionRefreshHistoryMax = 64

	// sessionRefreshDomain separates refresh signatures from any other use of the
	// device key.
	sessionRefreshDomain = "syncter-session-refresh-v1"

	deviceWipeRequiredMessage = "This device was signed out. Wipe its local data and sign in again."
	sessionEndedMessage       = "This device's session has ended. Sign in again."
	sessionCheckFailedMessage = "Failed to check the session. Try again."
)

// cityResolver maps a client address to a city name. Only the city is stored;
// the address is not. The default resolver knows no cities.
type cityResolver interface {
	CityFor(ip string) string
}

type noCityResolver struct{}

func (noCityResolver) CityFor(string) string { return "" }

// deviceSummary is the device part of a session response.
type deviceSummary struct {
	ID        string `json:"id"`
	Name      string `json:"name"`
	Platform  string `json:"platform"`
	CreatedAt string `json:"createdAt"`
}

type sessionResponse struct {
	AccessToken           string        `json:"accessToken"`
	AccessTokenExpiresAt  int64         `json:"accessTokenExpiresAt"`
	RefreshToken          string        `json:"refreshToken"`
	RefreshTokenExpiresAt int64         `json:"refreshTokenExpiresAt"`
	UserID                string        `json:"userId"`
	Email                 string        `json:"email"`
	EmailVerified         bool          `json:"emailVerified"`
	Device                deviceSummary `json:"device"`
}

type sessionChallengeRequest struct {
	DeviceID string `json:"deviceId"`
}

type sessionRefreshRequest struct {
	DeviceID     string `json:"deviceId"`
	RefreshToken string `json:"refreshToken"`
	Challenge    string `json:"challenge"`
	Signature    string `json:"signature"`
}

type sessionRefreshResponse struct {
	AccessToken           string `json:"accessToken"`
	AccessTokenExpiresAt  int64  `json:"accessTokenExpiresAt"`
	RefreshToken          string `json:"refreshToken"`
	RefreshTokenExpiresAt int64  `json:"refreshTokenExpiresAt"`
}

// replacedRefreshToken is a refresh token a device used to hold, with the time
// it was replaced (Unix nanoseconds).
type replacedRefreshToken struct {
	Hash       string `json:"h"`
	ReplacedAt int64  `json:"t"`
}

func (s *SyncServer) signAccessToken(user *User, deviceID string, now time.Time) (string, error) {
	claims := Claims{
		UserID:   user.ID,
		Email:    user.Email,
		DeviceID: deviceID,
		RegisteredClaims: jwt.RegisteredClaims{
			ExpiresAt: jwt.NewNumericDate(now.Add(sessionAccessTTL)),
			IssuedAt:  jwt.NewNumericDate(now),
		},
	}
	return jwt.NewWithClaims(jwt.SigningMethodHS256, claims).SignedString([]byte(s.jwtSecret))
}

// sessionHashToken stores tokens as SHA-256 digests. The tokens are random
// 256-bit values, so a fast hash is enough.
func sessionHashToken(token string) string {
	sum := sha256.Sum256([]byte(token))
	return base64.RawURLEncoding.EncodeToString(sum[:])
}

// decodeReplacedRefreshTokens reads a device's reuse-detection history. A value
// it cannot read counts as empty.
func decodeReplacedRefreshTokens(raw string) []replacedRefreshToken {
	if raw == "" {
		return nil
	}
	var list []replacedRefreshToken
	if err := json.Unmarshal([]byte(raw), &list); err != nil {
		return nil
	}
	return list
}

// appendReplacedRefreshToken records the refresh token a rotation replaced and
// keeps only the newest sessionRefreshHistoryMax entries.
func appendReplacedRefreshToken(raw, hash string, replacedAt time.Time) string {
	list := append(decodeReplacedRefreshTokens(raw), replacedRefreshToken{Hash: hash, ReplacedAt: replacedAt.UnixNano()})
	if len(list) > sessionRefreshHistoryMax {
		list = list[len(list)-sessionRefreshHistoryMax:]
	}
	encoded, _ := json.Marshal(list)
	return string(encoded)
}

// findReplacedRefreshToken returns when the token was replaced, if this device
// held it before.
func findReplacedRefreshToken(raw, hash string) (time.Time, bool) {
	for _, entry := range decodeReplacedRefreshTokens(raw) {
		if accountSecretsEqual(entry.Hash, hash) {
			return time.Unix(0, entry.ReplacedAt), true
		}
	}
	return time.Time{}, false
}

// issueDeviceSessionTx gives the device a new access token and a new refresh token,
// and records the refresh token hash, last-seen time and city. It runs in the
// caller's transaction, so sign-up can roll back the account when no session can be
// issued.
func (s *SyncServer) issueDeviceSessionTx(tx *gorm.DB, r *http.Request, user *User, device *Device) (sessionResponse, error) {
	now := time.Now()
	accessToken, err := s.signAccessToken(user, device.ID, now)
	if err != nil {
		return sessionResponse{}, err
	}
	refreshToken, err := randomURLSafeToken(32)
	if err != nil {
		return sessionResponse{}, err
	}
	signInLimit, err := s.accountSignInLimit(tx, user.ID)
	if err != nil {
		return sessionResponse{}, err
	}
	refreshExpiresAt := sessionRefreshExpiry(now, now, signInLimit)
	city := s.cityFor(r)
	if err := tx.Model(&Device{}).Where("id = ?", device.ID).Updates(map[string]any{
		"refresh_token_hash": sessionHashToken(refreshToken),
		"refresh_expires_at": refreshExpiresAt,
		"last_seen_at":       now,
		"signed_in_at":       now,
		"city":               city,
	}).Error; err != nil {
		return sessionResponse{}, err
	}
	device.City = city
	device.LastSeenAt = now

	return sessionResponse{
		AccessToken:           accessToken,
		AccessTokenExpiresAt:  now.Add(sessionAccessTTL).Unix(),
		RefreshToken:          refreshToken,
		RefreshTokenExpiresAt: refreshExpiresAt.Unix(),
		UserID:                user.ID,
		Email:                 user.Email,
		EmailVerified:         user.EmailVerified,
		Device: deviceSummary{
			ID:        device.ID,
			Name:      device.DisplayName,
			Platform:  device.Platform,
			CreatedAt: device.CreatedAt.UTC().Format(time.RFC3339),
		},
	}, nil
}

func (s *SyncServer) cityFor(r *http.Request) string {
	if s.cities == nil {
		return ""
	}
	return s.cities.CityFor(accountClientIP(r))
}

// endDeviceSession clears the device's refresh tokens. Its access token fails on
// the next request, and the device must sign in again.
func endDeviceSession(tx *gorm.DB, deviceID string) error {
	return tx.Model(&Device{}).Where("id = ?", deviceID).Updates(map[string]any{
		"refresh_token_hash":    "",
		"refresh_token_history": "",
		"refresh_expires_at":    time.Now(),
	}).Error
}

// deviceRefusal is the answer for a device that may not go on. A wipe cannot be undone, so
// it needs a stored record: the device was signed out by another one (wipePending), or its
// account was deleted. A device that is not known here may come from a database that was
// lost or restored from an older backup: its session has ended and its keys stay. A
// database that did not answer is a server error and never a wipe.
func (s *SyncServer) deviceRefusal(deviceID string, wipePending bool) (int, string, string) {
	if !wipePending {
		var deleted int64
		if err := s.db.Model(&DeletedDevice{}).Where("id = ?", sessionHashToken(deviceID)).Count(&deleted).Error; err != nil {
			return http.StatusInternalServerError, "session_check_failed", sessionCheckFailedMessage
		}
		if deleted == 0 {
			return http.StatusUnauthorized, "session_ended", sessionEndedMessage
		}
	}
	return http.StatusUnauthorized, "device_wipe_required", deviceWipeRequiredMessage
}

// refuseDevice writes the answer of deviceRefusal.
func (s *SyncServer) refuseDevice(w http.ResponseWriter, deviceID string, wipePending bool) {
	status, code, message := s.deviceRefusal(deviceID, wipePending)
	accountWriteError(w, status, code, message)
}

// checkDeviceClaims returns a non-zero status when a device-bound token must not
// be used. A device that is unknown, belongs to another account or has wipe
// pending gets the answer of deviceRefusal. A device revoked without wipe (signed
// out by its own hand) or with no refresh token has an ended session.
func (s *SyncServer) checkDeviceClaims(claims *Claims) (int, string, string) {
	var device Device
	err := s.db.First(&device, "id = ?", claims.DeviceID).Error
	if err != nil && !errors.Is(err, gorm.ErrRecordNotFound) {
		return http.StatusInternalServerError, "session_check_failed", sessionCheckFailedMessage
	}
	if err != nil || device.UserID != claims.UserID || device.WipePending {
		return s.deviceRefusal(claims.DeviceID, device.WipePending)
	}
	if device.Revoked || device.RefreshTokenHash == "" {
		return http.StatusUnauthorized, "session_ended", sessionEndedMessage
	}
	return 0, "", ""
}

// deviceClaimsAllowed reports whether a token may be used. A token without a
// device id is refused: every session has a device. The error is a database that
// did not answer.
func (s *SyncServer) deviceClaimsAllowed(claims *Claims) (bool, error) {
	if claims.DeviceID == "" {
		return false, nil
	}
	status, _, message := s.checkDeviceClaims(claims)
	if status == http.StatusInternalServerError {
		return false, errors.New(message)
	}
	return status == 0, nil
}

// createSessionChallenge stores a single-use challenge in the database, so any
// server instance on the same database can check it. Expired rows are removed here.
func (s *SyncServer) createSessionChallenge(deviceID string) (string, error) {
	token, err := randomURLSafeToken(32)
	if err != nil {
		return "", err
	}
	now := time.Now()
	if err := s.db.Where("expires_at < ?", now).Delete(&SessionChallenge{}).Error; err != nil {
		return "", err
	}
	row := SessionChallenge{
		ID:        sessionHashToken(token),
		DeviceID:  deviceID,
		ExpiresAt: now.Add(sessionChallengeTTL),
		CreatedAt: now,
	}
	if err := s.db.Create(&row).Error; err != nil {
		return "", err
	}
	return token, nil
}

// consumeSessionChallenge deletes the challenge before checking it, so each
// challenge works once even when the rest of the refresh fails. The delete
// decides the race: only one caller sees RowsAffected 1. The error is a database
// that did not answer.
func (s *SyncServer) consumeSessionChallenge(token, deviceID string) (bool, error) {
	id := sessionHashToken(token)
	var row SessionChallenge
	if err := s.db.First(&row, "id = ?", id).Error; err != nil {
		if errors.Is(err, gorm.ErrRecordNotFound) {
			return false, nil
		}
		return false, err
	}
	result := s.db.Delete(&SessionChallenge{}, "id = ?", id)
	if result.Error != nil || result.RowsAffected != 1 {
		return false, result.Error
	}
	return row.DeviceID == deviceID && !time.Now().After(row.ExpiresAt), nil
}

func (s *SyncServer) handleSessionChallenge(w http.ResponseWriter, r *http.Request) {
	if !s.accountCheckRateLimit("session-challenge:ip:"+accountRateKey(r), 30, time.Minute) {
		accountWriteError(w, http.StatusTooManyRequests, "rate_limited", "Too many requests")
		return
	}
	var req sessionChallengeRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil || strings.TrimSpace(req.DeviceID) == "" {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "deviceId is required")
		return
	}
	// The answer is the same for unknown devices, so this does not reveal devices.
	token, err := s.createSessionChallenge(strings.TrimSpace(req.DeviceID))
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "challenge_failed", "Failed to create challenge")
		return
	}
	accountWriteJSON(w, http.StatusOK, map[string]any{
		"challenge": token,
		"expiresIn": int(sessionChallengeTTL.Seconds()),
	})
}

func (s *SyncServer) handleSessionRefresh(w http.ResponseWriter, r *http.Request) {
	if !s.accountCheckRateLimit("session-refresh:ip:"+accountRateKey(r), 30, time.Minute) {
		accountWriteError(w, http.StatusTooManyRequests, "rate_limited", "Too many requests")
		return
	}
	var req sessionRefreshRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil ||
		req.DeviceID == "" || req.RefreshToken == "" || req.Challenge == "" || req.Signature == "" {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "deviceId, refreshToken, challenge and signature are required")
		return
	}

	fresh, err := s.consumeSessionChallenge(req.Challenge, req.DeviceID)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "session_check_failed", sessionCheckFailedMessage)
		return
	}
	if !fresh {
		accountWriteError(w, http.StatusUnauthorized, "challenge_invalid", "Session challenge is invalid or expired")
		return
	}

	for range sessionRefreshTries {
		if s.refreshDeviceSession(w, r, req) {
			return
		}
	}
	accountWriteError(w, http.StatusInternalServerError, "session_refresh_failed", "Failed to refresh session")
}

// refreshDeviceSession checks the renewal against the device as it is now, gives the
// device a new token pair and writes the answer. It returns false, with nothing written,
// when another renewal of the device came in between. The next try then finds the token
// among the replaced ones.
func (s *SyncServer) refreshDeviceSession(w http.ResponseWriter, r *http.Request, req sessionRefreshRequest) (answered bool) {
	answered = true
	var device Device
	err := s.db.First(&device, "id = ?", req.DeviceID).Error
	if err != nil && !errors.Is(err, gorm.ErrRecordNotFound) {
		accountWriteError(w, http.StatusInternalServerError, "session_check_failed", sessionCheckFailedMessage)
		return
	}
	if err != nil || device.WipePending {
		s.refuseDevice(w, req.DeviceID, device.WipePending)
		return
	}
	if device.Revoked {
		accountWriteError(w, http.StatusUnauthorized, "session_ended", sessionEndedMessage)
		return
	}
	var user User
	err = s.db.First(&user, "id = ?", device.UserID).Error
	if err != nil && !errors.Is(err, gorm.ErrRecordNotFound) {
		accountWriteError(w, http.StatusInternalServerError, "session_check_failed", sessionCheckFailedMessage)
		return
	}
	if err != nil {
		s.refuseDevice(w, device.ID, false)
		return
	}

	publicKey, okKey := accountDecodeFixedBase64(device.SigningPublicKey, ed25519.PublicKeySize)
	signature, okSig := accountDecodeFixedBase64(req.Signature, ed25519.SignatureSize)
	message := []byte(sessionRefreshDomain + "\n" + req.DeviceID + "\n" + req.Challenge)
	if !okKey || !okSig || !ed25519.Verify(publicKey, message, signature) {
		accountWriteError(w, http.StatusUnauthorized, "signature_invalid", "Device signature is invalid")
		return
	}

	if device.RefreshTokenHash == "" {
		accountWriteError(w, http.StatusUnauthorized, "session_ended", sessionEndedMessage)
		return
	}
	now := time.Now()
	presented := sessionHashToken(req.RefreshToken)
	if !accountSecretsEqual(presented, device.RefreshTokenHash) {
		replacedAt, wasReplaced := findReplacedRefreshToken(device.RefreshTokenHistory, presented)
		switch {
		case !wasReplaced:
			accountWriteError(w, http.StatusUnauthorized, "refresh_token_invalid", "Refresh token is invalid")
			return
		case now.Sub(replacedAt) > sessionRefreshRetryWindow:
			// A replaced token used after the retry window is reuse: end the session.
			if err := endDeviceSession(s.db, device.ID); err != nil {
				accountWriteError(w, http.StatusInternalServerError, "session_refresh_failed", "Failed to refresh session")
				return
			}
			accountWriteError(w, http.StatusUnauthorized, "session_ended", sessionEndedMessage)
			return
		}
	}
	if now.After(device.RefreshExpiresAt) {
		accountWriteError(w, http.StatusUnauthorized, "refresh_token_expired", "Refresh token has expired")
		return
	}
	signInLimit, err := s.accountSignInLimit(s.db, user.ID)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "session_refresh_failed", "Failed to refresh session")
		return
	}
	signedInAt := device.SignedInAt
	if signedInAt.IsZero() {
		signedInAt = device.CreatedAt
	}
	if signInLimit > 0 && !now.Before(signedInAt.Add(signInLimit)) {
		// A workspace's sign-in length has passed: the person signs in again.
		accountWriteError(w, http.StatusUnauthorized, "session_ended", sessionEndedMessage)
		return
	}

	accessToken, err := s.signAccessToken(&user, device.ID, now)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "token_failed", "Failed to generate token")
		return
	}
	nextRefresh, err := randomURLSafeToken(32)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "token_failed", "Failed to generate token")
		return
	}
	refreshExpiresAt := sessionRefreshExpiry(now, signedInAt, signInLimit)

	// The update is conditional on the current hash, so of two refreshes that race one
	// starts again with what the other one wrote.
	result := s.db.Model(&Device{}).
		Where("id = ? AND refresh_token_hash = ?", device.ID, device.RefreshTokenHash).
		Updates(map[string]any{
			"refresh_token_hash":    sessionHashToken(nextRefresh),
			"refresh_token_history": appendReplacedRefreshToken(device.RefreshTokenHistory, device.RefreshTokenHash, now),
			"refresh_expires_at":    refreshExpiresAt,
			"last_seen_at":          now,
			"city":                  s.cityFor(r),
		})
	if result.Error != nil {
		accountWriteError(w, http.StatusInternalServerError, "session_refresh_failed", "Failed to refresh session")
		return
	}
	if result.RowsAffected != 1 {
		return false
	}

	accountWriteJSON(w, http.StatusOK, sessionRefreshResponse{
		AccessToken:           accessToken,
		AccessTokenExpiresAt:  now.Add(sessionAccessTTL).Unix(),
		RefreshToken:          nextRefresh,
		RefreshTokenExpiresAt: refreshExpiresAt.Unix(),
	})
	return
}

// handleSessionSignOut ends the session of the device in hand and deletes its
// device copy of the key bundle. The device clears its own keys; it is not marked
// for wipe, and its keys and storage logins are not replaced.
func (s *SyncServer) handleSessionSignOut(w http.ResponseWriter, r *http.Request) {
	userID, _ := r.Context().Value("userID").(string)
	deviceID, _ := r.Context().Value("deviceID").(string)

	err := s.db.Transaction(func(tx *gorm.DB) error {
		return signOutDeviceTx(tx, userID, deviceID)
	})
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "session_sign_out_failed", "Failed to sign out this device")
		return
	}

	s.logAction(userID, "session_signed_out", "Signed out this device")
	accountWriteJSON(w, http.StatusOK, map[string]any{"success": true, "deviceId": deviceID})
}
