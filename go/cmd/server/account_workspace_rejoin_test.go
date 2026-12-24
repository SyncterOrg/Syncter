package main

import (
	"net/http"
	"net/http/httptest"
	"testing"
	"time"
)

func (s *accountTestServer) inviteLinkForTest(t *testing.T, actor workspaceTestUser, workspaceID, role string) string {
	t.Helper()
	recorder := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/workspaces/"+workspaceID+"/invite-links", map[string]any{"role": role}, actor.token)
	accountTestExpectStatus(t, recorder, http.StatusCreated)
	return accountTestMap(t, recorder)["token"].(string)
}

func (s *accountTestServer) acceptInviteForTest(t *testing.T, user workspaceTestUser, token string) *httptest.ResponseRecorder {
	t.Helper()
	return accountTestDo(t, s.mux, http.MethodPost, "/api/v1/workspaces/invites/accept", map[string]any{"token": token}, user.token)
}

func TestRemovedMemberCannotUseALinkToComeBack(t *testing.T) {
	s := newAccountTestServer(t)
	owner := s.workspaceTestUser(t, "back-owner@example.com")
	removed := s.workspaceTestUser(t, "back-removed@example.com")
	bystander := s.workspaceTestUser(t, "back-bystander@example.com")
	id := s.createWorkspaceForTest(t, owner, "Links")
	link := s.inviteLinkForTest(t, owner, id, workspaceRoleAdmin)
	accountTestExpectStatus(t, s.acceptInviteForTest(t, removed, link), http.StatusOK)

	removal := accountTestDo(t, s.mux, http.MethodDelete, "/api/v1/workspaces/"+id+"/members/"+removed.userID, nil, owner.token)
	accountTestExpectStatus(t, removal, http.StatusOK)
	if got := accountTestMap(t, removal)["inviteLinksTurnedOff"]; got != float64(1) {
		t.Fatalf("links turned off = %v, want 1", got)
	}
	// The link the person joined with is off for everybody.
	accountTestExpectStatus(t, s.acceptInviteForTest(t, removed, link), http.StatusNotFound)
	accountTestExpectStatus(t, s.acceptInviteForTest(t, bystander, link), http.StatusNotFound)

	// A new link works for others and not for the removed person.
	second := s.inviteLinkForTest(t, owner, id, workspaceRoleMember)
	refused := s.acceptInviteForTest(t, removed, second)
	accountTestExpectStatus(t, refused, http.StatusForbidden)
	if accountTestMap(t, refused)["code"] != "removed_from_workspace" {
		t.Fatalf("rejoin: %s", refused.Body.String())
	}
	accountTestExpectStatus(t, s.acceptInviteForTest(t, bystander, second), http.StatusOK)

	// A new email invite brings the person back, and links work again after that.
	s.joinWorkspaceForTest(t, owner, removed, id, workspaceRoleMember)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/workspaces/"+id+"/leave", nil, removed.token), http.StatusOK)
	accountTestExpectStatus(t, s.acceptInviteForTest(t, removed, second), http.StatusOK)
}

func TestLeavingKeepsNobodyOut(t *testing.T) {
	s := newAccountTestServer(t)
	owner := s.workspaceTestUser(t, "leave-owner@example.com")
	admin := s.workspaceTestUser(t, "leave-admin@example.com")
	id := s.createWorkspaceForTest(t, owner, "Leaving")
	link := s.inviteLinkForTest(t, owner, id, workspaceRoleAdmin)
	for _, leave := range []func() *httptest.ResponseRecorder{
		func() *httptest.ResponseRecorder {
			return accountTestDo(t, s.mux, http.MethodPost, "/api/v1/workspaces/"+id+"/leave", nil, admin.token)
		},
		// Removing yourself from the member list is leaving too.
		func() *httptest.ResponseRecorder {
			return accountTestDo(t, s.mux, http.MethodDelete, "/api/v1/workspaces/"+id+"/members/"+admin.userID, nil, admin.token)
		},
	} {
		accountTestExpectStatus(t, s.acceptInviteForTest(t, admin, link), http.StatusOK)
		accountTestExpectStatus(t, leave(), http.StatusOK)
	}
	accountTestExpectStatus(t, s.acceptInviteForTest(t, admin, link), http.StatusOK)
}

// Removing somebody also takes back the invites still open for their address.
func TestRemovalTakesBackOpenEmailInvites(t *testing.T) {
	s := newAccountTestServer(t)
	owner := s.workspaceTestUser(t, "open-owner@example.com")
	member := s.workspaceTestUser(t, "open-member@example.com")
	id := s.createWorkspaceForTest(t, owner, "Open invites")
	link := s.inviteLinkForTest(t, owner, id, workspaceRoleMember)
	s.inviteByEmailForTest(t, owner, id, member.email, workspaceRoleAdmin)
	unused := s.mailer.LastCode(accountOTPPurposeWorkspaceInvite)
	// The person joins by link and keeps the email invite.
	if err := s.db.Where("workspace_id = ? AND user_id = ?", id, member.userID).Delete(&WorkspaceMember{}).Error; err != nil {
		t.Fatal(err)
	}
	accountTestExpectStatus(t, s.acceptInviteForTest(t, member, link), http.StatusOK)

	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodDelete, "/api/v1/workspaces/"+id+"/members/"+member.userID, nil, owner.token), http.StatusOK)
	accountTestExpectStatus(t, s.acceptInviteForTest(t, member, unused), http.StatusNotFound)
}

func TestRemovedMemberIsNotJoinedByCompanySignIn(t *testing.T) {
	s, resolver := ssoTestServer(t)
	idp := newSSOFakeIdP(t)
	owner := s.workspaceTestUser(t, "auto-owner@acme.test")
	member := s.workspaceTestUser(t, "auto-member@acme.test")
	id := s.ssoSetupForTest(t, resolver, owner, idp, "Acme", "acme.test")
	s.setPolicyForTest(t, owner, id, func(p map[string]any) { p["ssoAutoJoin"] = "automatic" })
	signIn := func() {
		t.Helper()
		accountTestExpectStatus(t, s.ssoSignInForTest(t, idp, member.email, ssoIdentity{verified: ssoBool(true)}, newSessionTestDevice(t, "Work")), http.StatusOK)
	}
	signIn()
	s.workspaceForTest(t, member, id)

	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodDelete, "/api/v1/workspaces/"+id+"/members/"+member.userID, nil, owner.token), http.StatusOK)
	signIn()
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodGet, "/api/v1/workspaces/"+id, nil, member.token), http.StatusNotFound)
}

func TestManageMembersDoesNotOutrankAnAdmin(t *testing.T) {
	s := newAccountTestServer(t)
	owner := s.workspaceTestUser(t, "rank-owner@example.com")
	admin := s.workspaceTestUser(t, "rank-admin@example.com")
	clerk := s.workspaceTestUser(t, "rank-clerk@example.com")
	low := s.workspaceTestUser(t, "rank-low@example.com")
	id := s.createWorkspaceForTest(t, owner, "Ranks")
	s.joinWorkspaceForTest(t, owner, admin, id, workspaceRoleAdmin)
	s.joinWorkspaceForTest(t, owner, low, id, workspaceRoleRestore)
	role := s.createRoleForTest(t, owner, id, "Clerk", []string{permRestore, permManageMembers})
	other := s.createRoleForTest(t, owner, id, "Reader", []string{permRestore})
	s.joinWorkspaceForTest(t, owner, clerk, id, role)

	demotion := s.setMemberRoleForTest(t, clerk, id, admin, workspaceRoleRestore)
	accountTestExpectStatus(t, demotion, http.StatusForbidden)
	if accountTestMap(t, demotion)["code"] != "permission_denied" {
		t.Fatalf("demotion: %s", demotion.Body.String())
	}
	if s.workspaceForTest(t, admin, id)["role"] != workspaceRoleAdmin {
		t.Fatal("the Admin lost the role")
	}
	// What the clerk may grant, the clerk may also take away.
	accountTestExpectStatus(t, s.setMemberRoleForTest(t, clerk, id, low, other), http.StatusOK)
	accountTestExpectStatus(t, s.setMemberRoleForTest(t, owner, id, admin, workspaceRoleRestore), http.StatusOK)
}

func TestApproverWhoLeavesIsTakenOutOfThePolicy(t *testing.T) {
	s := newAccountTestServer(t)
	owner := s.workspaceTestUser(t, "gone-owner@example.com")
	first := s.workspaceTestUser(t, "gone-first@example.com")
	second := s.workspaceTestUser(t, "gone-second@example.com")
	id := s.createWorkspaceForTest(t, owner, "Approvers")
	s.joinWorkspaceForTest(t, owner, first, id, workspaceRoleAdmin)
	s.joinWorkspaceForTest(t, owner, second, id, workspaceRoleAdmin)
	s.setPolicyForTest(t, owner, id, func(p map[string]any) {
		p["restoreApproval"] = map[string]any{"required": true, "lifetime": "24h", "approverIds": []string{first.userID, second.userID}}
	})
	policies := "/api/v1/workspaces/" + id + "/policies"
	read := accountTestMap(t, accountTestDo(t, s.mux, http.MethodGet, policies, nil, owner.token))
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/workspaces/"+id+"/leave", nil, first.token), http.StatusOK)

	now := accountTestMap(t, accountTestDo(t, s.mux, http.MethodGet, policies, nil, owner.token))["policies"].(map[string]any)
	approvers := now["restoreApproval"].(map[string]any)["approverIds"].([]any)
	if len(approvers) != 1 || approvers[0] != second.userID {
		t.Fatalf("approvers = %v, want only the one who stayed", approvers)
	}

	// An app that still shows the person can save the policy: the name is dropped.
	stale := withPolicy(read, "sharing", "inside_workspace")
	stale["version"] = now["version"]
	saved := accountTestDo(t, s.mux, http.MethodPut, policies, stale, owner.token)
	accountTestExpectStatus(t, saved, http.StatusOK)
	kept := accountTestMap(t, saved)["policies"].(map[string]any)["restoreApproval"].(map[string]any)["approverIds"].([]any)
	if len(kept) != 1 || kept[0] != second.userID {
		t.Fatalf("approvers after the save = %v", kept)
	}
}

func TestPolicySaveDoesNotOverwriteANewerOne(t *testing.T) {
	s := newAccountTestServer(t)
	owner := s.workspaceTestUser(t, "version-owner@example.com")
	id := s.createWorkspaceForTest(t, owner, "Versions")
	policies := "/api/v1/workspaces/" + id + "/policies"
	read := accountTestMap(t, accountTestDo(t, s.mux, http.MethodGet, policies, nil, owner.token))

	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPut, policies, withPolicy(read, "blockWebApp", true), owner.token), http.StatusOK)
	refused := accountTestDo(t, s.mux, http.MethodPut, policies, withPolicy(read, "sharing", "inside_workspace"), owner.token)
	accountTestExpectStatus(t, refused, http.StatusConflict)
	body := accountTestMap(t, refused)
	if body["code"] != "policy_changed" || body["policies"].(map[string]any)["blockWebApp"] != true {
		t.Fatalf("refusal = %v, want policy_changed with the policy as it is now", body)
	}
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPut, policies, withPolicy(body, "sharing", "inside_workspace"), owner.token), http.StatusOK)

	// A save without a version is refused too.
	old := withPolicy(read, "sharing", "public")
	delete(old, "version")
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPut, policies, old, owner.token), http.StatusConflict)
}

// A role an open invite would give counts as in use.
func TestRoleWithAnOpenInviteIsNotDeleted(t *testing.T) {
	s := newAccountTestServer(t)
	owner := s.workspaceTestUser(t, "role-owner@example.com")
	id := s.createWorkspaceForTest(t, owner, "Roles")
	role := s.createRoleForTest(t, owner, id, "Helper", []string{permRestore})
	link := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/workspaces/"+id+"/invite-links", map[string]any{"role": role}, owner.token)
	accountTestExpectStatus(t, link, http.StatusCreated)
	remove := func() *httptest.ResponseRecorder {
		return accountTestDo(t, s.mux, http.MethodDelete, "/api/v1/workspaces/"+id+"/roles/"+role, nil, owner.token)
	}
	accountTestExpectStatus(t, remove(), http.StatusConflict)
	if err := s.db.Model(&WorkspaceInvite{}).Where("workspace_id = ?", id).Update("status", workspaceInviteRevoked).Error; err != nil {
		t.Fatal(err)
	}
	accountTestExpectStatus(t, remove(), http.StatusOK)
}

func TestNamesWithControlCharactersAreRefused(t *testing.T) {
	s := newAccountTestServer(t)
	owner := s.workspaceTestUser(t, "names-owner@example.com")
	id := s.createWorkspaceForTest(t, owner, "Büro 東京 & Söhne")
	for _, name := range []string{"Hi\r\nContent-Type: text/html\r\n\r\nPay now", "tab\there", "\u0000"} {
		accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/workspaces", map[string]any{"name": name}, owner.token), http.StatusBadRequest)
		accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPatch, "/api/v1/workspaces/"+id, map[string]any{"name": name}, owner.token), http.StatusBadRequest)
	}
}

// The member entry of an email invite that ended keeps its role. A link gives its own.
func TestLinkDoesNotBringBackTheRoleOfAnExpiredInvite(t *testing.T) {
	s := newAccountTestServer(t)
	owner := s.workspaceTestUser(t, "expired-owner@example.com")
	bob := s.workspaceTestUser(t, "expired-bob@example.com")
	id := s.createWorkspaceForTest(t, owner, "Expired")
	s.inviteByEmailForTest(t, owner, id, bob.email, workspaceRoleAdmin)
	if err := s.db.Model(&WorkspaceInvite{}).Where("workspace_id = ?", id).Update("expires_at", time.Now().Add(-time.Hour)).Error; err != nil {
		t.Fatal(err)
	}

	link := s.inviteLinkForTest(t, owner, id, workspaceRoleMember)
	accountTestExpectStatus(t, s.acceptInviteForTest(t, bob, link), http.StatusOK)
	if role := s.workspaceForTest(t, bob, id)["role"]; role != workspaceRoleMember {
		t.Fatalf("role after a Member link = %v", role)
	}
}
