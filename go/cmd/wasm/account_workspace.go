//go:build js && wasm

package main

import (
	"encoding/json"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/account"
)

// memberView is a member as the app shows it, the same shape as the desktop's.
type memberView struct {
	UserID     string    `json:"userId"`
	Email      string    `json:"email"`
	Role       string    `json:"role"`
	RoleName   string    `json:"roleName"`
	Status     string    `json:"status"`
	HasTeamKey bool      `json:"hasTeamKey"`
	CreatedAt  time.Time `json:"createdAt"`
}

// workspaceAccountMethod runs one workspace, team, audit or restore export on
// the web. ok is false when method is not one of them. Each method mirrors its
// desktop export: the same input names and the same output fields.
func workspaceAccountMethod(method, payload string) (out string, ok bool) {
	svc := browserAccount
	switch method {
	case "accountWorkspaceList":
		res, err := svc.ListWorkspaces()
		return accountOKJSON(map[string]any{"workspaces": res}, err), true
	case "accountWorkspaceCreate":
		var in struct {
			Name string `json:"name"`
		}
		if err := accountInputJSON(payload, &in); err != nil {
			return accountBadJSON(err), true
		}
		res, err := svc.CreateWorkspace(in.Name)
		return accountOKJSON(map[string]any{"workspace": res}, err), true
	case "accountWorkspaceRename":
		var in struct {
			WorkspaceID string `json:"workspaceId"`
			Name        string `json:"name"`
		}
		if err := accountInputJSON(payload, &in); err != nil {
			return accountBadJSON(err), true
		}
		res, err := svc.RenameWorkspace(in.WorkspaceID, in.Name)
		return accountOKJSON(map[string]any{"workspace": res}, err), true
	case "accountWorkspaceLeave":
		var in struct {
			WorkspaceID string `json:"workspaceId"`
		}
		if err := accountInputJSON(payload, &in); err != nil {
			return accountBadJSON(err), true
		}
		err := svc.LeaveWorkspace(in.WorkspaceID)
		return accountOKJSON(map[string]any{"success": true, "workspaceId": in.WorkspaceID}, err), true
	case "accountWorkspaceDelete":
		var in struct {
			WorkspaceID string `json:"workspaceId"`
		}
		if err := accountInputJSON(payload, &in); err != nil {
			return accountBadJSON(err), true
		}
		err := svc.DeleteWorkspace(in.WorkspaceID)
		return accountOKJSON(map[string]any{"success": true, "workspaceId": in.WorkspaceID}, err), true
	case "accountWorkspaceHandOver":
		var in struct {
			WorkspaceID string `json:"workspaceId"`
			UserID      string `json:"userId"`
		}
		if err := accountInputJSON(payload, &in); err != nil {
			return accountBadJSON(err), true
		}
		err := svc.HandOverWorkspace(in.WorkspaceID, in.UserID)
		return accountOKJSON(map[string]bool{"success": true}, err), true
	case "accountWorkspaceMembers":
		var in struct {
			WorkspaceID string `json:"workspaceId"`
		}
		if err := accountInputJSON(payload, &in); err != nil {
			return accountBadJSON(err), true
		}
		res, err := svc.ListMembers(in.WorkspaceID)
		return accountOKJSON(map[string]any{"members": memberViews(res)}, err), true
	case "accountWorkspaceSetMemberRole":
		var in struct {
			WorkspaceID string `json:"workspaceId"`
			UserID      string `json:"userId"`
			Role        string `json:"role"`
		}
		if err := accountInputJSON(payload, &in); err != nil {
			return accountBadJSON(err), true
		}
		err := svc.SetMemberRole(in.WorkspaceID, in.UserID, in.Role)
		return accountOKJSON(map[string]bool{"success": true}, err), true
	case "accountWorkspaceApproveMember":
		var in struct {
			WorkspaceID string `json:"workspaceId"`
			UserID      string `json:"userId"`
		}
		if err := accountInputJSON(payload, &in); err != nil {
			return accountBadJSON(err), true
		}
		err := svc.ApproveMember(in.WorkspaceID, in.UserID)
		return accountOKJSON(map[string]bool{"success": true}, err), true
	case "accountWorkspaceRemoveMember":
		var in struct {
			WorkspaceID string `json:"workspaceId"`
			UserID      string `json:"userId"`
		}
		if err := accountInputJSON(payload, &in); err != nil {
			return accountBadJSON(err), true
		}
		removal, err := svc.RemoveMember(in.WorkspaceID, in.UserID)
		return accountOKJSON(map[string]any{
			"success":              true,
			"keyChangeNeeded":      removal.KeyChangeNeeded,
			"inviteLinksTurnedOff": removal.InviteLinksTurnedOff,
		}, err), true
	case "accountWorkspaceRoles":
		var in struct {
			WorkspaceID string `json:"workspaceId"`
		}
		if err := accountInputJSON(payload, &in); err != nil {
			return accountBadJSON(err), true
		}
		res, err := svc.ListRoles(in.WorkspaceID)
		return accountOKJSON(res, err), true
	case "accountWorkspaceSaveRole":
		var in struct {
			WorkspaceID string   `json:"workspaceId"`
			RoleID      string   `json:"roleId"`
			Name        string   `json:"name"`
			Permissions []string `json:"permissions"`
		}
		if err := accountInputJSON(payload, &in); err != nil {
			return accountBadJSON(err), true
		}
		res, err := svc.SaveRole(in.WorkspaceID, in.RoleID, in.Name, in.Permissions)
		return accountOKJSON(map[string]any{"role": res}, err), true
	case "accountWorkspaceDeleteRole":
		var in struct {
			WorkspaceID string `json:"workspaceId"`
			RoleID      string `json:"roleId"`
		}
		if err := accountInputJSON(payload, &in); err != nil {
			return accountBadJSON(err), true
		}
		err := svc.DeleteRole(in.WorkspaceID, in.RoleID)
		return accountOKJSON(map[string]bool{"success": true}, err), true
	case "accountWorkspacePolicies":
		var in struct {
			WorkspaceID string `json:"workspaceId"`
		}
		if err := accountInputJSON(payload, &in); err != nil {
			return accountBadJSON(err), true
		}
		res, err := svc.GetPolicies(in.WorkspaceID)
		return accountOKJSON(map[string]any{"policies": res}, err), true
	case "accountWorkspaceSavePolicies":
		var in struct {
			WorkspaceID string          `json:"workspaceId"`
			Policies    json.RawMessage `json:"policies"`
		}
		if err := accountInputJSON(payload, &in); err != nil {
			return accountBadJSON(err), true
		}
		if len(in.Policies) == 0 {
			return accountFailJSON(account.Fail("invalid_request")), true
		}
		res, err := svc.SavePolicies(in.WorkspaceID, in.Policies)
		return accountOKJSON(map[string]any{"policies": res}, err), true
	case "accountWorkspaceInviteEmail":
		var in struct {
			WorkspaceID string `json:"workspaceId"`
			Email       string `json:"email"`
			Role        string `json:"role"`
		}
		if err := accountInputJSON(payload, &in); err != nil {
			return accountBadJSON(err), true
		}
		res, err := svc.InviteByEmail(in.WorkspaceID, in.Email, in.Role)
		return accountOKJSON(map[string]any{
			"invite":       res.Invite,
			"emailSent":    res.EmailSent,
			"memberStatus": res.MemberStatus,
		}, err), true
	case "accountWorkspaceInviteLink":
		var in struct {
			WorkspaceID string `json:"workspaceId"`
			Role        string `json:"role"`
		}
		if err := accountInputJSON(payload, &in); err != nil {
			return accountBadJSON(err), true
		}
		token, err := svc.InviteLink(in.WorkspaceID, in.Role)
		return accountOKJSON(map[string]any{"token": token}, err), true
	case "accountWorkspaceInvites":
		var in struct {
			WorkspaceID string `json:"workspaceId"`
		}
		if err := accountInputJSON(payload, &in); err != nil {
			return accountBadJSON(err), true
		}
		res, err := svc.ListInvites(in.WorkspaceID)
		return accountOKJSON(map[string]any{"invites": res}, err), true
	case "accountWorkspaceRevokeInvite":
		var in struct {
			WorkspaceID string `json:"workspaceId"`
			InviteID    string `json:"inviteId"`
		}
		if err := accountInputJSON(payload, &in); err != nil {
			return accountBadJSON(err), true
		}
		err := svc.RevokeInvite(in.WorkspaceID, in.InviteID)
		return accountOKJSON(map[string]bool{"success": true}, err), true
	case "accountWorkspaceAccept":
		var in struct {
			Token string `json:"token"`
		}
		if err := accountInputJSON(payload, &in); err != nil {
			return accountBadJSON(err), true
		}
		res, err := svc.AcceptInvite(in.Token)
		return accountOKJSON(map[string]any{"workspace": res}, err), true
	case "accountWorkspaceSync":
		res, err := svc.SyncWorkspaces()
		return accountOKJSON(res, err), true
	case "accountWorkspaceSSOGet":
		var in struct {
			WorkspaceID string `json:"workspaceId"`
		}
		if err := accountInputJSON(payload, &in); err != nil {
			return accountBadJSON(err), true
		}
		res, err := svc.WorkspaceSSOGet(in.WorkspaceID)
		return accountOKJSON(map[string]any{"sso": res}, err), true
	case "accountWorkspaceSSOSave":
		var in struct {
			WorkspaceID   string `json:"workspaceId"`
			Issuer        string `json:"issuer"`
			ClientID      string `json:"clientId"`
			ClientSecret  string `json:"clientSecret"`
			RequireSignIn bool   `json:"requireSignIn"`
		}
		if err := accountInputJSON(payload, &in); err != nil {
			return accountBadJSON(err), true
		}
		res, err := svc.WorkspaceSSOSave(in.WorkspaceID, in.Issuer, in.ClientID, in.ClientSecret, in.RequireSignIn)
		return accountOKJSON(map[string]any{"sso": res}, err), true
	case "accountWorkspaceSSODelete":
		var in struct {
			WorkspaceID string `json:"workspaceId"`
		}
		if err := accountInputJSON(payload, &in); err != nil {
			return accountBadJSON(err), true
		}
		err := svc.WorkspaceSSODelete(in.WorkspaceID)
		return accountOKJSON(map[string]bool{"success": true}, err), true
	case "accountWorkspaceDomains":
		var in struct {
			WorkspaceID string `json:"workspaceId"`
		}
		if err := accountInputJSON(payload, &in); err != nil {
			return accountBadJSON(err), true
		}
		res, err := svc.WorkspaceDomains(in.WorkspaceID)
		return accountOKJSON(map[string]any{"domains": res}, err), true
	case "accountWorkspaceDomainAdd":
		var in struct {
			WorkspaceID string `json:"workspaceId"`
			Domain      string `json:"domain"`
		}
		if err := accountInputJSON(payload, &in); err != nil {
			return accountBadJSON(err), true
		}
		res, err := svc.WorkspaceDomainAdd(in.WorkspaceID, in.Domain)
		return accountOKJSON(map[string]any{"domain": res}, err), true
	case "accountWorkspaceDomainVerify":
		var in struct {
			WorkspaceID string `json:"workspaceId"`
			Domain      string `json:"domain"`
		}
		if err := accountInputJSON(payload, &in); err != nil {
			return accountBadJSON(err), true
		}
		res, err := svc.WorkspaceDomainVerify(in.WorkspaceID, in.Domain)
		return accountOKJSON(map[string]any{"domain": res}, err), true
	case "accountWorkspaceDomainRemove":
		var in struct {
			WorkspaceID string `json:"workspaceId"`
			Domain      string `json:"domain"`
		}
		if err := accountInputJSON(payload, &in); err != nil {
			return accountBadJSON(err), true
		}
		err := svc.WorkspaceDomainRemove(in.WorkspaceID, in.Domain)
		return accountOKJSON(map[string]bool{"success": true}, err), true
	case "accountRestoreApprovers":
		var in struct {
			WorkspaceID string `json:"workspaceId"`
		}
		if err := accountInputJSON(payload, &in); err != nil {
			return accountBadJSON(err), true
		}
		res, required, err := svc.RestoreApproval(in.WorkspaceID)
		return accountOKJSON(map[string]any{"approvers": res, "required": required}, err), true
	case "accountRestoreRequest":
		var in struct {
			WorkspaceID string                 `json:"workspaceId"`
			Details     account.RestoreDetails `json:"details"`
		}
		if err := accountInputJSON(payload, &in); err != nil {
			return accountBadJSON(err), true
		}
		res, err := svc.RequestRestore(in.WorkspaceID, in.Details)
		return accountOKJSON(map[string]any{"request": res}, err), true
	case "accountRestoreRequests":
		var in struct {
			WorkspaceID string `json:"workspaceId"`
		}
		if err := accountInputJSON(payload, &in); err != nil {
			return accountBadJSON(err), true
		}
		res, err := svc.RestoreRequests(in.WorkspaceID)
		return accountOKJSON(map[string]any{"requests": res}, err), true
	case "accountRestoreStatus":
		var in struct {
			WorkspaceID string `json:"workspaceId"`
			RequestID   string `json:"requestId"`
		}
		if err := accountInputJSON(payload, &in); err != nil {
			return accountBadJSON(err), true
		}
		res, err := svc.RestoreRequest(in.WorkspaceID, in.RequestID)
		return accountOKJSON(map[string]any{"request": res}, err), true
	case "accountRestoreAnswer":
		var in struct {
			WorkspaceID string `json:"workspaceId"`
			RequestID   string `json:"requestId"`
			Approve     bool   `json:"approve"`
		}
		if err := accountInputJSON(payload, &in); err != nil {
			return accountBadJSON(err), true
		}
		res, err := svc.AnswerRestoreRequest(in.WorkspaceID, in.RequestID, in.Approve)
		return accountOKJSON(map[string]any{"request": res}, err), true
	case "accountRestoreUse":
		var in struct {
			WorkspaceID string `json:"workspaceId"`
			RequestID   string `json:"requestId"`
		}
		if err := accountInputJSON(payload, &in); err != nil {
			return accountBadJSON(err), true
		}
		res, err := svc.UseRestoreGrant(in.WorkspaceID, in.RequestID)
		return accountOKJSON(map[string]any{"request": res}, err), true
	case "accountAuditList":
		var in struct {
			WorkspaceID string `json:"workspaceId"`
			Before      uint   `json:"before"`
			Kind        string `json:"kind"`
			Text        string `json:"text"`
			Limit       int    `json:"limit"`
		}
		if err := accountInputJSON(payload, &in); err != nil {
			return accountBadJSON(err), true
		}
		res, err := svc.ListAudit(in.WorkspaceID, account.AuditQuery{
			Before: in.Before,
			Kind:   in.Kind,
			Text:   in.Text,
			Limit:  in.Limit,
		})
		return accountOKJSON(res, err), true
	}
	return "", false
}

// memberViews drops the account public keys, which the app never gets.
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
