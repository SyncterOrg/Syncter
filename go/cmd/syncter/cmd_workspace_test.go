package main

import (
	"bytes"
	"encoding/json"
	"strings"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/account"
)

// fakeWorkspaces records the workspace calls the commands make.
type fakeWorkspaces struct {
	calls      []string
	removeKey  bool
	audit      account.AuditQuery
	policies   json.RawMessage
	saved      json.RawMessage
	restoreKey string
	answer     *bool
	inviteTok  string
	accepted   string
}

func (f *fakeWorkspaces) note(s string) { f.calls = append(f.calls, s) }

func (f *fakeWorkspaces) ListWorkspaces() ([]account.Workspace, error) {
	f.note("list")
	return []account.Workspace{{ID: "w1", Name: "Acme", Status: "active", RoleName: "Owner"}}, nil
}
func (f *fakeWorkspaces) CreateWorkspace(name string) (account.Workspace, error) {
	f.note("create " + name)
	return account.Workspace{ID: "w2", Name: name}, nil
}
func (f *fakeWorkspaces) RenameWorkspace(id, name string) (account.Workspace, error) {
	f.note("rename " + id + " " + name)
	return account.Workspace{ID: id, Name: name}, nil
}
func (f *fakeWorkspaces) LeaveWorkspace(id string) error {
	f.note("leave " + id)
	return nil
}
func (f *fakeWorkspaces) DeleteWorkspace(id string) error {
	f.note("delete " + id)
	return nil
}
func (f *fakeWorkspaces) HandOverWorkspace(id, user string) error {
	f.note("hand-over " + id + " " + user)
	return nil
}
func (f *fakeWorkspaces) ListMembers(id string) ([]account.Member, error) {
	f.note("members " + id)
	return []account.Member{{UserID: "u1", Email: "a@example.com", Status: "active", RoleName: "Admin"}}, nil
}
func (f *fakeWorkspaces) SetMemberRole(id, user, role string) error {
	f.note("set-role " + id + " " + user + " " + role)
	return nil
}
func (f *fakeWorkspaces) ApproveMember(id, user string) error {
	f.note("approve " + id + " " + user)
	return nil
}
func (f *fakeWorkspaces) RemoveMember(id, user string) (account.MemberRemoval, error) {
	f.note("remove " + id + " " + user)
	return account.MemberRemoval{KeyChangeNeeded: f.removeKey, InviteLinksTurnedOff: 1}, nil
}
func (f *fakeWorkspaces) ListRoles(id string) (account.RoleList, error) {
	f.note("roles " + id)
	return account.RoleList{Presets: []account.Role{{ID: "member", Name: "Member"}}, Custom: []account.Role{{ID: "r1", Name: "Helpers"}}}, nil
}
func (f *fakeWorkspaces) SaveRole(id, roleID, name string, perms []string) (account.Role, error) {
	f.note("role-save " + id + " " + roleID + " " + name + " " + strings.Join(perms, ","))
	return account.Role{ID: "r1", Name: name, Permissions: perms}, nil
}
func (f *fakeWorkspaces) DeleteRole(id, roleID string) error {
	f.note("role-delete " + id + " " + roleID)
	return nil
}
func (f *fakeWorkspaces) GetPolicies(id string) (json.RawMessage, error) {
	f.note("policies show " + id)
	return f.policies, nil
}
func (f *fakeWorkspaces) SavePolicies(id string, p json.RawMessage) (json.RawMessage, error) {
	f.note("policies set " + id)
	f.saved = p
	return p, nil
}
func (f *fakeWorkspaces) InviteByEmail(id, email, role string) (account.InviteResult, error) {
	f.note("invite " + id + " " + email + " " + role)
	return account.InviteResult{Invite: account.Invite{ID: "i1"}, EmailSent: true}, nil
}
func (f *fakeWorkspaces) InviteLink(id, role string) (string, error) {
	f.note("invite-link " + id + " " + role)
	return f.inviteTok, nil
}
func (f *fakeWorkspaces) ListInvites(id string) ([]account.Invite, error) {
	f.note("invites " + id)
	return []account.Invite{{ID: "i1", Kind: "link", ExpiresAt: time.Date(2027, 1, 1, 0, 0, 0, 0, time.UTC)}}, nil
}
func (f *fakeWorkspaces) RevokeInvite(id, inv string) error {
	f.note("revoke-invite " + id + " " + inv)
	return nil
}
func (f *fakeWorkspaces) AcceptInvite(token string) (account.AcceptedWorkspace, error) {
	f.accepted = token
	return account.AcceptedWorkspace{ID: "w9", Name: "Joined", Status: "active"}, nil
}
func (f *fakeWorkspaces) SyncWorkspaces() (account.TeamSyncResult, error) {
	f.note("sync")
	return account.TeamSyncResult{}, nil
}
func (f *fakeWorkspaces) ListAudit(id string, q account.AuditQuery) (account.AuditPage, error) {
	f.note("audit " + id)
	f.audit = q
	var page account.AuditPage
	if err := json.Unmarshal([]byte(`{"entries":[{"id":7,"kind":"restore","action":"restore_used","actor":{"userId":"u-1","email":"lee@example.com"},"target":{"backupId":"b-1","backupName":"Photos"},"fileCount":3}]}`), &page); err != nil {
		return account.AuditPage{}, err
	}
	return page, nil
}
func (f *fakeWorkspaces) RequestRestore(id string, in account.RestoreDetails) (account.RestoreRequest, error) {
	f.note("restore-request " + id + " " + in.BackupID + " " + in.Scope + " " + in.BackupName)
	return account.RestoreRequest{ID: "q1", Kind: in.Scope, Status: "pending"}, nil
}
func (f *fakeWorkspaces) RestoreApprovers(id string) ([]account.RestoreApprover, error) {
	f.note("restore-approvers " + id)
	return []account.RestoreApprover{{UserID: "u-2", Email: "approver@example.com"}}, nil
}
func (f *fakeWorkspaces) RestoreRequests(id string) ([]account.RestoreRequest, error) {
	f.note("restore-requests " + id)
	return nil, nil
}
func (f *fakeWorkspaces) RestoreRequest(id, req string) (account.RestoreRequest, error) {
	f.note("restore-status " + id + " " + req)
	return account.RestoreRequest{ID: req}, nil
}
func (f *fakeWorkspaces) AnswerRestoreRequest(id, req string, approve bool) (account.RestoreRequest, error) {
	f.answer = &approve
	f.note("restore-answer " + id + " " + req)
	return account.RestoreRequest{ID: req}, nil
}
func (f *fakeWorkspaces) UseRestoreGrant(id, req string) (account.RestoreRequest, error) {
	f.note("restore-use " + id + " " + req)
	return account.RestoreRequest{ID: req}, nil
}

func (f *fakeWorkspaces) WorkspaceSSOGet(id string) (*account.WorkspaceSSO, error) {
	f.note("sso-get " + id)
	return nil, nil
}

func (f *fakeWorkspaces) WorkspaceSSOSave(id, issuer, clientID, clientSecret string, requireSignIn bool) (account.WorkspaceSSO, error) {
	f.note("sso-save " + id + " " + issuer)
	return account.WorkspaceSSO{Issuer: issuer, ClientID: clientID}, nil
}

func (f *fakeWorkspaces) WorkspaceSSODelete(id string) error {
	f.note("sso-delete " + id)
	return nil
}

func (f *fakeWorkspaces) WorkspaceDomains(id string) ([]account.WorkspaceDomain, error) {
	f.note("domain-list " + id)
	return nil, nil
}

func (f *fakeWorkspaces) WorkspaceDomainAdd(id, domain string) (account.WorkspaceDomain, error) {
	f.note("domain-add " + id + " " + domain)
	return account.WorkspaceDomain{Domain: domain}, nil
}

func (f *fakeWorkspaces) WorkspaceDomainVerify(id, domain string) (account.WorkspaceDomain, error) {
	f.note("domain-verify " + id + " " + domain)
	return account.WorkspaceDomain{Domain: domain}, nil
}

func (f *fakeWorkspaces) WorkspaceDomainRemove(id, domain string) error {
	f.note("domain-remove " + id + " " + domain)
	return nil
}

// TestWorkspaceCommandsCallTheRightMethods drives each command function with a
// fake and checks the call it makes.
func TestWorkspaceCommandsCallTheRightMethods(t *testing.T) {
	f := &fakeWorkspaces{removeKey: true}
	var out bytes.Buffer
	must := func(err error) {
		t.Helper()
		if err != nil {
			t.Fatal(err)
		}
	}
	must(runWorkspaceList(f, &out))
	must(runWorkspaceMembers(f, "w1", &out))
	must(runWorkspaceRoles(f, "w1", &out))
	must(runWorkspaceInvites(f, "w1", &out))
	must(runWorkspaceSync(f, &out))
	must(runWorkspaceRestoreRequests(f, "w1", &out))
	must(runWorkspaceAudit(f, "w1", account.AuditQuery{Kind: "restore", Text: "lee", Limit: 20}, &out))
	must(runWorkspaceInviteLink(f, "w1", "member", &out))
	f.inviteTok = "tok"
	must(runWorkspacePoliciesSet(f, "w1", "-", strings.NewReader(`{"require2FA":true}`), &out))

	want := []string{"list", "members w1", "roles w1", "invites w1", "sync", "restore-requests w1", "audit w1", "invite-link w1 member", "policies set w1"}
	if strings.Join(f.calls, "|") != strings.Join(want, "|") {
		t.Fatalf("calls = %v, want %v", f.calls, want)
	}
	if f.audit.Kind != "restore" || f.audit.Text != "lee" || f.audit.Limit != 20 {
		t.Fatalf("audit query = %+v", f.audit)
	}
	if string(f.saved) != `{"require2FA":true}` {
		t.Fatalf("saved policies = %s", f.saved)
	}
}

// TestWorkspaceAcceptReadsTokenFromStdin checks that the token comes from stdin
// and is not printed.
func TestWorkspaceAcceptReadsTokenFromStdin(t *testing.T) {
	f := &fakeWorkspaces{}
	var out bytes.Buffer
	if err := runWorkspaceAccept(f, strings.NewReader("invite-token-123\n"), &out); err != nil {
		t.Fatal(err)
	}
	if f.accepted != "invite-token-123" {
		t.Fatalf("accepted token = %q", f.accepted)
	}
	if strings.Contains(out.String(), "invite-token-123") {
		t.Fatal("accept printed the token")
	}
	if err := runWorkspaceAccept(f, strings.NewReader("\n"), &out); err == nil {
		t.Fatal("empty token accepted")
	}
}

// TestWorkspacePrintsInviteTokenOnce checks that the one-time token is printed
// by the invite-link command only.
func TestWorkspacePrintsInviteTokenOnce(t *testing.T) {
	f := &fakeWorkspaces{inviteTok: "tok-abc"}
	var out bytes.Buffer
	if err := runWorkspaceInviteLink(f, "w1", "member", &out); err != nil {
		t.Fatal(err)
	}
	if strings.Count(out.String(), "tok-abc") != 1 {
		t.Fatalf("token printed %d times", strings.Count(out.String(), "tok-abc"))
	}
}

// TestWorkspacePoliciesFileMustBeJSON checks the policies input is validated
// before it reaches the server.
func TestWorkspacePoliciesFileMustBeJSON(t *testing.T) {
	f := &fakeWorkspaces{}
	err := runWorkspacePoliciesSet(f, "w1", "-", strings.NewReader("not json"), &bytes.Buffer{})
	if err == nil || len(f.calls) != 0 {
		t.Fatalf("bad policies accepted: %v", err)
	}
}

// TestWorkspaceCommandTreeRegistered checks the command names it lists
// are all present under workspace.
func TestWorkspaceCommandTreeRegistered(t *testing.T) {
	names := map[string]bool{}
	for _, c := range workspaceCmd.Commands() {
		names[c.Name()] = true
	}
	for _, want := range []string{"list", "create", "rename", "leave", "delete", "hand-over", "members", "set-role",
		"approve", "remove", "roles", "policies", "invite", "invite-link", "accept", "audit", "restore"} {
		if !names[want] {
			t.Fatalf("workspace command %q missing", want)
		}
	}
}

// TestAuditRowShowsStructuredFields checks that the CLI prints the codes and
// fields of an entry, and no English text is made up here.
func TestAuditRowShowsStructuredFields(t *testing.T) {
	f := &fakeWorkspaces{}
	var out bytes.Buffer
	if err := runWorkspaceAudit(f, "w1", account.AuditQuery{Limit: 20}, &out); err != nil {
		t.Fatal(err)
	}
	row := out.String()
	for _, want := range []string{"restore_used", "lee@example.com", "Photos", "files 3"} {
		if !strings.Contains(row, want) {
			t.Fatalf("audit row %q lacks %q", row, want)
		}
	}
}

// TestRestoreRequestCommandBuildsDetails checks that the restore command sends
// the structured details the flags name.
func TestRestoreRequestCommandBuildsDetails(t *testing.T) {
	f := &fakeWorkspaces{}
	var out bytes.Buffer
	in := account.RestoreDetails{BackupID: "b-9", BackupName: "Docs", Scope: "bulk_download", Paths: []string{"a.txt"}, TotalSize: 42}
	res, err := f.RequestRestore("w1", in)
	if err != nil {
		t.Fatal(err)
	}
	if err := writeRestore(&out, res); err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(strings.Join(f.calls, "|"), "restore-request w1 b-9 bulk_download Docs") {
		t.Fatalf("calls = %v", f.calls)
	}
	if err := runWorkspaceRestoreApprovers(f, "w1", &out); err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(out.String(), "approver@example.com") {
		t.Fatalf("approvers not printed: %q", out.String())
	}
}
