package main

import (
	"encoding/json"
	"errors"
	"net/http"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"
)

const (
	// Replaced workspace bundles kept: the newest ones, and the first one of each of
	// the last days. The first of a day is the state before anything that day changed
	// it, so a burst of bad writes cannot push the last good bundle out.
	workspaceArchiveNewest = 10
	workspaceArchiveDays   = 30
)

var (
	errWorkspaceBundleConflict = errors.New("workspace bundle generation conflict")
	errTeamKeyChanged          = errors.New("team key generation changed")
	errTeamKeyChangeNotNeeded  = errors.New("no team key change is needed")
	errTeamCopiesMismatch      = errors.New("team key copies do not match the members")
	errTeamMemberGone          = errors.New("workspace member not found")
	errTeamMemberPending       = errors.New("workspace member waits for approval")
	errTeamMemberKeyMissing    = errors.New("workspace member has no account key")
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
	// KeyGeneration is the team key inside the copy. Older apps send none.
	KeyGeneration int64 `json:"keyGeneration"`
}

func (s *SyncServer) registerWorkspaceKeyRoutes(mux *http.ServeMux) {
	mux.HandleFunc("GET /api/v1/workspaces/{id}/keys", s.corsMiddleware(s.requireAuth(s.handleGetWorkspaceKeys)))
	mux.HandleFunc("PUT /api/v1/workspaces/{id}/keys", s.corsMiddleware(s.requireAuth(s.handlePutWorkspaceBundle)))
	mux.HandleFunc("PUT /api/v1/workspaces/{id}/keys/copies", s.corsMiddleware(s.requireAuth(s.handlePutWorkspaceCopy)))
	mux.HandleFunc("GET /api/v1/workspaces/{id}/keys/waiting", s.corsMiddleware(s.requireAuth(s.handleWaitingWorkspaceKeys)))
	mux.HandleFunc("POST /api/v1/workspaces/{id}/keys/rotate", s.corsMiddleware(s.requireAuth(s.handleRotateWorkspaceKeys)))
}

// archiveWorkspaceBundle keeps a bundle that is about to be replaced. When the team
// key changes too, its copies are kept with it, so members can still open it.
func archiveWorkspaceBundle(tx *gorm.DB, bundle WorkspaceBundle, keyChanges bool, replacedBy string, now time.Time) error {
	copies := ""
	if keyChanges {
		var rows []WorkspaceKeyCopy
		if err := tx.Where("workspace_id = ?", bundle.WorkspaceID).Find(&rows).Error; err != nil {
			return err
		}
		kept := make([]workspaceCopyInput, 0, len(rows))
		for _, row := range rows {
			kept = append(kept, workspaceCopyInput{UserID: row.UserID, WrappedKey: row.WrappedKey, KeyGeneration: row.KeyGeneration})
		}
		raw, err := json.Marshal(kept)
		if err != nil {
			return err
		}
		copies = string(raw)
	}
	if err := tx.Create(&WorkspaceBundleArchive{
		ID:            uuid.NewString(),
		WorkspaceID:   bundle.WorkspaceID,
		Ciphertext:    bundle.Ciphertext,
		Generation:    bundle.Generation,
		KeyGeneration: bundle.KeyGeneration,
		Copies:        copies,
		ReplacedBy:    replacedBy,
		ArchivedAt:    now,
	}).Error; err != nil {
		return err
	}

	var rows []WorkspaceBundleArchive
	if err := tx.Select("id", "archived_at").Where("workspace_id = ?", bundle.WorkspaceID).
		Order("generation ASC").Find(&rows).Error; err != nil {
		return err
	}
	days := map[string]bool{}
	var drop []string
	for i, row := range rows {
		day := row.ArchivedAt.UTC().Format(time.DateOnly)
		first := !days[day] && row.ArchivedAt.After(now.AddDate(0, 0, -workspaceArchiveDays))
		days[day] = true
		if !first && i < len(rows)-workspaceArchiveNewest {
			drop = append(drop, row.ID)
		}
	}
	if len(drop) == 0 {
		return nil
	}
	return tx.Delete(&WorkspaceBundleArchive{}, "id IN ?", drop).Error
}

// storeWorkspaceBundle replaces the workspace bundle only when expected is the
// stored generation. A first write creates it. The replaced bundle is archived. It
// returns the generation after the call and whether the write was refused.
func (s *SyncServer) storeWorkspaceBundle(tx *gorm.DB, workspaceID, userID string, expected int64, ciphertext []byte, keyGeneration int64) (int64, bool, error) {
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
	if err := archiveWorkspaceBundle(tx, current, keyGeneration != current.KeyGeneration, userID, time.Now()); err != nil {
		return 0, false, err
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
	if !s.accountCheckRateLimit("key-write:ip:"+accountRateKey(r), s.keyWriteLimit(), time.Minute) {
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
	var workspace Workspace
	err := s.db.Transaction(func(tx *gorm.DB) error {
		var err error
		if workspace, err = lockWorkspace(tx, access.workspace.ID); err != nil {
			return err
		}
		generation, conflict, err = s.storeWorkspaceBundle(tx, workspace.ID, access.user.ID, req.Generation, req.Ciphertext, workspace.KeyGeneration)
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
	s.logAction(access.user.ID, "workspace_bundle_write", "Updated workspace bundle")
	accountWriteJSON(w, http.StatusOK, map[string]any{
		"success":       true,
		"generation":    generation,
		"keyGeneration": workspace.KeyGeneration,
	})
}

// writeKeyGenerationConflict answers a write made with an older team key.
func writeKeyGenerationConflict(w http.ResponseWriter) {
	accountWriteError(w, http.StatusConflict, "key_generation_conflict", "The team key changed; reload and try again")
}

// handlePutWorkspaceCopy hands out one member's team key copy (see
// workspaceKeyHandoutAccess for who may). The target must be invited or active, and
// must already have an account public key to lock the copy to. The copy names the
// team key it carries; a copy of an older key is refused. Only a member who can
// manage members may replace somebody else's current copy: for anybody else the call
// succeeds and leaves it as it is, because another device was faster.
func (s *SyncServer) handlePutWorkspaceCopy(w http.ResponseWriter, r *http.Request) {
	if !s.accountCheckRateLimit("key-write:ip:"+accountRateKey(r), s.keyWriteLimit(), time.Minute) {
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
	var workspace Workspace
	stored := false
	err := s.db.Transaction(func(tx *gorm.DB) error {
		var err error
		if workspace, err = lockWorkspace(tx, access.workspace.ID); err != nil {
			return err
		}
		target, found, err := loadWorkspaceMembershipFrom(tx, workspace.ID, req.UserID)
		if err != nil {
			return err
		}
		if !found {
			return errTeamMemberGone
		}
		if target.Status == workspaceStatusPending {
			return errTeamMemberPending
		}
		publicKey, err := accountPublicKeyFor(tx, target.UserID)
		if err != nil {
			return err
		}
		if publicKey == "" {
			return errTeamMemberKeyMissing
		}
		if req.KeyGeneration != 0 && req.KeyGeneration != workspace.KeyGeneration {
			return errTeamKeyChanged
		}
		if target.UserID != access.user.ID && !access.permissions[permManageMembers] {
			var current int64
			if err := tx.Model(&WorkspaceKeyCopy{}).
				Where("workspace_id = ? AND user_id = ? AND key_generation = ?", workspace.ID, target.UserID, workspace.KeyGeneration).
				Count(&current).Error; err != nil {
				return err
			}
			if current > 0 {
				return nil
			}
		}
		stored = true
		return s.upsertWorkspaceCopy(tx, workspace.ID, target.UserID, access.user.ID, workspace.KeyGeneration, wrapped)
	})
	switch {
	case errors.Is(err, errTeamMemberGone):
		accountWriteError(w, http.StatusNotFound, "member_not_found", "Member not found")
		return
	case errors.Is(err, errTeamMemberPending):
		accountWriteError(w, http.StatusConflict, "approval_pending", "Approve this member before giving them the team key")
		return
	case errors.Is(err, errTeamMemberKeyMissing):
		accountWriteError(w, http.StatusConflict, "member_key_missing", "This member has no account key yet")
		return
	case errors.Is(err, errTeamKeyChanged):
		writeKeyGenerationConflict(w)
		return
	case err != nil:
		accountWriteError(w, http.StatusInternalServerError, "copy_write_failed", "Failed to save team key copy")
		return
	}
	if stored {
		s.logAction(access.user.ID, "workspace_copy_write", "Gave a member the team key")
	}
	accountWriteJSON(w, http.StatusOK, map[string]any{
		"success":       true,
		"userId":        req.UserID,
		"keyGeneration": workspace.KeyGeneration,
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

// teamKeyHolders lists the members who get a copy at a team key change: the active and
// the invited ones who have an account key. Somebody without one gets a copy through
// the waiting list once they have it, so they never hold up the change. A member who
// waits for approval gets a copy after it.
func teamKeyHolders(tx *gorm.DB, workspaceID string) (map[string]bool, error) {
	var members []WorkspaceMember
	if err := tx.Where("workspace_id = ? AND status IN ?", workspaceID,
		[]string{workspaceStatusInvited, workspaceStatusActive}).Find(&members).Error; err != nil {
		return nil, err
	}
	holders := make(map[string]bool, len(members))
	for _, member := range members {
		publicKey, err := accountPublicKeyFor(tx, member.UserID)
		if err != nil {
			return nil, err
		}
		if publicKey != "" {
			holders[member.UserID] = true
		}
	}
	return holders, nil
}

// handleRotateWorkspaceKeys starts a new team key generation. It replaces the
// workspace bundle and the copy of every member in teamKeyHolders in one
// transaction, and keeps the replaced ones in the archive. Without manage members it
// runs only when a member left or was removed (keyChangeNeeded), so an ordinary
// member cannot replace the team's keys at will.
func (s *SyncServer) handleRotateWorkspaceKeys(w http.ResponseWriter, r *http.Request) {
	if !s.accountCheckRateLimit("key-write:ip:"+accountRateKey(r), s.keyWriteLimit(), time.Minute) {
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

	wrapped := make(map[string]string, len(req.Copies))
	for _, copyInput := range req.Copies {
		value, valid := decodeWrappedKey(copyInput.WrappedKey)
		if !valid || wrapped[copyInput.UserID] != "" {
			writeCopiesMismatch(w)
			return
		}
		wrapped[copyInput.UserID] = value
	}

	newGeneration := access.workspace.KeyGeneration + 1
	var bundleGeneration int64
	// Members are read inside the transaction: somebody removed meanwhile must not get
	// a copy of the new key.
	err := s.db.Transaction(func(tx *gorm.DB) error {
		workspace, err := lockWorkspace(tx, access.workspace.ID)
		if err != nil {
			return err
		}
		if workspace.KeyGeneration != access.workspace.KeyGeneration {
			return errTeamKeyChanged
		}
		if !workspace.KeyChangeNeeded && !access.permissions[permManageMembers] {
			return errTeamKeyChangeNotNeeded
		}
		holders, err := teamKeyHolders(tx, workspace.ID)
		if err != nil {
			return err
		}
		for userID := range wrapped {
			if !holders[userID] {
				return errTeamCopiesMismatch
			}
		}
		if len(wrapped) != len(holders) {
			return errTeamCopiesMismatch
		}
		generation, conflict, err := s.storeWorkspaceBundle(tx, workspace.ID, access.user.ID, req.Bundle.Generation, req.Bundle.Ciphertext, newGeneration)
		if err != nil {
			return err
		}
		bundleGeneration = generation
		if conflict {
			return errWorkspaceBundleConflict
		}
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
		writeKeyGenerationConflict(w)
		return
	}
	if errors.Is(err, errTeamKeyChangeNotNeeded) {
		accountWriteError(w, http.StatusForbidden, "permission_denied", "Your role does not allow this")
		return
	}
	if errors.Is(err, errTeamCopiesMismatch) {
		writeCopiesMismatch(w)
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
	s.logAction(access.user.ID, "workspace_key_rotated", "Changed the team key")
	accountWriteJSON(w, http.StatusOK, map[string]any{
		"success":       true,
		"generation":    bundleGeneration,
		"keyGeneration": newGeneration,
	})
}

func writeCopiesMismatch(w http.ResponseWriter) {
	accountWriteError(w, http.StatusBadRequest, "copies_mismatch", "Send one valid copy for each remaining member and no others")
}
