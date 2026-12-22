//go:build !js

package engine

import (
	"github.com/SyncterOrg/Syncter/go/internal/account"
)

// ============================================================================
// ACCOUNT EXPORTS — Restore approvals and the audit log
// ============================================================================

// AccountRestoreApprovers lists who approves restores in a workspace: user id
// and email, and required (approval on). Required with no approver means
// nobody can approve now. The account keys stay in the engine.
func AccountRestoreApprovers(inputJSON string) string {
	var in struct {
		WorkspaceID string `json:"workspaceId"`
	}
	if err := accountInput(inputJSON, &in); err != nil {
		return accountFail(err)
	}
	res, required, err := accountService().RestoreApproval(in.WorkspaceID)
	if err != nil {
		return accountFail(err)
	}
	return accountOK(map[string]any{"approvers": res, "required": required})
}

// AccountRestoreRequest asks the approvers to allow a restore, a bulk download
// or a copy out. details is structured: backupId, backupName, versionAt, scope
// (restore, whole_backup, bulk_download, copy_out or password_key), paths, totalSize. The
// engine seals it for the approvers.
func AccountRestoreRequest(inputJSON string) string {
	var in struct {
		WorkspaceID string                 `json:"workspaceId"`
		Details     account.RestoreDetails `json:"details"`
	}
	if err := accountInput(inputJSON, &in); err != nil {
		return accountFail(err)
	}
	res, err := accountService().RequestRestore(in.WorkspaceID, in.Details)
	if err != nil {
		return accountFail(err)
	}
	return accountOK(map[string]any{"request": res})
}

// AccountRestoreRequests lists the pending requests this account may decide
// on. Details open only for the named approvers.
func AccountRestoreRequests(inputJSON string) string {
	var in struct {
		WorkspaceID string `json:"workspaceId"`
	}
	if err := accountInput(inputJSON, &in); err != nil {
		return accountFail(err)
	}
	res, err := accountService().RestoreRequests(in.WorkspaceID)
	if err != nil {
		return accountFail(err)
	}
	return accountOK(map[string]any{"requests": res})
}

// AccountRestoreStatus reads one request for its requester or an approver.
func AccountRestoreStatus(inputJSON string) string {
	var in struct {
		WorkspaceID string `json:"workspaceId"`
		RequestID   string `json:"requestId"`
	}
	if err := accountInput(inputJSON, &in); err != nil {
		return accountFail(err)
	}
	res, err := accountService().RestoreRequest(in.WorkspaceID, in.RequestID)
	if err != nil {
		return accountFail(err)
	}
	return accountOK(map[string]any{"request": res})
}

// AccountRestoreAnswer approves or denies a request. Named approvers only.
func AccountRestoreAnswer(inputJSON string) string {
	var in struct {
		WorkspaceID string `json:"workspaceId"`
		RequestID   string `json:"requestId"`
		Approve     bool   `json:"approve"`
	}
	if err := accountInput(inputJSON, &in); err != nil {
		return accountFail(err)
	}
	res, err := accountService().AnswerRestoreRequest(in.WorkspaceID, in.RequestID, in.Approve)
	if err != nil {
		return accountFail(err)
	}
	return accountOK(map[string]any{"request": res})
}

// AccountRestoreUse is the grant check a restore runs first. A one use approval
// is consumed here. Call it once per restore; a failure means do not restore.
func AccountRestoreUse(inputJSON string) string {
	var in struct {
		WorkspaceID string `json:"workspaceId"`
		RequestID   string `json:"requestId"`
	}
	if err := accountInput(inputJSON, &in); err != nil {
		return accountFail(err)
	}
	res, err := accountService().UseRestoreGrant(in.WorkspaceID, in.RequestID)
	if err != nil {
		return accountFail(err)
	}
	return accountOK(map[string]any{"request": res})
}

// AccountAuditList reads the audit log, newest first, for an admin's device.
// kind is "" (all), restore, delete, member or other; text is searched without
// case. Each entry holds codes and fields; the app words them.
// nextBefore is set when more matches remain.
func AccountAuditList(inputJSON string) string {
	var in struct {
		WorkspaceID string `json:"workspaceId"`
		Before      uint   `json:"before"`
		Kind        string `json:"kind"`
		Text        string `json:"text"`
		Limit       int    `json:"limit"`
	}
	if err := accountInput(inputJSON, &in); err != nil {
		return accountFail(err)
	}
	res, err := accountService().ListAudit(in.WorkspaceID, account.AuditQuery{
		Before: in.Before,
		Kind:   in.Kind,
		Text:   in.Text,
		Limit:  in.Limit,
	})
	if err != nil {
		return accountFail(err)
	}
	return accountOK(res)
}
