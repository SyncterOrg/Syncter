package main

import (
	"crypto/hmac"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"errors"
	"log"
	"net/http"
	"strings"
	"sync"
	"time"

	"github.com/google/uuid"
	"golang.org/x/crypto/bcrypt"
	"gorm.io/gorm"
)

// accountSignInKeyCost is the bcrypt cost for the stored sign-in key hash. Tests
// lower it; production keeps the default.
var accountSignInKeyCost = bcrypt.DefaultCost

const (
	kdfAlgorithmArgon2id  = "argon2id"
	kdfDefaultMemoryKiB   = 65536
	kdfDefaultIterations  = 3
	kdfDefaultParallelism = 4

	accountSignInKeyBytes    = 32
	accountSignUpCodeDigits  = 6
	accountSignUpCodesPerDay = 10
)

// kdfObject tells the device how to derive the sign-in key from the password.
// The password never leaves the device.
type kdfObject struct {
	Algorithm   string `json:"algorithm"`
	Salt        string `json:"salt"`
	MemoryKiB   int    `json:"memoryKiB"`
	Iterations  int    `json:"iterations"`
	Parallelism int    `json:"parallelism"`
}

type accountSignUpRequest struct {
	Email     string             `json:"email"`
	SignInKey string             `json:"signInKey"`
	KDF       kdfObject          `json:"kdf"`
	Device    deviceRegistration `json:"device"`
}

type accountLoginRequest struct {
	Email     string             `json:"email"`
	SignInKey string             `json:"signInKey"`
	Device    deviceRegistration `json:"device"`
	// DeviceID is the entry a returning browser kept. See returningBrowser.
	DeviceID string `json:"deviceId"`
}

type accountMFALoginRequest struct {
	ChallengeToken string             `json:"challengeToken"`
	Code           string             `json:"code"`
	Method         string             `json:"method"`
	Device         deviceRegistration `json:"device"`
	// DeviceID is the entry a returning browser kept. See returningBrowser.
	DeviceID string `json:"deviceId"`
}

func (s *SyncServer) registerAccountSignInRoutes(mux *http.ServeMux) {
	mux.HandleFunc("POST /api/v1/accounts/kdf", s.corsMiddleware(s.handleAccountKDF))
	mux.HandleFunc("POST /api/v1/accounts/signup", s.corsMiddleware(s.handleAccountSignUp))
	mux.HandleFunc("POST /api/v1/accounts/login", s.corsMiddleware(s.handleAccountLogin))
	mux.HandleFunc("POST /api/v1/accounts/login/mfa", s.corsMiddleware(s.handleAccountLoginMFA))
	mux.HandleFunc("POST /api/v1/accounts/email/confirm", s.corsMiddleware(s.requireAuth(s.handleAccountEmailConfirm)))
	mux.HandleFunc("POST /api/v1/accounts/email/code", s.corsMiddleware(s.requireAuth(s.handleAccountEmailCode)))
}

func (s *SyncServer) registerAccountSessionRoutes(mux *http.ServeMux) {
	mux.HandleFunc("POST /api/v1/accounts/session/challenge", s.corsMiddleware(s.handleSessionChallenge))
	mux.HandleFunc("POST /api/v1/accounts/session/refresh", s.corsMiddleware(s.handleSessionRefresh))
	mux.HandleFunc("POST /api/v1/accounts/session/sign-out", s.corsMiddleware(s.requireAuth(s.handleSessionSignOut)))
}

func normalizeAccountEmail(email string) string {
	return strings.ToLower(strings.TrimSpace(email))
}

// kdfFakeSalt gives unknown emails a stable salt. The same email always gets the
// same answer, so the endpoint does not reveal which accounts exist.
func (s *SyncServer) kdfFakeSalt(email string) string {
	mac := hmac.New(sha256.New, s.dataEncryptionKey)
	mac.Write([]byte("syncter-kdf-fake-v1"))
	mac.Write([]byte{0})
	mac.Write([]byte(normalizeAccountEmail(email)))
	return base64.StdEncoding.EncodeToString(mac.Sum(nil)[:16])
}

func defaultKDFObject(salt string) kdfObject {
	return kdfObject{
		Algorithm:   kdfAlgorithmArgon2id,
		Salt:        salt,
		MemoryKiB:   kdfDefaultMemoryKiB,
		Iterations:  kdfDefaultIterations,
		Parallelism: kdfDefaultParallelism,
	}
}

// validateKDFObject checks the bounds the server accepts from a client.
func validateKDFObject(k kdfObject) bool {
	if k.Algorithm != kdfAlgorithmArgon2id ||
		k.MemoryKiB < 19456 || k.MemoryKiB > 262144 ||
		k.Iterations < 2 || k.Iterations > 10 ||
		k.Parallelism < 1 || k.Parallelism > 8 {
		return false
	}
	salt, err := base64.StdEncoding.DecodeString(k.Salt)
	return err == nil && len(salt) >= 16 && len(salt) <= 64
}

// kdfRecord splits a KDF object into the stored salt and the stored parameters.
func kdfRecord(k kdfObject) (string, string, error) {
	salt := k.Salt
	k.Salt = ""
	params, err := json.Marshal(k)
	if err != nil {
		return "", "", err
	}
	return salt, string(params), nil
}

func kdfForUser(user *User) (kdfObject, error) {
	var k kdfObject
	if err := json.Unmarshal([]byte(user.KDFParams), &k); err != nil {
		return kdfObject{}, err
	}
	k.Salt = user.KDFSalt
	return k, nil
}

// accountDummySignInHash is compared against for unknown emails, so an unknown
// email takes as long to reject as a wrong key.
var (
	accountDummySignInHashOnce  sync.Once
	accountDummySignInHashBytes []byte
)

func accountDummySignInHash() []byte {
	accountDummySignInHashOnce.Do(func() {
		hash, err := bcrypt.GenerateFromPassword([]byte("syncter-unknown-account"), accountSignInKeyCost)
		if err == nil {
			accountDummySignInHashBytes = hash
		}
	})
	return accountDummySignInHashBytes
}

// canonicalSignInKey returns the standard base64 form of a sign-in key, or false
// when the key is not 32 bytes.
func canonicalSignInKey(value string) (string, bool) {
	raw, ok := accountDecodeFixedBase64(value, accountSignInKeyBytes)
	if !ok {
		return "", false
	}
	return base64.StdEncoding.EncodeToString(raw), true
}

func (s *SyncServer) handleAccountKDF(w http.ResponseWriter, r *http.Request) {
	if !s.accountCheckRateLimit("account-kdf:ip:"+accountRateKey(r), 20, time.Minute) {
		accountWriteError(w, http.StatusTooManyRequests, "rate_limited", "Too many requests")
		return
	}
	var req struct {
		Email string `json:"email"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "Invalid request")
		return
	}
	email := normalizeAccountEmail(req.Email)
	if email == "" {
		accountWriteError(w, http.StatusBadRequest, "email_required", "email is required")
		return
	}

	user, err := s.accountFindUserByEmail(email)
	if err != nil && !errors.Is(err, gorm.ErrRecordNotFound) {
		accountWriteError(w, http.StatusInternalServerError, "kdf_read_failed", "Failed to read sign-in settings")
		return
	}
	if err != nil || user.KDFSalt == "" {
		accountWriteJSON(w, http.StatusOK, map[string]any{"kdf": defaultKDFObject(s.kdfFakeSalt(email))})
		return
	}
	stored, err := kdfForUser(user)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "kdf_read_failed", "Failed to read sign-in settings")
		return
	}
	accountWriteJSON(w, http.StatusOK, map[string]any{"kdf": stored})
}

// accountWriteDeviceError answers with device_invalid and the bad field's message.
func accountWriteDeviceError(w http.ResponseWriter, message string) {
	accountWriteError(w, http.StatusBadRequest, "device_invalid", message)
}

func (s *SyncServer) handleAccountSignUp(w http.ResponseWriter, r *http.Request) {
	if !s.accountCheckRateLimit("account-signup:ip:"+accountRateKey(r), 10, time.Minute) {
		accountWriteError(w, http.StatusTooManyRequests, "rate_limited", "Too many requests")
		return
	}
	var req accountSignUpRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "Invalid request")
		return
	}

	email := normalizeAccountEmail(req.Email)
	if email == "" || !strings.Contains(email, "@") || len(email) > 254 {
		accountWriteError(w, http.StatusBadRequest, "email_invalid", "A valid email address is required")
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
	deviceName, message := validateDeviceRegistration(req.Device)
	if message != "" {
		accountWriteDeviceError(w, message)
		return
	}

	if s.refuseIfSSORequiredForEmail(w, email) {
		return
	}
	if _, err := s.accountFindUserByEmail(email); err == nil {
		accountWriteError(w, http.StatusConflict, "email_taken", "An account already exists for this email")
		return
	}
	hash, err := bcrypt.GenerateFromPassword([]byte(signInKey), accountSignInKeyCost)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "signup_failed", "Failed to create account")
		return
	}
	salt, params, err := kdfRecord(req.KDF)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "signup_failed", "Failed to create account")
		return
	}

	user := User{
		ID:            uuid.NewString(),
		Email:         email,
		KDFSalt:       salt,
		KDFParams:     params,
		SignInKeyHash: string(hash),
	}
	var session sessionResponse
	var sessionErr error
	err = s.db.Transaction(func(tx *gorm.DB) error {
		if err := tx.Create(&user).Error; err != nil {
			return err
		}
		// The device and its session commit with the account: no session, no account.
		device, err := createDevice(tx, user.ID, deviceName, req.Device)
		if err != nil {
			return err
		}
		session, sessionErr = s.issueDeviceSessionTx(tx, r, &user, device)
		return sessionErr
	})
	if sessionErr != nil {
		accountWriteError(w, http.StatusInternalServerError, "token_failed", "Failed to generate token")
		return
	}
	if err != nil {
		if _, lookupErr := s.accountFindUserByEmail(email); lookupErr == nil {
			accountWriteError(w, http.StatusConflict, "email_taken", "An account already exists for this email")
			return
		}
		accountWriteError(w, http.StatusInternalServerError, "signup_failed", "Failed to create account")
		return
	}

	emailCodeSent := s.accountSendSignUpCode(&user)
	s.logAction(user.ID, "signup", "Account created on a device")
	accountWriteJSON(w, http.StatusCreated, map[string]any{
		"session":       session,
		"emailCodeSent": emailCodeSent,
	})
}

// accountSendSignUpCode sends the sign-up code at once. A failed send does not
// undo the account; the client can request the code again.
func (s *SyncServer) accountSendSignUpCode(user *User) bool {
	s.accountCheckCooldown("signup-code:"+user.ID, accountOTPSendCooldown)
	// Counted by address: deleting the account and signing up again gives a new ID.
	if !s.accountCheckRateLimit("signup-code-day:"+normalizeAccountEmail(user.Email), accountSignUpCodesPerDay, 24*time.Hour) {
		return false
	}
	code, err := s.accountCreateOTPDigits(user.ID, accountOTPPurposeSignupVerify, accountSignUpCodeDigits)
	if err != nil {
		log.Printf("sign-up code create failed: %v", err)
		return false
	}
	if err := s.accountSendOTP(user.Email, accountOTPPurposeSignupVerify, code); err != nil {
		log.Printf("sign-up code send failed: %v", err)
		return false
	}
	return true
}

func (s *SyncServer) handleAccountLogin(w http.ResponseWriter, r *http.Request) {
	if !s.accountCheckRateLimit("account-login:ip:"+accountRateKey(r), 10, time.Minute) {
		accountWriteError(w, http.StatusTooManyRequests, "rate_limited", "Too many requests")
		return
	}
	var req accountLoginRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "Invalid request")
		return
	}
	signInKey, ok := canonicalSignInKey(req.SignInKey)
	if !ok {
		accountWriteError(w, http.StatusBadRequest, "sign_in_key_invalid", "signInKey must be a base64 32-byte key")
		return
	}
	deviceName, message := validateDeviceRegistration(req.Device)
	if message != "" {
		accountWriteDeviceError(w, message)
		return
	}

	user, err := s.accountFindUserByEmail(normalizeAccountEmail(req.Email))
	if err != nil && !errors.Is(err, gorm.ErrRecordNotFound) {
		accountWriteError(w, http.StatusInternalServerError, "sign_in_failed", "Failed to sign in. Try again.")
		return
	}
	if err != nil || user.SignInKeyHash == "" {
		_ = bcrypt.CompareHashAndPassword(accountDummySignInHash(), []byte(signInKey))
		if err == nil {
			s.accountNoteFailedSignIn(user.ID, s.cityFor(r))
		}
		accountWriteError(w, http.StatusUnauthorized, "invalid_credentials", "Invalid email or sign-in key")
		return
	}
	if err := bcrypt.CompareHashAndPassword([]byte(user.SignInKeyHash), []byte(signInKey)); err != nil {
		s.accountNoteFailedSignIn(user.ID, s.cityFor(r))
		accountWriteError(w, http.StatusUnauthorized, "invalid_credentials", "Invalid email or sign-in key")
		return
	}
	s.accountClearFailedSignIns(user.ID)
	if s.refuseIfSSORequired(w, user) {
		return
	}
	returning := s.returningBrowser(user.ID, req.Device, req.DeviceID)
	if s.accountNeedsEmailConfirmation(user, returning) {
		accountWriteError(w, http.StatusForbidden, "email_unconfirmed", "Confirm your email address before signing in on another device")
		return
	}

	factor, err := s.accountLoadMFAFactor(user.ID)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "mfa_read_failed", "Failed to read MFA status")
		return
	}
	on, err := s.accountTwoStepOn(user.ID, factor)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "mfa_read_failed", "Failed to read MFA status")
		return
	}
	if on {
		methods, err := s.accountSignInMFAMethods(user.ID, factor)
		if err != nil {
			accountWriteError(w, http.StatusInternalServerError, "mfa_read_failed", "Failed to read MFA status")
			return
		}
		challengeToken, err := s.accountCreateMFAChallenge(user, methods)
		if err != nil {
			accountWriteError(w, http.StatusInternalServerError, "mfa_challenge_failed", "Failed to create MFA challenge")
			return
		}
		s.logAction(user.ID, "mfa_challenge", "Sign-in key verified; MFA challenge issued")
		accountWriteJSON(w, http.StatusOK, mfaChallengeResponse{
			MFARequired:    true,
			ChallengeToken: challengeToken,
			Methods:        methods,
			ExpiresIn:      int(mfaChallengeTTL.Seconds()),
		})
		return
	}

	if status, code, message := s.accountDeviceRefusal(user, req.Device, returning); status != 0 {
		accountWriteError(w, status, code, message)
		return
	}
	session, err := s.registerDeviceSession(r, user, req.Device, deviceName, returning)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "token_failed", "Failed to generate token")
		return
	}
	s.logAction(user.ID, "login", "Signed in on a device")
	accountWriteJSON(w, http.StatusOK, map[string]any{"session": session})
}

// registerDeviceSession creates the device for a sign-in and issues its session. A
// sign-in after a password reset also receives the account's keys (see handover).
// The new device takes the place of returning, when there is one.
func (s *SyncServer) registerDeviceSession(r *http.Request, user *User, reg deviceRegistration, name string, returning *Device) (sessionResponse, error) {
	var device *Device
	var session sessionResponse
	err := s.db.Transaction(func(tx *gorm.DB) error {
		var err error
		if device, err = createDevice(tx, user.ID, name, reg); err != nil {
			return err
		}
		if returning != nil {
			if err := replaceBrowserDevice(tx, returning, device); err != nil {
				return err
			}
		}
		session, err = s.issueDeviceSessionTx(tx, r, user, device)
		return err
	})
	if err != nil {
		return sessionResponse{}, err
	}
	s.accountAfterDeviceSignIn(user.ID, device, returning == nil)
	return session, nil
}

func (s *SyncServer) handleAccountLoginMFA(w http.ResponseWriter, r *http.Request) {
	if !s.accountCheckRateLimit("account-login-mfa:ip:"+accountRateKey(r), 20, time.Minute) {
		accountWriteError(w, http.StatusTooManyRequests, "rate_limited", "Too many requests")
		return
	}
	var req accountMFALoginRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "Invalid request")
		return
	}
	token := strings.TrimSpace(req.ChallengeToken)
	// The device step needs no code: the tap is the proof (see signInTap).
	method := accountDefaultMFAMethod(nil, req.Method)
	if token == "" || (strings.TrimSpace(req.Code) == "" && method != "device") {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "challengeToken and code are required")
		return
	}
	// Check the device before the challenge counts an attempt.
	deviceName, message := validateDeviceRegistration(req.Device)
	if message != "" {
		accountWriteDeviceError(w, message)
		return
	}

	challenge, ok := s.accountBeginMFAChallenge(token)
	if !ok {
		accountWriteError(w, http.StatusUnauthorized, "invalid_challenge", "Invalid or expired challenge")
		return
	}
	method = accountDefaultMFAMethod(challenge.Methods, req.Method)
	// Every sign-in with the password gives a new challenge with new tries, so the
	// codes also count for each account. The emailed code and the tap stay open: they
	// have their own limits and are the owner's way back in.
	if (method == "totp" || method == "recovery_code") &&
		!s.accountCheckRateLimit("login-second-step:"+challenge.UserID, mfaSettingsCodeLimit, mfaSettingsCodeWindow) {
		accountWriteError(w, http.StatusTooManyRequests, "too_many_attempts", "Too many codes. Try again later.")
		return
	}
	var status int
	var code string
	if method == "device" {
		if !accountContainsString(challenge.Methods, "device") {
			s.accountFailMFAChallenge(token, challenge)
			accountWriteError(w, http.StatusBadRequest, "invalid_method", "Unsupported MFA method")
			return
		}
		status, code, message = s.accountVerifySignInTap(sessionHashToken(token), req.Device)
	} else {
		status, code, message = s.accountVerifyMFAMethod(challenge.UserID, method, req.Code, false)
	}
	if status != http.StatusOK {
		s.accountFailMFAChallenge(token, challenge)
		accountWriteError(w, status, code, message)
		return
	}

	s.completeMFASignIn(w, r, token, challenge, req.Device, req.DeviceID, deviceName, "login_mfa", "Completed MFA sign-in on a device")
}

// completeMFASignIn issues the session once a second step has passed. The
// challenge is spent here; the same device rules as a password sign-in apply.
func (s *SyncServer) completeMFASignIn(w http.ResponseWriter, r *http.Request, token string, challenge *mfaLoginChallenge, reg deviceRegistration, deviceID, deviceName, action, detail string) {
	user, err := s.accountLoadUserByID(challenge.UserID)
	if err != nil {
		s.accountFailMFAChallenge(token, challenge)
		accountWriteError(w, http.StatusUnauthorized, "invalid_challenge", "Invalid or expired challenge")
		return
	}
	returning := s.returningBrowser(user.ID, reg, deviceID)
	if s.accountNeedsEmailConfirmation(user, returning) {
		accountWriteError(w, http.StatusForbidden, "email_unconfirmed", "Confirm your email address before signing in on another device")
		return
	}

	if status, code, message := s.accountDeviceRefusal(user, reg, returning); status != 0 {
		accountWriteError(w, status, code, message)
		return
	}
	s.accountCompleteMFAChallenge(token)
	session, err := s.registerDeviceSession(r, user, reg, deviceName, returning)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "token_failed", "Failed to generate token")
		return
	}
	s.logAction(user.ID, action, detail)
	accountWriteJSON(w, http.StatusOK, map[string]any{"session": session})
}

func (s *SyncServer) handleAccountEmailConfirm(w http.ResponseWriter, r *http.Request) {
	user, ok := s.callingAccount(w, r)
	if !ok {
		return
	}
	userID := user.ID
	if user.EmailVerified {
		accountWriteJSON(w, http.StatusOK, map[string]any{
			"success": true, "verified": true, "emailVerified": true, "alreadyVerified": true,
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

	result, err := s.accountVerifyOTP(userID, accountOTPPurposeSignupVerify, req.Code)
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
	s.logAction(userID, "email_verified", "Email address verified at sign-up")
	accountWriteJSON(w, http.StatusOK, map[string]any{
		"success": true, "verified": true, "emailVerified": true,
	})
}

func (s *SyncServer) handleAccountEmailCode(w http.ResponseWriter, r *http.Request) {
	user, ok := s.callingAccount(w, r)
	if !ok {
		return
	}
	userID := user.ID
	if user.EmailVerified {
		accountWriteJSON(w, http.StatusOK, map[string]any{"success": true, "alreadyVerified": true})
		return
	}
	if !s.accountCheckRateLimit("account-signup-code:ip:"+accountRateKey(r), 10, time.Minute) {
		accountWriteError(w, http.StatusTooManyRequests, "rate_limited", "Too many requests")
		return
	}
	if !s.accountCheckCooldown("signup-code:"+userID, accountOTPSendCooldown) {
		accountWriteError(w, http.StatusTooManyRequests, "rate_limited", "Please wait before requesting another code")
		return
	}
	// Somebody who signed up with another person's address must not get enough codes
	// to guess one.
	if !s.accountCheckRateLimit("signup-code-day:"+normalizeAccountEmail(user.Email), accountSignUpCodesPerDay, 24*time.Hour) {
		accountWriteError(w, http.StatusTooManyRequests, "rate_limited", "Too many codes. Try again tomorrow.")
		return
	}

	code, err := s.accountCreateOTPDigits(userID, accountOTPPurposeSignupVerify, accountSignUpCodeDigits)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "otp_create_failed", "Failed to create verification code")
		return
	}
	if err := s.accountSendOTP(user.Email, accountOTPPurposeSignupVerify, code); err != nil {
		log.Printf("sign-up code resend failed: %v", err)
		accountWriteError(w, http.StatusServiceUnavailable, "email_delivery_failed", "Email delivery is not configured")
		return
	}
	accountWriteJSON(w, http.StatusOK, map[string]any{
		"success":   true,
		"expiresIn": int(accountOTPTTL.Seconds()),
	})
}

// accountDefaultMFAMethod normalises the requested MFA method. When none is
// given, it picks the first method the challenge offers.
func accountDefaultMFAMethod(methods []string, requested string) string {
	method := strings.ToLower(strings.TrimSpace(requested))
	if method == "recovery" {
		method = "recovery_code"
	}
	if method != "" {
		return method
	}
	// A passkey cannot take a code, so it is never the default step.
	for _, method := range methods {
		if method != "passkey" {
			return method
		}
	}
	return "recovery_code"
}
