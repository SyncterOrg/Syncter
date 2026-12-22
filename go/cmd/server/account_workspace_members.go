package main

import (
	"errors"
	"net/http"
	"slices"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"
	"gorm.io/gorm/clause"
)

var (
	errWorkspaceMemberGone    = errors.New("workspace member not found")
	errWorkspaceMemberChanged = errors.New("workspace member changed")
)

// writeWorkspaceMemberChanged answers a change that was decided on a role somebody
// else changed meanwhile.
func writeWorkspaceMemberChanged(w http.ResponseWriter) {
	accountWriteError(w, http.StatusConflict, "member_changed", "Somebody changed this member; reload the list and try again")
}

// workspaceReader reports whether a membership reads the audit log: it is active and
// its role holds view_audit_log.
func (s *SyncServer) workspaceReader(db *gorm.DB, workspaceID string, member WorkspaceMember) (bool, error) {
	if member.Status != workspaceStatusActive {
		return false, nil
	}
	permissions, err := s.workspacePermissions(db, workspaceID, member.Role)
	if err != nil {
		return false, err
	}
	return permissions[permViewAuditLog], nil
}

// lockWorkspace reads a workspace and holds its row until the transaction ends, so
// that membership, ownership and key changes of one workspace run one after another.
// SQLite runs one writing transaction at a time and ignores the lock.
func lockWorkspace(tx *gorm.DB, workspaceID string) (Workspace, error) {
	var workspace Workspace
	err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).First(&workspace, "id = ?", workspaceID).Error
	return workspace, err
}

// endWorkspaceMembership ends a member's access to a workspace. The membership and
// the member's team key copy are deleted, so workspace calls for them are refused at
// once, and the member is no longer a restore approver. A member who held the team
// key (active, or with a copy) leaves the workspace flagged for a team key change,
// which the next team key change clears. A reader of the audit log also flags an
// audit key change. A member whose role changed since it was read counts as gone, so
// a new Owner is never removed. It must run inside a transaction.
func (s *SyncServer) endWorkspaceMembership(tx *gorm.DB, workspaceID string, member WorkspaceMember) error {
	workspace, err := lockWorkspace(tx, workspaceID)
	if err != nil {
		return err
	}
	reader, err := s.workspaceReader(tx, workspaceID, member)
	if err != nil {
		return err
	}
	result := tx.Delete(&WorkspaceMember{}, "id = ? AND workspace_id = ? AND role = ?", member.ID, workspaceID, member.Role)
	if result.Error != nil {
		return result.Error
	}
	if result.RowsAffected != 1 {
		return errWorkspaceMemberGone
	}
	copies := tx.Delete(&WorkspaceKeyCopy{}, "workspace_id = ? AND user_id = ?", workspaceID, member.UserID)
	if copies.Error != nil {
		return copies.Error
	}
	if err := s.dropRestoreApprover(tx, workspaceID, member.UserID); err != nil {
		return err
	}
	return tx.Model(&workspace).Updates(map[string]any{
		"key_change_needed":       workspace.KeyChangeNeeded || member.Status == workspaceStatusActive || copies.RowsAffected > 0,
		"audit_key_change_needed": workspace.AuditKeyChangeNeeded || reader,
	}).Error
}

// dropRestoreApprover takes a person out of the restore approvers of the policy.
func (s *SyncServer) dropRestoreApprover(tx *gorm.DB, workspaceID, userID string) error {
	policy, err := s.loadWorkspacePolicyFrom(tx, workspaceID)
	if err != nil {
		return err
	}
	kept := slices.DeleteFunc(slices.Clone(policy.RestoreApproval.ApproverIDs), func(id string) bool { return id == userID })
	if len(kept) == len(policy.RestoreApproval.ApproverIDs) {
		return nil
	}
	policy.RestoreApproval.ApproverIDs = kept
	policy.Version++
	return s.saveWorkspacePolicy(tx, workspaceID, policy)
}

// workspaceRemovalHash names a removed person in WorkspaceRemoval. It is made from
// the address, so a new account with the same address is still the removed person.
func (s *SyncServer) workspaceRemovalHash(workspaceID, email string) string {
	return s.accountHashSecret("workspace-removal", workspaceID, normalizeAccountEmail(email))
}

// keepRemovedMemberOut closes the ways back for a person whom somebody else removed:
// their open email invites go, and, when they had joined, so does every open invite
// link of the workspace, because they may know it. Links and company sign-in then
// do not bring the person back; a new email invite does. It returns how many links
// were turned off.
func (s *SyncServer) keepRemovedMemberOut(tx *gorm.DB, workspaceID string, member WorkspaceMember, email string) (int64, error) {
	pending := func() *gorm.DB {
		return tx.Model(&WorkspaceInvite{}).Where("workspace_id = ? AND status = ?", workspaceID, workspaceInvitePending)
	}
	if err := pending().Where("kind = ? AND lower(email) = ?", workspaceInviteKindEmail, normalizeAccountEmail(email)).
		Update("status", workspaceInviteRevoked).Error; err != nil {
		return 0, err
	}
	if member.Status == workspaceStatusInvited {
		return 0, nil
	}
	links := pending().Where("kind = ? AND expires_at > ?", workspaceInviteKindLink, time.Now()).
		Update("status", workspaceInviteRevoked)
	if links.Error != nil {
		return 0, links.Error
	}
	return links.RowsAffected, tx.Clauses(clause.OnConflict{DoNothing: true}).Create(&WorkspaceRemoval{
		ID:          uuid.NewString(),
		WorkspaceID: workspaceID,
		EmailHash:   s.workspaceRemovalHash(workspaceID, email),
	}).Error
}

// workspaceRemoved reports whether somebody removed the person from the workspace and
// they have not come back by email invite.
func (s *SyncServer) workspaceRemoved(db *gorm.DB, workspaceID, email string) (bool, error) {
	var count int64
	err := db.Model(&WorkspaceRemoval{}).
		Where("workspace_id = ? AND email_hash = ?", workspaceID, s.workspaceRemovalHash(workspaceID, email)).
		Count(&count).Error
	return count > 0, err
}

// handleRemoveWorkspaceMember removes a member. The caller must hold every
// permission the member's role gives, as for a role change. The Owner must hand
// over before it can be removed. The person cannot rejoin until a new email invite;
// see keepRemovedMemberOut.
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

	person, err := s.accountLoadUserByID(target.UserID)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "workspace_read_failed", "Failed to read members")
		return
	}
	var linksOff int64
	err = s.db.Transaction(func(tx *gorm.DB) error {
		if err := s.endWorkspaceMembership(tx, access.workspace.ID, target); err != nil {
			return err
		}
		if target.UserID == access.user.ID {
			return nil // leaving on your own keeps no one out
		}
		linksOff, err = s.keepRemovedMemberOut(tx, access.workspace.ID, target, person.Email)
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
	s.logAction(access.user.ID, "workspace_member_removed", "Removed a member from a workspace")
	accountWriteJSON(w, http.StatusOK, map[string]any{
		"success":              true,
		"keyChangeNeeded":      workspace.KeyChangeNeeded,
		"auditKeyChangeNeeded": workspace.AuditKeyChangeNeeded,
		"inviteLinksTurnedOff": linksOff,
	})
}
