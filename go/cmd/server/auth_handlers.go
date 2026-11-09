package main

import (
	"encoding/json"
	"net/http"
	"time"

	"github.com/google/uuid"
	"golang.org/x/crypto/bcrypt"
)

// ============================================================================
// AUTH HANDLERS
// ============================================================================

func (s *SyncServer) handleSignup(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		http.Error(w, `{"error":"Method not allowed"}`, http.StatusMethodNotAllowed)
		return
	}

	var req SignupRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		http.Error(w, `{"error":"Invalid request"}`, http.StatusBadRequest)
		return
	}

	// Validate input
	if req.Email == "" || req.Password == "" {
		http.Error(w, `{"error":"Email and password required"}`, http.StatusBadRequest)
		return
	}

	// Check if user exists
	var existingUser User
	if err := s.db.Where("email = ?", req.Email).First(&existingUser).Error; err == nil {
		http.Error(w, `{"error":"User already exists"}`, http.StatusConflict)
		return
	}

	// Hash password
	hashedPassword, err := bcrypt.GenerateFromPassword([]byte(req.Password), bcrypt.DefaultCost)
	if err != nil {
		http.Error(w, `{"error":"Internal server error"}`, http.StatusInternalServerError)
		return
	}

	// Create user
	user := User{
		ID:       uuid.New().String(),
		Email:    req.Email,
		Password: string(hashedPassword),
	}

	if err := s.db.Create(&user).Error; err != nil {
		http.Error(w, `{"error":"Failed to create user"}`, http.StatusInternalServerError)
		return
	}

	// Create default settings
	settings := UserSettings{
		ID:               uuid.New().String(),
		UserID:           user.ID,
		Theme:            "light",
		Language:         "en",
		AutoBackup:       true,
		BackupInterval:   60,
		CompressionLevel: "auto",
		NotificationsOn:  true,
	}
	s.db.Create(&settings)

	// Generate token
	token, err := s.generateToken(&user)
	if err != nil {
		http.Error(w, `{"error":"Failed to generate token"}`, http.StatusInternalServerError)
		return
	}

	// Log action
	s.logAction(user.ID, accountClientIP(r), "signup", "User registered")

	resp := AuthResponse{
		Token:     token,
		UserID:    user.ID,
		Email:     user.Email,
		ExpiresAt: time.Now().Add(24 * time.Hour).Unix(),
	}

	w.WriteHeader(http.StatusCreated)
	json.NewEncoder(w).Encode(resp)
}

func (s *SyncServer) handleLogin(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		http.Error(w, `{"error":"Method not allowed"}`, http.StatusMethodNotAllowed)
		return
	}

	// Rate limiting
	if !s.checkRateLimit(accountClientIP(r)) {
		http.Error(w, `{"error":"Too many requests"}`, http.StatusTooManyRequests)
		return
	}

	var req LoginRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		http.Error(w, `{"error":"Invalid request"}`, http.StatusBadRequest)
		return
	}

	// Find user
	var user User
	if err := s.db.Where("email = ?", req.Email).First(&user).Error; err != nil {
		http.Error(w, `{"error":"Invalid credentials"}`, http.StatusUnauthorized)
		return
	}

	// Verify password
	if err := bcrypt.CompareHashAndPassword([]byte(user.Password), []byte(req.Password)); err != nil {
		http.Error(w, `{"error":"Invalid credentials"}`, http.StatusUnauthorized)
		return
	}

	// Optional MFA: never enforced at signup, but required at login when the
	// account has enabled a method. Return a challenge instead of a token.
	factor, err := s.accountLoadMFAFactor(user.ID)
	if err != nil {
		http.Error(w, `{"error":"Internal server error"}`, http.StatusInternalServerError)
		return
	}
	if factor.enabled() {
		methods := s.accountMFAMethods(user.ID, factor)
		challengeToken, err := s.accountCreateMFAChallenge(&user, methods)
		if err != nil {
			http.Error(w, `{"error":"Failed to create MFA challenge"}`, http.StatusInternalServerError)
			return
		}
		s.logAction(user.ID, accountClientIP(r), "mfa_challenge", "Password verified; MFA challenge issued")
		accountWriteJSON(w, http.StatusOK, mfaChallengeResponse{
			MFARequired:    true,
			ChallengeToken: challengeToken,
			Methods:        methods,
			ExpiresIn:      int(mfaChallengeTTL.Seconds()),
		})
		return
	}

	// Generate token
	token, err := s.generateToken(&user)
	if err != nil {
		http.Error(w, `{"error":"Failed to generate token"}`, http.StatusInternalServerError)
		return
	}

	// Update last sync
	now := time.Now()
	s.db.Model(&user).Update("last_sync_at", now)

	// Log action
	s.logAction(user.ID, accountClientIP(r), "login", "User logged in")

	resp := AuthResponse{
		Token:     token,
		UserID:    user.ID,
		Email:     user.Email,
		ExpiresAt: time.Now().Add(24 * time.Hour).Unix(),
	}

	json.NewEncoder(w).Encode(resp)
}

func (s *SyncServer) handleRefresh(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		http.Error(w, `{"error":"Method not allowed"}`, http.StatusMethodNotAllowed)
		return
	}

	userID := r.Context().Value("userID").(string)
	email := r.Context().Value("email").(string)

	// Generate new token
	user := &User{ID: userID, Email: email}
	token, err := s.generateToken(user)
	if err != nil {
		http.Error(w, `{"error":"Failed to generate token"}`, http.StatusInternalServerError)
		return
	}

	resp := AuthResponse{
		Token:     token,
		UserID:    userID,
		Email:     email,
		ExpiresAt: time.Now().Add(24 * time.Hour).Unix(),
	}

	json.NewEncoder(w).Encode(resp)
}
