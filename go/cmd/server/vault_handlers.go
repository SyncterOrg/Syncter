package main

import (
	"bytes"
	"encoding/json"
	"errors"
	"io"
	"net/http"

	"github.com/google/uuid"
	"gorm.io/gorm"
)

const maxVaultBytes = 1 << 20 // 1 MiB of opaque client ciphertext.

type vaultPutRequest struct {
	Vault      json.RawMessage `json:"vault"`
	Generation int64           `json:"generation"`
}

type vaultGetResponse struct {
	Vault      json.RawMessage `json:"vault"`
	Generation int64           `json:"generation"`
}

func (s *SyncServer) registerVaultRoutes(mux *http.ServeMux) {
	mux.HandleFunc("GET /api/v1/vault", s.corsMiddleware(s.requireAuth(s.handleGetVault)))
	mux.HandleFunc("PUT /api/v1/vault", s.corsMiddleware(s.requireAuth(s.handlePutVault)))
}

func (s *SyncServer) handleGetVault(w http.ResponseWriter, r *http.Request) {
	userID, _ := r.Context().Value("userID").(string)
	if userID == "" {
		accountWriteError(w, http.StatusUnauthorized, "unauthorized", "Missing or invalid token")
		return
	}

	var vault UserVault
	err := s.db.Where("user_id = ?", userID).First(&vault).Error
	if errors.Is(err, gorm.ErrRecordNotFound) {
		// 404 with an explicit null keeps clients that expect a body happy.
		accountWriteJSON(w, http.StatusNotFound, map[string]any{
			"error": "Vault not found",
			"code":  "vault_not_found",
			"vault": nil,
		})
		return
	}
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "vault_read_failed", "Failed to read vault")
		return
	}

	raw := json.RawMessage(vault.Ciphertext)
	if !json.Valid(raw) {
		accountWriteError(w, http.StatusInternalServerError, "vault_corrupt", "Stored vault is not valid JSON")
		return
	}

	accountWriteJSON(w, http.StatusOK, vaultGetResponse{
		Vault:      raw,
		Generation: vault.Generation,
	})
}

func (s *SyncServer) handlePutVault(w http.ResponseWriter, r *http.Request) {
	userID, _ := r.Context().Value("userID").(string)
	if userID == "" {
		accountWriteError(w, http.StatusUnauthorized, "unauthorized", "Missing or invalid token")
		return
	}

	// Allow a little JSON framing overhead, then enforce the vault limit
	// precisely below.
	r.Body = http.MaxBytesReader(w, r.Body, maxVaultBytes+64*1024)
	var req vaultPutRequest
	decoder := json.NewDecoder(r.Body)
	if err := decoder.Decode(&req); err != nil {
		var maxBytesErr *http.MaxBytesError
		if errors.As(err, &maxBytesErr) {
			accountWriteError(w, http.StatusRequestEntityTooLarge, "vault_too_large", "Vault exceeds 1 MiB")
			return
		}
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "Invalid request")
		return
	}
	if err := decoder.Decode(&struct{}{}); err != io.EOF {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "Invalid request")
		return
	}

	if len(req.Vault) == 0 || bytes.Equal(bytes.TrimSpace(req.Vault), []byte("null")) {
		accountWriteError(w, http.StatusBadRequest, "vault_required", "vault is required")
		return
	}
	if len(req.Vault) > maxVaultBytes {
		accountWriteError(w, http.StatusRequestEntityTooLarge, "vault_too_large", "Vault exceeds 1 MiB")
		return
	}
	trimmed := bytes.TrimSpace(req.Vault)
	if len(trimmed) < 2 || trimmed[0] != '{' || !json.Valid(trimmed) {
		accountWriteError(w, http.StatusBadRequest, "vault_invalid", "vault must be a JSON object")
		return
	}
	if req.Generation < 1 {
		accountWriteError(w, http.StatusBadRequest, "generation_invalid", "generation must be at least 1")
		return
	}

	generation, status, code, message := s.storeVault(userID, req.Generation, trimmed)
	if status != http.StatusOK {
		accountWriteError(w, status, code, message)
		return
	}

	s.logAction(userID, r.RemoteAddr, "vault_write", "Updated encrypted vault")
	accountWriteJSON(w, http.StatusOK, map[string]any{
		"success":    true,
		"generation": generation,
	})
}

// storeVault enforces monotonic generations. Equal generations are accepted
// only when the ciphertext is byte-identical (idempotent retry); a different
// blob at the same generation is a conflict.
func (s *SyncServer) storeVault(userID string, generation int64, ciphertext []byte) (int64, int, string, string) {
	var existing UserVault
	err := s.db.Where("user_id = ?", userID).First(&existing).Error
	if errors.Is(err, gorm.ErrRecordNotFound) {
		row := UserVault{
			ID:         uuid.NewString(),
			UserID:     userID,
			Ciphertext: append([]byte(nil), ciphertext...),
			Generation: generation,
		}
		if createErr := s.db.Create(&row).Error; createErr != nil {
			// A concurrent first write may have won the unique user_id race.
			if retryErr := s.db.Where("user_id = ?", userID).First(&existing).Error; retryErr != nil {
				return 0, http.StatusInternalServerError, "vault_write_failed", "Failed to save vault"
			}
			return s.compareAndUpdateVault(&existing, generation, ciphertext)
		}
		return generation, http.StatusOK, "", ""
	}
	if err != nil {
		return 0, http.StatusInternalServerError, "vault_write_failed", "Failed to save vault"
	}
	return s.compareAndUpdateVault(&existing, generation, ciphertext)
}

func (s *SyncServer) compareAndUpdateVault(existing *UserVault, generation int64, ciphertext []byte) (int64, int, string, string) {
	if generation < existing.Generation {
		return 0, http.StatusConflict, "stale_generation", "Vault generation is older than the stored generation"
	}
	if generation == existing.Generation {
		if bytes.Equal(existing.Ciphertext, ciphertext) {
			return existing.Generation, http.StatusOK, "", ""
		}
		return 0, http.StatusConflict, "generation_conflict", "Vault generation already exists with different ciphertext"
	}

	result := s.db.Model(&UserVault{}).
		Where("user_id = ? AND generation < ?", existing.UserID, generation).
		Updates(map[string]any{
			"ciphertext": ciphertext,
			"generation": generation,
		})
	if result.Error != nil {
		return 0, http.StatusInternalServerError, "vault_write_failed", "Failed to save vault"
	}
	if result.RowsAffected != 1 {
		return 0, http.StatusConflict, "stale_generation", "Vault generation is older than the stored generation"
	}
	return generation, http.StatusOK, "", ""
}
