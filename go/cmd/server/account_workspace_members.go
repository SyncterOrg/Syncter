package main

import (
	"errors"
	"net/http"

	"gorm.io/gorm"
)

var errWorkspaceMemberGone = errors.New("workspace member not found")

// workspaceReader reports whether a membership reads the audit log: it is active and
// its role holds view_audit_log.
func (s *SyncServer) workspaceReader(workspaceID string, member WorkspaceMember) (bool, error) {
	if member.Status != workspaceStatusActive {
		return false, nil
	}
	permissions, err := s.workspacePermissions(workspaceID, member.Role)
	if err != nil {
		return false, err
	}
	return permissions[permViewAuditLog], nil
}

// endWorkspaceMembership ends a member's access to a workspace. The membership and
// the member's team key copy are deleted, so workspace calls for them are refused
// at once. A member who held the team key (active, or with a copy) leaves the
// workspace flagged for a team key change, which the next team key change clears.
// A reader of the audit log (reader true) also flags an audit key change. It returns
// whether the team key flag was set. It must run inside a transaction.
func endWorkspaceMembership(tx *gorm.DB, workspaceID string, member WorkspaceMember, reader bool) (bool, error) {
	var copies int64
	if err := tx.Model(&WorkspaceKeyCopy{}).Where("workspace_id = ? AND user_id = ?", workspaceID, member.UserID).Count(&copies).Error; err != nil {
		return false, err
	}
	result := tx.Delete(&WorkspaceMember{}, "id = ? AND workspace_id = ?", member.ID, workspaceID)
	if result.Error != nil {
		return false, result.Error
	}
	if result.RowsAffected != 1 {
		return false, errWorkspaceMemberGone
	}
	if err := tx.Delete(&WorkspaceKeyCopy{}, "workspace_id = ? AND user_id = ?", workspaceID, member.UserID).Error; err != nil {
		return false, err
	}
	keyChange := member.Status == workspaceStatusActive || copies > 0
	if reader {
		if err := tx.Model(&Workspace{}).Where("id = ?", workspaceID).Update("audit_key_change_needed", true).Error; err != nil {
			return false, err
		}
	}
	if !keyChange {
		return false, nil
	}
	if err := tx.Model(&Workspace{}).Where("id = ?", workspaceID).Update("key_change_needed", true).Error; err != nil {
		return false, err
	}
	return true, nil
}

// handleRemoveWorkspaceMember removes a member. The caller must hold every
// permission the member's role gives, as for a role change. The Owner must hand
// over before it can be removed.
func (s *SyncServer) handleRemoveWorkspaceMember(w http.ResponseWriter, r *http.Request) {
	access, ok := s.workspaceAccessFor(w, r, permManageMembers)
	if !ok {
		return
	}
	target, found, err := s.loadWorkspaceMembership(access.workspace.ID, r.PathValue("userId"))
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "workspace_read_failed", "Failed to read members")
		return
	}
	if !found {
		accountWriteError(w, http.StatusNotFound, "member_not_found", "Member not found")
		return
	}
	if target.Role == workspaceRoleOwner {
		accountWriteError(w, http.StatusConflict, "owner_must_hand_over", "Hand over ownership before removing the Owner")
		return
	}
	names, valid, err := s.workspaceAssignableRole(access.workspace.ID, target.Role)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "workspace_read_failed", "Failed to read roles")
		return
	}
	if !valid {
		names = nil
	}
	if !access.grantsAll(names) {
		accountWriteError(w, http.StatusForbidden, "permission_denied", "You cannot remove a member with permissions you do not have")
		return
	}

	reader, err := s.workspaceReader(access.workspace.ID, target)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "workspace_read_failed", "Failed to read members")
		return
	}
	err = s.db.Transaction(func(tx *gorm.DB) error {
		_, err := endWorkspaceMembership(tx, access.workspace.ID, target, reader)
		return err
	})
	if errors.Is(err, errWorkspaceMemberGone) {
		accountWriteError(w, http.StatusNotFound, "member_not_found", "Member not found")
		return
	}
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "member_remove_failed", "Failed to remove member")
		return
	}

	var workspace Workspace
	if err := s.db.First(&workspace, "id = ?", access.workspace.ID).Error; err != nil {
		accountWriteError(w, http.StatusInternalServerError, "workspace_read_failed", "Failed to read workspace")
		return
	}
	s.logAction(access.user.ID, accountClientIP(r), "workspace_member_removed", "Removed a member from a workspace")
	accountWriteJSON(w, http.StatusOK, map[string]any{
		"success":              true,
		"keyChangeNeeded":      workspace.KeyChangeNeeded,
		"auditKeyChangeNeeded": workspace.AuditKeyChangeNeeded,
	})
}
