package main

import (
	"encoding/json"
	"net/http"

	"github.com/google/uuid"
)

// ============================================================================
// OAUTH CREDENTIAL MIRROR HANDLERS
// ============================================================================

type storeOAuthCredentialsRequest struct {
	Provider              string `json:"provider"`
	RemoteName            string `json:"remoteName"`
	RcloneConfig          string `json:"rcloneConfig"`
	OAuthToken            string `json:"oauthToken"`
	RefreshToken          string `json:"refreshToken"`
	RepositoryName        string `json:"repositoryName"`
	RepositoryPath        string `json:"repositoryPath"`
	RepositoryType        string `json:"repositoryType"`
	RepositoryPassword    string `json:"repositoryPassword"`
	BackupConfig          any    `json:"backupConfig"`
	EncryptedRcloneConfig string `json:"encryptedRcloneConfig"`
	EncryptedOAuthToken   string `json:"encryptedOAuthToken"`
	EncryptedRefreshToken string `json:"encryptedRefreshToken"`
}

func (s *SyncServer) handleStoreOAuthCredentials(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		http.Error(w, `{"error":"Method not allowed"}`, http.StatusMethodNotAllowed)
		return
	}

	userID, ok := r.Context().Value("userID").(string)
	if !ok || userID == "" {
		http.Error(w, `{"error":"Unauthorized"}`, http.StatusUnauthorized)
		return
	}

	var req storeOAuthCredentialsRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		http.Error(w, `{"error":"Invalid request body"}`, http.StatusBadRequest)
		return
	}

	if req.Provider == "" || req.RemoteName == "" {
		http.Error(w, `{"error":"provider and remoteName are required"}`, http.StatusBadRequest)
		return
	}

	rcloneConfigRaw := req.RcloneConfig
	if rcloneConfigRaw == "" {
		rcloneConfigRaw = req.EncryptedRcloneConfig
	}
	oauthTokenRaw := req.OAuthToken
	if oauthTokenRaw == "" {
		oauthTokenRaw = req.EncryptedOAuthToken
	}
	refreshTokenRaw := req.RefreshToken
	if refreshTokenRaw == "" {
		refreshTokenRaw = req.EncryptedRefreshToken
	}
	metadataRaw, err := encodeMirroredRepositoryMetadata(mirroredRepositoryMetadata{
		RepositoryName:     req.RepositoryName,
		RepositoryPath:     req.RepositoryPath,
		RepositoryType:     req.RepositoryType,
		RepositoryPassword: req.RepositoryPassword,
	})
	if err != nil {
		http.Error(w, `{"error":"Failed to encode repository metadata"}`, http.StatusInternalServerError)
		return
	}

	backupConfigRaw := ""
	if req.BackupConfig != nil {
		encodedBackupConfig, err := json.Marshal(req.BackupConfig)
		if err != nil {
			http.Error(w, `{"error":"Failed to encode backup metadata"}`, http.StatusInternalServerError)
			return
		}
		backupConfigRaw = string(encodedBackupConfig)
	}

	encryptedRcloneConfig, err := s.encryptString(rcloneConfigRaw)
	if err != nil {
		http.Error(w, `{"error":"Failed to encrypt rcloneConfig"}`, http.StatusInternalServerError)
		return
	}
	encryptedOAuthToken, err := s.encryptString(oauthTokenRaw)
	if err != nil {
		http.Error(w, `{"error":"Failed to encrypt oauthToken"}`, http.StatusInternalServerError)
		return
	}
	encryptedRefreshToken, err := s.encryptString(refreshTokenRaw)
	if err != nil {
		http.Error(w, `{"error":"Failed to encrypt refreshToken"}`, http.StatusInternalServerError)
		return
	}
	encryptedMetadata, err := s.encryptString(metadataRaw)
	if err != nil {
		http.Error(w, `{"error":"Failed to encrypt repository metadata"}`, http.StatusInternalServerError)
		return
	}

	deviceID := r.Header.Get("X-Restic-Device-ID")

	var existing RepositoryData
	result := s.db.Where("user_id = ? AND provider_id = ?", userID, req.RemoteName).First(&existing)

	if result.Error != nil {
		row := RepositoryData{
			ID:                 uuid.New().String(),
			UserID:             userID,
			RepositoryID:       uuid.New().String(),
			ProviderID:         req.RemoteName,
			Provider:           req.Provider,
			OAuthToken:         encryptedOAuthToken,
			RefreshToken:       encryptedRefreshToken,
			RcloneConfig:       encryptedRcloneConfig,
			RepositoryMeta:     encryptedMetadata,
			BackupConfig:       backupConfigRaw,
			Version:            1,
			LastWriterDeviceID: deviceID,
		}
		if err := s.db.Create(&row).Error; err != nil {
			http.Error(w, `{"error":"Failed to store credentials"}`, http.StatusInternalServerError)
			return
		}
	} else {
		updates := map[string]interface{}{
			"provider":              req.Provider,
			"o_auth_token":          encryptedOAuthToken,
			"refresh_token":         encryptedRefreshToken,
			"rclone_config":         encryptedRcloneConfig,
			"repository_meta":       encryptedMetadata,
			"version":               existing.Version + 1,
			"last_writer_device_id": deviceID,
		}
		if req.BackupConfig != nil {
			updates["backup_config"] = backupConfigRaw
		}
		if err := s.db.Model(&existing).Updates(updates).Error; err != nil {
			http.Error(w, `{"error":"Failed to update credentials"}`, http.StatusInternalServerError)
			return
		}
	}

	s.logAction(userID, r.RemoteAddr, "store_oauth_credentials", req.Provider+"/"+req.RemoteName)
	json.NewEncoder(w).Encode(SyncResponse{Success: true, Message: "Credentials stored"})
}

// handleGetOAuthCredentials returns all RepositoryData rows owned by the authenticated user.
// Used exclusively during new-device onboarding to replay local state.
func (s *SyncServer) handleGetOAuthCredentials(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		http.Error(w, `{"error":"Method not allowed"}`, http.StatusMethodNotAllowed)
		return
	}

	userID, ok := r.Context().Value("userID").(string)
	if !ok || userID == "" {
		http.Error(w, `{"error":"Unauthorized"}`, http.StatusUnauthorized)
		return
	}

	var rows []RepositoryData
	if err := s.db.Where("user_id = ?", userID).Find(&rows).Error; err != nil {
		http.Error(w, `{"error":"Failed to fetch credentials"}`, http.StatusInternalServerError)
		return
	}

	type credentialSummary struct {
		Provider           string `json:"provider"`
		RemoteName         string `json:"remoteName"`
		RcloneConfig       string `json:"rcloneConfig"`
		OAuthToken         string `json:"oauthToken"`
		RefreshToken       string `json:"refreshToken"`
		RepositoryName     string `json:"repositoryName"`
		RepositoryPath     string `json:"repositoryPath"`
		RepositoryType     string `json:"repositoryType"`
		RepositoryPassword string `json:"repositoryPassword"`
		BackupConfig       any    `json:"backupConfig,omitempty"`
		Version            int    `json:"version"`
		UpdatedAt          int64  `json:"updatedAt"`
		LastWriterDeviceID string `json:"lastWriterDeviceId"`
	}

	summaries := make([]credentialSummary, 0, len(rows))
	for _, row := range rows {
		metadata := decodeMirroredRepositoryMetadata(s.decryptStoredString(row.RepositoryMeta))
		var backupConfig any
		if row.BackupConfig != "" {
			var decoded any
			if err := json.Unmarshal([]byte(row.BackupConfig), &decoded); err == nil {
				backupConfig = decoded
			}
		}
		summaries = append(summaries, credentialSummary{
			Provider:           row.Provider,
			RemoteName:         row.ProviderID,
			RcloneConfig:       s.decryptStoredString(row.RcloneConfig),
			OAuthToken:         s.decryptStoredString(row.OAuthToken),
			RefreshToken:       s.decryptStoredString(row.RefreshToken),
			RepositoryName:     metadata.RepositoryName,
			RepositoryPath:     metadata.RepositoryPath,
			RepositoryType:     metadata.RepositoryType,
			RepositoryPassword: metadata.RepositoryPassword,
			BackupConfig:       backupConfig,
			Version:            row.Version,
			UpdatedAt:          row.UpdatedAt.Unix(),
			LastWriterDeviceID: row.LastWriterDeviceID,
		})
	}

	data := map[string]interface{}{"credentials": summaries}
	json.NewEncoder(w).Encode(SyncResponse{Success: true, Data: data})
}

func (s *SyncServer) handleDeleteOAuthCredentials(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodDelete {
		http.Error(w, `{"error":"Method not allowed"}`, http.StatusMethodNotAllowed)
		return
	}

	userID, ok := r.Context().Value("userID").(string)
	if !ok || userID == "" {
		http.Error(w, `{"error":"Unauthorized"}`, http.StatusUnauthorized)
		return
	}

	remoteName := r.PathValue("remoteName")
	if remoteName == "" {
		http.Error(w, `{"error":"remoteName is required"}`, http.StatusBadRequest)
		return
	}

	if err := s.db.Where("user_id = ? AND provider_id = ?", userID, remoteName).Delete(&RepositoryData{}).Error; err != nil {
		http.Error(w, `{"error":"Failed to delete mirrored repository"}`, http.StatusInternalServerError)
		return
	}

	s.logAction(userID, r.RemoteAddr, "delete_oauth_credentials", remoteName)
	w.WriteHeader(http.StatusNoContent)
}
