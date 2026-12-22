package main

import (
	"encoding/json"
	"errors"
	"fmt"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/account"
	"github.com/SyncterOrg/Syncter/go/internal/engine"
	"github.com/SyncterOrg/Syncter/go/internal/session"
)

// approvalRequest is the --approval flag of restore and dump: the ID of an
// approved restore request, from `syncter workspace restore restore-request`.
var approvalRequest string

// Restore scopes the approval rule names. A restore of chosen items asks as
// restore, of a whole backup as whole_backup, a bulk download as bulk_download,
// a copy out as copy_out, a new password key as password_key.
const (
	scopeItems        = account.ScopeRestore
	scopeWholeBackup  = account.ScopeWholeBackup
	scopeBulkDownload = account.ScopeBulkDownload
	scopeCopyOut      = account.ScopeCopyOut
	scopePasswordKey  = account.ScopePasswordKey
)

// restoreAccount is the account side of the approval check. The CLI uses the
// engine; tests use a fake.
type restoreAccount interface {
	// WorkspaceOf returns the workspace a backup belongs to, or "" for a personal backup.
	WorkspaceOf(backupID string) (string, error)
	// Approvers returns the approver count and whether the workspace requires approval.
	Approvers(workspaceID string) (count int, required bool, err error)
	// Request reads one restore request for its requester.
	Request(workspaceID, requestID string) (restoreRequest, error)
	// Use consumes the approved request. It is called once per restore.
	Use(workspaceID, requestID string) error
}

// restoreRequest is the part of a request the gate checks.
type restoreRequest struct {
	Status         string     `json:"status"`
	BackupID       string     `json:"backupId"`
	Kind           string     `json:"kind"`
	GrantExpiresAt *time.Time `json:"grantExpiresAt"`
	Details        *struct {
		Scope string `json:"scope"`
	} `json:"details"`
}

// checkRestoreApproval refuses a restore, download or copy out of a workspace
// backup unless the workspace's approval is granted for this backup and scope.
// Personal backups and workspaces that do not require approval pass. An approval
// can work once, so call this last, after every check that can still fail.
func checkRestoreApproval(acc restoreAccount, backupID, scope, approval string) error {
	ws, err := acc.WorkspaceOf(backupID)
	if err != nil || ws == "" {
		return err
	}
	count, required, err := acc.Approvers(ws)
	if err != nil {
		return err
	}
	if !required {
		return nil
	}
	if count == 0 {
		return account.Fail("approver_missing")
	}
	if approval == "" {
		return fmt.Errorf("This restore needs approval. Ask first with: syncter workspace restore restore-request %s %s --scope %s, then pass --approval <request-id>.", ws, backupID, scope)
	}
	req, err := acc.Request(ws, approval)
	if err != nil {
		return err
	}
	switch req.Status {
	case "approved":
	case "denied":
		return errors.New("This request was denied.")
	default:
		return errors.New("This request is not approved yet.")
	}
	if req.BackupID != backupID || req.Kind != serverKind(scope) || (req.Details != nil && req.Details.Scope != scope) {
		return errors.New("This approval is for another backup or scope.")
	}
	if req.GrantExpiresAt != nil && !req.GrantExpiresAt.After(time.Now()) {
		return errors.New("This approval has expired. Ask for approval again.")
	}
	return acc.Use(ws, approval)
}

// serverKind maps a scope to the kind the server stores: whole backups are
// stored as restores.
func serverKind(scope string) string {
	switch scope {
	case scopeWholeBackup:
		return "restore"
	}
	return scope
}

// approvals is the account the commands ask. Tests replace it.
var approvals restoreAccount = engineRestoreAccount{}

// engineRestoreAccount reads the account through the engine exports.
type engineRestoreAccount struct{}

func (engineRestoreAccount) WorkspaceOf(backupID string) (string, error) {
	in := mustJSON(map[string]string{"backupId": backupID})
	data, err := session.ParseEnvelope(engine.KeyStoreBackupSettingsGet(in))
	if err != nil {
		return "", err
	}
	var out struct {
		Found    bool `json:"found"`
		Settings *struct {
			WorkspaceID string `json:"workspaceId"`
		} `json:"settings"`
	}
	if err := json.Unmarshal(data, &out); err != nil {
		return "", err
	}
	if !out.Found || out.Settings == nil {
		return "", nil
	}
	return out.Settings.WorkspaceID, nil
}

func (engineRestoreAccount) Approvers(ws string) (int, bool, error) {
	data, err := session.ParseEnvelope(engine.AccountRestoreApprovers(mustJSON(map[string]string{"workspaceId": ws})))
	if err != nil {
		return 0, false, err
	}
	var out struct {
		Approvers []json.RawMessage `json:"approvers"`
		Required  bool              `json:"required"`
	}
	if err := json.Unmarshal(data, &out); err != nil {
		return 0, false, err
	}
	return len(out.Approvers), out.Required, nil
}

func (engineRestoreAccount) Request(ws, id string) (restoreRequest, error) {
	data, err := session.ParseEnvelope(engine.AccountRestoreStatus(mustJSON(map[string]string{"workspaceId": ws, "requestId": id})))
	if err != nil {
		return restoreRequest{}, err
	}
	var out struct {
		Request restoreRequest `json:"request"`
	}
	if err := json.Unmarshal(data, &out); err != nil {
		return restoreRequest{}, err
	}
	return out.Request, nil
}

func (engineRestoreAccount) Use(ws, id string) error {
	_, err := session.ParseEnvelope(engine.AccountRestoreUse(mustJSON(map[string]string{"workspaceId": ws, "requestId": id})))
	return err
}
