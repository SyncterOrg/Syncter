package main

import (
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"math/big"
	"net"
	"net/http"
	"net/mail"
	"strings"
	"time"
	"unicode"

	"github.com/golang-jwt/jwt/v4"
	"github.com/google/uuid"
)

const recoveryGenericRequestMessage = "If Cloud Recovery is enabled for this account, we sent a code."

// normalizeRecoveryEmail canonicalizes and validates the public request email.
// It rejects display names, CR/LF header injection, and implausible lengths.
func normalizeRecoveryEmail(raw string) string {
	normalized := strings.ToLower(strings.TrimSpace(raw))
	if normalized == "" || len(normalized) > 254 || strings.ContainsAny(normalized, "\r\n") {
		return ""
	}
	address, err := mail.ParseAddress(normalized)
	if err != nil || strings.ToLower(address.Address) != normalized {
		return ""
	}
	return normalized
}

func recoveryEmailHash(normalizedEmail string) string {
	sum := sha256.Sum256([]byte(normalizedEmail))
	return hex.EncodeToString(sum[:])
}

// newRecoveryOTP returns an 8-digit numeric OTP. Leading zeros are allowed and
// preserved; leading zeros do not reduce the effective search space because the
// verifier is an exact string comparison after hashing.
func newRecoveryOTP() (string, error) {
	value, err := rand.Int(rand.Reader, big.NewInt(100_000_000))
	if err != nil {
		return "", fmt.Errorf("generate recovery OTP: %w", err)
	}
	return fmt.Sprintf("%08d", value.Int64()), nil
}

// hashRecoveryOTP derives SHA-256(salt || otp). The salt is fresh for every
// request. The plaintext OTP is only kept long enough to put it in the email.
func hashRecoveryOTP(otp string) (salt string, hash string, err error) {
	saltBytes := make([]byte, 16)
	if _, err := io.ReadFull(rand.Reader, saltBytes); err != nil {
		return "", "", fmt.Errorf("generate OTP salt: %w", err)
	}
	material := make([]byte, 0, len(saltBytes)+len(otp))
	material = append(material, saltBytes...)
	material = append(material, otp...)
	sum := sha256.Sum256(material)
	clear(material)
	return base64.StdEncoding.EncodeToString(saltBytes), hex.EncodeToString(sum[:]), nil
}

func verifyRecoveryOTP(saltEncoded, storedHash, otp string) bool {
	saltBytes, err := base64.StdEncoding.DecodeString(strings.TrimSpace(saltEncoded))
	if err != nil || len(saltBytes) == 0 {
		return false
	}
	expected, err := hex.DecodeString(strings.TrimSpace(storedHash))
	if err != nil || len(expected) != sha256.Size {
		return false
	}
	material := make([]byte, 0, len(saltBytes)+len(otp))
	material = append(material, saltBytes...)
	material = append(material, otp...)
	sum := sha256.Sum256(material)
	clear(material)
	return subtle.ConstantTimeCompare(sum[:], expected) == 1
}

// newRecoveryRequestToken returns the single-purpose bearer token for one
// recovery request. The plaintext token is shown once in the 202 response; the
// database stores only its hash.
func newRecoveryRequestToken() (string, error) {
	raw := make([]byte, RecoveryRequestTokenBytes)
	if _, err := io.ReadFull(rand.Reader, raw); err != nil {
		return "", fmt.Errorf("generate recovery request token: %w", err)
	}
	token := base64.RawURLEncoding.EncodeToString(raw)
	clear(raw)
	return token, nil
}

func hashRecoveryRequestToken(token string) string {
	sum := sha256.Sum256([]byte(token))
	return hex.EncodeToString(sum[:])
}

func recoveryRequestTokenMatches(token, storedHash string) bool {
	token = strings.TrimSpace(token)
	if token == "" {
		return false
	}
	expected, err := hex.DecodeString(strings.TrimSpace(storedHash))
	if err != nil || len(expected) != sha256.Size {
		return false
	}
	sum := sha256.Sum256([]byte(token))
	return subtle.ConstantTimeCompare(sum[:], expected) == 1
}

func recoveryRequestTokenFromRequest(r *http.Request, bodyToken string) string {
	if token := strings.TrimSpace(bodyToken); token != "" {
		return token
	}
	if token := strings.TrimSpace(r.Header.Get("X-Recovery-Token")); token != "" {
		return token
	}
	return strings.TrimSpace(r.URL.Query().Get("token"))
}

func sanitizeRecoveryDeviceID(value string) string {
	value = strings.TrimSpace(value)
	if value == "" {
		return ""
	}
	var builder strings.Builder
	for _, r := range value {
		if unicode.IsControl(r) {
			continue
		}
		builder.WriteRune(r)
		if builder.Len() >= 255 {
			break
		}
	}
	return builder.String()
}

func recoveryClientIP(r *http.Request) string {
	host, _, err := net.SplitHostPort(strings.TrimSpace(r.RemoteAddr))
	if err == nil && host != "" {
		return host
	}
	if value := strings.TrimSpace(r.RemoteAddr); value != "" {
		return value
	}
	return "unknown"
}

// recoveryAuthenticatedUserID validates a Bearer JWT for endpoints that accept
// either an authenticated session or a per-request recovery token. requireAuth
// is still used for all auth-only recovery routes.
func (s *SyncServer) recoveryAuthenticatedUserID(r *http.Request) (string, bool) {
	header := strings.TrimSpace(r.Header.Get("Authorization"))
	if !strings.HasPrefix(header, "Bearer ") {
		return "", false
	}
	rawToken := strings.TrimSpace(strings.TrimPrefix(header, "Bearer "))
	if rawToken == "" {
		return "", false
	}

	claims := &Claims{}
	token, err := jwt.ParseWithClaims(rawToken, claims, func(token *jwt.Token) (interface{}, error) {
		if _, ok := token.Method.(*jwt.SigningMethodHMAC); !ok {
			return nil, errors.New("unexpected JWT signing method")
		}
		return []byte(s.jwtSecret), nil
	})
	if err != nil || !token.Valid || strings.TrimSpace(claims.UserID) == "" {
		return "", false
	}
	return claims.UserID, true
}

func recoveryAuthHeaderPresent(r *http.Request) bool {
	return strings.TrimSpace(r.Header.Get("Authorization")) != ""
}

func (s *SyncServer) auditRecoveryEvent(userID, requestID, event string, metadata map[string]any) {
	encoded := ""
	if len(metadata) > 0 {
		if bytes, err := json.Marshal(metadata); err == nil {
			encoded = string(bytes)
		}
	}
	record := RecoveryAudit{
		ID:        uuid.NewString(),
		UserID:    userID,
		RequestID: requestID,
		Event:     event,
		Metadata:  encoded,
		CreatedAt: time.Now().UTC(),
	}
	if err := s.db.Create(&record).Error; err != nil {
		// Do not log metadata or request bodies; event and request id are safe.
		log.Printf("[recovery] audit write failed event=%s request=%s: %v", event, requestID, err)
	}
}

func writeRecoveryJSON(w http.ResponseWriter, status int, payload any) {
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("Cache-Control", "no-store")
	w.WriteHeader(status)
	if payload == nil {
		return
	}
	_ = json.NewEncoder(w).Encode(payload)
}

func writeRecoveryError(w http.ResponseWriter, status int, message string) {
	writeRecoveryJSON(w, status, map[string]string{"error": message})
}

func writeRecoveryNoContent(w http.ResponseWriter) {
	w.Header().Set("Cache-Control", "no-store")
	w.WriteHeader(http.StatusNoContent)
}

func decodeRecoveryJSON(w http.ResponseWriter, r *http.Request, destination any) bool {
	r.Body = http.MaxBytesReader(w, r.Body, RecoveryMaxRequestBodyBytes)
	if err := json.NewDecoder(r.Body).Decode(destination); err != nil {
		writeRecoveryError(w, http.StatusBadRequest, "invalid request")
		return false
	}
	return true
}

func recoveryTimeString(value time.Time) string {
	if value.IsZero() {
		return ""
	}
	return value.UTC().Format(time.RFC3339)
}

func recoveryTimeUnix(value time.Time) int64 {
	if value.IsZero() {
		return 0
	}
	return value.Unix()
}
