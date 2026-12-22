package main

import (
	"encoding/json"
	"errors"
	"net/http"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"
)

var (
	errWorkspaceBundleConflict = errors.New("workspace bundle generation conflict")
	errTeamKeyChanged          = errors.New("team key generation changed")
)

type workspaceBundleView struct {
	Generation    int64  `json:"generation"`
	KeyGeneration int64  `json:"keyGeneration"`
	Ciphertext    []byte `json:"ciphertext"`
}

type workspaceCopyView struct {
	KeyGeneration int64  `json:"keyGeneration"`
	WrappedKey    string `json:"wrappedKey"`
}

// workspaceCopyInput is one team key copy sent by a team device.
type workspaceCopyInput struct {
	UserID     string `json:"userId"`
	WrappedKey string `json:"wrappedKey"`
}

func (s *SyncServer) registerWorkspaceKeyRoutes(mux *http.ServeMux) {
	mux.HandleFunc("GET /api/v1/workspaces/{id}/keys", s.corsMiddleware(s.requireAuth(s.handleGetWorkspaceKeys)))
	mux.HandleFunc("PUT /api/v1/workspaces/{id}/keys", s.corsMiddleware(s.requireAuth(s.handlePutWorkspaceBundle)))
	mux.HandleFunc("PUT /api/v1/workspaces/{id}/keys/copies", s.corsMiddleware(s.requireAuth(s.handlePutWorkspaceCopy)))
	mux.HandleFunc("GET /api/v1/workspaces/{id}/keys/waiting", s.corsMiddleware(s.requireAuth(s.handleWaitingWorkspaceKeys)))
	mux.HandleFunc("POST /api/v1/workspaces/{id}/keys/rotate", s.corsMiddleware(s.requireAuth(s.handleRotateWorkspaceKeys)))
}

// storeWorkspaceBundle replaces the workspace bundle only when expected is the
// stored generation. A first write creates it. It returns the generation after the
// call and whether the write was refused.
func (s *SyncServer) storeWorkspaceBundle(tx *gorm.DB, workspaceID string, expected int64, ciphertext []byte, keyGeneration int64) (int64, bool, error) {
	var current WorkspaceBundle
	err := tx.First(&current, "workspace_id = ?", workspaceID).Error
	if errors.Is(err, gorm.ErrRecordNotFound) {
		if expected != 0 {
			return 0, true, nil
		}
		row := WorkspaceBundle{
			ID:            uuid.NewString(),
			WorkspaceID:   workspaceID,
			Ciphertext:    ciphertext,
			Generation:    1,
			KeyGeneration: keyGeneration,
		}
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
	result := tx.Model(&WorkspaceBundle{}).
		Where("workspace_id = ? AND generation = ?", workspaceID, expected).
		Updates(map[string]any{
			"ciphertext":     ciphertext,
			"generation":     expected + 1,
			"key_generation": keyGeneration,
		})
	if result.Error != nil {
		return 0, false, result.Error
	}
	if result.RowsAffected != 1 {
		var latest WorkspaceBundle
		if err := tx.First(&latest, "workspace_id = ?", workspaceID).Error; err != nil {
			return 0, false, err
		}
		return latest.Generation, true, nil
	}
	return expected + 1, false, nil
}

// upsertWorkspaceCopy replaces a member's team key copy or adds it.
func (s *SyncServer) upsertWorkspaceCopy(tx *gorm.DB, workspaceID, userID, createdBy string, keyGeneration int64, wrappedKey string) error {
	var existing WorkspaceKeyCopy
	err := tx.First(&existing, "workspace_id = ? AND user_id = ?", workspaceID, userID).Error
	if errors.Is(err, gorm.ErrRecordNotFound) {
		return tx.Create(&WorkspaceKeyCopy{
			ID:            uuid.NewString(),
			WorkspaceID:   workspaceID,
			UserID:        userID,
			KeyGeneration: keyGeneration,
			WrappedKey:    wrappedKey,
			CreatedBy:     createdBy,
		}).Error
	}
	if err != nil {
		return err
	}
	return tx.Model(&existing).Updates(map[string]any{
		"key_generation": keyGeneration,
		"wrapped_key":    wrappedKey,
		"created_by":     createdBy,
	}).Error
}

func (s *SyncServer) handleGetWorkspaceKeys(w http.ResponseWriter, r *http.Request) {
	access, ok := s.workspaceAccessFor(w, r, "")
	if !ok {
		return
	}
	var bundle *workspaceBundleView
	var row WorkspaceBundle
	switch err := s.db.First(&row, "workspace_id = ?", access.workspace.ID).Error; {
	case err == nil:
		bundle = &workspaceBundleView{Generation: row.Generation, KeyGeneration: row.KeyGeneration, Ciphertext: row.Ciphertext}
	case errors.Is(err, gorm.ErrRecordNotFound):
	default:
		accountWriteError(w, http.StatusInternalServerError, "bundle_read_failed", "Failed to read workspace bundle")
		return
	}

	var copyView *workspaceCopyView
	var copyRow WorkspaceKeyCopy
	switch err := s.db.First(&copyRow, "workspace_id = ? AND user_id = ?", access.workspace.ID, access.user.ID).Error; {
	case err == nil:
		copyView = &workspaceCopyView{KeyGeneration: copyRow.KeyGeneration, WrappedKey: copyRow.WrappedKey}
	case errors.Is(err, gorm.ErrRecordNotFound):
	default:
		accountWriteError(w, http.StatusInternalServerError, "copy_read_failed", "Failed to read team key copy")
		return
	}
	accountWriteJSON(w, http.StatusOK, map[string]any{"bundle": bundle, "copy": copyView})
}

// handlePutWorkspaceBundle writes the workspace bundle by compare-and-set. Any
// member who can create backups or manage members may write it.
func (s *SyncServer) handlePutWorkspaceBundle(w http.ResponseWriter, r *http.Request) {
	if !s.accountCheckRateLimit("key-write:ip:"+accountClientIP(r), s.keyWriteLimit(), time.Minute) {
		accountWriteError(w, http.StatusTooManyRequests, "rate_limited", "Too many requests")
		return
	}
	access, ok := s.workspaceAccessFor(w, r, "")
	if !ok {
		return
	}
	if !access.permissions[permCreateBackup] && !access.permissions[permManageMembers] {
		accountWriteError(w, http.StatusForbidden, "permission_denied", "Your role does not allow this")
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

	var generation int64
	var conflict bool
	err := s.db.Transaction(func(tx *gorm.DB) error {
		var err error
		generation, conflict, err = s.storeWorkspaceBundle(tx, access.workspace.ID, req.Generation, req.Ciphertext, access.workspace.KeyGeneration)
		return err
	})
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "bundle_write_failed", "Failed to save workspace bundle")
		return
	}
	if conflict {
		accountWriteJSON(w, http.StatusConflict, map[string]any{
			"error":      "Workspace bundle changed; reload it and try again",
			"code":       "generation_conflict",
			"generation": generation,
		})
		return
	}
	s.logAction(access.user.ID, accountClientIP(r), "workspace_bundle_write", "Updated workspace bundle")
	accountWriteJSON(w, http.StatusOK, map[string]any{
		"success":       true,
		"generation":    generation,
		"keyGeneration": access.workspace.KeyGeneration,
	})
}

// handlePutWorkspaceCopy hands out one member's team key copy. Only a member who
// can manage members may do it. The target must be invited or active, and must
// already have an account public key to lock the copy to.
func (s *SyncServer) handlePutWorkspaceCopy(w http.ResponseWriter, r *http.Request) {
	if !s.accountCheckRateLimit("key-write:ip:"+accountClientIP(r), s.keyWriteLimit(), time.Minute) {
		accountWriteError(w, http.StatusTooManyRequests, "rate_limited", "Too many requests")
		return
	}
	access, ok := s.workspaceKeyHandoutAccess(w, r)
	if !ok {
		return
	}
	var req workspaceCopyInput
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil || req.UserID == "" {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "userId and wrappedKey are required")
		return
	}
	wrapped, valid := decodeWrappedKey(req.WrappedKey)
	if !valid {
		accountWriteError(w, http.StatusBadRequest, "wrapped_key_invalid", "wrappedKey must be base64 of 1 to 1024 bytes")
		return
	}
	target, found, err := s.loadWorkspaceMembership(access.workspace.ID, req.UserID)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "workspace_read_failed", "Failed to read members")
		return
	}
	if !found {
		accountWriteError(w, http.StatusNotFound, "member_not_found", "Member not found")
		return
	}
	if target.Status == workspaceStatusPending {
		accountWriteError(w, http.StatusConflict, "approval_pending", "Approve this member before giving them the team key")
		return
	}
	if s.accountPublicKeyFor(target.UserID) == "" {
		accountWriteError(w, http.StatusConflict, "member_key_missing", "This member has no account key yet")
		return
	}

	err = s.db.Transaction(func(tx *gorm.DB) error {
		return s.upsertWorkspaceCopy(tx, access.workspace.ID, target.UserID, access.user.ID, access.workspace.KeyGeneration, wrapped)
	})
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "copy_write_failed", "Failed to save team key copy")
		return
	}
	s.logAction(access.user.ID, accountClientIP(r), "workspace_copy_write", "Gave a member the team key")
	accountWriteJSON(w, http.StatusOK, map[string]any{
		"success":       true,
		"userId":        target.UserID,
		"keyGeneration": access.workspace.KeyGeneration,
	})
}

// handleWaitingWorkspaceKeys lists the members who have no team key yet. Team
// devices use it to hand out copies; see workspaceKeyHandoutAccess.
func (s *SyncServer) handleWaitingWorkspaceKeys(w http.ResponseWriter, r *http.Request) {
	access, ok := s.workspaceKeyHandoutAccess(w, r)
	if !ok {
		return
	}
	views, err := s.workspaceMemberViews(access.workspace.ID)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "workspace_read_failed", "Failed to read members")
		return
	}
	waiting := make([]workspaceMemberView, 0)
	for _, view := range views {
		if view.HasTeamKey || view.Status == workspaceStatusPending {
			continue
		}
		waiting = append(waiting, view)
	}
	accountWriteJSON(w, http.StatusOK, map[string]any{"members": waiting})
}

// handleRotateWorkspaceKeys starts a new team key generation. It replaces the
// workspace bundle and every remaining member's copy in one transaction. Remaining
// members are the active ones and the invited ones that already have an account
// key; an invited person without one gets a copy when they join. A pending member
// gets a copy after approval.
func (s *SyncServer) handleRotateWorkspaceKeys(w http.ResponseWriter, r *http.Request) {
	if !s.accountCheckRateLimit("key-write:ip:"+accountClientIP(r), s.keyWriteLimit(), time.Minute) {
		accountWriteError(w, http.StatusTooManyRequests, "rate_limited", "Too many requests")
		return
	}
	access, ok := s.workspaceKeyHandoutAccess(w, r)
	if !ok {
		return
	}
	var req struct {
		Bundle struct {
			Ciphertext []byte `json:"ciphertext"`
			Generation int64  `json:"generation"`
		} `json:"bundle"`
		Copies []workspaceCopyInput `json:"copies"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "Invalid request")
		return
	}
	if len(req.Bundle.Ciphertext) == 0 || len(req.Bundle.Ciphertext) > maxKeyBundleBytes {
		accountWriteError(w, http.StatusBadRequest, "bundle_invalid", "ciphertext must be 1 byte to 4 MiB")
		return
	}
	if req.Bundle.Generation < 0 {
		accountWriteError(w, http.StatusBadRequest, "generation_invalid", "generation must be 0 or more")
		return
	}

	var remaining []WorkspaceMember
	if err := s.db.Where("workspace_id = ? AND status IN ?", access.workspace.ID,
		[]string{workspaceStatusInvited, workspaceStatusActive}).Find(&remaining).Error; err != nil {
		accountWriteError(w, http.StatusInternalServerError, "workspace_read_failed", "Failed to read members")
		return
	}
	// Invited people who have no account key yet hold no copy; they get the new key
	// through the hand-out when they join. Active members always need a copy.
	expected := make(map[string]bool, len(remaining))
	for _, member := range remaining {
		if s.accountPublicKeyFor(member.UserID) == "" {
			if member.Status == workspaceStatusActive {
				accountWriteError(w, http.StatusConflict, "member_key_missing", "A remaining member has no account key yet")
				return
			}
			continue
		}
		expected[member.UserID] = true
	}
	wrapped := make(map[string]string, len(req.Copies))
	for _, copyInput := range req.Copies {
		value, valid := decodeWrappedKey(copyInput.WrappedKey)
		if !valid || !expected[copyInput.UserID] || wrapped[copyInput.UserID] != "" {
			accountWriteError(w, http.StatusBadRequest, "copies_mismatch", "Send one valid copy for each remaining member and no others")
			return
		}
		wrapped[copyInput.UserID] = value
	}
	if len(wrapped) != len(expected) {
		accountWriteError(w, http.StatusBadRequest, "copies_mismatch", "Send one valid copy for each remaining member and no others")
		return
	}

	newGeneration := access.workspace.KeyGeneration + 1
	var bundleGeneration int64
	err := s.db.Transaction(func(tx *gorm.DB) error {
		generation, conflict, err := s.storeWorkspaceBundle(tx, access.workspace.ID, req.Bundle.Generation, req.Bundle.Ciphertext, newGeneration)
		if err != nil {
			return err
		}
		if conflict {
			bundleGeneration = generation
			return errWorkspaceBundleConflict
		}
		bundleGeneration = generation
		result := tx.Model(&Workspace{}).
			Where("id = ? AND key_generation = ?", access.workspace.ID, access.workspace.KeyGeneration).
			Updates(map[string]any{"key_generation": newGeneration, "key_change_needed": false})
		if result.Error != nil {
			return result.Error
		}
		if result.RowsAffected != 1 {
			return errTeamKeyChanged
		}
		if err := tx.Delete(&WorkspaceKeyCopy{}, "workspace_id = ?", access.workspace.ID).Error; err != nil {
			return err
		}
		for userID, value := range wrapped {
			if err := s.upsertWorkspaceCopy(tx, access.workspace.ID, userID, access.user.ID, newGeneration, value); err != nil {
				return err
			}
		}
		return nil
	})
	if errors.Is(err, errTeamKeyChanged) {
		accountWriteError(w, http.StatusConflict, "key_generation_conflict", "The team key changed; reload and try again")
		return
	}
	if errors.Is(err, errWorkspaceBundleConflict) {
		accountWriteJSON(w, http.StatusConflict, map[string]any{
			"error":      "Workspace bundle changed; reload it and try again",
			"code":       "generation_conflict",
			"generation": bundleGeneration,
		})
		return
	}
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "key_rotate_failed", "Failed to change the team key")
		return
	}
	s.logAction(access.user.ID, accountClientIP(r), "workspace_key_rotated", "Changed the team key")
	accountWriteJSON(w, http.StatusOK, map[string]any{
		"success":       true,
		"generation":    bundleGeneration,
		"keyGeneration": newGeneration,
	})
}
