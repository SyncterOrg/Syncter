package main

import (
	"encoding/json"
	"errors"
	"log"
	"net/http"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"
)

// A key handover moves the account's keys to the device that signs in after a
// password reset. The reset opens it as "awaiting". The next sign-in attaches its
// device and makes it "pending". Other signed-in devices then seal a device copy
// for it, with no number to type. The sign-in must come within an hour of the
// reset. The attached handover then waits up to 7 days for another device.
const (
	keyHandoverAwaiting = "awaiting"
	keyHandoverPending  = "pending"
	keyHandoverDone     = "done"
	keyHandoverCancel   = "cancelled"

	accountHandoverAwaitWindow   = time.Hour
	accountHandoverPendingWindow = 7 * 24 * time.Hour
	// keyHandoverNotMeWindow is how long after a finished handover another device may
	// still answer "This wasn't me".
	keyHandoverNotMeWindow = 7 * 24 * time.Hour
)

var (
	errHandoverMissing   = errors.New("key handover not found")
	errHandoverOwnDevice = errors.New("key handover belongs to this device")
	errHandoverResolved  = errors.New("key handover already resolved")
	errHandoverExpired   = errors.New("key handover expired")
)

func (s *SyncServer) registerKeyHandoverRoutes(mux *http.ServeMux) {
	mux.HandleFunc("GET /api/v1/accounts/key-handovers", s.corsMiddleware(s.requireAuth(s.handleListKeyHandovers)))
	mux.HandleFunc("POST /api/v1/accounts/key-handovers/{id}/copy", s.corsMiddleware(s.requireAuth(s.handleKeyHandoverCopy)))
	mux.HandleFunc("POST /api/v1/accounts/key-handovers/{id}/not-me", s.corsMiddleware(s.requireAuth(s.handleKeyHandoverNotMe)))
}

// openKeyHandover starts an awaiting handover for a reset account. Earlier open
// handovers are cancelled, so only the newest one can attach a device.
func openKeyHandover(tx *gorm.DB, userID string, now time.Time) (*KeyHandover, error) {
	if err := tx.Model(&KeyHandover{}).
		Where("user_id = ? AND status IN ?", userID, []string{keyHandoverAwaiting, keyHandoverPending}).
		Update("status", keyHandoverCancel).Error; err != nil {
		return nil, err
	}
	row := KeyHandover{
		ID:        uuid.NewString(),
		UserID:    userID,
		Status:    keyHandoverAwaiting,
		ExpiresAt: now.Add(accountHandoverAwaitWindow),
		CreatedAt: now,
		UpdatedAt: now,
	}
	if err := tx.Create(&row).Error; err != nil {
		return nil, err
	}
	return &row, nil
}

// attachKeyHandover gives the newest awaiting handover this device. It returns nil
// when no handover is waiting or its window has passed.
func (s *SyncServer) attachKeyHandover(userID string, device *Device) (*KeyHandover, error) {
	now := time.Now()
	var row KeyHandover
	err := s.db.Where("user_id = ? AND status = ? AND expires_at > ?", userID, keyHandoverAwaiting, now).
		Order("created_at DESC").
		First(&row).Error
	if errors.Is(err, gorm.ErrRecordNotFound) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	result := s.db.Model(&KeyHandover{}).
		Where("id = ? AND status = ?", row.ID, keyHandoverAwaiting).
		Updates(map[string]any{
			"status":              keyHandoverPending,
			"device_id":           device.ID,
			"device_name":         device.DisplayName,
			"platform":            device.Platform,
			"wrapping_public_key": device.WrappingPublicKey,
			"attached_at":         now,
			"expires_at":          now.Add(accountHandoverPendingWindow),
			"updated_at":          now,
		})
	if result.Error != nil {
		return nil, result.Error
	}
	if result.RowsAffected != 1 {
		return nil, nil
	}
	row.Status = keyHandoverPending
	row.DeviceID = device.ID
	row.DeviceName = device.DisplayName
	row.Platform = device.Platform
	row.WrappingPublicKey = device.WrappingPublicKey
	row.AttachedAt = now
	row.ExpiresAt = now.Add(accountHandoverPendingWindow)
	return &row, nil
}

// accountAfterDeviceSignIn runs the sign-in side effects: the alert for a new device
// and, after a reset, the handover to this device with its alert.
func (s *SyncServer) accountAfterDeviceSignIn(userID string, device *Device, newDevice bool) {
	if newDevice {
		source := accountAlertSource{DeviceID: device.ID, DeviceName: device.DisplayName, City: device.City}
		s.accountRecordAlert(userID, alertNewDeviceSignIn, source)
	}

	handover, err := s.attachKeyHandover(userID, device)
	if err != nil {
		log.Printf("[handover] attach failed: %v", err)
		return
	}
	if handover != nil {
		s.accountRecordAlert(userID, alertKeysHandedOver, accountAlertSource{
			DeviceName: device.DisplayName,
			City:       device.City,
			RefID:      handover.ID,
		})
	}
}

type keyHandoverView struct {
	ID                string `json:"id"`
	DeviceID          string `json:"deviceId"`
	DeviceName        string `json:"deviceName"`
	Platform          string `json:"platform"`
	WrappingPublicKey string `json:"wrappingPublicKey"`
	AttachedAt        string `json:"attachedAt"`
	ExpiresAt         int64  `json:"expiresAt"`
}

// handleListKeyHandovers lists the pending handovers for other devices of the account.
func (s *SyncServer) handleListKeyHandovers(w http.ResponseWriter, r *http.Request) {
	user, ok := s.keysAccount(w, r)
	if !ok {
		return
	}
	deviceID, _ := r.Context().Value("deviceID").(string)

	var rows []KeyHandover
	if err := s.db.Where("user_id = ? AND status = ? AND expires_at > ? AND device_id <> ?",
		user.ID, keyHandoverPending, time.Now(), deviceID).
		Order("attached_at ASC").
		Find(&rows).Error; err != nil {
		accountWriteError(w, http.StatusInternalServerError, "handover_read_failed", "Failed to read key handovers")
		return
	}
	views := make([]keyHandoverView, 0, len(rows))
	for _, row := range rows {
		views = append(views, keyHandoverView{
			ID:                row.ID,
			DeviceID:          row.DeviceID,
			DeviceName:        row.DeviceName,
			Platform:          row.Platform,
			WrappingPublicKey: row.WrappingPublicKey,
			AttachedAt:        row.AttachedAt.UTC().Format(time.RFC3339),
			ExpiresAt:         row.ExpiresAt.Unix(),
		})
	}
	accountWriteJSON(w, http.StatusOK, map[string]any{"handovers": views})
}

// handleKeyHandoverCopy stores the device copy another device sealed for the
// receiving device. The copy is only for that device, and only while the handover
// is pending and inside its window.
func (s *SyncServer) handleKeyHandoverCopy(w http.ResponseWriter, r *http.Request) {
	if !s.accountCheckRateLimit("key-write:ip:"+accountRateKey(r), s.keyWriteLimit(), time.Minute) {
		accountWriteError(w, http.StatusTooManyRequests, "rate_limited", "Too many requests")
		return
	}
	user, ok := s.keysAccount(w, r)
	if !ok {
		return
	}
	deviceID, _ := r.Context().Value("deviceID").(string)
	var req struct {
		WrappedKey string `json:"wrappedKey"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "Invalid request")
		return
	}
	wrapped, valid := decodeWrappedKey(req.WrappedKey)
	if !valid {
		accountWriteError(w, http.StatusBadRequest, "wrapped_key_invalid", "wrappedKey must be base64 of 1 to 1024 bytes")
		return
	}
	var bundleCount int64
	if err := s.db.Model(&KeyBundle{}).Where("user_id = ?", user.ID).Count(&bundleCount).Error; err != nil {
		accountWriteError(w, http.StatusInternalServerError, "copy_write_failed", "Failed to save key copy")
		return
	}
	if bundleCount == 0 {
		accountWriteError(w, http.StatusNotFound, "bundle_not_found", "No key bundle exists for this account")
		return
	}

	id := r.PathValue("id")
	var receiver string
	err := s.db.Transaction(func(tx *gorm.DB) error {
		var row KeyHandover
		if err := tx.First(&row, "id = ? AND user_id = ?", id, user.ID).Error; err != nil {
			if errors.Is(err, gorm.ErrRecordNotFound) {
				return errHandoverMissing
			}
			return err
		}
		if row.DeviceID == deviceID {
			return errHandoverOwnDevice
		}
		if row.Status != keyHandoverPending {
			return errHandoverResolved
		}
		if !time.Now().Before(row.ExpiresAt) {
			return errHandoverExpired
		}
		var device Device
		if err := tx.First(&device, "id = ? AND user_id = ? AND revoked = ?", row.DeviceID, user.ID, false).Error; err != nil {
			return errHandoverResolved
		}
		// The status change is conditional, so two devices cannot both seal the copy.
		result := tx.Model(&KeyHandover{}).
			Where("id = ? AND status = ?", row.ID, keyHandoverPending).
			Update("status", keyHandoverDone)
		if result.Error != nil {
			return result.Error
		}
		if result.RowsAffected != 1 {
			return errHandoverResolved
		}
		receiver = row.DeviceID
		return s.upsertKeyCopy(tx, user.ID, KeyCopy{Kind: keyCopyDevice, Subject: row.DeviceID, WrappedKey: wrapped})
	})
	switch {
	case errors.Is(err, errHandoverMissing):
		accountWriteError(w, http.StatusNotFound, "handover_not_found", "Key handover not found")
		return
	case errors.Is(err, errHandoverOwnDevice):
		accountWriteError(w, http.StatusForbidden, "handover_own_device", "The receiving device cannot send its own keys")
		return
	case errors.Is(err, errHandoverResolved):
		accountWriteError(w, http.StatusConflict, "handover_resolved", "Key handover already finished")
		return
	case errors.Is(err, errHandoverExpired):
		accountWriteError(w, http.StatusGone, "handover_expired", "Key handover expired")
		return
	case err != nil:
		accountWriteError(w, http.StatusInternalServerError, "copy_write_failed", "Failed to save key copy")
		return
	}
	s.logAction(user.ID, "key_handover_copy", "Sent keys to a new device")
	accountWriteJSON(w, http.StatusOK, map[string]any{"success": true, "deviceId": receiver})
}

// handleKeyHandoverNotMe answers "This wasn't me": it signs out the receiving device
// and cancels the handover. Any other device of the account may answer, for
// keyHandoverNotMeWindow after the handover finished.
func (s *SyncServer) handleKeyHandoverNotMe(w http.ResponseWriter, r *http.Request) {
	user, ok := s.keysAccount(w, r)
	if !ok {
		return
	}
	deviceID, _ := r.Context().Value("deviceID").(string)
	id := r.PathValue("id")

	var receiver string
	var again bool
	err := s.db.Transaction(func(tx *gorm.DB) error {
		var row KeyHandover
		if err := tx.First(&row, "id = ? AND user_id = ?", id, user.ID).Error; err != nil {
			if errors.Is(err, gorm.ErrRecordNotFound) {
				return errHandoverMissing
			}
			return err
		}
		if row.DeviceID == "" {
			return errHandoverMissing
		}
		if row.DeviceID == deviceID {
			return errHandoverOwnDevice
		}
		if row.Status == keyHandoverCancel {
			// Asked again, by somebody who left the page for the new password.
			open, err := hasPasswordChangeGrant(tx, deviceID, time.Now())
			if err == nil && !open {
				err = errHandoverResolved
			}
			receiver, again = row.DeviceID, true
			return err
		}
		if row.Status != keyHandoverPending && row.Status != keyHandoverDone {
			return errHandoverResolved
		}
		// The answer signs a device out and allows a password change without the old
		// password, so a finished handover does not stay open to it.
		if row.Status == keyHandoverDone && time.Since(row.UpdatedAt) > keyHandoverNotMeWindow {
			return errHandoverResolved
		}
		result := tx.Model(&KeyHandover{}).
			Where("id = ? AND status IN ?", row.ID, []string{keyHandoverPending, keyHandoverDone}).
			Update("status", keyHandoverCancel)
		if result.Error != nil {
			return result.Error
		}
		if result.RowsAffected != 1 {
			return errHandoverResolved
		}
		if _, err := revokeDeviceTx(tx, user.ID, row.DeviceID); err != nil {
			return err
		}
		// The device that answered may now set a new password without the old one.
		if err := issuePasswordChangeGrant(tx, user.ID, deviceID, time.Now()); err != nil {
			return err
		}
		receiver = row.DeviceID
		return nil
	})
	switch {
	case errors.Is(err, errHandoverMissing):
		accountWriteError(w, http.StatusNotFound, "handover_not_found", "Key handover not found")
		return
	case errors.Is(err, errHandoverOwnDevice):
		accountWriteError(w, http.StatusForbidden, "handover_own_device", "Use another device to cancel this handover")
		return
	case errors.Is(err, errHandoverResolved):
		accountWriteError(w, http.StatusConflict, "handover_resolved", "Key handover already finished")
		return
	case err != nil:
		accountWriteError(w, http.StatusInternalServerError, "handover_cancel_failed", "Failed to cancel key handover")
		return
	}

	if !again {
		s.accountRecordAlert(user.ID, alertRecoveryCancelled, s.accountSourceForDevice(deviceID))
		s.logAction(user.ID, "key_handover_cancelled", "Cancelled a key handover")
	}
	accountWriteJSON(w, http.StatusOK, map[string]any{"success": true, "deviceId": receiver})
}
