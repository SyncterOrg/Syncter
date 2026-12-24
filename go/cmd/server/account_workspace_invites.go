package main

import (
	"encoding/json"
	"errors"
	"log"
	"net/http"
	"strings"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"
)

// Invite kinds. An email invite is single use and goes to one address. A link
// invite can be used by any signed-in account until it expires or is turned off.
const (
	workspaceInviteKindEmail = "email"
	workspaceInviteKindLink  = "link"

	workspaceInvitePending  = "pending"
	workspaceInviteAccepted = "accepted"
	workspaceInviteRevoked  = "revoked"
)

var (
	errWorkspaceInviteGone    = errors.New("workspace invite not found")
	errWorkspaceAlreadyMember = errors.New("already a workspace member")
	errWorkspaceRemovedMember = errors.New("removed from the workspace")
)

type workspaceInviteView struct {
	ID        string    `json:"id"`
	Kind      string    `json:"kind"`
	Email     string    `json:"email,omitempty"`
	Role      string    `json:"role"`
	RoleName  string    `json:"roleName"`
	ExpiresAt time.Time `json:"expiresAt"`
	Expired   bool      `json:"expired"`
	CreatedAt time.Time `json:"createdAt"`
}

func (s *SyncServer) registerWorkspaceInviteRoutes(mux *http.ServeMux) {
	mux.HandleFunc("POST /api/v1/workspaces/{id}/invites", s.corsMiddleware(s.requireAuth(s.handleCreateWorkspaceInvite)))
	mux.HandleFunc("POST /api/v1/workspaces/{id}/invite-links", s.corsMiddleware(s.requireAuth(s.handleCreateWorkspaceInviteLink)))
	mux.HandleFunc("GET /api/v1/workspaces/{id}/invites", s.corsMiddleware(s.requireAuth(s.handleListWorkspaceInvites)))
	mux.HandleFunc("DELETE /api/v1/workspaces/{id}/invites/{inviteId}", s.corsMiddleware(s.requireAuth(s.handleRevokeWorkspaceInvite)))
	mux.HandleFunc("POST /api/v1/workspaces/invites/accept", s.corsMiddleware(s.requireAuth(s.handleAcceptWorkspaceInvite)))
}

func (s *SyncServer) workspaceInviteViewOf(workspaceID string, invite WorkspaceInvite) workspaceInviteView {
	return workspaceInviteView{
		ID:        invite.ID,
		Kind:      invite.Kind,
		Email:     invite.Email,
		Role:      invite.Role,
		RoleName:  s.workspaceRoleName(workspaceID, invite.Role),
		ExpiresAt: invite.ExpiresAt,
		Expired:   time.Now().After(invite.ExpiresAt),
		CreatedAt: invite.CreatedAt,
	}
}

// createWorkspaceInvite stores an invite with a new token and returns the row and
// the token. Only the token's hash is stored.
func (s *SyncServer) createWorkspaceInvite(tx *gorm.DB, workspaceID, kind, email, role, invitedBy string) (WorkspaceInvite, string, error) {
	token, err := randomURLSafeToken(32)
	if err != nil {
		return WorkspaceInvite{}, "", err
	}
	now := time.Now()
	invite := WorkspaceInvite{
		ID:          uuid.NewString(),
		WorkspaceID: workspaceID,
		Kind:        kind,
		Email:       email,
		Role:        role,
		TokenHash:   sessionHashToken(token),
		Status:      workspaceInvitePending,
		ExpiresAt:   now.Add(workspaceInviteTTL),
		InvitedBy:   invitedBy,
		CreatedAt:   now,
		UpdatedAt:   now,
	}
	if err := tx.Create(&invite).Error; err != nil {
		return WorkspaceInvite{}, "", err
	}
	return invite, token, nil
}

// checkInviteRole validates the role for an invite and writes the error response
// when it cannot be used.
func (s *SyncServer) checkInviteRole(w http.ResponseWriter, access *workspaceAccess, role string) bool {
	names, valid, err := s.workspaceAssignableRole(access.workspace.ID, role)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "workspace_read_failed", "Failed to read roles")
		return false
	}
	if !valid {
		accountWriteError(w, http.StatusBadRequest, "role_invalid", "Role not found in this workspace")
		return false
	}
	if !access.grantsAll(names) {
		accountWriteError(w, http.StatusForbidden, "permission_denied", "You cannot invite someone to a role with permissions you do not have")
		return false
	}
	return true
}

// handleCreateWorkspaceInvite invites an email address. When the address already
// has an account, the invite also makes the member entry at once, so an admin
// device can lock a team key copy to the account before the person accepts.
func (s *SyncServer) handleCreateWorkspaceInvite(w http.ResponseWriter, r *http.Request) {
	if !s.accountCheckRateLimit("workspace-invite:ip:"+accountRateKey(r), workspaceInviteLimit, time.Minute) {
		accountWriteError(w, http.StatusTooManyRequests, "rate_limited", "Too many requests")
		return
	}
	access, ok := s.workspaceAccessFor(w, r, permManageMembers)
	if !ok {
		return
	}
	var req struct {
		Email string `json:"email"`
		Role  string `json:"role"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "Invalid request")
		return
	}
	email := normalizeAccountEmail(req.Email)
	if email == "" || !strings.Contains(email, "@") || len(email) > 254 {
		accountWriteError(w, http.StatusBadRequest, "email_invalid", "A valid email address is required")
		return
	}
	if !s.checkInviteRole(w, access, req.Role) {
		return
	}
	if !s.accountCheckRateLimit("workspace-invite-day:"+access.user.ID, workspaceInvitesPerDay, 24*time.Hour) {
		accountWriteError(w, http.StatusTooManyRequests, "rate_limited", "Too many invites. Try again tomorrow.")
		return
	}

	invitee, err := s.accountFindUserByEmail(email)
	if err != nil && !errors.Is(err, gorm.ErrRecordNotFound) {
		accountWriteError(w, http.StatusInternalServerError, "invite_failed", "Failed to create invite")
		return
	}
	inviteeKey := ""
	if invitee != nil {
		_, exists, err := s.loadWorkspaceMembership(access.workspace.ID, invitee.ID)
		if err == nil {
			inviteeKey, err = accountPublicKeyFor(s.db, invitee.ID)
		}
		if err != nil {
			accountWriteError(w, http.StatusInternalServerError, "workspace_read_failed", "Failed to read members")
			return
		}
		if exists {
			accountWriteError(w, http.StatusConflict, "already_member", "This person is already in the workspace or invited")
			return
		}
	}

	var invite WorkspaceInvite
	var token string
	err = s.db.Transaction(func(tx *gorm.DB) error {
		var err error
		invite, token, err = s.createWorkspaceInvite(tx, access.workspace.ID, workspaceInviteKindEmail, email, req.Role, access.user.ID)
		if err != nil || invitee == nil {
			return err
		}
		return tx.Create(&WorkspaceMember{
			ID:          uuid.NewString(),
			WorkspaceID: access.workspace.ID,
			UserID:      invitee.ID,
			Role:        req.Role,
			Status:      workspaceStatusInvited,
		}).Error
	})
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "invite_failed", "Failed to create invite")
		return
	}

	emailSent := true
	// The inviter's account email is the only name the server holds for them.
	if err := s.accountSendInvite(email, access.user.Email, access.workspace.Name, token); err != nil {
		emailSent = false
		// The token is never logged; only the failure is.
		log.Printf("workspace invite mail failed: %v", err)
	}
	response := map[string]any{
		"invite":    s.workspaceInviteViewOf(access.workspace.ID, invite),
		"emailSent": emailSent,
	}
	if invitee != nil {
		response["memberStatus"] = workspaceStatusInvited
		response["accountPublicKey"] = inviteeKey
	}
	s.logAction(access.user.ID, "workspace_invite", "Invited a person by email")
	accountWriteJSON(w, http.StatusCreated, response)
}

// accountPublicKeyFor returns the account public key of a user, or "" when the
// user has none yet.
func accountPublicKeyFor(db *gorm.DB, userID string) (string, error) {
	var bundle KeyBundle
	err := db.Select("account_public_key").First(&bundle, "user_id = ?", userID).Error
	if errors.Is(err, gorm.ErrRecordNotFound) {
		return "", nil
	}
	return bundle.AccountPublicKey, err
}

// handleCreateWorkspaceInviteLink makes a link invite. The token is returned once,
// in this response only; the app builds the link from it.
func (s *SyncServer) handleCreateWorkspaceInviteLink(w http.ResponseWriter, r *http.Request) {
	if !s.accountCheckRateLimit("workspace-invite:ip:"+accountRateKey(r), workspaceInviteLimit, time.Minute) {
		accountWriteError(w, http.StatusTooManyRequests, "rate_limited", "Too many requests")
		return
	}
	access, ok := s.workspaceAccessFor(w, r, permManageMembers)
	if !ok {
		return
	}
	var req struct {
		Role string `json:"role"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "Invalid request")
		return
	}
	if !s.checkInviteRole(w, access, req.Role) {
		return
	}
	var invite WorkspaceInvite
	var token string
	err := s.db.Transaction(func(tx *gorm.DB) error {
		var err error
		invite, token, err = s.createWorkspaceInvite(tx, access.workspace.ID, workspaceInviteKindLink, "", req.Role, access.user.ID)
		return err
	})
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "invite_failed", "Failed to create invite")
		return
	}
	s.logAction(access.user.ID, "workspace_invite_link", "Created an invite link")
	accountWriteJSON(w, http.StatusCreated, map[string]any{
		"invite": s.workspaceInviteViewOf(access.workspace.ID, invite),
		"token":  token,
	})
}

func (s *SyncServer) handleListWorkspaceInvites(w http.ResponseWriter, r *http.Request) {
	access, ok := s.workspaceAccessFor(w, r, permManageMembers)
	if !ok {
		return
	}
	var rows []WorkspaceInvite
	if err := s.db.Where("workspace_id = ? AND status = ?", access.workspace.ID, workspaceInvitePending).
		Order("created_at ASC").Find(&rows).Error; err != nil {
		accountWriteError(w, http.StatusInternalServerError, "workspace_read_failed", "Failed to read invites")
		return
	}
	views := make([]workspaceInviteView, 0, len(rows))
	for _, row := range rows {
		views = append(views, s.workspaceInviteViewOf(access.workspace.ID, row))
	}
	accountWriteJSON(w, http.StatusOK, map[string]any{"invites": views})
}

// handleRevokeWorkspaceInvite turns off an invite. For an email invite to an
// existing account, the invited member entry goes too.
func (s *SyncServer) handleRevokeWorkspaceInvite(w http.ResponseWriter, r *http.Request) {
	access, ok := s.workspaceAccessFor(w, r, permManageMembers)
	if !ok {
		return
	}
	var invite WorkspaceInvite
	err := s.db.First(&invite, "id = ? AND workspace_id = ? AND status = ?", r.PathValue("inviteId"), access.workspace.ID, workspaceInvitePending).Error
	if errors.Is(err, gorm.ErrRecordNotFound) {
		accountWriteError(w, http.StatusNotFound, "invite_not_found", "Invite not found")
		return
	}
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "invite_failed", "Failed to turn off invite")
		return
	}
	err = s.db.Transaction(func(tx *gorm.DB) error {
		if err := tx.Model(&WorkspaceInvite{}).Where("id = ?", invite.ID).Update("status", workspaceInviteRevoked).Error; err != nil {
			return err
		}
		if invite.Kind != workspaceInviteKindEmail {
			return nil
		}
		return tx.Where("workspace_id = ? AND status = ? AND user_id IN (?)", access.workspace.ID, workspaceStatusInvited,
			tx.Model(&User{}).Select("id").Where("lower(email) = ?", invite.Email)).
			Delete(&WorkspaceMember{}).Error
	})
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "invite_failed", "Failed to turn off invite")
		return
	}
	s.logAction(access.user.ID, "workspace_invite_revoked", "Turned off an invite")
	accountWriteJSON(w, http.StatusOK, map[string]any{"success": true})
}

// handleAcceptWorkspaceInvite joins the caller to a workspace with an invite
// token. The team key comes later, from a team device. When the workspace's team
// key mode asks for approval, the member waits for an admin.
func (s *SyncServer) handleAcceptWorkspaceInvite(w http.ResponseWriter, r *http.Request) {
	if !s.accountCheckRateLimit("workspace-invite:ip:"+accountRateKey(r), workspaceInviteLimit, time.Minute) {
		accountWriteError(w, http.StatusTooManyRequests, "rate_limited", "Too many requests")
		return
	}
	user, ok := s.keysAccount(w, r)
	if !ok {
		return
	}
	var req struct {
		Token string `json:"token"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil || strings.TrimSpace(req.Token) == "" {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "token is required")
		return
	}
	var invite WorkspaceInvite
	err := s.db.First(&invite, "token_hash = ?", sessionHashToken(strings.TrimSpace(req.Token))).Error
	if errors.Is(err, gorm.ErrRecordNotFound) || (err == nil && invite.Status != workspaceInvitePending) {
		accountWriteError(w, http.StatusNotFound, "invite_not_found", "Invite not found or already used")
		return
	}
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "invite_failed", "Failed to read invite")
		return
	}
	if time.Now().After(invite.ExpiresAt) {
		accountWriteError(w, http.StatusGone, "invite_expired", "This invite has expired")
		return
	}
	if invite.Kind == workspaceInviteKindEmail && !strings.EqualFold(invite.Email, user.Email) {
		accountWriteError(w, http.StatusForbidden, "invite_email_mismatch", "This invite was sent to another email address")
		return
	}

	workspaceID := invite.WorkspaceID
	policy, err := s.loadWorkspacePolicy(workspaceID)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "workspace_read_failed", "Failed to read workspace")
		return
	}
	if policy.Require2FA {
		factor, err := s.accountLoadMFAFactor(user.ID)
		if err != nil {
			accountWriteError(w, http.StatusInternalServerError, "mfa_read_failed", "Failed to read MFA status")
			return
		}
		on, err := s.accountTwoStepOn(user.ID, factor)
		if err != nil {
			accountWriteError(w, http.StatusInternalServerError, "mfa_read_failed", "Failed to read MFA status")
			return
		}
		if !on {
			accountWriteError(w, http.StatusForbidden, "two_factor_required", "This workspace requires two-factor sign-in. Turn it on first.")
			return
		}
	}

	status := workspaceStatusActive
	if policy.TeamKeyMode == "admin_approval" {
		status = workspaceStatusPending
	}
	var workspace Workspace
	err = s.db.Transaction(func(tx *gorm.DB) error {
		var err error
		if workspace, err = lockWorkspace(tx, workspaceID); err != nil {
			return err
		}
		// A removal may have turned the invite off since it was read.
		if err := tx.First(&invite, "id = ? AND status = ?", invite.ID, workspaceInvitePending).Error; errors.Is(err, gorm.ErrRecordNotFound) {
			return errWorkspaceInviteGone
		} else if err != nil {
			return err
		}
		existing, found, err := loadWorkspaceMembershipFrom(tx, workspaceID, user.ID)
		if err != nil {
			return err
		}
		if found && existing.Status != workspaceStatusInvited {
			return errWorkspaceAlreadyMember
		}
		if invite.Kind == workspaceInviteKindLink {
			removed, err := s.workspaceRemoved(tx, workspaceID, user.Email)
			if err != nil {
				return err
			}
			if removed {
				return errWorkspaceRemovedMember
			}
		}
		if found {
			updates := map[string]any{"status": status}
			// An email invite that ended leaves its member entry behind. Its role must not
			// come back to life through a link that gives another one.
			if invite.Kind == workspaceInviteKindLink {
				var open int64
				if err := tx.Model(&WorkspaceInvite{}).Where(
					"workspace_id = ? AND kind = ? AND lower(email) = ? AND status = ? AND expires_at > ?",
					workspaceID, workspaceInviteKindEmail, normalizeAccountEmail(user.Email), workspaceInvitePending, time.Now(),
				).Count(&open).Error; err != nil {
					return err
				}
				if open == 0 {
					updates["role"] = invite.Role
				}
			}
			if err := tx.Model(&WorkspaceMember{}).Where("id = ?", existing.ID).Updates(updates).Error; err != nil {
				return err
			}
		} else if err := tx.Create(&WorkspaceMember{
			ID:          uuid.NewString(),
			WorkspaceID: workspaceID,
			UserID:      user.ID,
			Role:        invite.Role,
			Status:      status,
		}).Error; err != nil {
			return err
		}
		if invite.Kind == workspaceInviteKindLink {
			return nil
		}
		// An email invite is how a removed person comes back.
		if err := tx.Delete(&WorkspaceRemoval{}, "workspace_id = ? AND email_hash = ?",
			workspaceID, s.workspaceRemovalHash(workspaceID, user.Email)).Error; err != nil {
			return err
		}
		return tx.Model(&WorkspaceInvite{}).Where("id = ?", invite.ID).Update("status", workspaceInviteAccepted).Error
	})
	switch {
	case errors.Is(err, errWorkspaceInviteGone):
		accountWriteError(w, http.StatusNotFound, "invite_not_found", "Invite not found or already used")
		return
	case errors.Is(err, errWorkspaceAlreadyMember):
		accountWriteError(w, http.StatusConflict, "already_member", "You are already in this workspace")
		return
	case errors.Is(err, errWorkspaceRemovedMember):
		accountWriteError(w, http.StatusForbidden, "removed_from_workspace", "An admin removed you from this workspace. Ask for a new invite by email.")
		return
	case err != nil:
		accountWriteError(w, http.StatusInternalServerError, "invite_failed", "Failed to join workspace")
		return
	}
	s.logAction(user.ID, "workspace_joined", "Joined a workspace by invite")
	accountWriteJSON(w, http.StatusOK, map[string]any{"workspace": map[string]any{
		"id":     workspace.ID,
		"name":   workspace.Name,
		"status": status,
	}})
}
