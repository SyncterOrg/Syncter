package main

import (
	"encoding/json"
	"errors"
	"net/http"
	"strings"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"
)

type SyncDocument struct {
	ID                 string    `gorm:"primaryKey" json:"id"`
	UserID             string    `gorm:"uniqueIndex:idx_user_kind" json:"-"`
	Kind               string    `gorm:"uniqueIndex:idx_user_kind" json:"kind"`
	Payload            string    `json:"-"`
	Version            int       `gorm:"default:1" json:"version"`
	LastWriterDeviceID string    `json:"last_writer_device_id"`
	CreatedAt          time.Time `json:"created_at"`
	UpdatedAt          time.Time `json:"updated_at"`
}

type syncDocumentResponse struct {
	Kind               string         `json:"kind"`
	Exists             bool           `json:"exists"`
	Payload            map[string]any `json:"payload,omitempty"`
	Version            int            `json:"version,omitempty"`
	UpdatedAt          int64          `json:"updatedAt,omitempty"`
	LastWriterDeviceID string         `json:"lastWriterDeviceId,omitempty"`
}

type putSyncDocumentRequest struct {
	Payload     json.RawMessage `json:"payload"`
	BaseVersion *int            `json:"baseVersion"`
}

func (s *SyncServer) registerSyncDocumentRoutes(mux *http.ServeMux) {
	mux.HandleFunc("GET /api/v1/sync/documents/{kind}", s.corsMiddleware(s.requireAuth(s.handleGetSyncDocument)))
	mux.HandleFunc("PUT /api/v1/sync/documents/{kind}", s.corsMiddleware(s.requireAuth(s.handlePutSyncDocument)))
}

func decodeSyncDocumentPayload(raw string) map[string]any {
	trimmed := strings.TrimSpace(raw)
	if trimmed == "" {
		return map[string]any{}
	}

	var payload map[string]any
	if err := json.Unmarshal([]byte(trimmed), &payload); err != nil {
		return map[string]any{}
	}
	return payload
}

func (s *SyncServer) buildSyncDocumentResponse(doc SyncDocument) syncDocumentResponse {
	return syncDocumentResponse{
		Kind:               doc.Kind,
		Exists:             true,
		Payload:            decodeSyncDocumentPayload(s.decryptStoredString(doc.Payload)),
		Version:            doc.Version,
		UpdatedAt:          doc.UpdatedAt.Unix(),
		LastWriterDeviceID: doc.LastWriterDeviceID,
	}
}

func (s *SyncServer) handleGetSyncDocument(w http.ResponseWriter, r *http.Request) {
	userID := r.Context().Value("userID").(string)
	kind := strings.TrimSpace(r.PathValue("kind"))
	if kind == "" {
		http.Error(w, `{"error":"kind is required"}`, http.StatusBadRequest)
		return
	}

	var document SyncDocument
	err := s.db.Where("user_id = ? AND kind = ?", userID, kind).First(&document).Error
	if errors.Is(err, gorm.ErrRecordNotFound) {
		json.NewEncoder(w).Encode(syncDocumentResponse{Kind: kind, Exists: false})
		return
	}
	if err != nil {
		http.Error(w, `{"error":"Failed to load sync document"}`, http.StatusInternalServerError)
		return
	}

	json.NewEncoder(w).Encode(s.buildSyncDocumentResponse(document))
}

func (s *SyncServer) handlePutSyncDocument(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPut {
		http.Error(w, `{"error":"Method not allowed"}`, http.StatusMethodNotAllowed)
		return
	}

	userID := r.Context().Value("userID").(string)
	kind := strings.TrimSpace(r.PathValue("kind"))
	if kind == "" {
		http.Error(w, `{"error":"kind is required"}`, http.StatusBadRequest)
		return
	}

	var req putSyncDocumentRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		http.Error(w, `{"error":"Invalid request"}`, http.StatusBadRequest)
		return
	}

	payload := strings.TrimSpace(string(req.Payload))
	if payload == "" || payload == "null" {
		payload = "{}"
	}
	if !json.Valid([]byte(payload)) {
		http.Error(w, `{"error":"payload must be valid JSON"}`, http.StatusBadRequest)
		return
	}

	deviceID := strings.TrimSpace(r.Header.Get("X-Restic-Device-ID"))
	encryptedPayload, err := s.encryptString(payload)
	if err != nil {
		http.Error(w, `{"error":"Failed to encrypt sync document"}`, http.StatusInternalServerError)
		return
	}

	var existing SyncDocument
	err = s.db.Where("user_id = ? AND kind = ?", userID, kind).First(&existing).Error
	if errors.Is(err, gorm.ErrRecordNotFound) {
		if req.BaseVersion != nil && *req.BaseVersion > 0 {
			w.WriteHeader(http.StatusConflict)
			json.NewEncoder(w).Encode(syncDocumentResponse{Kind: kind, Exists: false})
			return
		}

		document := SyncDocument{
			ID:                 uuid.New().String(),
			UserID:             userID,
			Kind:               kind,
			Payload:            encryptedPayload,
			Version:            1,
			LastWriterDeviceID: deviceID,
		}
		if err := s.db.Create(&document).Error; err != nil {
			http.Error(w, `{"error":"Failed to create sync document"}`, http.StatusInternalServerError)
			return
		}

		s.logAction(userID, r.RemoteAddr, "sync_document_put", kind)
		json.NewEncoder(w).Encode(s.buildSyncDocumentResponse(document))
		return
	}
	if err != nil {
		http.Error(w, `{"error":"Failed to load sync document"}`, http.StatusInternalServerError)
		return
	}

	if req.BaseVersion == nil || *req.BaseVersion != existing.Version {
		w.WriteHeader(http.StatusConflict)
		json.NewEncoder(w).Encode(s.buildSyncDocumentResponse(existing))
		return
	}

	updates := map[string]any{
		"payload":               encryptedPayload,
		"version":               existing.Version + 1,
		"last_writer_device_id": deviceID,
	}
	if err := s.db.Model(&existing).Updates(updates).Error; err != nil {
		http.Error(w, `{"error":"Failed to update sync document"}`, http.StatusInternalServerError)
		return
	}

	if err := s.db.Where("id = ?", existing.ID).First(&existing).Error; err != nil {
		http.Error(w, `{"error":"Failed to reload sync document"}`, http.StatusInternalServerError)
		return
	}

	s.logAction(userID, r.RemoteAddr, "sync_document_put", kind)
	json.NewEncoder(w).Encode(s.buildSyncDocumentResponse(existing))
}
