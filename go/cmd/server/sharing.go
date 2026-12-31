package main

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"log"
	"net/http"
	"os"
	"path/filepath"
	"slices"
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
	FilePath       string     `json:"file_path"`
	WrappedKey     string     `json:"-"` // base64, wrapped for recipient
	ObjectName     string     `json:"-"`
	Size           int64      `json:"size"`
	ExpiresAt      *time.Time `json:"expires_at,omitempty"`
	RevokedAt      *time.Time `json:"revoked_at,omitempty"`
	CreatedAt      time.Time  `json:"created_at"`
	// UploadedAt is set once the content is stored.
	UploadedAt *time.Time `json:"-"`
}

func (share *Share) ready() bool {
	return share.UploadedAt != nil
}

// Share limits, per account and hour.
const (
	shareCreateLimit    = 120
	shareKeyLookupLimit = 120
)

// shareRecipientLimit is how many active shares one account can have with one other
// person, whose list shows them all.
const shareRecipientLimit = 200

// Size limits for the text of a share. The recipient's list carries all of it. The
// wrapped key holds one entry for each device of the recipient.
const (
	maxShareNameBytes  = 1024
	maxShareEmailBytes = 254
	maxShareKeyBytes   = 256 << 10
)

// DeviceShareKey is the public sharing key of one device. The private half never leaves
// the device, so a share is locked to the key of every device of the recipient.
type DeviceShareKey struct {
	DeviceID  string    `gorm:"primaryKey" json:"-"`
	UserID    string    `gorm:"index;not null" json:"-"`
	PublicKey string    `gorm:"not null" json:"-"`
	UpdatedAt time.Time `json:"-"`
}

type createShareRequest struct {
	Kind           string `json:"kind"`
	RecipientEmail string `json:"recipient_email"`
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
	mux.HandleFunc("PUT /api/v1/shares/terms", s.corsMiddleware(s.requireAuth(s.handleAcceptShareTerms)))
	mux.HandleFunc("GET /api/v1/shares/blocks", s.corsMiddleware(s.requireAuth(s.handleListShareBlocks)))
	mux.HandleFunc("DELETE /api/v1/shares/blocks/{id}", s.corsMiddleware(s.requireAuth(s.handleRemoveShareBlock)))
	mux.HandleFunc("POST /api/v1/shares/{id}/block", s.corsMiddleware(s.requireAuth(s.handleBlockSharer)))
	mux.HandleFunc("POST /api/v1/shares/{id}/report", s.corsMiddleware(s.requireAuth(s.handleReportShare)))
	mux.HandleFunc("GET /api/v1/shares/{id}/download", s.corsMiddleware(s.optionalAuth(s.handleDownloadShare)))
}

// handlePutShareKey publishes the sharing key of the calling device.
func (s *SyncServer) handlePutShareKey(w http.ResponseWriter, r *http.Request) {
	user, ok := s.keysAccount(w, r)
	if !ok {
		return
	}
	var req struct {
		PublicKey string `json:"public_key"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil || strings.TrimSpace(req.PublicKey) == "" || len(req.PublicKey) > 256 {
		accountWriteError(w, http.StatusBadRequest, "invalid_key", "public_key is required")
		return
	}
	publicKey := strings.TrimSpace(req.PublicKey)
	key := DeviceShareKey{DeviceID: accountRequestDeviceID(r), UserID: user.ID, PublicKey: publicKey, UpdatedAt: time.Now()}
	if err := s.db.Save(&key).Error; err != nil {
		accountWriteError(w, http.StatusInternalServerError, "db_error", "Could not save key")
		return
	}
	accountWriteJSON(w, http.StatusOK, map[string]any{"public_key": publicKey})
}

// shareRecipient finds the confirmed account with this address. Anybody can sign up
// with somebody else's address, so an unconfirmed account counts as no account.
func (s *SyncServer) shareRecipient(email string) (*User, error) {
	user, err := s.accountFindUserByEmail(email)
	if err != nil {
		return nil, err
	}
	if !user.EmailVerified {
		return nil, gorm.ErrRecordNotFound
	}
	return user, nil
}

// sharePublicKeys lists the sharing keys of an account's signed-in devices, the newest
// first.
func (s *SyncServer) sharePublicKeys(userID string) ([]string, error) {
	var devices []DeviceShareKey
	if err := s.db.Where("user_id = ?", userID).Order("updated_at DESC").Find(&devices).Error; err != nil {
		return nil, err
	}
	var active []string
	if err := s.db.Model(&Device{}).Where("user_id = ? AND revoked = ? AND wipe_pending = ?", userID, false, false).
		Pluck("id", &active).Error; err != nil {
		return nil, err
	}
	keys := []string{}
	for _, device := range devices {
		if slices.Contains(active, device.DeviceID) && !slices.Contains(keys, device.PublicKey) {
			keys = append(keys, device.PublicKey)
		}
	}
	return keys, nil
}

func (s *SyncServer) handleGetShareKey(w http.ResponseWriter, r *http.Request) {
	caller, ok := s.keysAccount(w, r)
	if !ok {
		return
	}
	email := strings.TrimSpace(r.URL.Query().Get("email"))
	if email == "" {
		accountWriteError(w, http.StatusBadRequest, "missing_email", "email is required")
		return
	}
	// The answer tells whether an address has an account.
	if !s.accountCheckRateLimit("share-key:"+caller.ID, shareKeyLookupLimit, time.Hour) {
		accountWriteError(w, http.StatusTooManyRequests, "rate_limited", "Too many requests")
		return
	}
	user, err := s.shareRecipient(email)
	if errors.Is(err, gorm.ErrRecordNotFound) {
		accountWriteError(w, http.StatusNotFound, "not_found", "No such account")
		return
	}
	var keys []string
	if err == nil {
		keys, err = s.sharePublicKeys(user.ID)
	}
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "db_error", "Could not read key")
		return
	}
	if len(keys) == 0 {
		accountWriteError(w, http.StatusNotFound, "no_key", "Recipient has not published a sharing key")
		return
	}
	accountWriteJSON(w, http.StatusOK, map[string]any{"email": user.Email, "public_keys": keys})
}

func (s *SyncServer) handleCreateShare(w http.ResponseWriter, r *http.Request) {
	owner, ok := s.keysAccount(w, r)
	if !ok {
		return
	}
	if !shareAllowed(w, owner) {
		return
	}
	if !s.accountCheckRateLimit("share-create:"+owner.ID, shareCreateLimit, time.Hour) {
		accountWriteError(w, http.StatusTooManyRequests, "rate_limited", "Too many requests")
		return
	}
	var req createShareRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		accountWriteError(w, http.StatusBadRequest, "invalid_body", "Invalid share request")
		return
	}
	if len(req.FilePath) > maxShareNameBytes || len(req.RecipientEmail) > maxShareEmailBytes || len(req.WrappedKey) > maxShareKeyBytes {
		accountWriteError(w, http.StatusBadRequest, "invalid_body", "Share request is too large")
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
	recipientID := ""
	if kind == "account" {
		email := strings.ToLower(strings.TrimSpace(req.RecipientEmail))
		if email == "" {
			accountWriteError(w, http.StatusBadRequest, "missing_recipient", "recipient_email is required")
			return
		}
		recipient, err := s.shareRecipient(email)
		if errors.Is(err, gorm.ErrRecordNotFound) {
			accountWriteError(w, http.StatusNotFound, "recipient_not_found", "Recipient account not found")
			return
		}
		if err != nil {
			accountWriteError(w, http.StatusInternalServerError, "db_error", "Could not create share")
			return
		}
		recipientID = recipient.ID
		var active int64
		if err := s.db.Model(&Share{}).
			Where("owner_id = ? AND recipient_id = ? AND revoked_at IS NULL AND (expires_at IS NULL OR expires_at > ?)", owner.ID, recipientID, time.Now().UTC()).
			Count(&active).Error; err != nil {
			accountWriteError(w, http.StatusInternalServerError, "db_error", "Could not create share")
			return
		}
		if active >= shareRecipientLimit {
			accountWriteError(w, http.StatusConflict, "share_limit", "You have too many active shares with this person. Revoke one you no longer need, then try again.")
			return
		}
	}
	id := uuid.NewString()
	share := Share{
		ID:             id,
		OwnerID:        owner.ID,
		Kind:           kind,
		RecipientEmail: strings.ToLower(strings.TrimSpace(req.RecipientEmail)),
		RecipientID:    recipientID,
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

// handleListShares lists the shares the account made and received. The app tells an
// expired or revoked share by expires_at and revoked_at; ready is false until the
// content is uploaded. Only the owner sees a share that is not ready. The shares of a
// blocked person are left out; that person is not told.
func (s *SyncServer) handleListShares(w http.ResponseWriter, r *http.Request) {
	user, ok := s.keysAccount(w, r)
	if !ok {
		return
	}
	var shares []Share
	if err := s.db.Where("owner_id = ? OR recipient_id = ?", user.ID, user.ID).
		Order("created_at DESC").Find(&shares).Error; err != nil {
		accountWriteError(w, http.StatusInternalServerError, "db_error", "Could not list shares")
		return
	}
	owners, blocked, err := s.sharersOf(user.ID)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "db_error", "Could not list shares")
		return
	}
	result := make([]map[string]any, 0, len(shares))
	for _, share := range shares {
		owner := share.OwnerID == user.ID
		if !owner && (!share.ready() || blocked[share.OwnerID]) {
			continue
		}
		result = append(result, map[string]any{
			"owner_email": owners[share.OwnerID],
			"id":          share.ID, "kind": share.Kind,
			"file_path": share.FilePath, "size": share.Size,
			"recipient_email": share.RecipientEmail,
			"expires_at":      share.ExpiresAt, "revoked_at": share.RevokedAt,
			"created_at": share.CreatedAt, "owner": owner, "ready": share.ready(),
			"wrapped_key": share.WrappedKey,
		})
	}
	accountWriteJSON(w, http.StatusOK, map[string]any{"shares": result})
}

// ownShare loads the share in the path for its owner. It writes the error itself.
func (s *SyncServer) ownShare(w http.ResponseWriter, r *http.Request) (*Share, bool) {
	user, ok := s.keysAccount(w, r)
	if !ok {
		return nil, false
	}
	var share Share
	err := s.db.First(&share, "id = ?", r.PathValue("id")).Error
	if errors.Is(err, gorm.ErrRecordNotFound) {
		accountWriteError(w, http.StatusNotFound, "not_found", "Share not found")
		return nil, false
	}
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "db_error", "Could not read share")
		return nil, false
	}
	if share.OwnerID != user.ID {
		accountWriteError(w, http.StatusForbidden, "forbidden", "Not the share owner")
		return nil, false
	}
	return &share, true
}

func (s *SyncServer) handleRevokeShare(w http.ResponseWriter, r *http.Request) {
	share, ok := s.ownShare(w, r)
	if !ok {
		return
	}
	now := time.Now().UTC()
	if err := s.db.Model(share).Update("revoked_at", now).Error; err != nil {
		accountWriteError(w, http.StatusInternalServerError, "db_error", "Could not revoke share")
		return
	}
	// The share is off already; the hourly clean-up tries the file again.
	if err := os.Remove(filepath.Join(shareStorageDir(), share.ObjectName)); err != nil && !os.IsNotExist(err) {
		log.Printf("[shares] remove content failed: %v", err)
	}
	accountWriteJSON(w, http.StatusOK, map[string]any{"revoked_at": now})
}

// reserveShareSpace sets storage aside for one upload, so uploads that run at the same
// time cannot go past the owner's quota together. length is the announced size, or
// below 0 when the client named none; the upload then gets everything that is left. It
// returns how many bytes the upload may store, 0 when there is no room.
func (s *SyncServer) reserveShareSpace(share *Share, length int64) (int64, func(), error) {
	quota := shareMaxBytes()
	want := length
	if want < 0 || want > quota {
		want = quota
	}
	s.mu.Lock()
	others := s.uploads[share.OwnerID]
	if s.uploads == nil {
		s.uploads = map[string]int64{}
	}
	s.uploads[share.OwnerID] += want
	s.mu.Unlock()
	release := func() {
		s.mu.Lock()
		defer s.mu.Unlock()
		if s.uploads[share.OwnerID] -= want; s.uploads[share.OwnerID] <= 0 {
			delete(s.uploads, share.OwnerID)
		}
	}
	// The size of an upload is saved before its space is released, so reading in this
	// order never misses one.
	var used int64
	if err := s.db.Model(&Share{}).Where("owner_id = ? AND id <> ? AND revoked_at IS NULL", share.OwnerID, share.ID).
		Select("COALESCE(SUM(size), 0)").Scan(&used).Error; err != nil {
		release()
		return 0, nil, err
	}
	free := quota - used - others
	if free <= 0 || length > free {
		release()
		return 0, func() {}, nil
	}
	return min(want, free), release, nil
}

func (s *SyncServer) handleUploadShare(w http.ResponseWriter, r *http.Request) {
	share, ok := s.ownShare(w, r)
	if !ok {
		return
	}
	if share.RevokedAt != nil {
		accountWriteError(w, http.StatusGone, "revoked", "Share was revoked")
		return
	}
	// A share made in the moment its owner's sharing was turned off gets no content.
	var owner User
	if err := s.db.First(&owner, "id = ?", share.OwnerID).Error; err != nil {
		accountWriteError(w, http.StatusInternalServerError, "db_error", "Could not read account")
		return
	}
	if !shareAllowed(w, &owner) {
		return
	}
	if r.ContentLength == 0 {
		accountWriteError(w, http.StatusBadRequest, "empty_content", "The share has no content")
		return
	}
	limit, release, err := s.reserveShareSpace(share, r.ContentLength)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "db_error", "Could not check quota")
		return
	}
	defer release()
	if limit == 0 {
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
	written, copyErr := io.Copy(tmp, io.LimitReader(r.Body, limit+1))
	closeErr := tmp.Close()
	if written > limit {
		accountWriteError(w, http.StatusRequestEntityTooLarge, "too_large", "Share exceeds the size limit")
		return
	}
	if copyErr != nil || closeErr != nil {
		accountWriteError(w, http.StatusInternalServerError, "storage_error", "Could not store share")
		return
	}
	target := filepath.Join(dir, share.ObjectName)
	if err := os.Rename(tmp.Name(), target); err != nil {
		accountWriteError(w, http.StatusInternalServerError, "storage_error", "Could not finalize share")
		return
	}
	saved := s.db.Model(&Share{}).Where("id = ? AND revoked_at IS NULL", share.ID).
		Updates(map[string]any{"size": written, "uploaded_at": time.Now()})
	if saved.Error != nil {
		accountWriteError(w, http.StatusInternalServerError, "db_error", "Could not finalize share")
		return
	}
	if saved.RowsAffected != 1 {
		// Revoked while the content was on its way.
		_ = os.Remove(target)
		accountWriteError(w, http.StatusGone, "revoked", "Share was revoked")
		return
	}
	accountWriteJSON(w, http.StatusOK, map[string]any{"size": written})
}

func (s *SyncServer) handleDownloadShare(w http.ResponseWriter, r *http.Request) {
	var share Share
	err := s.db.First(&share, "id = ?", r.PathValue("id")).Error
	if errors.Is(err, gorm.ErrRecordNotFound) {
		accountWriteError(w, http.StatusNotFound, "not_found", "Share not found")
		return
	}
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "db_error", "Could not read share")
		return
	}
	if share.RevokedAt != nil || (share.ExpiresAt != nil && time.Now().After(*share.ExpiresAt)) {
		accountWriteError(w, http.StatusGone, "expired", "Share is no longer available")
		return
	}
	if share.Kind == "account" {
		userID := contextUserID(r.Context())
		if userID == "" {
			accountWriteError(w, http.StatusUnauthorized, "unauthorized", "Not authorized")
			return
		}
		if userID != share.OwnerID && userID != share.RecipientID {
			accountWriteError(w, http.StatusForbidden, "forbidden", "Not authorized")
			return
		}
		// Only confirmed accounts open shares.
		if _, ok := s.keysAccount(w, r); !ok {
			return
		}
	}
	if !share.ready() {
		accountWriteError(w, http.StatusNotFound, "not_uploaded", "Share content is not ready")
		return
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
