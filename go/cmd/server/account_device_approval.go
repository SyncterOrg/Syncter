package main

import (
	"crypto/rand"
	"encoding/json"
	"errors"
	"fmt"
	"math/big"
	"net/http"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"
)

const (
	deviceApprovalTTL      = 5 * time.Minute
	deviceApprovalPending  = "pending"
	deviceApprovalApproved = "approved"
	deviceApprovalDenied   = "denied"
	deviceApprovalExpired  = "expired"

	// Per IP per minute. Creating asks for a new approval, responding answers one,
	// and polling is how a new device waits; the app polls about every 2 seconds.
	deviceApprovalCreateLimit  = 5
	deviceApprovalRespondLimit = 10
	deviceApprovalPollLimit    = 60
)

// deviceApprovalRateOK applies one of the approval limits for this IP.
func (s *SyncServer) deviceApprovalRateOK(w http.ResponseWriter, r *http.Request, action string, max int) bool {
	if s.accountCheckRateLimit("device-approval-"+action+":ip:"+accountClientIP(r), max, time.Minute) {
		return true
	}
	accountWriteError(w, http.StatusTooManyRequests, "rate_limited", "Too many requests")
	return false
}

type deviceApprovalRespondRequest struct {
	Number *string `json:"number"`
	NotMe  bool    `json:"notMe"`
}

func (s *SyncServer) registerDeviceApprovalRoutes(mux *http.ServeMux) {
	mux.HandleFunc("POST /api/v1/accounts/device-approvals", s.corsMiddleware(s.requireAuth(s.handleCreateDeviceApproval)))
	mux.HandleFunc("GET /api/v1/accounts/device-approvals", s.corsMiddleware(s.requireAuth(s.handleListDeviceApprovals)))
	mux.HandleFunc("GET /api/v1/accounts/device-approvals/{id}", s.corsMiddleware(s.requireAuth(s.handleGetDeviceApproval)))
	mux.HandleFunc("POST /api/v1/accounts/device-approvals/{id}/respond", s.corsMiddleware(s.requireAuth(s.handleRespondDeviceApproval)))
}

// deviceApprovalNumbers returns the 2-digit number for the new device and two
// decoys, shuffled. Numbers run from 10 to 99 with no repeats.
func deviceApprovalNumbers() (string, []string, error) {
	var numbers []string
	seen := map[string]bool{}
	for len(numbers) < 3 {
		value, err := rand.Int(rand.Reader, big.NewInt(90))
		if err != nil {
			return "", nil, fmt.Errorf("generate approval number: %w", err)
		}
		number := fmt.Sprintf("%d", value.Int64()+10)
		if !seen[number] {
			seen[number] = true
			numbers = append(numbers, number)
		}
	}
	right := numbers[0]
	for i := len(numbers) - 1; i > 0; i-- {
		j, err := rand.Int(rand.Reader, big.NewInt(int64(i+1)))
		if err != nil {
			return "", nil, fmt.Errorf("shuffle approval numbers: %w", err)
		}
		numbers[i], numbers[j.Int64()] = numbers[j.Int64()], numbers[i]
	}
	return right, numbers, nil
}

func (s *SyncServer) handleCreateDeviceApproval(w http.ResponseWriter, r *http.Request) {
	if !s.deviceApprovalRateOK(w, r, "create", deviceApprovalCreateLimit) {
		return
	}
	user, ok := s.keysAccount(w, r)
	if !ok {
		return
	}
	deviceID, _ := r.Context().Value("deviceID").(string)
	generation, err := s.keyBundleGeneration(s.db, user.ID)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "bundle_read_failed", "Failed to read key bundle")
		return
	}
	if generation == 0 {
		accountWriteError(w, http.StatusNotFound, "bundle_not_found", "No key bundle exists for this account")
		return
	}

	number, choices, err := deviceApprovalNumbers()
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "approval_failed", "Failed to create approval request")
		return
	}
	encodedChoices, err := json.Marshal(choices)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "approval_failed", "Failed to create approval request")
		return
	}
	now := time.Now()
	row := DeviceApproval{
		ID:        uuid.NewString(),
		UserID:    user.ID,
		DeviceID:  deviceID,
		Number:    number,
		Choices:   string(encodedChoices),
		Status:    deviceApprovalPending,
		ExpiresAt: now.Add(deviceApprovalTTL),
		CreatedAt: now,
	}
	// "Request again" replaces this device's earlier requests. Expired requests of
	// the account are removed too.
	err = s.db.Transaction(func(tx *gorm.DB) error {
		if err := tx.Where("device_id = ? OR (user_id = ? AND expires_at < ?)", deviceID, user.ID, now).
			Delete(&DeviceApproval{}).Error; err != nil {
			return err
		}
		return tx.Create(&row).Error
	})
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "approval_failed", "Failed to create approval request")
		return
	}

	// The new device is the only one that sees its number; the other devices get
	// the three choices from the list endpoint.
	accountWriteJSON(w, http.StatusCreated, map[string]any{
		"approval": map[string]any{
			"id":        row.ID,
			"number":    number,
			"expiresAt": row.ExpiresAt.Unix(),
		},
	})
}

// handleListDeviceApprovals lists pending requests from the account's other
// devices. The list shows the three choices in random order but does not say
// which one is right.
func (s *SyncServer) handleListDeviceApprovals(w http.ResponseWriter, r *http.Request) {
	user, ok := s.keysAccount(w, r)
	if !ok {
		return
	}
	deviceID, _ := r.Context().Value("deviceID").(string)

	var rows []DeviceApproval
	if err := s.db.Where("user_id = ? AND device_id <> ? AND status = ? AND expires_at > ?",
		user.ID, deviceID, deviceApprovalPending, time.Now()).
		Order("created_at ASC").Find(&rows).Error; err != nil {
		accountWriteError(w, http.StatusInternalServerError, "approval_read_failed", "Failed to read approval requests")
		return
	}

	// deviceId and wrappingPublicKey let the approving device seal the device copy
	// to the new device.
	type approvalView struct {
		ID                string   `json:"id"`
		Kind              string   `json:"kind"`
		DeviceID          string   `json:"deviceId"`
		DeviceName        string   `json:"deviceName"`
		Platform          string   `json:"platform"`
		City              string   `json:"city"`
		WrappingPublicKey string   `json:"wrappingPublicKey"`
		RequestedAt       string   `json:"requestedAt"`
		ExpiresAt         int64    `json:"expiresAt"`
		Numbers           []string `json:"numbers"`
	}
	views := make([]approvalView, 0, len(rows))
	for _, row := range rows {
		var device Device
		if err := s.db.First(&device, "id = ? AND revoked = ?", row.DeviceID, false).Error; err != nil {
			continue
		}
		var numbers []string
		if err := json.Unmarshal([]byte(row.Choices), &numbers); err != nil {
			continue
		}
		views = append(views, approvalView{
			ID:                row.ID,
			Kind:              deviceApprovalKind,
			DeviceID:          device.ID,
			DeviceName:        device.DisplayName,
			Platform:          device.Platform,
			City:              device.City,
			WrappingPublicKey: device.WrappingPublicKey,
			RequestedAt:       row.CreatedAt.UTC().Format(time.RFC3339),
			ExpiresAt:         row.ExpiresAt.Unix(),
			Numbers:           numbers,
		})
	}
	// Sign-in taps carry no device copy: the new device has no key to receive one.
	for _, tap := range s.accountPendingSignInTaps(user.ID, time.Now()) {
		var numbers []string
		if err := json.Unmarshal([]byte(tap.Choices), &numbers); err != nil {
			continue
		}
		views = append(views, approvalView{
			ID:          tap.ID,
			Kind:        signInTapKind,
			DeviceName:  tap.DeviceName,
			Platform:    tap.Platform,
			City:        tap.City,
			RequestedAt: tap.CreatedAt.UTC().Format(time.RFC3339),
			ExpiresAt:   tap.ExpiresAt.Unix(),
			Numbers:     numbers,
		})
	}
	accountWriteJSON(w, http.StatusOK, map[string]any{"approvals": views})
}

// handleRespondDeviceApproval takes the approver's one answer to a request. The
// first answer ends the request, right or wrong.
func (s *SyncServer) handleRespondDeviceApproval(w http.ResponseWriter, r *http.Request) {
	if !s.deviceApprovalRateOK(w, r, "respond", deviceApprovalRespondLimit) {
		return
	}
	user, ok := s.keysAccount(w, r)
	if !ok {
		return
	}
	deviceID, _ := r.Context().Value("deviceID").(string)
	id := r.PathValue("id")

	var req deviceApprovalRespondRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "Invalid request")
		return
	}
	if !req.NotMe && req.Number == nil {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "number or notMe is required")
		return
	}

	var row DeviceApproval
	if err := s.db.First(&row, "id = ? AND user_id = ?", id, user.ID).Error; err != nil {
		if errors.Is(err, gorm.ErrRecordNotFound) {
			if s.respondSignInTap(w, r, user, id, req) {
				return
			}
			accountWriteError(w, http.StatusNotFound, "approval_not_found", "Approval request not found")
			return
		}
		accountWriteError(w, http.StatusInternalServerError, "approval_read_failed", "Failed to read approval request")
		return
	}
	if row.DeviceID == deviceID {
		accountWriteError(w, http.StatusForbidden, "cannot_approve_own_request", "A device cannot approve its own request")
		return
	}
	if row.Status != deviceApprovalPending {
		accountWriteError(w, http.StatusConflict, "approval_resolved", "This request has already been answered")
		return
	}
	if time.Now().After(row.ExpiresAt) {
		accountWriteError(w, http.StatusGone, "approval_expired", "This request has expired. Ask for a new one on the new device.")
		return
	}

	status := deviceApprovalDenied
	if !req.NotMe && req.Number != nil && accountSecretsEqual(*req.Number, row.Number) {
		status = deviceApprovalApproved
	}
	result := s.db.Model(&DeviceApproval{}).
		Where("id = ? AND status = ?", row.ID, deviceApprovalPending).
		Update("status", status)
	if result.Error != nil {
		accountWriteError(w, http.StatusInternalServerError, "approval_write_failed", "Failed to answer approval request")
		return
	}
	if result.RowsAffected != 1 {
		accountWriteError(w, http.StatusConflict, "approval_resolved", "This request has already been answered")
		return
	}

	s.logAction(user.ID, accountClientIP(r), "device_approval", "Answered a new device's approval request")
	accountWriteJSON(w, http.StatusOK, map[string]any{"status": status})
}

// handleGetDeviceApproval is the new device's poll. The device copy is included
// once it is approved and another device has delivered it.
func (s *SyncServer) handleGetDeviceApproval(w http.ResponseWriter, r *http.Request) {
	if !s.deviceApprovalRateOK(w, r, "poll", deviceApprovalPollLimit) {
		return
	}
	user, ok := s.keysAccount(w, r)
	if !ok {
		return
	}
	deviceID, _ := r.Context().Value("deviceID").(string)
	id := r.PathValue("id")

	var row DeviceApproval
	if err := s.db.First(&row, "id = ? AND user_id = ? AND device_id = ?", id, user.ID, deviceID).Error; err != nil {
		if errors.Is(err, gorm.ErrRecordNotFound) {
			accountWriteError(w, http.StatusNotFound, "approval_not_found", "Approval request not found")
			return
		}
		accountWriteError(w, http.StatusInternalServerError, "approval_read_failed", "Failed to read approval request")
		return
	}

	status := row.Status
	if status == deviceApprovalPending && time.Now().After(row.ExpiresAt) {
		status = deviceApprovalExpired
	}
	var deviceCopy *keyCopyView
	if status == deviceApprovalApproved {
		var copyRow KeyCopy
		err := s.db.First(&copyRow, "user_id = ? AND kind = ? AND subject = ?", user.ID, keyCopyDevice, deviceID).Error
		switch {
		case err == nil:
			view := keyCopyViewOf(copyRow)
			deviceCopy = &view
		case errors.Is(err, gorm.ErrRecordNotFound):
		default:
			accountWriteError(w, http.StatusInternalServerError, "copy_read_failed", "Failed to read key copy")
			return
		}
	}
	accountWriteJSON(w, http.StatusOK, map[string]any{
		"status":     status,
		"deviceCopy": deviceCopy,
	})
}
