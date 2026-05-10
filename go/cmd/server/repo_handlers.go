package main

import (
	"encoding/json"
	"net/http"

	"github.com/google/uuid"
)

// ============================================================================
// REPOSITORY HANDLERS
// ============================================================================

func (s *SyncServer) handleGetRepositories(w http.ResponseWriter, r *http.Request) {
	userID := r.Context().Value("userID").(string)

	var repos []RepositoryData
	s.db.Where("user_id = ?", userID).Find(&repos)

	json.NewEncoder(w).Encode(repos)
}

func (s *SyncServer) handleCreateRepository(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		http.Error(w, `{"error":"Method not allowed"}`, http.StatusMethodNotAllowed)
		return
	}

	userID := r.Context().Value("userID").(string)

	var repo RepositoryData
	if err := json.NewDecoder(r.Body).Decode(&repo); err != nil {
		http.Error(w, `{"error":"Invalid request"}`, http.StatusBadRequest)
		return
	}

	repo.ID = uuid.New().String()
	repo.UserID = userID

	if err := s.db.Create(&repo).Error; err != nil {
		http.Error(w, `{"error":"Failed to create repository"}`, http.StatusInternalServerError)
		return
	}

	w.WriteHeader(http.StatusCreated)
	json.NewEncoder(w).Encode(repo)
}

func (s *SyncServer) handleUpdateRepository(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPut {
		http.Error(w, `{"error":"Method not allowed"}`, http.StatusMethodNotAllowed)
		return
	}

	userID := r.Context().Value("userID").(string)
	repoID := r.PathValue("id")

	var repo RepositoryData
	if err := json.NewDecoder(r.Body).Decode(&repo); err != nil {
		http.Error(w, `{"error":"Invalid request"}`, http.StatusBadRequest)
		return
	}

	// Verify ownership
	var existing RepositoryData
	if err := s.db.Where("id = ? AND user_id = ?", repoID, userID).First(&existing).Error; err != nil {
		http.Error(w, `{"error":"Repository not found"}`, http.StatusNotFound)
		return
	}

	repo.ID = repoID
	repo.UserID = userID

	if err := s.db.Save(&repo).Error; err != nil {
		http.Error(w, `{"error":"Failed to update repository"}`, http.StatusInternalServerError)
		return
	}

	json.NewEncoder(w).Encode(repo)
}

func (s *SyncServer) handleDeleteRepository(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodDelete {
		http.Error(w, `{"error":"Method not allowed"}`, http.StatusMethodNotAllowed)
		return
	}

	userID := r.Context().Value("userID").(string)
	repoID := r.PathValue("id")

	// Verify ownership
	var repo RepositoryData
	if err := s.db.Where("id = ? AND user_id = ?", repoID, userID).First(&repo).Error; err != nil {
		http.Error(w, `{"error":"Repository not found"}`, http.StatusNotFound)
		return
	}

	if err := s.db.Delete(&repo).Error; err != nil {
		http.Error(w, `{"error":"Failed to delete repository"}`, http.StatusInternalServerError)
		return
	}

	w.WriteHeader(http.StatusNoContent)
}
