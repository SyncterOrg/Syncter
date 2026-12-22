package main

import (
	"net/http"
	"net/http/httptest"
	"testing"
)

// workspaceTestUser is an account with a confirmed email, a bundle and a public key,
// signed in on one device.
type workspaceTestUser struct {
	email  string
	token  string
	userID string
	device sessionTestDevice
	key    string
}

func (s *accountTestServer) workspaceTestUser(t *testing.T, email string) workspaceTestUser {
	t.Helper()
	key, device, session := s.keysTestAccount(t, email)
	token := sessionString(t, session, "accessToken")
	accountTestExpectStatus(t, s.putBundleForTest(t, token, 0), http.StatusOK)
	return workspaceTestUser{email: email, token: token, userID: session["userId"].(string), device: device, key: key}
}

// workspaceTestUserWithoutBundle signs up and confirms an account with no key bundle.
func (s *accountTestServer) workspaceTestUserWithoutBundle(t *testing.T, email string) workspaceTestUser {
	t.Helper()
	key, device, session := s.keysTestAccount(t, email)
	return workspaceTestUser{email: email, token: sessionString(t, session, "accessToken"), userID: session["userId"].(string), device: device, key: key}
}

func (s *accountTestServer) createWorkspaceForTest(t *testing.T, owner workspaceTestUser, name string) string {
	t.Helper()
	recorder := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/workspaces", map[string]any{"name": name}, owner.token)
	accountTestExpectStatus(t, recorder, http.StatusCreated)
	return accountTestMap(t, recorder)["workspace"].(map[string]any)["id"].(string)
}

// inviteByEmailForTest sends an email invite and returns the invite response.
func (s *accountTestServer) inviteByEmailForTest(t *testing.T, actor workspaceTestUser, workspaceID, email, role string) map[string]any {
	t.Helper()
	recorder := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/workspaces/"+workspaceID+"/invites",
		map[string]any{"email": email, "role": role}, actor.token)
	accountTestExpectStatus(t, recorder, http.StatusCreated)
	return accountTestMap(t, recorder)
}

// acceptEmailInviteForTest accepts the most recent email invite the mailer sent.
func (s *accountTestServer) acceptEmailInviteForTest(t *testing.T, joiner workspaceTestUser) *httptest.ResponseRecorder {
	t.Helper()
	token := s.mailer.LastCode(accountOTPPurposeWorkspaceInvite)
	return accountTestDo(t, s.mux, http.MethodPost, "/api/v1/workspaces/invites/accept", map[string]any{"token": token}, joiner.token)
}

// joinWorkspaceForTest invites a user by email with a role and accepts for them.
func (s *accountTestServer) joinWorkspaceForTest(t *testing.T, actor, joiner workspaceTestUser, workspaceID, role string) {
	t.Helper()
	s.inviteByEmailForTest(t, actor, workspaceID, joiner.email, role)
	accountTestExpectStatus(t, s.acceptEmailInviteForTest(t, joiner), http.StatusOK)
}

// workspaceRoleForTest returns the caller's role and permissions in a workspace.
func (s *accountTestServer) workspaceForTest(t *testing.T, user workspaceTestUser, workspaceID string) map[string]any {
	t.Helper()
	recorder := accountTestDo(t, s.mux, http.MethodGet, "/api/v1/workspaces/"+workspaceID, nil, user.token)
	accountTestExpectStatus(t, recorder, http.StatusOK)
	return accountTestMap(t, recorder)["workspace"].(map[string]any)
}

// setMemberRoleForTest changes a member's role and returns the response.
func (s *accountTestServer) setMemberRoleForTest(t *testing.T, actor workspaceTestUser, workspaceID string, member workspaceTestUser, role string) *httptest.ResponseRecorder {
	t.Helper()
	return accountTestDo(t, s.mux, http.MethodPatch, "/api/v1/workspaces/"+workspaceID+"/members/"+member.userID,
		map[string]any{"role": role}, actor.token)
}

// setTwoFactorForTest turns on email two-factor sign-in for an account.
func (s *accountTestServer) setTwoFactorForTest(t *testing.T, userID string) {
	t.Helper()
	if err := s.db.Create(&MFAFactor{ID: userID + "-factor", UserID: userID, EmailEnabled: true}).Error; err != nil {
		t.Fatalf("enable two-factor: %v", err)
	}
}

func TestWorkspaceCreateListRenameLeaveAndDelete(t *testing.T) {
	s := newAccountTestServer(t)
	owner := s.workspaceTestUser(t, "ws-owner@example.com")
	member := s.workspaceTestUser(t, "ws-member@example.com")

	id := s.createWorkspaceForTest(t, owner, "Family")
	ws := s.workspaceForTest(t, owner, id)
	if ws["role"] != workspaceRoleOwner || ws["status"] != workspaceStatusActive || ws["keyGeneration"] != float64(1) {
		t.Fatalf("new workspace = %v", ws)
	}

	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/workspaces", map[string]any{"name": "   "}, owner.token), http.StatusBadRequest)

	renamed := accountTestDo(t, s.mux, http.MethodPatch, "/api/v1/workspaces/"+id, map[string]any{"name": "Home"}, owner.token)
	accountTestExpectStatus(t, renamed, http.StatusOK)
	if s.workspaceForTest(t, owner, id)["name"] != "Home" {
		t.Fatalf("rename did not stick")
	}

	s.joinWorkspaceForTest(t, owner, member, id, workspaceRoleMember)
	list := accountTestDo(t, s.mux, http.MethodGet, "/api/v1/workspaces", nil, member.token)
	accountTestExpectStatus(t, list, http.StatusOK)
	if got := accountTestMap(t, list)["workspaces"].([]any); len(got) != 1 {
		t.Fatalf("member lists %d workspaces, want 1", len(got))
	}

	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/workspaces/"+id+"/leave", nil, owner.token), http.StatusConflict)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/workspaces/"+id+"/leave", nil, member.token), http.StatusOK)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodGet, "/api/v1/workspaces/"+id, nil, member.token), http.StatusNotFound)

	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodDelete, "/api/v1/workspaces/"+id, nil, owner.token), http.StatusOK)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodGet, "/api/v1/workspaces/"+id, nil, owner.token), http.StatusNotFound)
	var rows int64
	s.db.Model(&WorkspaceMember{}).Where("workspace_id = ?", id).Count(&rows)
	if rows != 0 {
		t.Fatalf("delete left %d member rows", rows)
	}
}

func TestOnlyOwnerDeletesAndHandsOver(t *testing.T) {
	s := newAccountTestServer(t)
	owner := s.workspaceTestUser(t, "handover-owner@example.com")
	admin := s.workspaceTestUser(t, "handover-admin@example.com")
	id := s.createWorkspaceForTest(t, owner, "Office")
	s.joinWorkspaceForTest(t, owner, admin, id, workspaceRoleAdmin)

	denied := accountTestDo(t, s.mux, http.MethodDelete, "/api/v1/workspaces/"+id, nil, admin.token)
	accountTestExpectStatus(t, denied, http.StatusForbidden)
	if accountTestMap(t, denied)["code"] != "owner_required" {
		t.Fatalf("admin delete: %s", denied.Body.String())
	}
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/workspaces/"+id+"/owner", map[string]any{"userId": admin.userID}, admin.token), http.StatusForbidden)

	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/workspaces/"+id+"/owner", map[string]any{"userId": "nobody"}, owner.token), http.StatusNotFound)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/workspaces/"+id+"/owner", map[string]any{"userId": admin.userID}, owner.token), http.StatusOK)

	if s.workspaceForTest(t, owner, id)["role"] != workspaceRoleAdmin {
		t.Fatalf("old owner did not become admin")
	}
	if s.workspaceForTest(t, admin, id)["role"] != workspaceRoleOwner {
		t.Fatalf("hand-over did not make the new owner")
	}
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodDelete, "/api/v1/workspaces/"+id, nil, owner.token), http.StatusForbidden)

	// A workspace with other members in it is not deleted under them.
	full := accountTestDo(t, s.mux, http.MethodDelete, "/api/v1/workspaces/"+id, nil, admin.token)
	accountTestExpectStatus(t, full, http.StatusConflict)
	if accountTestMap(t, full)["code"] != "workspace_has_members" {
		t.Fatalf("delete with members: %s", full.Body.String())
	}
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/workspaces/"+id+"/leave", nil, owner.token), http.StatusOK)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodDelete, "/api/v1/workspaces/"+id, nil, admin.token), http.StatusOK)
}

func TestPresetRolePermissions(t *testing.T) {
	s := newAccountTestServer(t)
	owner := s.workspaceTestUser(t, "preset-owner@example.com")
	admin := s.workspaceTestUser(t, "preset-admin@example.com")
	member := s.workspaceTestUser(t, "preset-member@example.com")
	restore := s.workspaceTestUser(t, "preset-restore@example.com")
	id := s.createWorkspaceForTest(t, owner, "Presets")
	s.joinWorkspaceForTest(t, owner, admin, id, workspaceRoleAdmin)
	s.joinWorkspaceForTest(t, owner, member, id, workspaceRoleMember)
	s.joinWorkspaceForTest(t, owner, restore, id, workspaceRoleRestore)

	perms := func(user workspaceTestUser) map[string]bool {
		set := map[string]bool{}
		for _, name := range s.workspaceForTest(t, user, id)["permissions"].([]any) {
			set[name.(string)] = true
		}
		return set
	}
	if got := perms(admin); len(got) != len(workspacePermissionNames) || !got[permManageRoles] {
		t.Fatalf("admin permissions = %v", got)
	}
	if got := perms(member); !got[permCreateBackup] || !got[permRestore] || !got[permShare] || !got[permDeleteOwnVersions] || got[permManageMembers] || got[permDeleteVersions] {
		t.Fatalf("member permissions = %v", got)
	}
	if got := perms(restore); len(got) != 1 || !got[permRestore] {
		t.Fatalf("restore-only permissions = %v", got)
	}

	// Member and restore-only cannot manage members, roles or policies.
	for _, user := range []workspaceTestUser{member, restore} {
		accountTestExpectStatus(t, s.inviteByEmailRecorder(t, user, id, "x@example.com", workspaceRoleRestore), http.StatusForbidden)
		accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodGet, "/api/v1/workspaces/"+id+"/policies", nil, user.token), http.StatusForbidden)
		accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/workspaces/"+id+"/roles", map[string]any{"name": "X", "permissions": []string{}}, user.token), http.StatusForbidden)
		accountTestExpectStatus(t, s.setMemberRoleForTest(t, user, id, admin, workspaceRoleMember), http.StatusForbidden)
	}

	// Admin manages members and policies but cannot hand over or delete.
	accountTestExpectStatus(t, s.setMemberRoleForTest(t, admin, id, member, workspaceRoleRestore), http.StatusOK)
	accountTestExpectStatus(t, s.setMemberRoleForTest(t, admin, id, member, workspaceRoleMember), http.StatusOK)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodGet, "/api/v1/workspaces/"+id+"/policies", nil, admin.token), http.StatusOK)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPatch, "/api/v1/workspaces/"+id, map[string]any{"name": "Renamed"}, admin.token), http.StatusOK)

	// Nobody but the Owner sets the Owner role, and the Owner's role never changes here.
	accountTestExpectStatus(t, s.setMemberRoleForTest(t, admin, id, member, workspaceRoleOwner), http.StatusBadRequest)
	accountTestExpectStatus(t, s.setMemberRoleForTest(t, admin, id, owner, workspaceRoleMember), http.StatusForbidden)
}

// inviteByEmailRecorder returns the raw response to an email invite, for checks that
// expect a refusal.
func (s *accountTestServer) inviteByEmailRecorder(t *testing.T, actor workspaceTestUser, workspaceID, email, role string) *httptest.ResponseRecorder {
	t.Helper()
	return accountTestDo(t, s.mux, http.MethodPost, "/api/v1/workspaces/"+workspaceID+"/invites",
		map[string]any{"email": email, "role": role}, actor.token)
}

func TestCustomRolesAndEscalationGuard(t *testing.T) {
	s := newAccountTestServer(t)
	owner := s.workspaceTestUser(t, "custom-owner@example.com")
	editor := s.workspaceTestUser(t, "custom-editor@example.com")
	member := s.workspaceTestUser(t, "custom-member@example.com")
	id := s.createWorkspaceForTest(t, owner, "Custom")
	s.joinWorkspaceForTest(t, owner, editor, id, workspaceRoleMember)
	s.joinWorkspaceForTest(t, owner, member, id, workspaceRoleMember)

	bad := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/workspaces/"+id+"/roles", map[string]any{"name": "Bad", "permissions": []string{"fly"}}, owner.token)
	accountTestExpectStatus(t, bad, http.StatusBadRequest)
	if accountTestMap(t, bad)["code"] != "permission_invalid" {
		t.Fatalf("unknown permission: %s", bad.Body.String())
	}
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/workspaces/"+id+"/roles", map[string]any{"name": "admin", "permissions": []string{}}, owner.token), http.StatusConflict)

	backup := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/workspaces/"+id+"/roles",
		map[string]any{"name": "Backup operator", "permissions": []string{permCreateBackup, permShare}}, owner.token)
	accountTestExpectStatus(t, backup, http.StatusCreated)
	backupID := accountTestMap(t, backup)["role"].(map[string]any)["id"].(string)

	editorRole := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/workspaces/"+id+"/roles",
		map[string]any{"name": "Editor", "permissions": []string{permManageRoles}}, owner.token)
	accountTestExpectStatus(t, editorRole, http.StatusCreated)
	editorID := accountTestMap(t, editorRole)["role"].(map[string]any)["id"].(string)
	accountTestExpectStatus(t, s.setMemberRoleForTest(t, owner, id, editor, editorID), http.StatusOK)

	// The editor can manage roles but holds no member permissions, so it cannot
	// create a role that gives them.
	escalate := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/workspaces/"+id+"/roles",
		map[string]any{"name": "Manager", "permissions": []string{permManageMembers}}, editor.token)
	accountTestExpectStatus(t, escalate, http.StatusForbidden)
	accountTestExpectStatus(t, s.setMemberRoleForTest(t, editor, id, member, workspaceRoleAdmin), http.StatusForbidden)

	accountTestExpectStatus(t, s.setMemberRoleForTest(t, owner, id, member, backupID), http.StatusOK)
	got := map[string]bool{}
	for _, name := range s.workspaceForTest(t, member, id)["permissions"].([]any) {
		got[name.(string)] = true
	}
	if !got[permCreateBackup] || !got[permShare] || got[permRestore] || got[permManageMembers] {
		t.Fatalf("custom role permissions = %v", got)
	}

	inUse := accountTestDo(t, s.mux, http.MethodDelete, "/api/v1/workspaces/"+id+"/roles/"+backupID, nil, owner.token)
	accountTestExpectStatus(t, inUse, http.StatusConflict)
	accountTestExpectStatus(t, s.setMemberRoleForTest(t, owner, id, member, workspaceRoleMember), http.StatusOK)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodDelete, "/api/v1/workspaces/"+id+"/roles/"+backupID, nil, owner.token), http.StatusOK)

	roles := accountTestDo(t, s.mux, http.MethodGet, "/api/v1/workspaces/"+id+"/roles", nil, member.token)
	accountTestExpectStatus(t, roles, http.StatusOK)
	if custom := accountTestMap(t, roles)["custom"].([]any); len(custom) != 1 {
		t.Fatalf("custom roles = %d, want 1 after delete", len(custom))
	}
}

func TestNonMembersSeeNothing(t *testing.T) {
	s := newAccountTestServer(t)
	owner := s.workspaceTestUser(t, "private-owner@example.com")
	outsider := s.workspaceTestUser(t, "private-outsider@example.com")
	id := s.createWorkspaceForTest(t, owner, "Private")

	for _, path := range []string{"", "/members", "/roles", "/policies", "/keys", "/invites", "/keys/waiting"} {
		recorder := accountTestDo(t, s.mux, http.MethodGet, "/api/v1/workspaces/"+id+path, nil, outsider.token)
		if recorder.Code != http.StatusNotFound && recorder.Code != http.StatusForbidden {
			t.Fatalf("GET %s for outsider = %d, want 404 or 403", path, recorder.Code)
		}
		if recorder.Code == http.StatusOK {
			t.Fatalf("outsider read %s", path)
		}
	}
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPatch, "/api/v1/workspaces/"+id, map[string]any{"name": "X"}, outsider.token), http.StatusNotFound)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodDelete, "/api/v1/workspaces/"+id, nil, outsider.token), http.StatusNotFound)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodGet, "/api/v1/workspaces/"+id, nil, outsider.token), http.StatusNotFound)
	if got := accountTestMap(t, accountTestDo(t, s.mux, http.MethodGet, "/api/v1/workspaces", nil, outsider.token)); len(got["workspaces"].([]any)) != 0 {
		t.Fatalf("outsider lists workspaces: %v", got)
	}
}

// A device forgets every workspace that is missing from the list, so a failed read
// must be an error and never a shorter list.
func TestWorkspaceListIsNeverCutShortByADatabaseError(t *testing.T) {
	s := newAccountTestServer(t)
	owner := s.workspaceTestUser(t, "list-owner@example.com")
	s.createWorkspaceForTest(t, owner, "Listed")
	if err := s.db.Migrator().DropTable(&Workspace{}); err != nil {
		t.Fatal(err)
	}
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodGet, "/api/v1/workspaces", nil, owner.token), http.StatusInternalServerError)
}
