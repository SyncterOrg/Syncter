//go:build !js

package engine

import (
	"encoding/json"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/account"
)

// ============================================================================
// ACCOUNT EXPORTS — Workspaces, team keys and the team sync pass
// ============================================================================

// memberView is a member as the app shows it. Account public keys stay in the
// engine.
type memberView struct {
	UserID     string    `json:"userId"`
	Email      string    `json:"email"`
	Role       string    `json:"role"`
	RoleName   string    `json:"roleName"`
	Status     string    `json:"status"`
	HasTeamKey bool      `json:"hasTeamKey"`
	CreatedAt  time.Time `json:"createdAt"`
}

func memberViews(members []account.Member) []memberView {
	out := make([]memberView, 0, len(members))
	for _, m := range members {
		out = append(out, memberView{
			UserID:     m.UserID,
			Email:      m.Email,
			Role:       m.Role,
			RoleName:   m.RoleName,
			Status:     m.Status,
			HasTeamKey: m.HasTeamKey,
			CreatedAt:  m.CreatedAt,
		})
	}
	return out
}

// AccountWorkspaceList lists the workspaces this account belongs to.
func AccountWorkspaceList(inputJSON string) string {
	res, err := accountService().ListWorkspaces()
	if err != nil {
		return accountFail(err)
	}
	return accountOK(map[string]any{"workspaces": res})
}

// AccountWorkspaceCreate makes a workspace. This account is its owner.
func AccountWorkspaceCreate(inputJSON string) string {
	var in struct {
		Name string `json:"name"`
	}
	if err := accountInput(inputJSON, &in); err != nil {
		return accountFail(err)
	}
	res, err := accountService().CreateWorkspace(in.Name)
	if err != nil {
		return accountFail(err)
	}
	return accountOK(map[string]any{"workspace": res})
}

// AccountWorkspaceRename changes a workspace name.
func AccountWorkspaceRename(inputJSON string) string {
	var in struct {
		WorkspaceID string `json:"workspaceId"`
		Name        string `json:"name"`
	}
	if err := accountInput(inputJSON, &in); err != nil {
		return accountFail(err)
	}
	res, err := accountService().RenameWorkspace(in.WorkspaceID, in.Name)
	if err != nil {
		return accountFail(err)
	}
	return accountOK(map[string]any{"workspace": res})
}

// AccountWorkspaceLeave ends this account's membership. The engine drops the
// team key and cached bundle here at once; the app drops the workspace's lists.
func AccountWorkspaceLeave(inputJSON string) string {
	var in struct {
		WorkspaceID string `json:"workspaceId"`
	}
	if err := accountInput(inputJSON, &in); err != nil {
		return accountFail(err)
	}
	if err := accountService().LeaveWorkspace(in.WorkspaceID); err != nil {
		return accountFail(err)
	}
	return accountOK(map[string]any{"success": true, "workspaceId": in.WorkspaceID})
}

// AccountWorkspaceDelete deletes a workspace for everyone (owner only).
func AccountWorkspaceDelete(inputJSON string) string {
	var in struct {
		WorkspaceID string `json:"workspaceId"`
	}
	if err := accountInput(inputJSON, &in); err != nil {
		return accountFail(err)
	}
	if err := accountService().DeleteWorkspace(in.WorkspaceID); err != nil {
		return accountFail(err)
	}
	return accountOK(map[string]any{"success": true, "workspaceId": in.WorkspaceID})
}

// AccountWorkspaceHandOver makes an active member the owner.
func AccountWorkspaceHandOver(inputJSON string) string {
	var in struct {
		WorkspaceID string `json:"workspaceId"`
		UserID      string `json:"userId"`
	}
	if err := accountInput(inputJSON, &in); err != nil {
		return accountFail(err)
	}
	if err := accountService().HandOverWorkspace(in.WorkspaceID, in.UserID); err != nil {
		return accountFail(err)
	}
	return accountOK(map[string]any{"success": true})
}

// AccountWorkspaceMembers lists the members of a workspace.
func AccountWorkspaceMembers(inputJSON string) string {
	var in struct {
		WorkspaceID string `json:"workspaceId"`
	}
	if err := accountInput(inputJSON, &in); err != nil {
		return accountFail(err)
	}
	res, err := accountService().ListMembers(in.WorkspaceID)
	if err != nil {
		return accountFail(err)
	}
	return accountOK(map[string]any{"members": memberViews(res)})
}

// AccountWorkspaceSetMemberRole changes a member's role.
func AccountWorkspaceSetMemberRole(inputJSON string) string {
	var in struct {
		WorkspaceID string `json:"workspaceId"`
		UserID      string `json:"userId"`
		Role        string `json:"role"`
	}
	if err := accountInput(inputJSON, &in); err != nil {
		return accountFail(err)
	}
	if err := accountService().SetMemberRole(in.WorkspaceID, in.UserID, in.Role); err != nil {
		return accountFail(err)
	}
	return accountOK(map[string]any{"success": true})
}

// AccountWorkspaceApproveMember admits a member who waits for approval.
func AccountWorkspaceApproveMember(inputJSON string) string {
	var in struct {
		WorkspaceID string `json:"workspaceId"`
		UserID      string `json:"userId"`
	}
	if err := accountInput(inputJSON, &in); err != nil {
		return accountFail(err)
	}
	if err := accountService().ApproveMember(in.WorkspaceID, in.UserID); err != nil {
		return accountFail(err)
	}
	return accountOK(map[string]any{"success": true})
}

// AccountWorkspaceRemoveMember takes a member out of a workspace.
func AccountWorkspaceRemoveMember(inputJSON string) string {
	var in struct {
		WorkspaceID string `json:"workspaceId"`
		UserID      string `json:"userId"`
	}
	if err := accountInput(inputJSON, &in); err != nil {
		return accountFail(err)
	}
	removal, err := accountService().RemoveMember(in.WorkspaceID, in.UserID)
	if err != nil {
		return accountFail(err)
	}
	return accountOK(map[string]any{
		"success":              true,
		"keyChangeNeeded":      removal.KeyChangeNeeded,
		"inviteLinksTurnedOff": removal.InviteLinksTurnedOff,
	})
}

// AccountWorkspaceRoles lists the presets and custom roles of a workspace.
func AccountWorkspaceRoles(inputJSON string) string {
	var in struct {
		WorkspaceID string `json:"workspaceId"`
	}
	if err := accountInput(inputJSON, &in); err != nil {
		return accountFail(err)
	}
	res, err := accountService().ListRoles(in.WorkspaceID)
	if err != nil {
		return accountFail(err)
	}
	return accountOK(res)
}

// AccountWorkspaceSaveRole creates a custom role, or replaces one when roleId is set.
func AccountWorkspaceSaveRole(inputJSON string) string {
	var in struct {
		WorkspaceID string   `json:"workspaceId"`
		RoleID      string   `json:"roleId"`
		Name        string   `json:"name"`
		Permissions []string `json:"permissions"`
	}
	if err := accountInput(inputJSON, &in); err != nil {
		return accountFail(err)
	}
	res, err := accountService().SaveRole(in.WorkspaceID, in.RoleID, in.Name, in.Permissions)
	if err != nil {
		return accountFail(err)
	}
	return accountOK(map[string]any{"role": res})
}

// AccountWorkspaceDeleteRole removes a custom role that no member uses.
func AccountWorkspaceDeleteRole(inputJSON string) string {
	var in struct {
		WorkspaceID string `json:"workspaceId"`
		RoleID      string `json:"roleId"`
	}
	if err := accountInput(inputJSON, &in); err != nil {
		return accountFail(err)
	}
	if err := accountService().DeleteRole(in.WorkspaceID, in.RoleID); err != nil {
		return accountFail(err)
	}
	return accountOK(map[string]any{"success": true})
}

// AccountWorkspacePolicies returns the policy values of a workspace. Only
// admins who may manage policies get them.
func AccountWorkspacePolicies(inputJSON string) string {
	var in struct {
		WorkspaceID string `json:"workspaceId"`
	}
	if err := accountInput(inputJSON, &in); err != nil {
		return accountFail(err)
	}
	res, err := accountService().GetPolicies(in.WorkspaceID)
	if err != nil {
		return accountFail(err)
	}
	return accountOK(map[string]any{"policies": res})
}

// AccountWorkspaceSavePolicies replaces the policy values of a workspace. The
// policies field is the full policy object.
func AccountWorkspaceSavePolicies(inputJSON string) string {
	var in struct {
		WorkspaceID string          `json:"workspaceId"`
		Policies    json.RawMessage `json:"policies"`
	}
	if err := accountInput(inputJSON, &in); err != nil {
		return accountFail(err)
	}
	if len(in.Policies) == 0 {
		return accountFail(account.Fail("invalid_request"))
	}
	res, err := accountService().SavePolicies(in.WorkspaceID, in.Policies)
	if err != nil {
		return accountFail(err)
	}
	return accountOK(map[string]any{"policies": res})
}

// AccountWorkspaceInviteEmail invites an address to a workspace.
func AccountWorkspaceInviteEmail(inputJSON string) string {
	var in struct {
		WorkspaceID string `json:"workspaceId"`
		Email       string `json:"email"`
		Role        string `json:"role"`
	}
	if err := accountInput(inputJSON, &in); err != nil {
		return accountFail(err)
	}
	res, err := accountService().InviteByEmail(in.WorkspaceID, in.Email, in.Role)
	if err != nil {
		return accountFail(err)
	}
	return accountOK(map[string]any{
		"invite":       res.Invite,
		"emailSent":    res.EmailSent,
		"memberStatus": res.MemberStatus,
	})
}

// AccountWorkspaceInviteLink makes an invite link. The reply carries the token
// once; the app builds the link from it.
func AccountWorkspaceInviteLink(inputJSON string) string {
	var in struct {
		WorkspaceID string `json:"workspaceId"`
		Role        string `json:"role"`
	}
	if err := accountInput(inputJSON, &in); err != nil {
		return accountFail(err)
	}
	token, err := accountService().InviteLink(in.WorkspaceID, in.Role)
	if err != nil {
		return accountFail(err)
	}
	return accountOK(map[string]any{"token": token})
}

// AccountWorkspaceInvites lists the pending invites of a workspace.
func AccountWorkspaceInvites(inputJSON string) string {
	var in struct {
		WorkspaceID string `json:"workspaceId"`
	}
	if err := accountInput(inputJSON, &in); err != nil {
		return accountFail(err)
	}
	res, err := accountService().ListInvites(in.WorkspaceID)
	if err != nil {
		return accountFail(err)
	}
	return accountOK(map[string]any{"invites": res})
}

// AccountWorkspaceRevokeInvite turns an invite off.
func AccountWorkspaceRevokeInvite(inputJSON string) string {
	var in struct {
		WorkspaceID string `json:"workspaceId"`
		InviteID    string `json:"inviteId"`
	}
	if err := accountInput(inputJSON, &in); err != nil {
		return accountFail(err)
	}
	if err := accountService().RevokeInvite(in.WorkspaceID, in.InviteID); err != nil {
		return accountFail(err)
	}
	return accountOK(map[string]any{"success": true})
}

// AccountWorkspaceAccept joins the workspace an invite token names.
func AccountWorkspaceAccept(inputJSON string) string {
	var in struct {
		Token string `json:"token"`
	}
	if err := accountInput(inputJSON, &in); err != nil {
		return accountFail(err)
	}
	res, err := accountService().AcceptInvite(in.Token)
	if err != nil {
		return accountFail(err)
	}
	return accountOK(map[string]any{"workspace": res})
}

// AccountWorkspaceSync runs one team pass on this device: it opens team keys
// it holds copies for, hands copies to waiting members, changes a team key
// when the server asks, and drops removed workspaces. It needs the bundle open.
func AccountWorkspaceSync(inputJSON string) string {
	res, err := accountService().SyncWorkspaces()
	if err != nil {
		return accountFail(err)
	}
	return accountOK(res)
}

// AccountTeamSync is the account pass for the app's scheduler and the headless
// daemon. States where there is nothing to do yet (signed out, vault or bundle
// closed) are not errors.
func AccountTeamSync() error {
	_, err := accountService().Pass()
	if ae, ok := err.(*account.Error); ok {
		switch ae.Code {
		case "not_signed_in", "vault_not_open", "bundle_locked":
			return nil
		}
	}
	return err
}
