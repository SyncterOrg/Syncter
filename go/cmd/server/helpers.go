package main

import (
	"encoding/json"
	"net/http"
	"time"

	"github.com/google/uuid"
)

// ============================================================================
// HELPERS
// ============================================================================

func (s *SyncServer) logAction(userID, ip, action, details string) {
	log := AccessLog{
		ID:      uuid.New().String(),
		UserID:  userID,
		Action:  action,
		IP:      ip,
		Details: details,
	}
	s.db.Create(&log)
}

// ============================================================================
// HEALTH CHECK
// ============================================================================

func (s *SyncServer) handleHealth(w http.ResponseWriter, r *http.Request) {
	resp := map[string]interface{}{
		"status":    "ok",
		"timestamp": time.Now(),
	}
	json.NewEncoder(w).Encode(resp)
}
