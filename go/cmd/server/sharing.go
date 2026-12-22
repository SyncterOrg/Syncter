package main

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"
)

type Share struct {
	ID             string     `gorm:"primaryKey" json:"id"`
	OwnerID        string     `gorm:"index" json:"-"`
	Kind           string     `json:"kind"` // account | public
	RecipientEmail string     `gorm:"index" json:"recipient_email,omitempty"`
	RecipientID    string     `gorm:"index" json:"-"`
	SnapshotID     string     `json:"snapshot_id"`
	FilePath       string     `json:"file_path"`
	WrappedKey     string     `json:"-"` // base64, wrapped for recipient
	ObjectName     string     `json:"-"`
	Size           int64      `json:"size"`
	ExpiresAt      *time.Time `json:"expires_at,omitempty"`
	RevokedAt      *time.Time `json:"revoked_at,omitempty"`
	CreatedAt      time.Time  `json:"created_at"`
}

type UserShareKey struct {
	UserID    string    `gorm:"primaryKey" json:"-"`
	PublicKey string    `json:"public_key"`
	CreatedAt time.Time `json:"created_at"`
	UpdatedAt time.Time `json:"updated_at"`
}

type createShareRequest struct {
	Kind           string `json:"kind"`
	RecipientEmail string `json:"recipient_email"`
	SnapshotID     string `json:"snapshot_id"`
	FilePath       string `json:"file_path"`
	WrappedKey     string `json:"wrapped_key"`
	ExpiresAt      *int64 `json:"expires_at"`
}

func shareMaxBytes() int64 {
	raw := strings.TrimSpace(os.Getenv("SHARE_MAX_BYTES"))
	if raw == "" {
		return 10 << 30
	}
	value, err := strconv.ParseInt(raw, 10, 64)
	if err != nil || value <= 0 {
		return 10 << 30
	}
	return value
}

func shareStorageDir() string {
	dir := strings.TrimSpace(os.Getenv("SHARE_STORAGE_DIR"))
	if dir == "" {
		dir = "share-data"
	}
	_ = os.MkdirAll(dir, 0o700)
	return dir
}

func contextUserID(ctx context.Context) string {
	value, _ := ctx.Value("userID").(string)
	return value
}

func (s *SyncServer) registerShareRoutes(mux *http.ServeMux) {
	mux.HandleFunc("PUT /api/v1/shares/key", s.corsMiddleware(s.requireAuth(s.handlePutShareKey)))
	mux.HandleFunc("GET /api/v1/shares/key", s.corsMiddleware(s.requireAuth(s.handleGetShareKey)))
	mux.HandleFunc("POST /api/v1/shares", s.corsMiddleware(s.requireAuth(s.handleCreateShare)))
	mux.HandleFunc("GET /api/v1/shares", s.corsMiddleware(s.requireAuth(s.handleListShares)))
	mux.HandleFunc("DELETE /api/v1/shares/{id}", s.corsMiddleware(s.requireAuth(s.handleRevokeShare)))
	mux.HandleFunc("PUT /api/v1/shares/{id}/content", s.corsMiddleware(s.requireAuth(s.handleUploadShare)))
	mux.HandleFunc("GET /api/v1/shares/{id}/download", s.corsMiddleware(s.optionalAuth(s.handleDownloadShare)))
}

func (s *SyncServer) handlePutShareKey(w http.ResponseWriter, r *http.Request) {
	var req struct {
		PublicKey string `json:"public_key"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil || strings.TrimSpace(req.PublicKey) == "" {
		accountWriteError(w, http.StatusBadRequest, "invalid_key", "public_key is required")
		return
	}
	userID := contextUserID(r.Context())
	key := UserShareKey{UserID: userID, PublicKey: strings.TrimSpace(req.PublicKey), UpdatedAt: time.Now()}
	if err := s.db.Save(&key).Error; err != nil {
		accountWriteError(w, http.StatusInternalServerError, "db_error", "Could not save key")
		return
	}
	accountWriteJSON(w, http.StatusOK, map[string]any{"public_key": key.PublicKey})
}

func (s *SyncServer) handleGetShareKey(w http.ResponseWriter, r *http.Request) {
	email := strings.ToLower(strings.TrimSpace(r.URL.Query().Get("email")))
	if email == "" {
		accountWriteError(w, http.StatusBadRequest, "missing_email", "email is required")
		return
	}
	var user User
	if err := s.db.Where("lower(email) = ?", email).First(&user).Error; err != nil {
		accountWriteError(w, http.StatusNotFound, "not_found", "No such account")
		return
	}
	var key UserShareKey
	if err := s.db.Where("user_id = ?", user.ID).First(&key).Error; err != nil {
		accountWriteError(w, http.StatusNotFound, "no_key", "Recipient has not published a sharing key")
		return
	}
	accountWriteJSON(w, http.StatusOK, map[string]any{"email": user.Email, "public_key": key.PublicKey})
}

func (s *SyncServer) handleCreateShare(w http.ResponseWriter, r *http.Request) {
	var req createShareRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		accountWriteError(w, http.StatusBadRequest, "invalid_body", "Invalid share request")
		return
	}
	kind := strings.ToLower(strings.TrimSpace(req.Kind))
	if kind != "account" && kind != "public" {
		accountWriteError(w, http.StatusBadRequest, "invalid_kind", "kind must be account or public")
		return
	}
	if kind == "account" && strings.TrimSpace(req.WrappedKey) == "" {
		accountWriteError(w, http.StatusBadRequest, "missing_key", "wrapped_key is required")
		return
	}
	var recipient User
	if kind == "account" {
		email := strings.ToLower(strings.TrimSpace(req.RecipientEmail))
		if email == "" {
			accountWriteError(w, http.StatusBadRequest, "missing_recipient", "recipient_email is required")
			return
		}
		if err := s.db.Where("lower(email) = ?", email).First(&recipient).Error; err != nil {
			accountWriteError(w, http.StatusNotFound, "recipient_not_found", "Recipient account not found")
			return
		}
	}
	id := uuid.NewString()
	share := Share{
		ID:             id,
		OwnerID:        contextUserID(r.Context()),
		Kind:           kind,
		RecipientEmail: strings.ToLower(strings.TrimSpace(req.RecipientEmail)),
		RecipientID:    recipient.ID,
		SnapshotID:     strings.TrimSpace(req.SnapshotID),
		FilePath:       strings.TrimSpace(req.FilePath),
		WrappedKey:     req.WrappedKey,
		ObjectName:     id + ".bin",
	}
	if req.ExpiresAt != nil && *req.ExpiresAt > 0 {
		t := time.Unix(*req.ExpiresAt, 0).UTC()
		share.ExpiresAt = &t
	}
	if err := s.db.Create(&share).Error; err != nil {
		accountWriteError(w, http.StatusInternalServerError, "db_error", "Could not create share")
		return
	}
	s.accountRecordAlert(share.OwnerID, alertNewShare, s.accountSourceForDevice(accountRequestDeviceID(r)))
	accountWriteJSON(w, http.StatusCreated, map[string]any{
		"id":         share.ID,
		"kind":       share.Kind,
		"expires_at": share.ExpiresAt,
	})
}

func (s *SyncServer) handleListShares(w http.ResponseWriter, r *http.Request) {
	userID := contextUserID(r.Context())
	var shares []Share
	if err := s.db.Where("owner_id = ? OR recipient_id = ?", userID, userID).
		Order("created_at DESC").Find(&shares).Error; err != nil {
		accountWriteError(w, http.StatusInternalServerError, "db_error", "Could not list shares")
		return
	}
	result := make([]map[string]any, 0, len(shares))
	for _, share := range shares {
		result = append(result, map[string]any{
			"id": share.ID, "kind": share.Kind, "snapshot_id": share.SnapshotID,
			"file_path": share.FilePath, "size": share.Size,
			"recipient_email": share.RecipientEmail,
			"expires_at":      share.ExpiresAt, "revoked_at": share.RevokedAt,
			"created_at": share.CreatedAt, "owner": share.OwnerID == userID,
			"wrapped_key": func() string {
				if share.OwnerID == userID || share.RecipientID == userID {
					return share.WrappedKey
				}
				return ""
			}(),
		})
	}
	accountWriteJSON(w, http.StatusOK, map[string]any{"shares": result})
}

func (s *SyncServer) handleRevokeShare(w http.ResponseWriter, r *http.Request) {
	var share Share
	if err := s.db.First(&share, "id = ?", r.PathValue("id")).Error; err != nil {
		accountWriteError(w, http.StatusNotFound, "not_found", "Share not found")
		return
	}
	if share.OwnerID != contextUserID(r.Context()) {
		accountWriteError(w, http.StatusForbidden, "forbidden", "Not the share owner")
		return
	}
	now := time.Now().UTC()
	s.db.Model(&share).Update("revoked_at", now)
	_ = os.Remove(filepath.Join(shareStorageDir(), share.ObjectName))
	accountWriteJSON(w, http.StatusOK, map[string]any{"revoked_at": now})
}

func (s *SyncServer) handleUploadShare(w http.ResponseWriter, r *http.Request) {
	var share Share
	if err := s.db.First(&share, "id = ?", r.PathValue("id")).Error; err != nil {
		accountWriteError(w, http.StatusNotFound, "not_found", "Share not found")
		return
	}
	if share.OwnerID != contextUserID(r.Context()) {
		accountWriteError(w, http.StatusForbidden, "forbidden", "Not the share owner")
		return
	}
	if share.RevokedAt != nil {
		accountWriteError(w, http.StatusGone, "revoked", "Share was revoked")
		return
	}
	var used int64
	if err := s.db.Model(&Share{}).Where("owner_id = ?", share.OwnerID).
		Select("COALESCE(SUM(size), 0)").Scan(&used).Error; err != nil {
		accountWriteError(w, http.StatusInternalServerError, "db_error", "Could not check quota")
		return
	}
	if used >= shareMaxBytes() {
		accountWriteError(w, http.StatusRequestEntityTooLarge, "quota_exceeded", "Share storage quota exceeded")
		return
	}
	dir := shareStorageDir()
	tmp, err := os.CreateTemp(dir, "share-*.upload")
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "storage_error", "Could not store share")
		return
	}
	defer os.Remove(tmp.Name())
	const maxShareSize = int64(32 << 30)
	written, err := io.Copy(tmp, io.LimitReader(r.Body, maxShareSize+1))
	closeErr := tmp.Close()
	if err != nil || closeErr != nil || written > maxShareSize || used+written > shareMaxBytes() {
		accountWriteError(w, http.StatusRequestEntityTooLarge, "too_large", "Share exceeds the size limit")
		return
	}
	if err := os.Rename(tmp.Name(), filepath.Join(dir, share.ObjectName)); err != nil {
		accountWriteError(w, http.StatusInternalServerError, "storage_error", "Could not finalize share")
		return
	}
	s.db.Model(&share).Update("size", written)
	accountWriteJSON(w, http.StatusOK, map[string]any{"size": written})
}

func (s *SyncServer) handleDownloadShare(w http.ResponseWriter, r *http.Request) {
	var share Share
	if err := s.db.First(&share, "id = ?", r.PathValue("id")).Error; err != nil {
		accountWriteError(w, http.StatusNotFound, "not_found", "Share not found")
		return
	}
	if share.RevokedAt != nil || (share.ExpiresAt != nil && time.Now().After(*share.ExpiresAt)) {
		accountWriteError(w, http.StatusGone, "expired", "Share is no longer available")
		return
	}
	if share.Kind == "account" {
		userID := contextUserID(r.Context())
		if userID != share.OwnerID && userID != share.RecipientID {
			accountWriteError(w, http.StatusForbidden, "forbidden", "Not authorized")
			return
		}
	}
	file, err := os.Open(filepath.Join(shareStorageDir(), share.ObjectName))
	if err != nil {
		accountWriteError(w, http.StatusNotFound, "not_uploaded", "Share content is not ready")
		return
	}
	defer file.Close()
	info, err := file.Stat()
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "storage_error", "Could not read share")
		return
	}
	w.Header().Set("Content-Type", "application/octet-stream")
	w.Header().Set("Accept-Ranges", "bytes")
	http.ServeContent(w, r, share.ObjectName, info.ModTime(), file)
}

func newShareSecret() string {
	buf := make([]byte, 32)
	if _, err := rand.Read(buf); err != nil {
		return uuid.NewString()
	}
	return hex.EncodeToString(buf)
}

var _ = fmt.Sprintf
var _ = gorm.ErrRecordNotFound

func (s *SyncServer) startShareCleanup() {
	go func() {
		ticker := time.NewTicker(time.Hour)
		defer ticker.Stop()
		for range ticker.C {
			s.sweepAppleRevocations()
			cutoff := time.Now().Add(-24 * time.Hour)
			var shares []Share
			if err := s.db.Where("revoked_at IS NOT NULL OR (expires_at IS NOT NULL AND expires_at < ?)", time.Now()).
				Find(&shares).Error; err != nil {
				continue
			}
			for _, share := range shares {
				if share.RevokedAt != nil && share.RevokedAt.After(cutoff) {
					continue
				}
				_ = os.Remove(filepath.Join(shareStorageDir(), share.ObjectName))
				s.db.Delete(&share)
			}
		}
	}()
}
