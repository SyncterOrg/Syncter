package main

import (
	"encoding/base64"
	"encoding/json"
	"errors"
	"io"
	"log"
	"net/http"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"
)

var (
	errStartOverConflict = errors.New("key bundle changed during start over")
	errStartOverNoBundle = errors.New("no key bundle to start over from")
)

const (
	// startOversPerDay keeps the previous bundles, which are never removed, from
	// filling the database.
	startOversPerDay = 5
	// maxStartOverCopies is far above one copy for each kind and passkey.
	maxStartOverCopies = 100
)

// archivedKeyCopy is one key copy kept in a KeyBundleArchive.
type archivedKeyCopy struct {
	Kind       string `json:"kind"`
	Subject    string `json:"subject"`
	WrappedKey string `json:"wrappedKey"`
	Salt       string `json:"salt"`
	KDFParams  string `json:"kdfParams"`
}

// startOverRequest starts over with fresh keys. The email code proves a fresh
// sign-in; the two-factor code is needed when TOTP is on.
type startOverRequest struct {
	Code             string                `json:"code"`
	MFAMethod        string                `json:"mfaMethod"`
	MFACode          string                `json:"mfaCode"`
	Ciphertext       []byte                `json:"ciphertext"`
	AccountPublicKey string                `json:"accountPublicKey"`
	RecoveryCopy     *keyRecoveryCopyInput `json:"recoveryCopy"`
	Copies           []keyCopyRequest      `json:"copies"`
}

func (s *SyncServer) registerAccountStartOverRoutes(mux *http.ServeMux) {
	mux.HandleFunc("POST /api/v1/accounts/keys/start-over/code", s.corsMiddleware(s.requireAuth(s.handleStartOverCode)))
	mux.HandleFunc("POST /api/v1/accounts/keys/start-over", s.corsMiddleware(s.requireAuth(s.handleStartOver)))
	mux.HandleFunc("GET /api/v1/accounts/keys/previous", s.corsMiddleware(s.requireAuth(s.handleListPreviousKeys)))
}

// handleStartOverCode emails the code that Start over needs.
func (s *SyncServer) handleStartOverCode(w http.ResponseWriter, r *http.Request) {
	if !s.accountCheckRateLimit("start-over-code:ip:"+accountRateKey(r), 10, time.Minute) {
		accountWriteError(w, http.StatusTooManyRequests, "rate_limited", "Too many requests")
		return
	}
	user, ok := s.keysAccount(w, r)
	if !ok {
		return
	}
	generation, err := s.keyBundleGeneration(s.db, user.ID)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "bundle_read_failed", "Failed to read key bundle")
		return
	}
	if generation == 0 {
		accountWriteError(w, http.StatusNotFound, "bundle_not_found", "No key bundle exists for this account")
		return
	}
	if !s.accountCheckCooldown("start-over:"+user.ID, accountOTPSendCooldown) {
		accountWriteError(w, http.StatusTooManyRequests, "rate_limited", "Please wait before requesting another code")
		return
	}
	code, err := s.accountCreateOTP(user.ID, accountOTPPurposeStartOver)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "otp_create_failed", "Failed to create verification code")
		return
	}
	if err := s.accountSendOTP(user.Email, accountOTPPurposeStartOver, code); err != nil {
		accountWriteError(w, http.StatusServiceUnavailable, "email_delivery_failed", "Email delivery is not configured")
		return
	}
	accountWriteJSON(w, http.StatusOK, map[string]any{
		"success":   true,
		"expiresIn": int(accountOTPTTL.Seconds()),
	})
}

// handleStartOver replaces the account's keys. The current bundle and its copies
// are kept as previous keys, untouched. The new bundle gets new copies: the
// recovery copy and this device's copy, plus any other copies sent. Team key copies and
// audit key copies of the account are locked to the old account key, so they are
// removed, and devices of the workspace hand out new ones. The old bundle holds the
// team keys; the audit key copies are kept beside it.
func (s *SyncServer) handleStartOver(w http.ResponseWriter, r *http.Request) {
	if !s.accountCheckRateLimit("key-write:ip:"+accountRateKey(r), s.keyWriteLimit(), time.Minute) {
		accountWriteError(w, http.StatusTooManyRequests, "rate_limited", "Too many requests")
		return
	}
	user, ok := s.keysAccount(w, r)
	if !ok {
		return
	}
	deviceID, _ := r.Context().Value("deviceID").(string)
	var req startOverRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "Invalid request")
		return
	}
	if req.Code == "" {
		accountWriteError(w, http.StatusBadRequest, "code_required", "The email code is required")
		return
	}
	if len(req.Ciphertext) == 0 || len(req.Ciphertext) > maxKeyBundleBytes {
		accountWriteError(w, http.StatusBadRequest, "bundle_invalid", "ciphertext must be 1 byte to 4 MiB")
		return
	}
	publicKeyRaw, valid := accountDecodeFixedBase64(req.AccountPublicKey, 32)
	if !valid {
		accountWriteError(w, http.StatusBadRequest, "account_key_invalid", "accountPublicKey must be base64 of 32 bytes")
		return
	}
	publicKey := base64.StdEncoding.EncodeToString(publicKeyRaw)
	if req.RecoveryCopy == nil {
		accountWriteError(w, http.StatusBadRequest, "recovery_copy_required", "A recovery copy is required to create the bundle")
		return
	}
	recoveryWrapped, valid := decodeWrappedKey(req.RecoveryCopy.WrappedKey)
	if !valid {
		accountWriteError(w, http.StatusBadRequest, "wrapped_key_invalid", "wrappedKey must be base64 of 1 to 1024 bytes")
		return
	}

	if len(req.Copies) > maxStartOverCopies {
		accountWriteError(w, http.StatusBadRequest, "copies_invalid", "Too many key copies")
		return
	}
	copies := []KeyCopy{{Kind: keyCopyRecovery, WrappedKey: recoveryWrapped}}
	ownDeviceCopy := false
	for _, copyRequest := range req.Copies {
		if copyRequest.Kind == keyCopyRecovery {
			accountWriteError(w, http.StatusBadRequest, "kind_invalid", "Send the recovery copy as recoveryCopy")
			return
		}
		row, ok := s.keyCopyFromRequest(w, user.ID, copyRequest)
		if !ok {
			return
		}
		if row.Kind == keyCopyDevice {
			if row.Subject != deviceID {
				accountWriteError(w, http.StatusBadRequest, "subject_invalid", "Only this device can receive a device copy now")
				return
			}
			ownDeviceCopy = true
		}
		copies = append(copies, row)
	}
	if !ownDeviceCopy {
		accountWriteError(w, http.StatusBadRequest, "device_copy_required", "Send a device copy for this device")
		return
	}

	// Checked before the code, so a refused request does not spend it.
	var today int64
	if err := s.db.Model(&KeyBundleArchive{}).Where("user_id = ? AND archived_at > ?", user.ID, time.Now().Add(-24*time.Hour)).
		Count(&today).Error; err != nil {
		accountWriteError(w, http.StatusInternalServerError, "bundle_read_failed", "Failed to read previous keys")
		return
	}
	if today >= startOversPerDay {
		accountWriteError(w, http.StatusTooManyRequests, "rate_limited", "You started over too many times today. Try again tomorrow.")
		return
	}

	// Email code first, then the second factor when TOTP is on.
	switch result, err := s.accountVerifyOTP(user.ID, accountOTPPurposeStartOver, req.Code); {
	case err != nil:
		accountWriteError(w, http.StatusInternalServerError, "otp_verify_failed", "Failed to verify code")
		return
	case result == accountOTPExpired:
		accountWriteError(w, http.StatusBadRequest, "code_expired", "Code has expired")
		return
	case result == accountOTPTooMany:
		accountWriteError(w, http.StatusTooManyRequests, "too_many_attempts", "Too many incorrect attempts")
		return
	case result == accountOTPInvalid:
		accountWriteError(w, http.StatusUnauthorized, "invalid_code", "Invalid email code")
		return
	}
	factor, err := s.accountLoadMFAFactor(user.ID)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "mfa_read_failed", "Failed to read MFA status")
		return
	}
	if factor.TOTPEnabled {
		if req.MFAMethod != "totp" && req.MFAMethod != "recovery_code" {
			s.accountReleaseOTP(user.ID, accountOTPPurposeStartOver, req.Code)
			accountWriteError(w, http.StatusUnauthorized, "mfa_required", "Enter a two-factor code from your authenticator app or a recovery code")
			return
		}
		if status, code, message := s.accountVerifyMFAMethod(user.ID, req.MFAMethod, req.MFACode, true); status != http.StatusOK {
			s.accountReleaseOTP(user.ID, accountOTPPurposeStartOver, req.Code)
			accountWriteError(w, status, code, message)
			return
		}
	}

	var generation int64
	err = s.db.Transaction(func(tx *gorm.DB) error {
		var otherDevices []KeyCopy
		if err := tx.Where("user_id = ? AND kind = ? AND subject <> ?", user.ID, keyCopyDevice, deviceID).
			Find(&otherDevices).Error; err != nil {
			return err
		}
		for _, copyRow := range otherDevices {
			var device Device
			err := tx.First(&device, "id = ? AND revoked = ?", copyRow.Subject, false).Error
			if err == nil {
				return errOtherDeviceSignedIn
			}
			if !errors.Is(err, gorm.ErrRecordNotFound) {
				return err
			}
		}

		var current KeyBundle
		if err := tx.First(&current, "user_id = ?", user.ID).Error; err != nil {
			if errors.Is(err, gorm.ErrRecordNotFound) {
				return errStartOverNoBundle
			}
			return err
		}
		if err := archiveKeyBundle(tx, user.ID, current); err != nil {
			return err
		}
		if err := tx.Delete(&KeyCopy{}, "user_id = ?", user.ID).Error; err != nil {
			return err
		}
		if err := tx.Delete(&WorkspaceKeyCopy{}, "user_id = ?", user.ID).Error; err != nil {
			return err
		}
		if err := tx.Delete(&WorkspaceAuditKeyCopy{}, "user_id = ?", user.ID).Error; err != nil {
			return err
		}

		result := tx.Model(&KeyBundle{}).
			Where("user_id = ? AND generation = ?", user.ID, current.Generation).
			Updates(map[string]any{
				"ciphertext":         req.Ciphertext,
				"generation":         current.Generation + 1,
				"account_public_key": publicKey,
			})
		if result.Error != nil {
			return result.Error
		}
		if result.RowsAffected != 1 {
			return errStartOverConflict
		}
		generation = current.Generation + 1
		for _, row := range copies {
			if err := s.upsertKeyCopy(tx, user.ID, row); err != nil {
				return err
			}
		}
		return nil
	})
	if errors.Is(err, errOtherDeviceSignedIn) {
		accountWriteError(w, http.StatusConflict, "other_device_signed_in", "Sign out the other devices first")
		return
	}
	if errors.Is(err, errStartOverNoBundle) {
		accountWriteError(w, http.StatusNotFound, "bundle_not_found", "No key bundle exists for this account")
		return
	}
	if errors.Is(err, errStartOverConflict) {
		accountWriteError(w, http.StatusConflict, "generation_conflict", "Key bundle changed; try again")
		return
	}
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "start_over_failed", "Failed to start over")
		return
	}
	// The other devices hear about it; the device that started over does not.
	s.accountRecordAlert(user.ID, alertKeysStartedOver, s.accountSourceForDevice(accountRequestDeviceID(r)))
	s.logAction(user.ID, "key_start_over", "Started over with new keys")
	accountWriteJSON(w, http.StatusOK, map[string]any{"success": true, "generation": generation})
}

var errOtherDeviceSignedIn = errors.New("another device still holds a device copy")

// archivedAuditCopy is the kind of an audit key copy in archivedKeyCopy. Its subject is
// the workspace.
const archivedAuditCopy = "workspace_audit"

// archiveKeyBundle keeps the bundle, the account's key copies and its audit key copies
// as previous keys.
func archiveKeyBundle(tx *gorm.DB, userID string, bundle KeyBundle) error {
	var rows []KeyCopy
	if err := tx.Where("user_id = ?", userID).Find(&rows).Error; err != nil {
		return err
	}
	archived := make([]archivedKeyCopy, 0, len(rows))
	for _, row := range rows {
		archived = append(archived, archivedKeyCopy{
			Kind: row.Kind, Subject: row.Subject, WrappedKey: row.WrappedKey, Salt: row.Salt, KDFParams: row.KDFParams,
		})
	}
	var audit []WorkspaceAuditKeyCopy
	if err := tx.Where("user_id = ?", userID).Find(&audit).Error; err != nil {
		return err
	}
	for _, row := range audit {
		archived = append(archived, archivedKeyCopy{Kind: archivedAuditCopy, Subject: row.WorkspaceID, WrappedKey: row.WrappedKey})
	}
	raw, err := json.Marshal(archived)
	if err != nil {
		return err
	}
	return tx.Create(&KeyBundleArchive{
		ID:               uuid.NewString(),
		UserID:           userID,
		Generation:       bundle.Generation,
		Ciphertext:       bundle.Ciphertext,
		AccountPublicKey: bundle.AccountPublicKey,
		Copies:           string(raw),
		ArchivedAt:       time.Now(),
	}).Error
}

// handleListPreviousKeys returns the bundles kept by Start over, newest first, with
// their copies. A previous copy such as the recovery copy opens its bundle.
func (s *SyncServer) handleListPreviousKeys(w http.ResponseWriter, r *http.Request) {
	if !s.accountCheckRateLimit("previous-keys:ip:"+accountRateKey(r), 10, time.Minute) {
		accountWriteError(w, http.StatusTooManyRequests, "rate_limited", "Too many requests")
		return
	}
	user, ok := s.keysAccount(w, r)
	if !ok {
		return
	}
	var ids []string
	if err := s.db.Model(&KeyBundleArchive{}).Where("user_id = ?", user.ID).Order("archived_at DESC").Pluck("id", &ids).Error; err != nil {
		accountWriteError(w, http.StatusInternalServerError, "bundle_read_failed", "Failed to read previous keys")
		return
	}
	if len(ids) == 0 {
		accountWriteJSON(w, http.StatusOK, map[string]any{"previous": []any{}})
		return
	}
	// One bundle at a time: each can be several MiB, and all of them are kept.
	encoder := json.NewEncoder(w)
	for i, id := range ids {
		view, err := s.previousKeysView(id)
		if err != nil && i == 0 {
			accountWriteError(w, http.StatusInternalServerError, "bundle_read_failed", "Failed to read previous keys")
			return
		}
		if err != nil {
			// The answer has begun. Cut it off, so that nobody takes it for the whole list.
			log.Printf("[keys] read previous keys failed: %v", err)
			panic(http.ErrAbortHandler)
		}
		separator := ","
		if i == 0 {
			w.Header().Set("Content-Type", "application/json")
			w.Header().Set("Cache-Control", "no-store")
			separator = `{"previous":[`
		}
		if _, err := io.WriteString(w, separator); err != nil {
			return
		}
		if err := encoder.Encode(view); err != nil {
			return
		}
	}
	if _, err := io.WriteString(w, "]}\n"); err != nil {
		log.Printf("[keys] write previous keys failed: %v", err)
	}
}

type previousKeysView struct {
	ID               string        `json:"id"`
	ArchivedAt       string        `json:"archivedAt"`
	Generation       int64         `json:"generation"`
	AccountPublicKey string        `json:"accountPublicKey"`
	Ciphertext       []byte        `json:"ciphertext"`
	Copies           []keyCopyView `json:"copies"`
}

func (s *SyncServer) previousKeysView(id string) (previousKeysView, error) {
	var row KeyBundleArchive
	if err := s.db.First(&row, "id = ?", id).Error; err != nil {
		return previousKeysView{}, err
	}
	var archived []archivedKeyCopy
	if err := json.Unmarshal([]byte(row.Copies), &archived); err != nil {
		return previousKeysView{}, err
	}
	copies := make([]keyCopyView, 0, len(archived))
	for _, copyRow := range archived {
		copies = append(copies, keyCopyViewOf(KeyCopy{
			Kind: copyRow.Kind, Subject: copyRow.Subject, WrappedKey: copyRow.WrappedKey,
			Salt: copyRow.Salt, KDFParams: copyRow.KDFParams,
		}))
	}
	return previousKeysView{
		ID:               row.ID,
		ArchivedAt:       row.ArchivedAt.UTC().Format(time.RFC3339),
		Generation:       row.Generation,
		AccountPublicKey: row.AccountPublicKey,
		Ciphertext:       row.Ciphertext,
		Copies:           copies,
	}, nil
}
