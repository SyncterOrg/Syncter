package main

import (
	"encoding/json"
	"net/http"
	"strconv"
	"time"
)

const (
	auditKindRestore = "restore"
	auditKindDelete  = "delete"
	auditKindMember  = "member"
	auditKindOther   = "other"

	maxAuditEntryBytes = 16 << 10
	auditDefaultLimit  = 50
	auditMaxLimit      = 200
	// auditAppendLimit is per member and hour. A device keeps an entry it could not
	// post and sends it again later.
	auditAppendLimit = 1200
)

var auditKinds = map[string]bool{
	auditKindRestore: true, auditKindDelete: true, auditKindMember: true, auditKindOther: true,
}

type auditEntryView struct {
	ID           uint      `json:"id"`
	Kind         string    `json:"kind"`
	WriterUserID string    `json:"writerUserId"`
	CreatedAt    time.Time `json:"createdAt"`
	Ciphertext   []byte    `json:"ciphertext"`
	// AuditKeyGeneration is the audit key generation the entry is sealed to.
	AuditKeyGeneration int64 `json:"auditKeyGeneration"`
}

func (s *SyncServer) registerWorkspaceAuditRoutes(mux *http.ServeMux) {
	mux.HandleFunc("POST /api/v1/workspaces/{id}/audit", s.corsMiddleware(s.requireAuth(s.handleAppendAuditEntry)))
	mux.HandleFunc("GET /api/v1/workspaces/{id}/audit", s.corsMiddleware(s.requireAuth(s.handleListAuditEntries)))
	s.registerWorkspaceAuditKeyRoutes(mux)
}

// handleAppendAuditEntry stores an entry written by a member's device. The server
// keeps Ciphertext as given and its own time; only admins' devices can open it.
func (s *SyncServer) handleAppendAuditEntry(w http.ResponseWriter, r *http.Request) {
	access, ok := s.workspaceAccessFor(w, r, "")
	if !ok {
		return
	}
	if !s.accountCheckRateLimit("audit-append:"+access.workspace.ID+":"+access.user.ID, auditAppendLimit, time.Hour) {
		accountWriteError(w, http.StatusTooManyRequests, "rate_limited", "Too many audit entries. Try again later.")
		return
	}
	var req struct {
		Kind               string `json:"kind"`
		Ciphertext         []byte `json:"ciphertext"`
		AuditKeyGeneration int64  `json:"auditKeyGeneration"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "Invalid request")
		return
	}
	if !auditKinds[req.Kind] {
		accountWriteError(w, http.StatusBadRequest, "kind_invalid", "kind must be restore, delete, member or other")
		return
	}
	if len(req.Ciphertext) == 0 || len(req.Ciphertext) > maxAuditEntryBytes {
		accountWriteError(w, http.StatusBadRequest, "entry_invalid", "ciphertext must be 1 byte to 16 KiB")
		return
	}
	if req.AuditKeyGeneration < 0 {
		accountWriteError(w, http.StatusBadRequest, "generation_invalid", "auditKeyGeneration must be 0 or more")
		return
	}
	if !access.policy.AuditLog {
		accountWriteError(w, http.StatusConflict, "audit_log_off", "The audit log is turned off for this workspace")
		return
	}
	row := WorkspaceAuditEntry{
		WorkspaceID:   access.workspace.ID,
		WriterID:      access.user.ID,
		Kind:          req.Kind,
		Ciphertext:    req.Ciphertext,
		KeyGeneration: req.AuditKeyGeneration,
		CreatedAt:     time.Now(),
	}
	if err := s.db.Create(&row).Error; err != nil {
		accountWriteError(w, http.StatusInternalServerError, "audit_write_failed", "Failed to save audit entry")
		return
	}
	accountWriteJSON(w, http.StatusCreated, map[string]any{"entry": auditEntryView{
		ID: row.ID, Kind: row.Kind, WriterUserID: row.WriterID, CreatedAt: row.CreatedAt, Ciphertext: row.Ciphertext,
		AuditKeyGeneration: row.KeyGeneration,
	}})
}

// handleListAuditEntries pages through the entries newest first. Members without
// view_audit_log get 403. The kind filter is one of the coarse tags; search happens
// on the admin's device.
//
// Query: before (an entry id; the page holds entries older than it), limit (1 to
// 200, default 50), kind (restore, delete, member or other; empty for all).
func (s *SyncServer) handleListAuditEntries(w http.ResponseWriter, r *http.Request) {
	access, ok := s.workspaceAccessFor(w, r, permViewAuditLog)
	if !ok {
		return
	}
	if !access.policy.AuditLog {
		accountWriteError(w, http.StatusConflict, "audit_log_off", "The audit log is turned off for this workspace")
		return
	}
	query := r.URL.Query()

	limit := auditDefaultLimit
	if raw := query.Get("limit"); raw != "" {
		value, err := strconv.Atoi(raw)
		if err != nil || value < 1 || value > auditMaxLimit {
			accountWriteError(w, http.StatusBadRequest, "limit_invalid", "limit must be 1 to 200")
			return
		}
		limit = value
	}
	var before uint64
	if raw := query.Get("before"); raw != "" {
		value, err := strconv.ParseUint(raw, 10, 64)
		if err != nil {
			accountWriteError(w, http.StatusBadRequest, "before_invalid", "before must be an entry id")
			return
		}
		before = value
	}
	kind := query.Get("kind")
	if kind != "" && !auditKinds[kind] {
		accountWriteError(w, http.StatusBadRequest, "kind_invalid", "kind must be restore, delete, member or other")
		return
	}

	db := s.db.Where("workspace_id = ?", access.workspace.ID)
	if before > 0 {
		db = db.Where("id < ?", before)
	}
	if kind != "" {
		db = db.Where("kind = ?", kind)
	}
	// One extra row tells whether an older page exists.
	var rows []WorkspaceAuditEntry
	if err := db.Order("id DESC").Limit(limit + 1).Find(&rows).Error; err != nil {
		accountWriteError(w, http.StatusInternalServerError, "audit_read_failed", "Failed to read audit log")
		return
	}
	var nextBefore uint
	if len(rows) > limit {
		rows = rows[:limit]
		nextBefore = rows[len(rows)-1].ID
	}
	entries := make([]auditEntryView, 0, len(rows))
	for _, row := range rows {
		entries = append(entries, auditEntryView{
			ID: row.ID, Kind: row.Kind, WriterUserID: row.WriterID, CreatedAt: row.CreatedAt, Ciphertext: row.Ciphertext,
			AuditKeyGeneration: row.KeyGeneration,
		})
	}
	accountWriteJSON(w, http.StatusOK, map[string]any{"entries": entries, "nextBefore": nextBefore})
}
