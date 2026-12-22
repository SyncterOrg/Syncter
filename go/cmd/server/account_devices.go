package main

import (
	"crypto/ed25519"
	"encoding/base64"
	"encoding/json"
	"net/http"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/google/uuid"
	"gorm.io/gorm"
)

// Device is one signed-in device. The public keys let other devices lock copies
// of the key bundle to it; the private keys never leave the device.
type Device struct {
	ID                string `gorm:"primaryKey" json:"-"`
	UserID            string `gorm:"index;not null" json:"-"`
	DisplayName       string `gorm:"not null" json:"-"`
	Platform          string `gorm:"not null" json:"-"`
	SigningPublicKey  string `gorm:"not null" json:"-"`
	WrappingPublicKey string `gorm:"not null" json:"-"`
	City              string `json:"-"`
	RefreshTokenHash  string `json:"-"`
	// RefreshTokenHistory holds recently replaced refresh token hashes as JSON, for
	// the retry window and reuse detection.
	RefreshTokenHistory string    `json:"-"`
	RefreshExpiresAt    time.Time `json:"-"`
	LastSeenAt          time.Time `json:"-"`
	// SignedInAt is when the device last signed in with its keys. A workspace's
	// sign-in length counts from it; refreshing does not move it.
	SignedInAt  time.Time `json:"-"`
	Revoked     bool      `gorm:"default:false" json:"-"`
	WipePending bool      `gorm:"default:false" json:"-"`
	CreatedAt   time.Time `json:"-"`
	UpdatedAt   time.Time `json:"-"`
}

type deviceRegistration struct {
	Name              string `json:"name"`
	Platform          string `json:"platform"`
	SigningPublicKey  string `json:"signingPublicKey"`
	WrappingPublicKey string `json:"wrappingPublicKey"`
}

type deviceView struct {
	ID         string    `json:"id"`
	Name       string    `json:"name"`
	Platform   string    `json:"platform"`
	CreatedAt  time.Time `json:"createdAt"`
	LastSeenAt time.Time `json:"lastSeenAt"`
	City       string    `json:"city"`
	Current    bool      `json:"current"`
}

const maxDeviceNameRunes = 64

var supportedDevicePlatforms = map[string]bool{
	"macos":   true,
	"windows": true,
	"linux":   true,
	"android": true,
	"ios":     true,
	"web":     true,
}

// accountDecodeFixedBase64 decodes standard base64 and requires exactly size bytes.
func accountDecodeFixedBase64(value string, size int) ([]byte, bool) {
	raw, err := base64.StdEncoding.DecodeString(value)
	if err != nil || len(raw) != size {
		return nil, false
	}
	return raw, true
}

// validateDeviceRegistration returns the trimmed device name, or a message that
// names the bad field.
func validateDeviceRegistration(reg deviceRegistration) (string, string) {
	name := strings.TrimSpace(reg.Name)
	if name == "" || utf8.RuneCountInString(name) > maxDeviceNameRunes {
		return "", "device name must be 1 to 64 characters"
	}
	if !supportedDevicePlatforms[reg.Platform] {
		return "", "device platform is not supported"
	}
	if _, ok := accountDecodeFixedBase64(reg.SigningPublicKey, ed25519.PublicKeySize); !ok {
		return "", "signingPublicKey must be a base64 Ed25519 public key"
	}
	if _, ok := accountDecodeFixedBase64(reg.WrappingPublicKey, 32); !ok {
		return "", "wrappingPublicKey must be a base64 X25519 public key"
	}
	return name, ""
}

// createDevice stores a validated registration. Callers validate first.
func createDevice(tx *gorm.DB, userID, name string, reg deviceRegistration) (*Device, error) {
	device := Device{
		ID:                uuid.NewString(),
		UserID:            userID,
		DisplayName:       name,
		Platform:          reg.Platform,
		SigningPublicKey:  reg.SigningPublicKey,
		WrappingPublicKey: reg.WrappingPublicKey,
		LastSeenAt:        time.Now(),
	}
	if err := tx.Create(&device).Error; err != nil {
		return nil, err
	}
	return &device, nil
}

// returningBrowser returns the account's active browser entry with this id, or nil.
// The web app keeps its keys only in memory, so it signs in again each session and
// names its last entry, which the new one replaces. The id is not a secret: it never
// matches another account's device, or a desktop or phone. Call it only after the
// password check.
func (s *SyncServer) returningBrowser(userID string, reg deviceRegistration, deviceID string) *Device {
	if reg.Platform != "web" || deviceID == "" {
		return nil
	}
	var device Device
	if err := s.db.First(&device, "id = ? AND user_id = ? AND platform = ? AND revoked = ?",
		deviceID, userID, "web", false).Error; err != nil {
		return nil
	}
	return &device
}

// replaceBrowserDevice ends the old browser entry and gives its name, first sign-in
// time and alert history to the new one.
func replaceBrowserDevice(tx *gorm.DB, old, device *Device) error {
	device.DisplayName = old.DisplayName
	device.CreatedAt = old.CreatedAt
	if err := tx.Save(device).Error; err != nil {
		return err
	}
	if err := tx.Model(&AccountAlertRead{}).Where("device_id = ?", old.ID).Update("device_id", device.ID).Error; err != nil {
		return err
	}
	if err := tx.Model(&AccountAlert{}).Where("actor_device_id = ?", old.ID).Update("actor_device_id", device.ID).Error; err != nil {
		return err
	}
	return signOutDeviceTx(tx, old.UserID, old.ID)
}

// signOutDeviceTx ends a device's session without a wipe and deletes its device copy.
// The Devices list drops it because it is no longer active.
func signOutDeviceTx(tx *gorm.DB, userID, deviceID string) error {
	if err := endDeviceSession(tx, deviceID); err != nil {
		return err
	}
	if err := tx.Model(&Device{}).Where("id = ?", deviceID).Update("revoked", true).Error; err != nil {
		return err
	}
	return deleteDeviceKeyCopy(tx, userID, deviceID)
}

// countActiveDevices counts the account's devices that are not signed out, without
// the browser entry this sign-in replaces.
func (s *SyncServer) countActiveDevices(userID string, returning *Device) (int64, error) {
	query := s.db.Model(&Device{}).Where("user_id = ? AND revoked = ?", userID, false)
	if returning != nil {
		query = query.Where("id <> ?", returning.ID)
	}
	var count int64
	err := query.Count(&count).Error
	return count, err
}

// accountNeedsEmailConfirmation is true for an unconfirmed account that already
// has another device. Its first device, from sign-up, is allowed to continue.
func (s *SyncServer) accountNeedsEmailConfirmation(user *User, returning *Device) bool {
	if user.EmailVerified {
		return false
	}
	count, err := s.countActiveDevices(user.ID, returning)
	return err != nil || count > 0
}

func (s *SyncServer) registerAccountDeviceRoutes(mux *http.ServeMux) {
	mux.HandleFunc("GET /api/v1/accounts/devices", s.corsMiddleware(s.requireAuth(s.handleListDevices)))
	mux.HandleFunc("PATCH /api/v1/accounts/devices/{id}", s.corsMiddleware(s.requireAuth(s.handleRenameDevice)))
	mux.HandleFunc("POST /api/v1/accounts/devices/{id}/sign-out", s.corsMiddleware(s.requireAuth(s.handleSignOutDevice)))
}

func (s *SyncServer) deviceViewFor(device Device, currentID string) deviceView {
	return deviceView{
		ID:         device.ID,
		Name:       device.DisplayName,
		Platform:   device.Platform,
		CreatedAt:  device.CreatedAt,
		LastSeenAt: device.LastSeenAt,
		City:       device.City,
		Current:    device.ID == currentID,
	}
}

func (s *SyncServer) handleListDevices(w http.ResponseWriter, r *http.Request) {
	userID, _ := r.Context().Value("userID").(string)
	currentID, _ := r.Context().Value("deviceID").(string)

	var devices []Device
	if err := s.db.Where("user_id = ? AND revoked = ?", userID, false).
		Order("created_at ASC").Find(&devices).Error; err != nil {
		accountWriteError(w, http.StatusInternalServerError, "devices_read_failed", "Failed to read devices")
		return
	}
	views := make([]deviceView, 0, len(devices))
	for _, device := range devices {
		views = append(views, s.deviceViewFor(device, currentID))
	}
	accountWriteJSON(w, http.StatusOK, map[string]any{"devices": views})
}

func (s *SyncServer) handleRenameDevice(w http.ResponseWriter, r *http.Request) {
	userID, _ := r.Context().Value("userID").(string)
	currentID, _ := r.Context().Value("deviceID").(string)
	id := r.PathValue("id")

	var req struct {
		Name string `json:"name"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "Invalid request")
		return
	}
	name := strings.TrimSpace(req.Name)
	if name == "" || utf8.RuneCountInString(name) > maxDeviceNameRunes {
		accountWriteError(w, http.StatusBadRequest, "device_name_invalid", "device name must be 1 to 64 characters")
		return
	}

	result := s.db.Model(&Device{}).
		Where("id = ? AND user_id = ? AND revoked = ?", id, userID, false).
		Update("display_name", name)
	if result.Error != nil {
		accountWriteError(w, http.StatusInternalServerError, "device_rename_failed", "Failed to rename device")
		return
	}
	if result.RowsAffected == 0 {
		accountWriteError(w, http.StatusNotFound, "device_not_found", "Device not found")
		return
	}

	var device Device
	if err := s.db.First(&device, "id = ?", id).Error; err != nil {
		accountWriteError(w, http.StatusInternalServerError, "devices_read_failed", "Failed to read devices")
		return
	}
	accountWriteJSON(w, http.StatusOK, map[string]any{"device": s.deviceViewFor(device, currentID)})
}

// handleSignOutDevice revokes another device. Its refresh token stops working,
// its device copy of the key bundle is deleted, and it wipes itself on its next
// request. The device in the access token must be signed out another way.
func (s *SyncServer) handleSignOutDevice(w http.ResponseWriter, r *http.Request) {
	userID, _ := r.Context().Value("userID").(string)
	currentID, _ := r.Context().Value("deviceID").(string)
	id := r.PathValue("id")

	if id != "" && id == currentID {
		accountWriteError(w, http.StatusBadRequest, "cannot_sign_out_current_device", "Use another device to sign out this device")
		return
	}

	found := false
	err := s.db.Transaction(func(tx *gorm.DB) error {
		var err error
		found, err = revokeDeviceTx(tx, userID, id)
		return err
	})
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "device_sign_out_failed", "Failed to sign out device")
		return
	}
	if !found {
		accountWriteError(w, http.StatusNotFound, "device_not_found", "Device not found")
		return
	}

	s.logAction(userID, accountClientIP(r), "device_signed_out", "Signed out a device")
	accountWriteJSON(w, http.StatusOK, map[string]any{"success": true, "deviceId": id})
}

// revokeDeviceTx revokes another device for a wipe: its refresh token is cleared, it
// is marked revoked and wipe pending, and its device copy is deleted. It reports
// false when no active device of the account matched.
func revokeDeviceTx(tx *gorm.DB, userID, deviceID string) (bool, error) {
	result := tx.Model(&Device{}).
		Where("id = ? AND user_id = ? AND revoked = ?", deviceID, userID, false).
		Updates(map[string]any{
			"revoked":               true,
			"wipe_pending":          true,
			"refresh_token_hash":    "",
			"refresh_token_history": "",
			"refresh_expires_at":    time.Now(),
		})
	if result.Error != nil {
		return false, result.Error
	}
	if result.RowsAffected == 0 {
		return false, nil
	}
	return true, deleteDeviceKeyCopy(tx, userID, deviceID)
}
