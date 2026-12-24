package main

import (
	"encoding/base64"
	"encoding/json"
	"errors"
	"net/http"
	"strings"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"
)

const (
	restoreKindRestore      = "restore"
	restoreKindBulkDownload = "bulk_download"
	restoreKindCopyOut      = "copy_out"
	restoreKindPasswordKey  = "password_key"

	restoreStatusPending  = "pending"
	restoreStatusApproved = "approved"
	restoreStatusDenied   = "denied"

	restoreLifetimeOneUse = "one_use"

	maxRestoreBackupIDLen = 64
	maxRestoreDetailBytes = 16 << 10
	// restoreRequestsPerHour is for each account.
	restoreRequestsPerHour = 60
)

var restoreKinds = map[string]bool{
	restoreKindRestore: true, restoreKindBulkDownload: true, restoreKindCopyOut: true,
	restoreKindPasswordKey: true,
}

// restoreRequestView is what approvers and the requester see of a request. Details
// stay opaque: they are base64 that only the team's devices can open.
type restoreRequestView struct {
	ID              string     `json:"id"`
	BackupID        string     `json:"backupId"`
	Kind            string     `json:"kind"`
	Details         string     `json:"details"`
	Status          string     `json:"status"`
	RequesterUserID string     `json:"requesterUserId"`
	RequesterEmail  string     `json:"requesterEmail"`
	RequestedAt     time.Time  `json:"requestedAt"`
	Lifetime        string     `json:"lifetime,omitempty"`
	GrantExpiresAt  *time.Time `json:"grantExpiresAt"`
	Consumed        bool       `json:"consumed"`
}

func (s *SyncServer) registerWorkspaceRestoreRoutes(mux *http.ServeMux) {
	mux.HandleFunc("GET /api/v1/workspaces/{id}/restore-approvers", s.corsMiddleware(s.requireAuth(s.handleRestoreApprovers)))
	mux.HandleFunc("POST /api/v1/workspaces/{id}/restore-requests", s.corsMiddleware(s.requireAuth(s.handleCreateRestoreRequest)))
	mux.HandleFunc("GET /api/v1/workspaces/{id}/restore-requests", s.corsMiddleware(s.requireAuth(s.handleListRestoreRequests)))
	mux.HandleFunc("GET /api/v1/workspaces/{id}/restore-requests/{requestId}", s.corsMiddleware(s.requireAuth(s.handleGetRestoreRequest)))
	mux.HandleFunc("POST /api/v1/workspaces/{id}/restore-requests/{requestId}/approve", s.corsMiddleware(s.requireAuth(s.handleApproveRestoreRequest)))
	mux.HandleFunc("POST /api/v1/workspaces/{id}/restore-requests/{requestId}/deny", s.corsMiddleware(s.requireAuth(s.handleDenyRestoreRequest)))
	mux.HandleFunc("POST /api/v1/workspaces/{id}/restore-requests/{requestId}/use", s.corsMiddleware(s.requireAuth(s.handleUseRestoreGrant)))
}

// restoreApprover reports whether the caller is one of the approvers the policy names.
func restoreApprover(access *workspaceAccess) bool {
	return accountContainsString(access.policy.RestoreApproval.ApproverIDs, access.user.ID)
}

func (s *SyncServer) restoreRequestViewOf(row WorkspaceRestoreRequest) restoreRequestView {
	var requester User
	email := ""
	if err := s.db.First(&requester, "id = ?", row.RequesterID).Error; err == nil {
		email = requester.Email
	}
	return restoreRequestView{
		ID:              row.ID,
		BackupID:        row.BackupID,
		Kind:            row.Kind,
		Details:         row.Details,
		Status:          row.Status,
		RequesterUserID: row.RequesterID,
		RequesterEmail:  email,
		RequestedAt:     row.CreatedAt,
		Lifetime:        row.Lifetime,
		GrantExpiresAt:  row.GrantExpiresAt,
		Consumed:        row.Consumed,
	}
}

// loadRestoreRequest returns a request of the workspace, or false when it does not exist.
func (s *SyncServer) loadRestoreRequest(workspaceID, requestID string) (WorkspaceRestoreRequest, bool, error) {
	var row WorkspaceRestoreRequest
	err := s.db.First(&row, "id = ? AND workspace_id = ?", requestID, workspaceID).Error
	if errors.Is(err, gorm.ErrRecordNotFound) {
		return row, false, nil
	}
	return row, err == nil, err
}

// handleCreateRestoreRequest files a request for a restore, a bulk download or a
// copy out. It is only needed when the policy requires approval.
func (s *SyncServer) handleCreateRestoreRequest(w http.ResponseWriter, r *http.Request) {
	access, ok := s.workspaceAccessFor(w, r, permRestore)
	if !ok {
		return
	}
	var req struct {
		BackupID string `json:"backupId"`
		Kind     string `json:"kind"`
		Details  string `json:"details"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "Invalid request")
		return
	}
	backupID := strings.TrimSpace(req.BackupID)
	if backupID == "" || len(backupID) > maxRestoreBackupIDLen {
		accountWriteError(w, http.StatusBadRequest, "backup_invalid", "backupId must be 1 to 64 characters")
		return
	}
	if !restoreKinds[req.Kind] {
		accountWriteError(w, http.StatusBadRequest, "kind_invalid", "kind must be restore, bulk_download, copy_out or password_key")
		return
	}
	if req.Details != "" {
		raw, err := base64.StdEncoding.DecodeString(req.Details)
		if err != nil || len(raw) > maxRestoreDetailBytes {
			accountWriteError(w, http.StatusBadRequest, "details_invalid", "details must be base64 of 16 KiB at most")
			return
		}
	}
	if !access.policy.RestoreApproval.Required {
		accountWriteError(w, http.StatusConflict, "approval_not_required", "This workspace does not require restore approval")
		return
	}

	if !s.accountCheckRateLimit("restore-request:"+access.user.ID, restoreRequestsPerHour, time.Hour) {
		accountWriteError(w, http.StatusTooManyRequests, "rate_limited", "Too many requests")
		return
	}

	now := time.Now()
	row := WorkspaceRestoreRequest{
		ID:          uuid.NewString(),
		WorkspaceID: access.workspace.ID,
		RequesterID: access.user.ID,
		BackupID:    backupID,
		Kind:        req.Kind,
		Details:     req.Details,
		Status:      restoreStatusPending,
		CreatedAt:   now,
		UpdatedAt:   now,
	}
	if err := s.db.Create(&row).Error; err != nil {
		accountWriteError(w, http.StatusInternalServerError, "restore_request_failed", "Failed to create restore request")
		return
	}
	s.logAction(access.user.ID, "restore_requested", "Asked for restore approval")
	accountWriteJSON(w, http.StatusCreated, map[string]any{"request": s.restoreRequestViewOf(row)})
}

// handleListRestoreRequests lists the pending requests for the approvers. Anyone
// else gets an empty list, so the list does not show who the approvers are.
func (s *SyncServer) handleListRestoreRequests(w http.ResponseWriter, r *http.Request) {
	access, ok := s.workspaceAccessFor(w, r, "")
	if !ok {
		return
	}
	views := make([]restoreRequestView, 0)
	if restoreApprover(access) {
		var rows []WorkspaceRestoreRequest
		if err := s.db.Where("workspace_id = ? AND status = ?", access.workspace.ID, restoreStatusPending).
			Order("created_at ASC").Find(&rows).Error; err != nil {
			accountWriteError(w, http.StatusInternalServerError, "restore_request_read_failed", "Failed to read restore requests")
			return
		}
		for _, row := range rows {
			views = append(views, s.restoreRequestViewOf(row))
		}
	}
	accountWriteJSON(w, http.StatusOK, map[string]any{"requests": views})
}

// handleGetRestoreRequest shows one request to its requester and to the approvers.
func (s *SyncServer) handleGetRestoreRequest(w http.ResponseWriter, r *http.Request) {
	access, ok := s.workspaceAccessFor(w, r, "")
	if !ok {
		return
	}
	row, found, err := s.loadRestoreRequest(access.workspace.ID, r.PathValue("requestId"))
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "restore_request_read_failed", "Failed to read restore request")
		return
	}
	if !found || (row.RequesterID != access.user.ID && !restoreApprover(access)) {
		accountWriteError(w, http.StatusNotFound, "request_not_found", "Restore request not found")
		return
	}
	accountWriteJSON(w, http.StatusOK, map[string]any{"request": s.restoreRequestViewOf(row)})
}

// answerRestoreRequest approves or denies a pending request. Only a named approver
// may answer, and never a request the caller filed.
func (s *SyncServer) answerRestoreRequest(w http.ResponseWriter, r *http.Request, approve bool) {
	access, ok := s.workspaceAccessFor(w, r, "")
	if !ok {
		return
	}
	if !restoreApprover(access) {
		accountWriteError(w, http.StatusForbidden, "approver_required", "Only the named approvers can answer this request")
		return
	}
	row, found, err := s.loadRestoreRequest(access.workspace.ID, r.PathValue("requestId"))
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "restore_request_read_failed", "Failed to read restore request")
		return
	}
	if !found {
		accountWriteError(w, http.StatusNotFound, "request_not_found", "Restore request not found")
		return
	}
	if row.RequesterID == access.user.ID {
		accountWriteError(w, http.StatusForbidden, "cannot_approve_own_request", "You cannot answer your own restore request")
		return
	}
	if row.Status != restoreStatusPending {
		accountWriteError(w, http.StatusConflict, "request_resolved", "This request has already been answered")
		return
	}

	now := time.Now()
	updates := map[string]any{
		"status":      restoreStatusDenied,
		"answered_by": access.user.ID,
		"answered_at": now,
	}
	if approve {
		lifetime := access.policy.RestoreApproval.Lifetime
		updates["status"] = restoreStatusApproved
		updates["lifetime"] = lifetime
		switch lifetime {
		case "24h":
			expires := now.Add(24 * time.Hour)
			updates["grant_expires_at"] = expires
		case "7d":
			expires := now.Add(7 * 24 * time.Hour)
			updates["grant_expires_at"] = expires
		}
	}
	result := s.db.Model(&WorkspaceRestoreRequest{}).
		Where("id = ? AND status = ?", row.ID, restoreStatusPending).
		Updates(updates)
	if result.Error != nil {
		accountWriteError(w, http.StatusInternalServerError, "restore_request_write_failed", "Failed to answer restore request")
		return
	}
	if result.RowsAffected != 1 {
		accountWriteError(w, http.StatusConflict, "request_resolved", "This request has already been answered")
		return
	}
	row, _, err = s.loadRestoreRequest(access.workspace.ID, row.ID)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "restore_request_read_failed", "Failed to read restore request")
		return
	}
	s.logAction(access.user.ID, "restore_answered", "Answered a restore request")
	accountWriteJSON(w, http.StatusOK, map[string]any{"request": s.restoreRequestViewOf(row)})
}

func (s *SyncServer) handleApproveRestoreRequest(w http.ResponseWriter, r *http.Request) {
	s.answerRestoreRequest(w, r, true)
}

func (s *SyncServer) handleDenyRestoreRequest(w http.ResponseWriter, r *http.Request) {
	s.answerRestoreRequest(w, r, false)
}

// handleUseRestoreGrant is the requester's check before a restore. A one-use grant
// is consumed by this call; the other lifetimes last until they expire.
func (s *SyncServer) handleUseRestoreGrant(w http.ResponseWriter, r *http.Request) {
	access, ok := s.workspaceAccessFor(w, r, permRestore)
	if !ok {
		return
	}
	row, found, err := s.loadRestoreRequest(access.workspace.ID, r.PathValue("requestId"))
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "restore_request_read_failed", "Failed to read restore request")
		return
	}
	if !found || row.RequesterID != access.user.ID {
		accountWriteError(w, http.StatusNotFound, "request_not_found", "Restore request not found")
		return
	}
	switch row.Status {
	case restoreStatusPending:
		accountWriteError(w, http.StatusConflict, "request_pending", "This request has not been approved yet")
		return
	case restoreStatusDenied:
		accountWriteError(w, http.StatusForbidden, "request_denied", "This request was denied")
		return
	}
	if row.GrantExpiresAt != nil && time.Now().After(*row.GrantExpiresAt) {
		accountWriteError(w, http.StatusGone, "grant_expired", "This approval has expired. Ask for a new one.")
		return
	}
	if row.Lifetime == restoreLifetimeOneUse {
		if row.Consumed {
			accountWriteError(w, http.StatusConflict, "grant_used", "This one-time approval was already used")
			return
		}
		result := s.db.Model(&WorkspaceRestoreRequest{}).
			Where("id = ? AND consumed = ?", row.ID, false).
			Update("consumed", true)
		if result.Error != nil {
			accountWriteError(w, http.StatusInternalServerError, "restore_request_write_failed", "Failed to use approval")
			return
		}
		if result.RowsAffected != 1 {
			accountWriteError(w, http.StatusConflict, "grant_used", "This one-time approval was already used")
			return
		}
	}
	s.logAction(access.user.ID, "restore_grant_used", "Used a restore approval")
	accountWriteJSON(w, http.StatusOK, map[string]any{"success": true, "lifetime": row.Lifetime})
}

// restoreApproverView is one approver a member seals restore request details for.
type restoreApproverView struct {
	UserID           string `json:"userId"`
	Email            string `json:"email"`
	AccountPublicKey string `json:"accountPublicKey"`
}

// handleRestoreApprovers lists the approvers named in the policy, for members who
// may restore. Empty when restore approval is off. Only approvers who are still
// active members are listed. required tells an empty list with approval on (all
// approvers left, so nobody can approve) apart from approval being off.
func (s *SyncServer) handleRestoreApprovers(w http.ResponseWriter, r *http.Request) {
	access, ok := s.workspaceAccessFor(w, r, permRestore)
	if !ok {
		return
	}
	approvers := make([]restoreApproverView, 0)
	if access.policy.RestoreApproval.Required {
		for _, id := range access.policy.RestoreApproval.ApproverIDs {
			member, found, err := s.loadWorkspaceMembership(access.workspace.ID, id)
			if err != nil {
				accountWriteError(w, http.StatusInternalServerError, "workspace_read_failed", "Failed to read approvers")
				return
			}
			if !found || member.Status != workspaceStatusActive {
				continue
			}
			var approver User
			if err := s.db.First(&approver, "id = ?", id).Error; err != nil {
				continue
			}
			publicKey, err := accountPublicKeyFor(s.db, id)
			if err != nil {
				accountWriteError(w, http.StatusInternalServerError, "workspace_read_failed", "Failed to read approvers")
				return
			}
			approvers = append(approvers, restoreApproverView{
				UserID:           id,
				Email:            approver.Email,
				AccountPublicKey: publicKey,
			})
		}
	}
	accountWriteJSON(w, http.StatusOK, map[string]any{
		"approvers": approvers,
		"required":  access.policy.RestoreApproval.Required,
	})
}
