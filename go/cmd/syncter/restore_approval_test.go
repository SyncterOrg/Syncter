package main

import (
	"strings"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/account"
)

// fakeRestoreAccount stands in for the account engine.
type fakeRestoreAccount struct {
	workspace string
	count     int
	required  bool
	req       restoreRequest
	useErr    error
	useCalls  int
	reqCalls  int
}

func (f *fakeRestoreAccount) WorkspaceOf(string) (string, error) { return f.workspace, nil }

func (f *fakeRestoreAccount) Approvers(string) (int, bool, error) {
	return f.count, f.required, nil
}

func (f *fakeRestoreAccount) Request(string, string) (restoreRequest, error) {
	f.reqCalls++
	return f.req, nil
}

func (f *fakeRestoreAccount) Use(string, string) error {
	f.useCalls++
	return f.useErr
}

func approvedRequest(backup, kind string) restoreRequest {
	return restoreRequest{Status: "approved", BackupID: backup, Kind: kind}
}

func TestPersonalBackupNeverAsks(t *testing.T) {
	acc := &fakeRestoreAccount{workspace: "", required: true}
	if err := checkRestoreApproval(acc, "b1", scopeWholeBackup, ""); err != nil {
		t.Fatalf("personal backup refused: %v", err)
	}
	if acc.reqCalls+acc.useCalls != 0 {
		t.Fatalf("personal backup touched approval: %+v", acc)
	}
}

func TestWorkspaceWithoutRequiredApprovalPasses(t *testing.T) {
	acc := &fakeRestoreAccount{workspace: "ws", count: 2, required: false}
	if err := checkRestoreApproval(acc, "b1", scopeCopyOut, ""); err != nil {
		t.Fatalf("refused without approval required: %v", err)
	}
	if acc.useCalls != 0 {
		t.Fatal("approval used though not required")
	}
}

func TestRequiredWithNoApproverStops(t *testing.T) {
	acc := &fakeRestoreAccount{workspace: "ws", required: true}
	err := checkRestoreApproval(acc, "b1", scopeWholeBackup, "req-1")
	want := "Nobody can approve restores in this workspace right now. Ask an admin to choose an approver."
	if err == nil || err.Error() != want {
		t.Fatalf("err = %v, want %q", err, want)
	}
}

func TestRequiredWithoutApprovalNamesRestoreRequest(t *testing.T) {
	acc := &fakeRestoreAccount{workspace: "ws", count: 1, required: true}
	err := checkRestoreApproval(acc, "b1", scopeCopyOut, "")
	if err == nil || !strings.Contains(err.Error(), "syncter workspace restore restore-request ws b1 --scope copy_out") {
		t.Fatalf("err = %v", err)
	}
	if acc.useCalls != 0 || acc.reqCalls != 0 {
		t.Fatal("refused restore still called the account")
	}
}

func TestApprovedRequestIsUsedOnce(t *testing.T) {
	acc := &fakeRestoreAccount{workspace: "ws", count: 1, required: true, req: approvedRequest("b1", "restore")}
	if err := checkRestoreApproval(acc, "b1", scopeWholeBackup, "req-1"); err != nil {
		t.Fatalf("approved restore refused: %v", err)
	}
	if acc.useCalls != 1 {
		t.Fatalf("use calls = %d, want 1", acc.useCalls)
	}
}

func TestApprovalStateAndTargetAreChecked(t *testing.T) {
	past := time.Now().Add(-time.Hour)
	cases := map[string]struct {
		req   restoreRequest
		scope string
		want  string
	}{
		"pending":      {restoreRequest{Status: "pending", BackupID: "b1", Kind: "copy_out"}, scopeCopyOut, "This request is not approved yet."},
		"denied":       {restoreRequest{Status: "denied", BackupID: "b1", Kind: "copy_out"}, scopeCopyOut, "This request was denied."},
		"other backup": {approvedRequest("b2", "copy_out"), scopeCopyOut, "This approval is for another backup or scope."},
		"other kind":   {approvedRequest("b1", "bulk_download"), scopeCopyOut, "This approval is for another backup or scope."},
		"other scope": {restoreRequest{Status: "approved", BackupID: "b1", Kind: "restore", Details: &struct {
			Scope string `json:"scope"`
		}{Scope: "restore"}}, scopeWholeBackup, "This approval is for another backup or scope."},
		"expired": {restoreRequest{Status: "approved", BackupID: "b1", Kind: "copy_out", GrantExpiresAt: &past}, scopeCopyOut, "This approval has expired. Ask for approval again."},
	}
	for name, c := range cases {
		acc := &fakeRestoreAccount{workspace: "ws", count: 1, required: true, req: c.req}
		err := checkRestoreApproval(acc, "b1", c.scope, "req-1")
		if err == nil || err.Error() != c.want {
			t.Errorf("%s: err = %v, want %q", name, err, c.want)
		}
		if acc.useCalls != 0 {
			t.Errorf("%s: approval used on refusal", name)
		}
	}
}

func TestGrantExpiredAtUseKeepsRestoreText(t *testing.T) {
	acc := &fakeRestoreAccount{
		workspace: "ws", count: 1, required: true,
		req:    approvedRequest("b1", "copy_out"),
		useErr: &account.Error{Code: "grant_expired", Message: "This approval has expired. Ask for approval again."},
	}
	err := checkRestoreApproval(acc, "b1", scopeCopyOut, "req-1")
	if err == nil || err.Error() != "This approval has expired. Ask for approval again." {
		t.Fatalf("err = %v", err)
	}
}

func TestServerKindMapsWholeBackupToRestore(t *testing.T) {
	if serverKind(scopeWholeBackup) != "restore" || serverKind(scopeCopyOut) != "copy_out" || serverKind(scopePasswordKey) != "password_key" {
		t.Fatal("server kinds wrong")
	}
}

// A new password opens the whole backup outside Syncter.
func TestAPasswordKeyOfAWorkspaceBackupAsksForAnApproval(t *testing.T) {
	newLocalRepo(t, 1)
	t.Setenv("SYNCTER_NEW_REPO_PASSWORD", "another-password")
	id := storedRepo(t, "r").ID
	acc := &fakeRestoreAccount{workspace: "w1", count: 1, required: true}
	useApprovals(t, acc)
	if _, _, err := runCLICapture(t, "key", "add"); err == nil || !strings.Contains(err.Error(), "--scope "+scopePasswordKey) {
		t.Errorf("without an approval: %v", err)
	}
	// An approved restore of the whole backup ends; a password goes on opening it.
	acc.req = approvedRequest(id, "restore")
	if _, _, err := runCLICapture(t, "key", "add", "--approval", "req-1"); err == nil || acc.useCalls != 0 {
		t.Errorf("with the approval of a restore: %v, used %d times", err, acc.useCalls)
	}
	acc.req = approvedRequest(id, "password_key")
	mustRunCLI(t, "key", "add", "--approval", "req-1")
	if acc.useCalls != 1 {
		t.Errorf("the approval was used %d times", acc.useCalls)
	}
}
