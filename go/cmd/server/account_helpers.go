package main

import (
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/base32"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"math/big"
	"net"
	"net/http"
	"os"
	"strings"
	"time"

	"github.com/golang-jwt/jwt/v4"
	"github.com/google/uuid"
	"gorm.io/gorm"
)

const (
	accountOTPLength       = 8
	accountOTPTTL          = 10 * time.Minute
	accountOTPMaxAttempts  = 5
	accountOTPSendCooldown = 60 * time.Second

	accountOTPPurposeEmailVerify   = "email_verify"
	accountOTPPurposePasswordReset = "password_reset"
	accountOTPPurposeMFAEmail      = "mfa_email"
	accountOTPPurposeMFARecovery   = "mfa_recovery"

	accountRecoveryCodeCount = 10
	accountMinPasswordLength = 8
)

var (
	// errSocialAccountExists is returned when a verified social email matches an
	// existing account. The caller must sign in and link explicitly; we never
	// merge accounts by email.
	errSocialAccountExists = errors.New("an account with this email already exists")
	// errSocialEmailUnverified is returned when a provider does not supply a
	// verified email address.
	errSocialEmailUnverified = errors.New("provider did not return a verified email")
)

// accountWriteJSON writes a JSON response without leaking Content-Type state
// from earlier middleware.
func accountWriteJSON(w http.ResponseWriter, status int, payload any) {
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("Cache-Control", "no-store")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(payload)
}

// accountWriteError writes the API's existing {"error": "..."} shape plus an
// optional stable machine-readable code.
func accountWriteError(w http.ResponseWriter, status int, code, message string) {
	payload := map[string]any{"error": message}
	if code != "" {
		payload["code"] = code
	}
	accountWriteJSON(w, status, payload)
}

// accountIsDevOrTest reports whether OTPs may be written to stderr instead of
// requiring SMTP. Unset APP_ENV is treated as production.
func accountIsDevOrTest() bool {
	switch strings.ToLower(strings.TrimSpace(os.Getenv("APP_ENV"))) {
	case "dev", "development", "test":
		return true
	default:
		return false
	}
}

func accountGenerateNumericOTP() (string, error) {
	value, err := rand.Int(rand.Reader, big.NewInt(100_000_000))
	if err != nil {
		return "", fmt.Errorf("generate otp: %w", err)
	}
	return fmt.Sprintf("%08d", value.Int64()), nil
}

func accountRandomSalt() (string, error) {
	raw := make([]byte, 16)
	if _, err := rand.Read(raw); err != nil {
		return "", fmt.Errorf("generate salt: %w", err)
	}
	return base64.RawURLEncoding.EncodeToString(raw), nil
}

func accountGenerateRecoveryCode() (string, error) {
	raw := make([]byte, 8)
	if _, err := rand.Read(raw); err != nil {
		return "", fmt.Errorf("generate recovery code: %w", err)
	}
	encoded := base32.StdEncoding.WithPadding(base32.NoPadding).EncodeToString(raw)
	compact := encoded[:10]
	return compact[:5] + "-" + compact[5:], nil
}

func accountNormalizeRecoveryCode(code string) string {
	replacer := strings.NewReplacer("-", "", " ", "", "_", "")
	return strings.ToUpper(replacer.Replace(strings.TrimSpace(code)))
}

// accountHashSecret binds a secret to its purpose and salt with an HMAC keyed
// by the server data encryption key. This is deliberately fast: OTPs are
// short-lived, attempt-limited, and 8-digit high-entropy-enough values, while
// recovery codes are 50-bit random values.
func (s *SyncServer) accountHashSecret(purpose, salt, value string) string {
	mac := hmac.New(sha256.New, s.dataEncryptionKey)
	mac.Write([]byte("syncter-account-secret-v1"))
	mac.Write([]byte{0})
	mac.Write([]byte(purpose))
	mac.Write([]byte{0})
	mac.Write([]byte(salt))
	mac.Write([]byte{0})
	mac.Write([]byte(value))
	return base64.RawURLEncoding.EncodeToString(mac.Sum(nil))
}

func accountSecretsEqual(left, right string) bool {
	return subtle.ConstantTimeCompare([]byte(left), []byte(right)) == 1
}

func accountMaxAttempts(row AccountOTP) int {
	if row.MaxAttempts <= 0 {
		return accountOTPMaxAttempts
	}
	return row.MaxAttempts
}

// accountCreateOTP invalidates any outstanding OTP for the same purpose, then
// stores a fresh 8-digit code as an HMAC. It returns the plaintext code only to
// the caller so it can be delivered by email.
func (s *SyncServer) accountCreateOTP(userID, purpose string) (string, error) {
	code, err := accountGenerateNumericOTP()
	if err != nil {
		return "", err
	}
	salt, err := accountRandomSalt()
	if err != nil {
		return "", err
	}

	now := time.Now()
	// Only one code per purpose may be live at a time.
	if err := s.db.Model(&AccountOTP{}).
		Where("user_id = ? AND purpose = ? AND consumed_at IS NULL", userID, purpose).
		Update("consumed_at", now).Error; err != nil {
		return "", err
	}

	row := AccountOTP{
		ID:          uuid.NewString(),
		UserID:      userID,
		Purpose:     purpose,
		CodeHash:    s.accountHashSecret(purpose, salt, code),
		Salt:        salt,
		ExpiresAt:   now.Add(accountOTPTTL),
		MaxAttempts: accountOTPMaxAttempts,
	}
	if err := s.db.Create(&row).Error; err != nil {
		return "", err
	}
	return code, nil
}

type accountOTPResult int

const (
	accountOTPValid accountOTPResult = iota
	accountOTPInvalid
	accountOTPExpired
	accountOTPTooMany
)

// accountVerifyOTP verifies a purpose-bound OTP and consumes it on success.
// Failed attempts are persisted so an attacker cannot reset the counter by
// reconnecting.
func (s *SyncServer) accountVerifyOTP(userID, purpose, code string) (accountOTPResult, error) {
	trimmed := strings.TrimSpace(code)
	if trimmed == "" {
		return accountOTPInvalid, nil
	}

	var row AccountOTP
	err := s.db.Where("user_id = ? AND purpose = ? AND consumed_at IS NULL", userID, purpose).
		Order("created_at DESC").
		First(&row).Error
	if errors.Is(err, gorm.ErrRecordNotFound) {
		return accountOTPInvalid, nil
	}
	if err != nil {
		return accountOTPInvalid, err
	}

	if time.Now().After(row.ExpiresAt) {
		return accountOTPExpired, nil
	}
	if row.Attempts >= accountMaxAttempts(row) {
		return accountOTPTooMany, nil
	}

	candidate := s.accountHashSecret(purpose, row.Salt, trimmed)
	if !accountSecretsEqual(candidate, row.CodeHash) {
		result := s.db.Model(&AccountOTP{}).
			Where("id = ? AND attempts < ?", row.ID, accountMaxAttempts(row)).
			UpdateColumn("attempts", gorm.Expr("attempts + 1"))
		if result.Error != nil {
			return accountOTPInvalid, result.Error
		}
		if result.RowsAffected == 0 || row.Attempts+1 >= accountMaxAttempts(row) {
			return accountOTPTooMany, nil
		}
		return accountOTPInvalid, nil
	}

	now := time.Now()
	result := s.db.Model(&AccountOTP{}).
		Where("id = ? AND consumed_at IS NULL", row.ID).
		Updates(map[string]any{
			"consumed_at": now,
			"attempts":    row.Attempts + 1,
		})
	if result.Error != nil {
		return accountOTPInvalid, result.Error
	}
	if result.RowsAffected != 1 {
		return accountOTPInvalid, nil
	}
	return accountOTPValid, nil
}

func (s *SyncServer) accountCountRecoveryCodes(userID string) int64 {
	var count int64
	s.db.Model(&MFARecoveryCode{}).
		Where("user_id = ? AND used_at IS NULL", userID).
		Count(&count)
	return count
}

// accountCreateRecoveryCodes replaces every recovery code with ten fresh
// single-use codes. The plaintext values are returned exactly once.
func (s *SyncServer) accountCreateRecoveryCodes(userID string) ([]string, error) {
	codes := make([]string, 0, accountRecoveryCodeCount)
	rows := make([]MFARecoveryCode, 0, accountRecoveryCodeCount)
	for i := 0; i < accountRecoveryCodeCount; i++ {
		code, err := accountGenerateRecoveryCode()
		if err != nil {
			return nil, err
		}
		salt, err := accountRandomSalt()
		if err != nil {
			return nil, err
		}
		codes = append(codes, code)
		rows = append(rows, MFARecoveryCode{
			ID:       uuid.NewString(),
			UserID:   userID,
			CodeHash: s.accountHashSecret(accountOTPPurposeMFARecovery, salt, accountNormalizeRecoveryCode(code)),
			Salt:     salt,
		})
	}

	err := s.db.Transaction(func(tx *gorm.DB) error {
		if err := tx.Where("user_id = ?", userID).Delete(&MFARecoveryCode{}).Error; err != nil {
			return err
		}
		return tx.Create(&rows).Error
	})
	if err != nil {
		return nil, err
	}
	return codes, nil
}

// accountConsumeRecoveryCode atomically consumes a matching unused recovery
// code. The comparison iterates the (at most ten) stored hashes because each
// code has its own salt.
func (s *SyncServer) accountConsumeRecoveryCode(userID, code string) (bool, error) {
	normalized := accountNormalizeRecoveryCode(code)
	if len(normalized) != 10 {
		return false, nil
	}

	var rows []MFARecoveryCode
	if err := s.db.Where("user_id = ? AND used_at IS NULL", userID).Find(&rows).Error; err != nil {
		return false, err
	}

	for _, row := range rows {
		candidate := s.accountHashSecret(accountOTPPurposeMFARecovery, row.Salt, normalized)
		if !accountSecretsEqual(candidate, row.CodeHash) {
			continue
		}
		now := time.Now()
		result := s.db.Model(&MFARecoveryCode{}).
			Where("id = ? AND used_at IS NULL", row.ID).
			Update("used_at", now)
		if result.Error != nil {
			return false, result.Error
		}
		return result.RowsAffected == 1, nil
	}
	return false, nil
}

// accountCheckRateLimit is a generic sliding-window limiter for account
// endpoints. It shares the server's existing rate-limit map.
func (s *SyncServer) accountCheckRateLimit(key string, max int, window time.Duration) bool {
	if max <= 0 {
		max = 10
	}
	s.mu.Lock()
	defer s.mu.Unlock()

	if s.rateLimiter == nil {
		s.rateLimiter = make(map[string]*RateLimiter)
	}
	limiter, ok := s.rateLimiter[key]
	if !ok {
		limiter = &RateLimiter{}
		s.rateLimiter[key] = limiter
	}

	now := time.Now()
	valid := limiter.requests[:0]
	for _, at := range limiter.requests {
		if now.Sub(at) < window {
			valid = append(valid, at)
		}
	}
	if len(valid) >= max {
		limiter.requests = valid
		return false
	}
	limiter.requests = append(valid, now)
	return true
}

// accountCheckCooldown enforces a minimum interval between OTP sends for the
// same logical recipient/purpose. Returns false while cooling down.
func (s *SyncServer) accountCheckCooldown(key string, cooldown time.Duration) bool {
	s.mu.Lock()
	defer s.mu.Unlock()

	if s.otpCooldowns == nil {
		s.otpCooldowns = make(map[string]time.Time)
	}
	now := time.Now()
	if last, ok := s.otpCooldowns[key]; ok && now.Sub(last) < cooldown {
		return false
	}
	s.otpCooldowns[key] = now
	return true
}

// accountUserFromRequest validates an existing bearer token and loads the user.
// It is used by handlers that must also accept an MFA challenge token instead
// of a bearer token (email 2FA send during login).
func (s *SyncServer) accountUserFromRequest(r *http.Request) *User {
	header := r.Header.Get("Authorization")
	if len(header) < 7 || !strings.EqualFold(header[:7], "Bearer ") {
		return nil
	}

	claims := &Claims{}
	_, err := jwt.ParseWithClaims(
		strings.TrimSpace(header[7:]),
		claims,
		func(token *jwt.Token) (interface{}, error) {
			return []byte(s.jwtSecret), nil
		},
		jwt.WithValidMethods([]string{jwt.SigningMethodHS256.Alg()}),
	)
	if err != nil || claims.UserID == "" {
		return nil
	}

	var user User
	if err := s.db.First(&user, "id = ?", claims.UserID).Error; err != nil {
		return nil
	}
	return &user
}

func (s *SyncServer) accountFindUserByEmail(email string) (*User, error) {
	trimmed := strings.TrimSpace(email)
	if trimmed == "" {
		return nil, gorm.ErrRecordNotFound
	}
	var user User
	err := s.db.Where("lower(email) = ?", strings.ToLower(trimmed)).First(&user).Error
	if err != nil {
		return nil, err
	}
	return &user, nil
}

func accountClientIP(r *http.Request) string {
	remote := strings.TrimSpace(r.RemoteAddr)
	host, _, err := net.SplitHostPort(remote)
	if err == nil && host != "" {
		return host
	}
	return remote
}

func accountValidatePassword(password string) error {
	if len(password) < accountMinPasswordLength {
		return fmt.Errorf("password must be at least %d characters", accountMinPasswordLength)
	}
	if len(password) > 1024 {
		return errors.New("password is too long")
	}
	return nil
}

// accountOTPMailer is the seam tests use to capture OTPs without SMTP.
type accountOTPMailer interface {
	SendOTP(to, purpose, code string) error
}

// accountSendOTP delivers an OTP. In dev/test the code is logged to stderr so
// local flows work without SMTP. Production never logs the code.
func (s *SyncServer) accountSendOTP(to, purpose, code string) error {
	if s.mailer != nil {
		return s.mailer.SendOTP(to, purpose, code)
	}
	if accountIsDevOrTest() {
		fmt.Fprintf(os.Stderr, "[account-otp] to=%s purpose=%s code=%s\n", to, purpose, code)
		return nil
	}
	return accountSendSMTPOTP(to, purpose, code)
}
