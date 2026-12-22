package main

import (
	"net/http"
	"testing"
)

// workspaceWithTeamKeyForTest makes a workspace whose team key copies are written
// for the owner and each given member.
func (s *accountTestServer) workspaceWithTeamKeyForTest(t *testing.T, owner workspaceTestUser, name string, members ...workspaceTestUser) string {
	t.Helper()
	id := s.createWorkspaceForTest(t, owner, name)
	keys := "/api/v1/workspaces/" + id + "/keys"
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPut, keys, map[string]any{"ciphertext": []byte("team-1"), "generation": 0}, owner.token), http.StatusOK)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPut, keys+"/copies", map[string]any{"userId": owner.userID, "wrappedKey": keysTestBytes(t, 48), "keyGeneration": 1}, owner.token), http.StatusOK)
	for _, member := range members {
		s.joinWorkspaceForTest(t, owner, member, id, workspaceRoleMember)
		accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPut, keys+"/copies", map[string]any{"userId": member.userID, "wrappedKey": keysTestBytes(t, 48), "keyGeneration": 1}, owner.token), http.StatusOK)
	}
	return id
}

func (s *accountTestServer) teamCopyCountForTest(t *testing.T, workspaceID, userID string) int64 {
	t.Helper()
	var count int64
	if err := s.db.Model(&WorkspaceKeyCopy{}).Where("workspace_id = ? AND user_id = ?", workspaceID, userID).Count(&count).Error; err != nil {
		t.Fatalf("count team copies: %v", err)
	}
	return count
}

func TestRemovingMemberEndsAccessAndFlagsKeyChange(t *testing.T) {
	s := newAccountTestServer(t)
	owner := s.workspaceTestUser(t, "remove-owner@example.com")
	member := s.workspaceTestUser(t, "remove-member@example.com")
	id := s.workspaceWithTeamKeyForTest(t, owner, "Removal", member)
	if s.workspaceForTest(t, owner, id)["keyChangeNeeded"] != false {
		t.Fatalf("new workspace already needs a key change")
	}

	removed := accountTestDo(t, s.mux, http.MethodDelete, "/api/v1/workspaces/"+id+"/members/"+member.userID, nil, owner.token)
	accountTestExpectStatus(t, removed, http.StatusOK)
	if accountTestMap(t, removed)["keyChangeNeeded"] != true {
		t.Fatalf("removal response: %s", removed.Body.String())
	}

	// Access ends at once, and the member's team key copy is gone.
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodGet, "/api/v1/workspaces/"+id, nil, member.token), http.StatusNotFound)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodGet, "/api/v1/workspaces/"+id+"/keys", nil, member.token), http.StatusNotFound)
	if s.teamCopyCountForTest(t, id, member.userID) != 0 {
		t.Fatalf("removed member still has a team key copy")
	}
	if s.workspaceForTest(t, owner, id)["keyChangeNeeded"] != true {
		t.Fatalf("workspace does not show that a team key change is needed")
	}
	members := accountTestMap(t, accountTestDo(t, s.mux, http.MethodGet, "/api/v1/workspaces/"+id+"/members", nil, owner.token))["members"].([]any)
	if len(members) != 1 {
		t.Fatalf("members after removal = %d, want 1", len(members))
	}
}

func TestRemovalNeedsPermissionAndKeepsTheOwner(t *testing.T) {
	s := newAccountTestServer(t)
	owner := s.workspaceTestUser(t, "remove-rules-owner@example.com")
	admin := s.workspaceTestUser(t, "remove-rules-admin@example.com")
	member := s.workspaceTestUser(t, "remove-rules-member@example.com")
	restore := s.workspaceTestUser(t, "remove-rules-restore@example.com")
	id := s.createWorkspaceForTest(t, owner, "Rules")
	s.joinWorkspaceForTest(t, owner, admin, id, workspaceRoleAdmin)
	s.joinWorkspaceForTest(t, owner, member, id, workspaceRoleMember)
	s.joinWorkspaceForTest(t, owner, restore, id, workspaceRoleRestore)
	path := func(user workspaceTestUser) string { return "/api/v1/workspaces/" + id + "/members/" + user.userID }

	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodDelete, path(restore), nil, member.token), http.StatusForbidden)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodDelete, path(admin), nil, member.token), http.StatusForbidden)
	ownerRemoval := accountTestDo(t, s.mux, http.MethodDelete, path(owner), nil, admin.token)
	accountTestExpectStatus(t, ownerRemoval, http.StatusConflict)
	if accountTestMap(t, ownerRemoval)["code"] != "owner_must_hand_over" {
		t.Fatalf("removing the owner must name the hand-over: %s", ownerRemoval.Body.String())
	}
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodDelete, "/api/v1/workspaces/"+id+"/members/00000000-0000-0000-0000-000000000000", nil, owner.token), http.StatusNotFound)

	// An admin holds every permission, so it can remove a member.
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodDelete, path(restore), nil, admin.token), http.StatusOK)
}

func TestLeavingFlagsKeyChangeOnlyWhenTheMemberHeldTheKey(t *testing.T) {
	s := newAccountTestServer(t)
	owner := s.workspaceTestUser(t, "leave-owner@example.com")
	member := s.workspaceTestUser(t, "leave-member@example.com")
	invitee := s.workspaceTestUser(t, "leave-invitee@example.com")
	id := s.workspaceWithTeamKeyForTest(t, owner, "Leaving", member)

	// An invited person without a team key copy leaves without a change.
	s.inviteByEmailForTest(t, owner, id, invitee.email, workspaceRoleMember)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/workspaces/"+id+"/leave", nil, invitee.token), http.StatusOK)
	if s.workspaceForTest(t, owner, id)["keyChangeNeeded"] != false {
		t.Fatalf("leaving without a team key flagged a key change")
	}

	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/workspaces/"+id+"/leave", nil, member.token), http.StatusOK)
	if s.teamCopyCountForTest(t, id, member.userID) != 0 {
		t.Fatalf("leaving member kept the team key copy")
	}
	if s.workspaceForTest(t, owner, id)["keyChangeNeeded"] != true {
		t.Fatalf("leaving member did not flag a key change")
	}

	// The next team key change runs with the remaining members and clears the flag.
	rotate := "/api/v1/workspaces/" + id + "/keys/rotate"
	rotated := accountTestDo(t, s.mux, http.MethodPost, rotate, map[string]any{
		"bundle": map[string]any{"ciphertext": []byte("team-2"), "generation": 1},
		"copies": []map[string]any{{"userId": owner.userID, "wrappedKey": keysTestBytes(t, 48)}},
	}, owner.token)
	accountTestExpectStatus(t, rotated, http.StatusOK)
	if s.workspaceForTest(t, owner, id)["keyChangeNeeded"] != false {
		t.Fatalf("team key change did not clear the flag")
	}
}

func TestConflictingTeamKeyChangeKeepsTheFlagAndCopies(t *testing.T) {
	s := newAccountTestServer(t)
	owner := s.workspaceTestUser(t, "conflict-owner@example.com")
	member := s.workspaceTestUser(t, "conflict-member@example.com")
	id := s.workspaceWithTeamKeyForTest(t, owner, "Conflict", member)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodDelete, "/api/v1/workspaces/"+id+"/members/"+member.userID, nil, owner.token), http.StatusOK)

	stale := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/workspaces/"+id+"/keys/rotate", map[string]any{
		"bundle": map[string]any{"ciphertext": []byte("team-x"), "generation": 0},
		"copies": []map[string]any{{"userId": owner.userID, "wrappedKey": keysTestBytes(t, 48)}},
	}, owner.token)
	accountTestExpectStatus(t, stale, http.StatusConflict)
	if s.workspaceForTest(t, owner, id)["keyChangeNeeded"] != true {
		t.Fatalf("a failed team key change cleared the flag")
	}
	if s.teamCopyCountForTest(t, id, owner.userID) != 1 {
		t.Fatalf("a failed team key change changed the copies")
	}
}

func TestRemovedMemberIsNotFoundByOtherMembers(t *testing.T) {
	s := newAccountTestServer(t)
	owner := s.workspaceTestUser(t, "gone-owner@example.com")
	member := s.workspaceTestUser(t, "gone-member@example.com")
	id := s.workspaceWithTeamKeyForTest(t, owner, "Gone", member)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodDelete, "/api/v1/workspaces/"+id+"/members/"+member.userID, nil, owner.token), http.StatusOK)
	// A second removal of the same member finds nothing and changes nothing.
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodDelete, "/api/v1/workspaces/"+id+"/members/"+member.userID, nil, owner.token), http.StatusNotFound)
}

func TestTwoFactorRequirementAppliesToAdmins(t *testing.T) {
	s := newAccountTestServer(t)
	owner := s.workspaceTestUser(t, "twofa-admin-owner@example.com")
	admin := s.workspaceTestUser(t, "twofa-admin@example.com")
	id := s.createWorkspaceForTest(t, owner, "Admins two factor")
	s.joinWorkspaceForTest(t, owner, admin, id, workspaceRoleAdmin)

	s.setTwoFactorForTest(t, owner.userID)
	s.setPolicyForTest(t, owner, id, func(policy map[string]any) { policy["require2FA"] = true })
	refused := accountTestDo(t, s.mux, http.MethodGet, "/api/v1/workspaces/"+id, nil, admin.token)
	accountTestExpectStatus(t, refused, http.StatusForbidden)
	if accountTestMap(t, refused)["code"] != "two_factor_required" {
		t.Fatalf("admin without 2FA: %s", refused.Body.String())
	}
}
