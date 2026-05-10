package main

import (
	"encoding/json"
	"net/http"
	"time"

	"github.com/golang-jwt/jwt/v4"
	"github.com/google/uuid"
)

// ============================================================================
// HELPERS
// ============================================================================

func (s *SyncServer) generateToken(user *User) (string, error) {
	claims := Claims{
		UserID: user.ID,
		Email:  user.Email,
		RegisteredClaims: jwt.RegisteredClaims{
			ExpiresAt: jwt.NewNumericDate(time.Now().Add(24 * time.Hour)),
			IssuedAt:  jwt.NewNumericDate(time.Now()),
		},
	}

	token := jwt.NewWithClaims(jwt.SigningMethodHS256, claims)
	return token.SignedString([]byte(s.jwtSecret))
}

func (s *SyncServer) checkRateLimit(ip string) bool {
	s.mu.Lock()
	defer s.mu.Unlock()

	limiter, exists := s.rateLimiter[ip]
	if !exists {
		limiter = &RateLimiter{requests: []time.Time{}}
		s.rateLimiter[ip] = limiter
	}

	now := time.Now()
	// Remove requests older than 1 minute
	validRequests := []time.Time{}
	for _, t := range limiter.requests {
		if now.Sub(t) < time.Minute {
			validRequests = append(validRequests, t)
		}
	}

	if len(validRequests) >= 10 { // Max 10 requests per minute
		return false
	}

	limiter.requests = append(validRequests, now)
	return true
}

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
