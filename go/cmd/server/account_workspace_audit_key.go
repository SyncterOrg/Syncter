package main

import (
	"encoding/base64"
	"encoding/json"
	"errors"
	"net/http"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"
)

// The audit log is sealed to one key pair per workspace. Its private half is locked
// to each reader's account public key, one copy per reader and generation. A reader
// is an active member whose role holds view_audit_log.

var (
	errAuditKeyConflict = errors.New("audit key generation changed")
	errAuditKeyReaders  = errors.New("audit key copies do not match the readers")
)

type auditKeyView struct {
	Generation int64  `json:"generation"`
	PublicKey  string `json:"publicKey"`
}

type auditKeyCopyView struct {
	Generation int64  `json:"generation"`
	WrappedKey string `json:"wrappedKey"`
}

type auditKeyReaderView struct {
	UserID           string `json:"userId"`
	Email            string `json:"email"`
	AccountPublicKey string `json:"accountPublicKey"`
}

func (s *SyncServer) registerWorkspaceAuditKeyRoutes(mux *http.ServeMux) {
	mux.HandleFunc("GET /api/v1/workspaces/{id}/audit-key", s.corsMiddleware(s.requireAuth(s.handleGetAuditKey)))
	mux.HandleFunc("POST /api/v1/workspaces/{id}/audit-key", s.corsMiddleware(s.requireAuth(s.handleCreateAuditKey)))
	mux.HandleFunc("PUT /api/v1/workspaces/{id}/audit-key", s.corsMiddleware(s.requireAuth(s.handleChangeAuditKey)))
	mux.HandleFunc("GET /api/v1/workspaces/{id}/audit-key/copy", s.corsMiddleware(s.requireAuth(s.handleGetAuditKeyCopy)))
	mux.HandleFunc("GET /api/v1/workspaces/{id}/audit-key/waiting", s.corsMiddleware(s.requireAuth(s.handleWaitingAuditKeyReaders)))
	mux.HandleFunc("PUT /api/v1/workspaces/{id}/audit-key/copies", s.corsMiddleware(s.requireAuth(s.handlePutAuditKeyCopy)))
}

// workspaceReaderMembers returns the active members whose role holds view_audit_log.
func (s *SyncServer) workspaceReaderMembers(db *gorm.DB, workspaceID string) ([]WorkspaceMember, error) {
	var members []WorkspaceMember
	if err := db.Where("workspace_id = ? AND status = ?", workspaceID, workspaceStatusActive).Find(&members).Error; err != nil {
		return nil, err
	}
	readers := make([]WorkspaceMember, 0, len(members))
	for _, member := range members {
		reader, err := s.workspaceReader(db, workspaceID, member)
		if err != nil {
			return nil, err
		}
		if reader {
			readers = append(readers, member)
		}
	}
	return readers, nil
}

// upsertAuditKeyCopy replaces a reader's audit key copy or adds it.
func upsertAuditKeyCopy(tx *gorm.DB, workspaceID, userID, createdBy string, generation int64, wrappedKey string) error {
	var existing WorkspaceAuditKeyCopy
	err := tx.First(&existing, "workspace_id = ? AND user_id = ?", workspaceID, userID).Error
	if errors.Is(err, gorm.ErrRecordNotFound) {
		return tx.Create(&WorkspaceAuditKeyCopy{
			ID:          uuid.NewString(),
			WorkspaceID: workspaceID,
			UserID:      userID,
			Generation:  generation,
			WrappedKey:  wrappedKey,
			CreatedBy:   createdBy,
		}).Error
	}
	if err != nil {
		return err
	}
	return tx.Model(&existing).Updates(map[string]any{
		"generation":  generation,
		"wrapped_key": wrappedKey,
		"created_by":  createdBy,
	}).Error
}

// handleGetAuditKey returns the current audit public key. Any active member may read
// it, so the app can seal entries. Generation 0 means there is no audit key yet.
func (s *SyncServer) handleGetAuditKey(w http.ResponseWriter, r *http.Request) {
	access, ok := s.workspaceAccessFor(w, r, "")
	if !ok {
		return
	}
	var key *auditKeyView
	if access.workspace.AuditKeyGeneration > 0 {
		key = &auditKeyView{Generation: access.workspace.AuditKeyGeneration, PublicKey: access.workspace.AuditPublicKey}
	}
	accountWriteJSON(w, http.StatusOK, map[string]any{"auditKey": key})
}

// handleCreateAuditKey makes the first audit key pair. It needs view_audit_log, and
// it runs only while the workspace has no audit key yet.
func (s *SyncServer) handleCreateAuditKey(w http.ResponseWriter, r *http.Request) {
	if !s.accountCheckRateLimit("key-write:ip:"+accountRateKey(r), s.keyWriteLimit(), time.Minute) {
		accountWriteError(w, http.StatusTooManyRequests, "rate_limited", "Too many requests")
		return
	}
	access, ok := s.workspaceAccessFor(w, r, permViewAuditLog)
	if !ok {
		return
	}
	var req struct {
		PublicKey  string `json:"publicKey"`
		WrappedKey string `json:"wrappedKey"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "Invalid request")
		return
	}
	publicKey, valid := auditPublicKeyValid(req.PublicKey)
	if !valid {
		accountWriteError(w, http.StatusBadRequest, "audit_key_invalid", "publicKey must be base64 of 32 bytes")
		return
	}
	wrapped, valid := decodeWrappedKey(req.WrappedKey)
	if !valid {
		accountWriteError(w, http.StatusBadRequest, "wrapped_key_invalid", "wrappedKey must be base64 of 1 to 1024 bytes")
		return
	}

	err := s.db.Transaction(func(tx *gorm.DB) error {
		result := tx.Model(&Workspace{}).
			Where("id = ? AND audit_key_generation = ?", access.workspace.ID, 0).
			Updates(map[string]any{"audit_key_generation": 1, "audit_public_key": publicKey})
		if result.Error != nil {
			return result.Error
		}
		if result.RowsAffected != 1 {
			return errAuditKeyConflict
		}
		return upsertAuditKeyCopy(tx, access.workspace.ID, access.user.ID, access.user.ID, 1, wrapped)
	})
	if errors.Is(err, errAuditKeyConflict) {
		s.writeAuditKeyConflict(w, access.workspace.ID)
		return
	}
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "audit_key_write_failed", "Failed to create the audit key")
		return
	}
	s.logAction(access.user.ID, "workspace_audit_key_created", "Created the audit key")
	accountWriteJSON(w, http.StatusOK, map[string]any{"success": true, "generation": 1})
}

// handleChangeAuditKey replaces the audit key pair. It removes every old copy and
// writes one new copy per current reader, in one transaction. A reader without an
// account key gets a copy later, through the waiting list. The generation must match
// the stored one (compare-and-set). It clears the audit key change flag.
func (s *SyncServer) handleChangeAuditKey(w http.ResponseWriter, r *http.Request) {
	if !s.accountCheckRateLimit("key-write:ip:"+accountRateKey(r), s.keyWriteLimit(), time.Minute) {
		accountWriteError(w, http.StatusTooManyRequests, "rate_limited", "Too many requests")
		return
	}
	access, ok := s.workspaceAccessFor(w, r, permViewAuditLog)
	if !ok {
		return
	}
	var req struct {
		PublicKey  string               `json:"publicKey"`
		Generation int64                `json:"generation"`
		Copies     []workspaceCopyInput `json:"copies"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "Invalid request")
		return
	}
	publicKey, valid := auditPublicKeyValid(req.PublicKey)
	if !valid {
		accountWriteError(w, http.StatusBadRequest, "audit_key_invalid", "publicKey must be base64 of 32 bytes")
		return
	}
	if req.Generation < 0 {
		accountWriteError(w, http.StatusBadRequest, "generation_invalid", "generation must be 0 or more")
		return
	}
	stored := access.workspace.AuditKeyGeneration
	if stored == 0 {
		accountWriteError(w, http.StatusConflict, "audit_key_missing", "Create the audit key first")
		return
	}
	if req.Generation != stored {
		s.writeAuditKeyConflict(w, access.workspace.ID)
		return
	}

	wrapped := make(map[string]string, len(req.Copies))
	for _, copyInput := range req.Copies {
		value, valid := decodeWrappedKey(copyInput.WrappedKey)
		if !valid || wrapped[copyInput.UserID] != "" {
			accountWriteError(w, http.StatusBadRequest, "copies_mismatch", "Send one valid copy for each reader and no others")
			return
		}
		wrapped[copyInput.UserID] = value
	}

	next := stored + 1
	// Readers are read inside the transaction: somebody removed meanwhile must not get
	// a copy of the new key.
	err := s.db.Transaction(func(tx *gorm.DB) error {
		if _, err := lockWorkspace(tx, access.workspace.ID); err != nil {
			return err
		}
		readers, err := s.workspaceReaderMembers(tx, access.workspace.ID)
		if err != nil {
			return err
		}
		expected := 0
		for _, reader := range readers {
			publicKey, err := accountPublicKeyFor(tx, reader.UserID)
			if err != nil {
				return err
			}
			if publicKey == "" {
				continue
			}
			expected++
			if wrapped[reader.UserID] == "" {
				return errAuditKeyReaders
			}
		}
		if len(wrapped) != expected {
			return errAuditKeyReaders
		}
		result := tx.Model(&Workspace{}).
			Where("id = ? AND audit_key_generation = ?", access.workspace.ID, stored).
			Updates(map[string]any{
				"audit_key_generation":    next,
				"audit_public_key":        publicKey,
				"audit_key_change_needed": false,
			})
		if result.Error != nil {
			return result.Error
		}
		if result.RowsAffected != 1 {
			return errAuditKeyConflict
		}
		if err := tx.Delete(&WorkspaceAuditKeyCopy{}, "workspace_id = ?", access.workspace.ID).Error; err != nil {
			return err
		}
		for userID, value := range wrapped {
			if err := upsertAuditKeyCopy(tx, access.workspace.ID, userID, access.user.ID, next, value); err != nil {
				return err
			}
		}
		return nil
	})
	if errors.Is(err, errAuditKeyConflict) {
		s.writeAuditKeyConflict(w, access.workspace.ID)
		return
	}
	if errors.Is(err, errAuditKeyReaders) {
		accountWriteError(w, http.StatusBadRequest, "copies_mismatch", "Send one valid copy for each reader and no others")
		return
	}
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "audit_key_write_failed", "Failed to change the audit key")
		return
	}
	s.logAction(access.user.ID, "workspace_audit_key_changed", "Changed the audit key")
	accountWriteJSON(w, http.StatusOK, map[string]any{"success": true, "generation": next})
}

// handleGetAuditKeyCopy returns the caller's audit key copy, or null when there is
// none. Readers only.
func (s *SyncServer) handleGetAuditKeyCopy(w http.ResponseWriter, r *http.Request) {
	access, ok := s.workspaceAccessFor(w, r, permViewAuditLog)
	if !ok {
		return
	}
	var row WorkspaceAuditKeyCopy
	var copyView *auditKeyCopyView
	switch err := s.db.First(&row, "workspace_id = ? AND user_id = ?", access.workspace.ID, access.user.ID).Error; {
	case err == nil:
		copyView = &auditKeyCopyView{Generation: row.Generation, WrappedKey: row.WrappedKey}
	case errors.Is(err, gorm.ErrRecordNotFound):
	default:
		accountWriteError(w, http.StatusInternalServerError, "copy_read_failed", "Failed to read audit key copy")
		return
	}
	accountWriteJSON(w, http.StatusOK, map[string]any{"copy": copyView})
}

// handleWaitingAuditKeyReaders lists the readers who have no copy of the current
// audit key generation yet. Readers' devices hand copies out to them.
func (s *SyncServer) handleWaitingAuditKeyReaders(w http.ResponseWriter, r *http.Request) {
	access, ok := s.workspaceAccessFor(w, r, permViewAuditLog)
	if !ok {
		return
	}
	readers, err := s.workspaceReaderMembers(s.db, access.workspace.ID)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "workspace_read_failed", "Failed to read members")
		return
	}
	waiting := make([]auditKeyReaderView, 0)
	for _, reader := range readers {
		var row WorkspaceAuditKeyCopy
		err := s.db.First(&row, "workspace_id = ? AND user_id = ? AND generation = ?",
			access.workspace.ID, reader.UserID, access.workspace.AuditKeyGeneration).Error
		if err == nil {
			continue
		}
		if !errors.Is(err, gorm.ErrRecordNotFound) {
			accountWriteError(w, http.StatusInternalServerError, "copy_read_failed", "Failed to read audit key copies")
			return
		}
		var account User
		if err := s.db.First(&account, "id = ?", reader.UserID).Error; err != nil {
			continue
		}
		publicKey, err := accountPublicKeyFor(s.db, reader.UserID)
		if err != nil {
			accountWriteError(w, http.StatusInternalServerError, "copy_read_failed", "Failed to read audit key copies")
			return
		}
		waiting = append(waiting, auditKeyReaderView{
			UserID:           reader.UserID,
			Email:            account.Email,
			AccountPublicKey: publicKey,
		})
	}
	accountWriteJSON(w, http.StatusOK, map[string]any{"readers": waiting})
}

// handlePutAuditKeyCopy stores the audit key copy for one reader, at the current
// generation. The target must be an active reader with an account key.
func (s *SyncServer) handlePutAuditKeyCopy(w http.ResponseWriter, r *http.Request) {
	if !s.accountCheckRateLimit("key-write:ip:"+accountRateKey(r), s.keyWriteLimit(), time.Minute) {
		accountWriteError(w, http.StatusTooManyRequests, "rate_limited", "Too many requests")
		return
	}
	access, ok := s.workspaceAccessFor(w, r, permViewAuditLog)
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
	if access.workspace.AuditKeyGeneration == 0 {
		accountWriteError(w, http.StatusConflict, "audit_key_missing", "Create the audit key first")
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
	reader, err := s.workspaceReader(s.db, access.workspace.ID, target)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "workspace_read_failed", "Failed to read members")
		return
	}
	if !reader {
		accountWriteError(w, http.StatusConflict, "not_reader", "This member cannot read the audit log")
		return
	}
	publicKey, err := accountPublicKeyFor(s.db, target.UserID)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "workspace_read_failed", "Failed to read members")
		return
	}
	if publicKey == "" {
		accountWriteError(w, http.StatusConflict, "member_key_missing", "This member has no account key yet")
		return
	}
	err = s.db.Transaction(func(tx *gorm.DB) error {
		workspace, err := lockWorkspace(tx, access.workspace.ID)
		if err != nil {
			return err
		}
		// The copy says which audit key it carries, when the app sends it. An old key
		// saved as the current one would lock the reader out.
		if workspace.AuditKeyGeneration != access.workspace.AuditKeyGeneration ||
			(req.KeyGeneration != 0 && req.KeyGeneration != workspace.AuditKeyGeneration) {
			return errAuditKeyConflict
		}
		return upsertAuditKeyCopy(tx, workspace.ID, target.UserID, access.user.ID, workspace.AuditKeyGeneration, wrapped)
	})
	if errors.Is(err, errAuditKeyConflict) {
		s.writeAuditKeyConflict(w, access.workspace.ID)
		return
	}
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "copy_write_failed", "Failed to save audit key copy")
		return
	}
	s.logAction(access.user.ID, "workspace_audit_copy_write", "Gave a reader the audit key")
	accountWriteJSON(w, http.StatusOK, map[string]any{
		"success":    true,
		"userId":     target.UserID,
		"generation": access.workspace.AuditKeyGeneration,
	})
}

// writeAuditKeyConflict answers a stale audit key generation with the current one.
func (s *SyncServer) writeAuditKeyConflict(w http.ResponseWriter, workspaceID string) {
	var workspace Workspace
	if err := s.db.First(&workspace, "id = ?", workspaceID).Error; err != nil {
		accountWriteError(w, http.StatusInternalServerError, "workspace_read_failed", "Failed to read workspace")
		return
	}
	accountWriteJSON(w, http.StatusConflict, map[string]any{
		"error":      "The audit key changed; reload it and try again",
		"code":       "generation_conflict",
		"generation": workspace.AuditKeyGeneration,
	})
}

// auditPublicKeyValid checks a standard base64 X25519 public key of 32 bytes and
// returns its canonical form.
func auditPublicKeyValid(value string) (string, bool) {
	raw, valid := accountDecodeFixedBase64(value, 32)
	if !valid {
		return "", false
	}
	return base64.StdEncoding.EncodeToString(raw), true
}
