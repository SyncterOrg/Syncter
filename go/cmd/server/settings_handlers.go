package main

import (
	"encoding/json"
	"net/http"
)

// ============================================================================
// SETTINGS HANDLERS
// ============================================================================

func (s *SyncServer) handleGetSettings(w http.ResponseWriter, r *http.Request) {
	userID := r.Context().Value("userID").(string)

	var settings UserSettings
	if err := s.db.Where("user_id = ?", userID).First(&settings).Error; err != nil {
		http.Error(w, `{"error":"Settings not found"}`, http.StatusNotFound)
		return
	}

	json.NewEncoder(w).Encode(settings)
}

func (s *SyncServer) handleUpdateSettings(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPut {
		http.Error(w, `{"error":"Method not allowed"}`, http.StatusMethodNotAllowed)
		return
	}

	userID := r.Context().Value("userID").(string)

	var settings UserSettings
	if err := json.NewDecoder(r.Body).Decode(&settings); err != nil {
		http.Error(w, `{"error":"Invalid request"}`, http.StatusBadRequest)
		return
	}

	settings.UserID = userID

	if err := s.db.Save(&settings).Error; err != nil {
		http.Error(w, `{"error":"Failed to update settings"}`, http.StatusInternalServerError)
		return
	}

	json.NewEncoder(w).Encode(settings)
}
