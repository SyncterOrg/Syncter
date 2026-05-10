package main

import (
	"encoding/json"
	"fmt"
	"net/http"
	"time"

	"github.com/google/uuid"
)

// ============================================================================
// SYNC HANDLERS
// ============================================================================

func (s *SyncServer) handleSync(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		http.Error(w, `{"error":"Method not allowed"}`, http.StatusMethodNotAllowed)
		return
	}

	userID := r.Context().Value("userID").(string)

	var req SyncRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		http.Error(w, `{"error":"Invalid request"}`, http.StatusBadRequest)
		return
	}

	// Save repositories
	for _, repo := range req.Repositories {
		repo.UserID = userID
		if repo.ID == "" {
			repo.ID = uuid.New().String()
		}
		s.db.Save(&repo)
	}

	// Save settings
	req.Settings.UserID = userID
	if req.Settings.ID == "" {
		req.Settings.ID = uuid.New().String()
	}
	s.db.Save(&req.Settings)

	// Update last sync
	s.db.Model(&User{}).Where("id = ?", userID).Update("last_sync_at", time.Now())

	// Log action
	s.logAction(userID, r.RemoteAddr, "sync", fmt.Sprintf("Synced %d repositories", len(req.Repositories)))

	resp := SyncResponse{
		Success: true,
		Message: "Sync successful",
	}

	json.NewEncoder(w).Encode(resp)
}

func (s *SyncServer) handleGetSync(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		http.Error(w, `{"error":"Method not allowed"}`, http.StatusMethodNotAllowed)
		return
	}

	userID := r.Context().Value("userID").(string)

	// Get repositories
	var repos []RepositoryData
	s.db.Where("user_id = ?", userID).Find(&repos)

	// Get settings
	var settings UserSettings
	s.db.Where("user_id = ?", userID).First(&settings)

	data := map[string]interface{}{
		"repositories": repos,
		"settings":     settings,
	}

	resp := SyncResponse{
		Success: true,
		Data:    data,
	}

	json.NewEncoder(w).Encode(resp)
}
