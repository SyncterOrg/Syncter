package accounts

import (
	"encoding/json"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/account"
)

// signedUp makes an account with its own device and finishes sign-up with the
// email code from the server log. The device holds the bundle open afterwards.
func signedUp(t *testing.T, root string, logs *syncBuffer, email string) device {
	t.Helper()
	d := newDevice(t)
	_, err := d.svc.SignUp(account.SignUpInput{
		Email: email, Password: accountPassword, DeviceName: "Workspace test", Platform: "linux", ServerURL: root,
	})
	must(t, err)
	conf, err := d.svc.ConfirmEmail(waitCode(t, logs, email, "signup_verify"))
	must(t, err)
	if !conf.SetupDone {
		t.Fatalf("setup not done for %s", email)
	}
	return d
}

// syncOnce runs one team pass and fails on error.
func syncOnce(t *testing.T, svc *account.Service) account.TeamSyncResult {
	t.Helper()
	res, err := svc.SyncWorkspaces()
	must(t, err)
	return res
}

func containsID(ids []string, id string) bool {
	for _, got := range ids {
		if got == id {
			return true
		}
	}
	return false
}

// workspaceFor returns this account's view of one workspace.
func workspaceFor(t *testing.T, svc *account.Service, id string) account.Workspace {
	t.Helper()
	list, err := svc.ListWorkspaces()
	must(t, err)
	for _, ws := range list {
		if ws.ID == id {
			return ws
		}
	}
	t.Fatalf("workspace %s is not in the list", id)
	return account.Workspace{}
}

// userIDFor finds a member's user id by email from the owner's member list.
func userIDFor(t *testing.T, svc *account.Service, id, email string) string {
	t.Helper()
	members, err := svc.ListMembers(id)
	must(t, err)
	for _, m := range members {
		if m.Email == email {
			return m.UserID
		}
	}
	t.Fatalf("no member with the test email in workspace %s", id)
	return ""
}

// teamKeyOf returns the team key this device stores for a workspace. The test
// compares the values only and never prints them.
func teamKeyOf(t *testing.T, svc *account.Service, id string) string {
	t.Helper()
	b, err := svc.Bundle()
	must(t, err)
	return b.TeamKeys[id]
}

// setPolicy reads the full policy object, changes it and saves it.
func setPolicy(t *testing.T, svc *account.Service, id string, change func(map[string]any)) {
	t.Helper()
	raw, err := svc.GetPolicies(id)
	must(t, err)
	var policy map[string]any
	must(t, json.Unmarshal(raw, &policy))
	change(policy)
	encoded, err := json.Marshal(policy)
	must(t, err)
	_, err = svc.SavePolicies(id, encoded)
	must(t, err)
}

// TestWorkspaceFlowAgainstRealServer runs the workspace key life cycle on the
// real server: create, link invite and hand-out, refusal for a member outside
// company sign-in, removal with a key change, a leave, removal wipe, the audit
// log, and restore approval.
func TestWorkspaceFlowAgainstRealServer(t *testing.T) {
	bin := buildServer(t)
	root, logs := startServer(t, bin)
	owner := signedUp(t, root, logs, "ws-owner@example.test")
	member := signedUp(t, root, logs, "ws-member@example.test")
	late := signedUp(t, root, logs, "ws-late@example.test")
	admin := signedUp(t, root, logs, "ws-admin@example.test")

	ws, err := owner.svc.CreateWorkspace("Test team")
	must(t, err)
	wsID := ws.ID
	if teamKeyOf(t, owner.svc, wsID) == "" {
		t.Fatal("owner has no team key after create")
	}

	// A link invite joins the member with no copy: the member waits.
	token, err := owner.svc.InviteLink(wsID, "member")
	must(t, err)
	_, err = member.svc.AcceptInvite(token)
	must(t, err)
	if !workspaceFor(t, member.svc, wsID).WaitingForTeam {
		t.Fatal("member without a copy is not waiting for the team")
	}

	// The owner's device hands out the copy; the member's device opens it.
	if res := syncOnce(t, owner.svc); res.HandedOut != 1 {
		t.Fatalf("owner hand-out = %+v, want one copy", res)
	}
	if res := syncOnce(t, member.svc); !containsID(res.Opened, wsID) {
		t.Fatalf("member pass = %+v, want the team key opened", res)
	}
	if workspaceFor(t, member.svc, wsID).WaitingForTeam {
		t.Fatal("member still waits after the copy opened")
	}

	// A plain member is refused the audit log while still in the workspace.
	if _, err := member.svc.ListAudit(wsID, account.AuditQuery{Limit: 10}); err == nil {
		t.Fatal("a plain member read the audit log")
	} else if codeOf(err) != "permission_denied" {
		t.Fatalf("plain member audit error = %v, want permission_denied", err)
	}

	// Outside company sign-in only members who manage members hand out keys:
	// a plain member's pass hands out nothing, and the owner's pass does.
	setPolicy(t, owner.svc, wsID, func(p map[string]any) { p["teamKeyMode"] = "admin_signed_invites" })
	lateToken, err := owner.svc.InviteLink(wsID, "member")
	must(t, err)
	_, err = late.svc.AcceptInvite(lateToken)
	must(t, err)
	if res := syncOnce(t, member.svc); res.HandedOut != 0 {
		t.Fatalf("plain member handed out %d copies, want 0", res.HandedOut)
	}
	if res := syncOnce(t, owner.svc); res.HandedOut != 1 {
		t.Fatalf("owner hand-out = %+v, want one copy", res)
	}
	if res := syncOnce(t, late.svc); !containsID(res.Opened, wsID) {
		t.Fatalf("late member pass = %+v, want the team key opened", res)
	}

	// Removing the member changes the team key. The owner's device makes the
	// change; the remaining member opens the new key; the removed device loses
	// the workspace on its next pass.
	memberID := userIDFor(t, owner.svc, wsID, "ws-member@example.test")
	removal, err := owner.svc.RemoveMember(wsID, memberID)
	must(t, err)
	if !removal.KeyChangeNeeded {
		t.Fatal("removing a member did not set keyChangeNeeded")
	}
	if removal.InviteLinksTurnedOff != 2 {
		t.Fatalf("invite links turned off = %d, want the two open ones", removal.InviteLinksTurnedOff)
	}
	if res := syncOnce(t, owner.svc); !containsID(res.Rotated, wsID) {
		t.Fatalf("owner pass = %+v, want the team key changed", res)
	}
	before := teamKeyOf(t, late.svc, wsID)
	if res := syncOnce(t, late.svc); !containsID(res.Opened, wsID) {
		t.Fatalf("remaining member pass = %+v, want the new key opened", res)
	}
	if teamKeyOf(t, late.svc, wsID) == before || teamKeyOf(t, late.svc, wsID) != teamKeyOf(t, owner.svc, wsID) {
		t.Fatal("remaining member does not hold the owner's new team key")
	}
	if res := syncOnce(t, member.svc); !containsID(res.Removed, wsID) {
		t.Fatalf("removed member pass = %+v, want the workspace removed", res)
	}
	if teamKeyOf(t, member.svc, wsID) != "" {
		t.Fatal("removed member still holds the team key")
	}

	// A voluntary leave also changes the key, and the leaving device drops the
	// workspace at once.
	must(t, late.svc.LeaveWorkspace(wsID))
	if teamKeyOf(t, late.svc, wsID) != "" {
		t.Fatal("leaving device still holds the team key")
	}
	if res := syncOnce(t, owner.svc); !containsID(res.Rotated, wsID) {
		t.Fatalf("owner pass after the leave = %+v, want the team key changed", res)
	}

	// Audit: admins read entries and search them.
	page, err := owner.svc.ListAudit(wsID, account.AuditQuery{Limit: 50})
	must(t, err)
	if !hasAction(page, "member_removed") {
		t.Fatalf("audit lacks the removal: %+v", page)
	}
	members, err := owner.svc.ListAudit(wsID, account.AuditQuery{Limit: 50, Kind: "member"})
	must(t, err)
	for _, e := range members.Entries {
		if e.Kind != "member" {
			t.Fatalf("kind filter returned %q", e.Kind)
		}
	}
	found, err := owner.svc.ListAudit(wsID, account.AuditQuery{Limit: 50, Text: "removed"})
	must(t, err)
	if len(found.Entries) == 0 || found.Entries[0].Action != "member_removed" {
		t.Fatalf("text search for removed = %+v", found.Entries)
	}

	// Restore approval: an admin is the named approver, the owner asks, the
	// approver sees the details and approves, one use is consumed.
	adminToken, err := owner.svc.InviteLink(wsID, "admin")
	must(t, err)
	_, err = admin.svc.AcceptInvite(adminToken)
	must(t, err)
	if res := syncOnce(t, owner.svc); res.HandedOut != 1 {
		t.Fatalf("owner hand-out to the admin = %+v, want one copy", res)
	}
	if res := syncOnce(t, admin.svc); !containsID(res.Opened, wsID) {
		t.Fatalf("admin pass = %+v, want the team key opened", res)
	}
	approverID := userIDFor(t, owner.svc, wsID, "ws-admin@example.test")
	setPolicy(t, owner.svc, wsID, func(p map[string]any) {
		p["restoreApproval"] = map[string]any{"required": true, "approverIds": []string{approverID}, "lifetime": "one_use"}
	})
	details := account.RestoreDetails{
		BackupID: "backup-one", BackupName: "March photos", Scope: "restore",
		Paths: []string{"report.pdf"}, TotalSize: 2048,
	}
	req, err := owner.svc.RequestRestore(wsID, details)
	must(t, err)
	pending, err := admin.svc.RestoreRequests(wsID)
	must(t, err)
	if len(pending) != 1 || pending[0].Details == nil || pending[0].Details.BackupName != "March photos" ||
		len(pending[0].Details.Paths) != 1 || pending[0].Details.Paths[0] != "report.pdf" {
		t.Fatalf("approver list = %+v, want the request with its structured details", pending)
	}
	answered, err := admin.svc.AnswerRestoreRequest(wsID, req.ID, true)
	must(t, err)
	if answered.Status != "approved" {
		t.Fatalf("answer status = %q, want approved", answered.Status)
	}
	_, err = owner.svc.UseRestoreGrant(wsID, req.ID)
	must(t, err)
	_, err = owner.svc.UseRestoreGrant(wsID, req.ID)
	wantCode(t, err, "grant_used")
	if seen, err := late.svc.RestoreRequests(wsID); err == nil && len(seen) != 0 {
		t.Fatalf("a non-approver sees %d requests", len(seen))
	}

}

// codeOf returns the stable code of an account error, or "".
func codeOf(err error) string {
	if ae, ok := err.(*account.Error); ok {
		return ae.Code
	}
	return ""
}

// hasAction reports whether a page holds an entry with this action text.
func hasAction(page account.AuditPage, action string) bool {
	for _, e := range page.Entries {
		if e.Action == action {
			return true
		}
	}
	return false
}

// TestTwoStepWorkspaceLeavesTheOthersUsableAgainstRealServer turns on the two-step
// rule in one of two workspaces. A member without two-step sign-in still has both in
// the list, and the pass still works for the other one.
func TestTwoStepWorkspaceLeavesTheOthersUsableAgainstRealServer(t *testing.T) {
	root, logs := startServer(t, buildServer(t))
	const ownerEmail = "two-step-owner@example.com"
	owner := signedUp(t, root, logs, ownerEmail)
	member := signedUp(t, root, logs, "two-step-member@example.com")
	var ids []string
	for _, name := range []string{"Plain team", "Strict team"} {
		ws, err := owner.svc.CreateWorkspace(name)
		must(t, err)
		token, err := owner.svc.InviteLink(ws.ID, "member")
		must(t, err)
		_, err = member.svc.AcceptInvite(token)
		must(t, err)
		ids = append(ids, ws.ID)
	}
	_, err := owner.svc.TwoStepEmailSend()
	must(t, err)
	_, err = owner.svc.TwoStepEmailEnable(waitCode(t, logs, ownerEmail, "mfa_email"))
	must(t, err)
	setPolicy(t, owner.svc, ids[1], func(p map[string]any) { p["require2FA"] = true })
	_, err = owner.svc.SyncWorkspaces()
	must(t, err)

	res, err := member.svc.SyncWorkspaces()
	must(t, err)
	if len(res.Opened) != 1 || res.Opened[0] != ids[0] {
		t.Fatalf("the pass opened %v, want only %s", res.Opened, ids[0])
	}
	if ws := workspaceFor(t, member.svc, ids[0]); ws.TwoFactorRequired || ws.WaitingForTeam {
		t.Fatalf("the plain workspace = %+v", ws)
	}
	if ws := workspaceFor(t, member.svc, ids[1]); !ws.TwoFactorRequired {
		t.Fatalf("the strict workspace = %+v, want the two-step mark", ws)
	}
}
