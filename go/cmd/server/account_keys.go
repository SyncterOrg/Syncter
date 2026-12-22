package main

import (
	"encoding/base64"
	"encoding/json"
	"errors"
	"net/http"
	"os"
	"strconv"
	"strings"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"
)

// Kinds of locked copy. Each is one way to open the key bundle.
const (
	keyCopyPassword    = "password"
	keyCopyDevice      = "device"
	keyCopyRecovery    = "recovery"
	keyCopyPasskey     = "passkey"
	keyCopySecurityKey = "security_key"

	maxKeyBundleBytes  = 4 << 20
	maxWrappedKeyBytes = 1024
	maxKeySubjectLen   = 1536 // credential ids are base64url; WebAuthn allows 1023 raw bytes
)

var keyCopyKinds = map[string]bool{
	keyCopyPassword:    true,
	keyCopyDevice:      true,
	keyCopyRecovery:    true,
	keyCopyPasskey:     true,
	keyCopySecurityKey: true,
}

// accountKeyWriteLimitDefault caps key bundle, copy and team key writes per IP per
// minute. SYNC_SERVER_KEY_WRITE_LIMIT replaces it (see accountKeyWriteLimitFromEnv).
const accountKeyWriteLimitDefault = 30

// keyWriteLimit returns the per-IP, per-minute limit for key writes.
func (s *SyncServer) keyWriteLimit() int {
	if s.keyWriteMax > 0 {
		return s.keyWriteMax
	}
	return accountKeyWriteLimitDefault
}

// accountKeyWriteLimitFromEnv reads SYNC_SERVER_KEY_WRITE_LIMIT. Unset or empty gives
// the default; anything that is not a whole number of 1 or more is refused.
func accountKeyWriteLimitFromEnv() (int, error) {
	raw := strings.TrimSpace(os.Getenv("SYNC_SERVER_KEY_WRITE_LIMIT"))
	if raw == "" {
		return accountKeyWriteLimitDefault, nil
	}
	value, err := strconv.Atoi(raw)
	if err != nil || value < 1 {
		return 0, errors.New("SYNC_SERVER_KEY_WRITE_LIMIT must be a whole number of 1 or more")
	}
	return value, nil
}

var (
	errKeyCopyMissing           = errors.New("key copy not found")
	errKeyCopyLast              = errors.New("last key copy")
	errAccountPublicKeyRequired = errors.New("account public key required")
)

type keyBundleView struct {
	Generation       int64  `json:"generation"`
	Ciphertext       []byte `json:"ciphertext"`
	AccountPublicKey string `json:"accountPublicKey"`
}

// keyHandoverWaitView is the pending handover of the calling device: its id and
// the Unix time the other devices have to send its keys.
type keyHandoverWaitView struct {
	ID        string `json:"id"`
	ExpiresAt int64  `json:"expiresAt"`
}

type keyBundlePutRequest struct {
	Ciphertext       []byte                `json:"ciphertext"`
	Generation       int64                 `json:"generation"`
	AccountPublicKey *string               `json:"accountPublicKey"`
	RecoveryCopy     *keyRecoveryCopyInput `json:"recoveryCopy"`
}

// keyRecoveryCopyInput is the recovery copy sent with the first bundle write.
type keyRecoveryCopyInput struct {
	WrappedKey string `json:"wrappedKey"`
}

type keyCopyRequest struct {
	Kind       string     `json:"kind"`
	Subject    string     `json:"subject"`
	WrappedKey string     `json:"wrappedKey"`
	Salt       string     `json:"salt"`
	KDF        *kdfObject `json:"kdf"`
}

type keyCopyView struct {
	Kind       string     `json:"kind"`
	Subject    string     `json:"subject,omitempty"`
	WrappedKey string     `json:"wrappedKey"`
	Salt       string     `json:"salt,omitempty"`
	KDF        *kdfObject `json:"kdf,omitempty"`
}

func (s *SyncServer) registerAccountKeyRoutes(mux *http.ServeMux) {
	mux.HandleFunc("GET /api/v1/accounts/keys", s.corsMiddleware(s.requireAuth(s.handleGetKeyBundle)))
	mux.HandleFunc("PUT /api/v1/accounts/keys", s.corsMiddleware(s.requireAuth(s.handlePutKeyBundle)))
	mux.HandleFunc("PUT /api/v1/accounts/keys/copies", s.corsMiddleware(s.requireAuth(s.handlePutKeyCopy)))
	mux.HandleFunc("GET /api/v1/accounts/keys/copies/{kind}", s.corsMiddleware(s.requireAuth(s.handleGetKeyCopy)))
	mux.HandleFunc("DELETE /api/v1/accounts/keys/copies/{kind}", s.corsMiddleware(s.requireAuth(s.handleDeleteKeyCopy)))
}

// callingAccount loads the account of the session. It writes the error itself.
func (s *SyncServer) callingAccount(w http.ResponseWriter, r *http.Request) (*User, bool) {
	userID, _ := r.Context().Value("userID").(string)
	user, err := s.accountLoadUserByID(userID)
	if err != nil && !errors.Is(err, gorm.ErrRecordNotFound) {
		accountWriteError(w, http.StatusInternalServerError, "session_check_failed", sessionCheckFailedMessage)
		return nil, false
	}
	if err != nil {
		accountWriteError(w, http.StatusUnauthorized, "unauthorized", "Missing or invalid token")
		return nil, false
	}
	return user, true
}

// keysAccount loads the calling account for key and approval endpoints. Every
// bearer token is a device session, and only an account with a confirmed email may use them.
func (s *SyncServer) keysAccount(w http.ResponseWriter, r *http.Request) (*User, bool) {
	user, ok := s.callingAccount(w, r)
	if !ok {
		return nil, false
	}
	if !user.EmailVerified {
		accountWriteError(w, http.StatusForbidden, "email_unconfirmed", "Confirm your email address first")
		return nil, false
	}
	return user, true
}

// keySaltValid checks a salt or PRF salt: standard base64 of 16 to 64 bytes.
func keySaltValid(value string) bool {
	raw, err := base64.StdEncoding.DecodeString(value)
	return err == nil && len(raw) >= 16 && len(raw) <= 64
}

// keyCopySubjectFor returns the subject a copy is stored under. Password and
// recovery copies have none, so any subject sent with them is ignored.
func keyCopySubjectFor(kind, subject string) string {
	if kind == keyCopyPassword || kind == keyCopyRecovery {
		return ""
	}
	return strings.TrimSpace(subject)
}

func keyCopyViewOf(row KeyCopy) keyCopyView {
	view := keyCopyView{Kind: row.Kind, Subject: row.Subject, WrappedKey: row.WrappedKey, Salt: row.Salt}
	if row.Kind == keyCopyPassword {
		var k kdfObject
		if err := json.Unmarshal([]byte(row.KDFParams), &k); err == nil {
			k.Salt = row.Salt
			view.Salt = ""
			view.KDF = &k
		}
	}
	return view
}

// keyBundleGeneration returns the stored generation, or 0 when there is no bundle.
func (s *SyncServer) keyBundleGeneration(db *gorm.DB, userID string) (int64, error) {
	var bundle KeyBundle
	err := db.First(&bundle, "user_id = ?", userID).Error
	if errors.Is(err, gorm.ErrRecordNotFound) {
		return 0, nil
	}
	if err != nil {
		return 0, err
	}
	return bundle.Generation, nil
}

// storeKeyBundle replaces the bundle only when expected is the stored generation.
// The first write creates it and must carry the account public key. It returns
// the generation after the call and whether the write was refused.
func (s *SyncServer) storeKeyBundle(tx *gorm.DB, userID string, expected int64, ciphertext []byte, publicKey *string) (int64, bool, error) {
	var current KeyBundle
	err := tx.First(&current, "user_id = ?", userID).Error
	if errors.Is(err, gorm.ErrRecordNotFound) {
		if expected != 0 {
			return 0, true, nil
		}
		if publicKey == nil {
			return 0, false, errAccountPublicKeyRequired
		}
		row := KeyBundle{ID: uuid.NewString(), UserID: userID, Ciphertext: ciphertext, Generation: 1, AccountPublicKey: *publicKey}
		if err := tx.Create(&row).Error; err != nil {
			return 0, false, err
		}
		return 1, false, nil
	}
	if err != nil {
		return 0, false, err
	}
	if expected != current.Generation {
		return current.Generation, true, nil
	}

	updates := map[string]any{"ciphertext": ciphertext, "generation": expected + 1}
	if publicKey != nil {
		updates["account_public_key"] = *publicKey
	}
	result := tx.Model(&KeyBundle{}).
		Where("user_id = ? AND generation = ?", userID, expected).
		Updates(updates)
	if result.Error != nil {
		return 0, false, result.Error
	}
	if result.RowsAffected != 1 {
		generation, err := s.keyBundleGeneration(tx, userID)
		return generation, true, err
	}
	return expected + 1, false, nil
}

func (s *SyncServer) handleGetKeyBundle(w http.ResponseWriter, r *http.Request) {
	user, ok := s.keysAccount(w, r)
	if !ok {
		return
	}
	deviceID, _ := r.Context().Value("deviceID").(string)

	var bundle KeyBundle
	if err := s.db.First(&bundle, "user_id = ?", user.ID).Error; err != nil {
		if errors.Is(err, gorm.ErrRecordNotFound) {
			accountWriteError(w, http.StatusNotFound, "bundle_not_found", "No key bundle exists for this account")
			return
		}
		accountWriteError(w, http.StatusInternalServerError, "bundle_read_failed", "Failed to read key bundle")
		return
	}

	// The copy for the calling device is nil until another device approves it.
	var deviceCopy *keyCopyView
	var row KeyCopy
	err := s.db.First(&row, "user_id = ? AND kind = ? AND subject = ?", user.ID, keyCopyDevice, deviceID).Error
	switch {
	case err == nil:
		view := keyCopyViewOf(row)
		deviceCopy = &view
	case errors.Is(err, gorm.ErrRecordNotFound):
	default:
		accountWriteError(w, http.StatusInternalServerError, "copy_read_failed", "Failed to read key copy")
		return
	}

	// A device that signed in after a reset waits here for its handover copy. The
	// expiry tells it how long the other devices have to send it.
	var waiting *keyHandoverWaitView
	var handover KeyHandover
	switch err := s.db.First(&handover, "user_id = ? AND device_id = ? AND status = ?",
		user.ID, deviceID, keyHandoverPending).Error; {
	case err == nil:
		waiting = &keyHandoverWaitView{ID: handover.ID, ExpiresAt: handover.ExpiresAt.Unix()}
	case errors.Is(err, gorm.ErrRecordNotFound):
	default:
		accountWriteError(w, http.StatusInternalServerError, "handover_read_failed", "Failed to read key handovers")
		return
	}

	accountWriteJSON(w, http.StatusOK, map[string]any{
		"bundle": keyBundleView{
			Generation:       bundle.Generation,
			Ciphertext:       bundle.Ciphertext,
			AccountPublicKey: bundle.AccountPublicKey,
		},
		"deviceCopy": deviceCopy,
		"handover":   waiting,
	})
}

// decodeWrappedKey checks a wrapped key: base64 of 1 to 1024 bytes.
func decodeWrappedKey(value string) (string, bool) {
	raw, err := base64.StdEncoding.DecodeString(value)
	if err != nil || len(raw) == 0 || len(raw) > maxWrappedKeyBytes {
		return "", false
	}
	return base64.StdEncoding.EncodeToString(raw), true
}

// handlePutKeyBundle writes the bundle. The first write must also carry the
// account public key and a recovery copy, so the account always has a way to
// open its keys.
func (s *SyncServer) handlePutKeyBundle(w http.ResponseWriter, r *http.Request) {
	if !s.accountCheckRateLimit("key-write:ip:"+accountRateKey(r), s.keyWriteLimit(), time.Minute) {
		accountWriteError(w, http.StatusTooManyRequests, "rate_limited", "Too many requests")
		return
	}
	user, ok := s.keysAccount(w, r)
	if !ok {
		return
	}
	var req keyBundlePutRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "Invalid request")
		return
	}
	if len(req.Ciphertext) == 0 || len(req.Ciphertext) > maxKeyBundleBytes {
		accountWriteError(w, http.StatusBadRequest, "bundle_invalid", "ciphertext must be 1 byte to 4 MiB")
		return
	}
	if req.Generation < 0 {
		accountWriteError(w, http.StatusBadRequest, "generation_invalid", "generation must be 0 or more")
		return
	}
	var publicKey *string
	if req.AccountPublicKey != nil {
		raw, valid := accountDecodeFixedBase64(*req.AccountPublicKey, 32)
		if !valid {
			accountWriteError(w, http.StatusBadRequest, "account_key_invalid", "accountPublicKey must be base64 of 32 bytes")
			return
		}
		canonical := base64.StdEncoding.EncodeToString(raw)
		publicKey = &canonical
	}
	var recoveryWrapped string
	if req.RecoveryCopy != nil {
		wrapped, valid := decodeWrappedKey(req.RecoveryCopy.WrappedKey)
		if !valid {
			accountWriteError(w, http.StatusBadRequest, "wrapped_key_invalid", "wrappedKey must be base64 of 1 to 1024 bytes")
			return
		}
		recoveryWrapped = wrapped
	}

	var exists int64
	if err := s.db.Model(&KeyBundle{}).Where("user_id = ?", user.ID).Count(&exists).Error; err != nil {
		accountWriteError(w, http.StatusInternalServerError, "bundle_write_failed", "Failed to save key bundle")
		return
	}
	if exists == 0 {
		if publicKey == nil {
			accountWriteError(w, http.StatusBadRequest, "account_key_invalid", "accountPublicKey is required to create the bundle")
			return
		}
		if req.RecoveryCopy == nil {
			accountWriteError(w, http.StatusBadRequest, "recovery_copy_required", "A recovery copy is required to create the bundle")
			return
		}
	}

	var generation int64
	var conflict bool
	err := s.db.Transaction(func(tx *gorm.DB) error {
		var err error
		generation, conflict, err = s.storeKeyBundle(tx, user.ID, req.Generation, req.Ciphertext, publicKey)
		if err != nil || conflict || req.RecoveryCopy == nil {
			return err
		}
		return s.upsertKeyCopy(tx, user.ID, KeyCopy{Kind: keyCopyRecovery, WrappedKey: recoveryWrapped})
	})
	if errors.Is(err, errAccountPublicKeyRequired) {
		accountWriteError(w, http.StatusBadRequest, "account_key_invalid", "accountPublicKey is required to create the bundle")
		return
	}
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "bundle_write_failed", "Failed to save key bundle")
		return
	}
	if conflict {
		accountWriteJSON(w, http.StatusConflict, map[string]any{
			"error":      "Key bundle changed; reload it and try again",
			"code":       "generation_conflict",
			"generation": generation,
		})
		return
	}
	s.logAction(user.ID, "key_bundle_write", "Updated key bundle")
	accountWriteJSON(w, http.StatusOK, map[string]any{"success": true, "generation": generation})
}

// keyCopySubjectCheck validates the subject for a copy kind. A device copy needs a
// device of this account that is not signed out.
func (s *SyncServer) keyCopySubjectCheck(w http.ResponseWriter, userID, kind, subject string) bool {
	switch kind {
	case keyCopyDevice:
		var device Device
		if subject == "" {
			accountWriteError(w, http.StatusBadRequest, "subject_invalid", "subject must be the device id")
			return false
		}
		if err := s.db.First(&device, "id = ? AND user_id = ? AND revoked = ?", subject, userID, false).Error; err != nil {
			accountWriteError(w, http.StatusNotFound, "device_not_found", "Device not found")
			return false
		}
	case keyCopyPasskey, keyCopySecurityKey:
		if subject == "" || len(subject) > maxKeySubjectLen {
			accountWriteError(w, http.StatusBadRequest, "subject_invalid", "subject must be the credential id")
			return false
		}
	}
	return true
}

// keyCopyFromRequest checks a copy sent by a client and builds its row. It writes
// the error response and returns false when the copy is not valid.
func (s *SyncServer) keyCopyFromRequest(w http.ResponseWriter, userID string, req keyCopyRequest) (KeyCopy, bool) {
	kind := strings.TrimSpace(req.Kind)
	if !keyCopyKinds[kind] {
		accountWriteError(w, http.StatusBadRequest, "kind_invalid", "kind must be password, device, recovery, passkey or security_key")
		return KeyCopy{}, false
	}
	subject := keyCopySubjectFor(kind, req.Subject)
	if !s.keyCopySubjectCheck(w, userID, kind, subject) {
		return KeyCopy{}, false
	}
	wrapped, err := base64.StdEncoding.DecodeString(req.WrappedKey)
	if err != nil || len(wrapped) == 0 || len(wrapped) > maxWrappedKeyBytes {
		accountWriteError(w, http.StatusBadRequest, "wrapped_key_invalid", "wrappedKey must be base64 of 1 to 1024 bytes")
		return KeyCopy{}, false
	}

	row := KeyCopy{
		Kind:       kind,
		Subject:    subject,
		WrappedKey: base64.StdEncoding.EncodeToString(wrapped),
	}
	switch kind {
	case keyCopyPassword:
		if req.KDF == nil || !validateKDFObject(*req.KDF) {
			accountWriteError(w, http.StatusBadRequest, "kdf_invalid", "kdf settings are outside the accepted range")
			return KeyCopy{}, false
		}
		salt, params, err := kdfRecord(*req.KDF)
		if err != nil {
			accountWriteError(w, http.StatusInternalServerError, "copy_write_failed", "Failed to save key copy")
			return KeyCopy{}, false
		}
		row.Salt = salt
		row.KDFParams = params
	case keyCopyPasskey, keyCopySecurityKey:
		if !keySaltValid(req.Salt) {
			accountWriteError(w, http.StatusBadRequest, "salt_invalid", "salt must be base64 of 16 to 64 bytes")
			return KeyCopy{}, false
		}
		row.Salt = req.Salt
	}
	return row, true
}

func (s *SyncServer) handlePutKeyCopy(w http.ResponseWriter, r *http.Request) {
	if !s.accountCheckRateLimit("key-write:ip:"+accountRateKey(r), s.keyWriteLimit(), time.Minute) {
		accountWriteError(w, http.StatusTooManyRequests, "rate_limited", "Too many requests")
		return
	}
	user, ok := s.keysAccount(w, r)
	if !ok {
		return
	}
	var req keyCopyRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "Invalid request")
		return
	}
	row, ok := s.keyCopyFromRequest(w, user.ID, req)
	if !ok {
		return
	}
	kind, subject := row.Kind, row.Subject

	var bundleCount int64
	if err := s.db.Model(&KeyBundle{}).Where("user_id = ?", user.ID).Count(&bundleCount).Error; err != nil {
		accountWriteError(w, http.StatusInternalServerError, "copy_write_failed", "Failed to save key copy")
		return
	}
	if bundleCount == 0 {
		accountWriteError(w, http.StatusNotFound, "bundle_not_found", "No key bundle exists for this account")
		return
	}

	if err := s.upsertKeyCopy(s.db, user.ID, row); err != nil {
		accountWriteError(w, http.StatusInternalServerError, "copy_write_failed", "Failed to save key copy")
		return
	}
	s.logAction(user.ID, "key_copy_write", "Saved a key copy")
	accountWriteJSON(w, http.StatusOK, map[string]any{"success": true, "kind": kind, "subject": subject})
}

// upsertKeyCopy replaces the copy for the same kind and subject, or adds it.
func (s *SyncServer) upsertKeyCopy(tx *gorm.DB, userID string, row KeyCopy) error {
	var existing KeyCopy
	err := tx.First(&existing, "user_id = ? AND kind = ? AND subject = ?", userID, row.Kind, row.Subject).Error
	if errors.Is(err, gorm.ErrRecordNotFound) {
		row.ID = uuid.NewString()
		row.UserID = userID
		return tx.Create(&row).Error
	}
	if err != nil {
		return err
	}
	return tx.Model(&existing).Updates(map[string]any{
		"wrapped_key": row.WrappedKey,
		"salt":        row.Salt,
		"kdf_params":  row.KDFParams,
	}).Error
}

func (s *SyncServer) handleGetKeyCopy(w http.ResponseWriter, r *http.Request) {
	user, ok := s.keysAccount(w, r)
	if !ok {
		return
	}
	kind := r.PathValue("kind")
	if !keyCopyKinds[kind] || kind == keyCopyDevice {
		accountWriteError(w, http.StatusBadRequest, "kind_invalid", "kind must be password, recovery, passkey or security_key")
		return
	}
	subject := keyCopySubjectFor(kind, r.URL.Query().Get("subject"))
	if (kind == keyCopyPasskey || kind == keyCopySecurityKey) && subject == "" {
		accountWriteError(w, http.StatusBadRequest, "subject_invalid", "subject is required for this kind")
		return
	}

	var row KeyCopy
	if err := s.db.First(&row, "user_id = ? AND kind = ? AND subject = ?", user.ID, kind, subject).Error; err != nil {
		if errors.Is(err, gorm.ErrRecordNotFound) {
			accountWriteError(w, http.StatusNotFound, "copy_not_found", "No key copy for this method")
			return
		}
		accountWriteError(w, http.StatusInternalServerError, "copy_read_failed", "Failed to read key copy")
		return
	}
	accountWriteJSON(w, http.StatusOK, map[string]any{"copy": keyCopyViewOf(row)})
}

func (s *SyncServer) handleDeleteKeyCopy(w http.ResponseWriter, r *http.Request) {
	if !s.accountCheckRateLimit("key-write:ip:"+accountRateKey(r), s.keyWriteLimit(), time.Minute) {
		accountWriteError(w, http.StatusTooManyRequests, "rate_limited", "Too many requests")
		return
	}
	user, ok := s.keysAccount(w, r)
	if !ok {
		return
	}
	kind := r.PathValue("kind")
	if !keyCopyKinds[kind] {
		accountWriteError(w, http.StatusBadRequest, "kind_invalid", "kind must be password, device, recovery, passkey or security_key")
		return
	}
	if kind == keyCopyRecovery {
		// The recovery copy is the way back in when every device is gone, so it
		// can be replaced but never deleted.
		accountWriteError(w, http.StatusConflict, "recovery_copy_required", "The recovery key copy can be replaced but not deleted")
		return
	}
	subject := keyCopySubjectFor(kind, r.URL.Query().Get("subject"))
	if (kind == keyCopyDevice || kind == keyCopyPasskey || kind == keyCopySecurityKey) && subject == "" {
		accountWriteError(w, http.StatusBadRequest, "subject_invalid", "subject is required for this kind")
		return
	}

	err := s.db.Transaction(func(tx *gorm.DB) error {
		var row KeyCopy
		if err := tx.First(&row, "user_id = ? AND kind = ? AND subject = ?", user.ID, kind, subject).Error; err != nil {
			if errors.Is(err, gorm.ErrRecordNotFound) {
				return errKeyCopyMissing
			}
			return err
		}
		var remaining int64
		if err := tx.Model(&KeyCopy{}).Where("user_id = ?", user.ID).Count(&remaining).Error; err != nil {
			return err
		}
		if remaining <= 1 {
			return errKeyCopyLast
		}
		return tx.Delete(&KeyCopy{}, "id = ?", row.ID).Error
	})
	switch {
	case errors.Is(err, errKeyCopyMissing):
		accountWriteError(w, http.StatusNotFound, "copy_not_found", "No key copy for this method")
		return
	case errors.Is(err, errKeyCopyLast):
		accountWriteError(w, http.StatusConflict, "last_copy", "Keep at least one way to open your keys")
		return
	case err != nil:
		accountWriteError(w, http.StatusInternalServerError, "copy_delete_failed", "Failed to delete key copy")
		return
	}
	s.logAction(user.ID, "key_copy_deleted", "Deleted a key copy")
	accountWriteJSON(w, http.StatusOK, map[string]any{"success": true})
}

// deleteDeviceKeyCopy removes the device's copy of the key bundle when the device
// is signed out. It does not apply the last-copy rule: signing out is not a
// deletion the person chose from the copies list.
func deleteDeviceKeyCopy(tx *gorm.DB, userID, deviceID string) error {
	return tx.Where("user_id = ? AND kind = ? AND subject = ?", userID, keyCopyDevice, deviceID).
		Delete(&KeyCopy{}).Error
}
