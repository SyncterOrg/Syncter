package main

import (
	"encoding/json"
	"log"
	"net/http"
	"time"

	"github.com/google/uuid"
)

// ============================================================================
// HELPERS
// ============================================================================

// logAction keeps what an account did and when, for accessLogMaxAge. The internet
// address is not stored.
func (s *SyncServer) logAction(userID, action, details string) {
	entry := AccessLog{
		ID:      uuid.New().String(),
		UserID:  userID,
		Action:  action,
		Details: details,
	}
	if err := s.db.Create(&entry).Error; err != nil {
		log.Printf("[access-log] save %s failed: %v", action, err)
	}
}

// ============================================================================
// HEALTH CHECK
// ============================================================================

// version is set at build time with -ldflags "-X main.version=...".
var version = "dev"

func (s *SyncServer) handleHealth(w http.ResponseWriter, r *http.Request) {
	resp := map[string]interface{}{
		"status":    "ok",
		"version":   version,
		"timestamp": time.Now(),
	}
	json.NewEncoder(w).Encode(resp)
}
