package main

import (
	"fmt"
	"net/http"
	"testing"
	"time"
)

func TestEmailInviteToExistingAccountShowsKeyAndJoins(t *testing.T) {
	s := newAccountTestServer(t)
	owner := s.workspaceTestUser(t, "invite-owner@example.com")
	joiner := s.workspaceTestUser(t, "invite-joiner@example.com")
	other := s.workspaceTestUser(t, "invite-other@example.com")
	id := s.createWorkspaceForTest(t, owner, "Invites")

	invite := s.inviteByEmailForTest(t, owner, id, joiner.email, workspaceRoleMember)
	if invite["memberStatus"] != workspaceStatusInvited || invite["emailSent"] != true {
		t.Fatalf("invite response = %v", invite)
	}
	if invite["accountPublicKey"] == "" || invite["accountPublicKey"] == nil {
		t.Fatalf("invite to an existing account must carry its public key: %v", invite)
	}
	if s.mailer.Count(accountOTPPurposeWorkspaceInvite) != 1 {
		t.Fatalf("invite mail count = %d, want 1", s.mailer.Count(accountOTPPurposeWorkspaceInvite))
	}
	accountTestExpectStatus(t, s.inviteByEmailRecorder(t, owner, id, joiner.email, workspaceRoleMember), http.StatusConflict)

	// The invited member shows in the list, and the invite cannot be used by someone else.
	mine := accountTestMap(t, accountTestDo(t, s.mux, http.MethodGet, "/api/v1/workspaces", nil, joiner.token))
	if list := mine["workspaces"].([]any); len(list) != 1 || list[0].(map[string]any)["status"] != workspaceStatusInvited {
		t.Fatalf("invited list = %v", mine)
	}
	wrong := s.acceptEmailInviteForTest(t, other)
	accountTestExpectStatus(t, wrong, http.StatusForbidden)
	if accountTestMap(t, wrong)["code"] != "invite_email_mismatch" {
		t.Fatalf("wrong account: %s", wrong.Body.String())
	}

	accountTestExpectStatus(t, s.acceptEmailInviteForTest(t, joiner), http.StatusOK)
	accountTestExpectStatus(t, s.acceptEmailInviteForTest(t, joiner), http.StatusNotFound)
	if s.workspaceForTest(t, joiner, id)["status"] != workspaceStatusActive {
		t.Fatalf("joiner is not active after accept")
	}
}

func TestEmailInviteExpiresAndCanBeTurnedOff(t *testing.T) {
	s := newAccountTestServer(t)
	owner := s.workspaceTestUser(t, "expire-owner@example.com")
	joiner := s.workspaceTestUser(t, "expire-joiner@example.com")
	id := s.createWorkspaceForTest(t, owner, "Expiry")

	s.inviteByEmailForTest(t, owner, id, joiner.email, workspaceRoleMember)
	if err := s.db.Model(&WorkspaceInvite{}).Where("workspace_id = ?", id).
		Update("expires_at", time.Now().Add(-time.Minute)).Error; err != nil {
		t.Fatalf("expire invite: %v", err)
	}
	expired := s.acceptEmailInviteForTest(t, joiner)
	accountTestExpectStatus(t, expired, http.StatusGone)
	if accountTestMap(t, expired)["code"] != "invite_expired" {
		t.Fatalf("expired invite: %s", expired.Body.String())
	}

	// Turning off removes the invited entry, so the person no longer shows as invited.
	listed := accountTestMap(t, accountTestDo(t, s.mux, http.MethodGet, "/api/v1/workspaces/"+id+"/invites", nil, owner.token))
	invites := listed["invites"].([]any)
	if len(invites) != 1 || invites[0].(map[string]any)["expired"] != true {
		t.Fatalf("invite list = %v", listed)
	}
	inviteID := invites[0].(map[string]any)["id"].(string)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodDelete, "/api/v1/workspaces/"+id+"/invites/"+inviteID, nil, owner.token), http.StatusOK)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodDelete, "/api/v1/workspaces/"+id+"/invites/"+inviteID, nil, owner.token), http.StatusNotFound)
	if list := accountTestMap(t, accountTestDo(t, s.mux, http.MethodGet, "/api/v1/workspaces", nil, joiner.token))["workspaces"].([]any); len(list) != 0 {
		t.Fatalf("turned-off invite still lists the workspace")
	}
}

func TestInviteLinkExpiresAndCanBeTurnedOff(t *testing.T) {
	s := newAccountTestServer(t)
	owner := s.workspaceTestUser(t, "link-owner@example.com")
	first := s.workspaceTestUser(t, "link-first@example.com")
	second := s.workspaceTestUser(t, "link-second@example.com")
	late := s.workspaceTestUser(t, "link-late@example.com")
	id := s.createWorkspaceForTest(t, owner, "Links")

	created := accountTestMap(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/workspaces/"+id+"/invite-links",
		map[string]any{"role": workspaceRoleMember}, owner.token))
	token, _ := created["token"].(string)
	inviteID := created["invite"].(map[string]any)["id"].(string)
	if token == "" {
		t.Fatalf("link response has no token: %v", created)
	}

	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/workspaces/invites/accept",
		map[string]any{"token": token}, first.token), http.StatusOK)
	// A link can be used by more than one person until it expires or is turned off.
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/workspaces/invites/accept",
		map[string]any{"token": token}, second.token), http.StatusOK)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/workspaces/invites/accept",
		map[string]any{"token": token}, first.token), http.StatusConflict)

	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodDelete, "/api/v1/workspaces/"+id+"/invites/"+inviteID, nil, owner.token), http.StatusOK)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/workspaces/invites/accept",
		map[string]any{"token": token}, late.token), http.StatusNotFound)

	expiring := accountTestMap(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/workspaces/"+id+"/invite-links",
		map[string]any{"role": workspaceRoleRestore}, owner.token))
	if err := s.db.Model(&WorkspaceInvite{}).Where("id = ?", expiring["invite"].(map[string]any)["id"]).
		Update("expires_at", time.Now().Add(-time.Second)).Error; err != nil {
		t.Fatalf("expire link: %v", err)
	}
	expired := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/workspaces/invites/accept",
		map[string]any{"token": expiring["token"]}, late.token)
	accountTestExpectStatus(t, expired, http.StatusGone)

	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/workspaces/invites/accept",
		map[string]any{"token": "not-a-real-token"}, late.token), http.StatusNotFound)
}

func TestInviteNeedsManageMembersAndValidRole(t *testing.T) {
	s := newAccountTestServer(t)
	owner := s.workspaceTestUser(t, "invite-perm-owner@example.com")
	member := s.workspaceTestUser(t, "invite-perm-member@example.com")
	id := s.createWorkspaceForTest(t, owner, "Perms")
	s.joinWorkspaceForTest(t, owner, member, id, workspaceRoleMember)

	accountTestExpectStatus(t, s.inviteByEmailRecorder(t, member, id, "someone@example.com", workspaceRoleMember), http.StatusForbidden)
	accountTestExpectStatus(t, s.inviteByEmailRecorder(t, owner, id, "not-an-email", workspaceRoleMember), http.StatusBadRequest)
	accountTestExpectStatus(t, s.inviteByEmailRecorder(t, owner, id, "someone@example.com", workspaceRoleOwner), http.StatusBadRequest)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/workspaces/"+id+"/invite-links",
		map[string]any{"role": "nope"}, owner.token), http.StatusBadRequest)
}

func TestInvitesAreRateLimitedPerIP(t *testing.T) {
	s := newAccountTestServer(t)
	owner := s.workspaceTestUser(t, "invite-rate-owner@example.com")
	id := s.createWorkspaceForTest(t, owner, "Rate")
	for i := 0; i < workspaceInviteLimit; i++ {
		accountTestExpectStatus(t, s.inviteByEmailRecorder(t, owner, id, fmt.Sprintf("rate-%d@example.com", i), workspaceRoleMember), http.StatusCreated)
	}
	accountTestExpectStatus(t, s.inviteByEmailRecorder(t, owner, id, "rate-over@example.com", workspaceRoleMember), http.StatusTooManyRequests)
}

func TestAdminApprovalHoldsJoinUntilApproved(t *testing.T) {
	s := newAccountTestServer(t)
	owner := s.workspaceTestUser(t, "approval-owner@example.com")
	joiner := s.workspaceTestUser(t, "approval-joiner@example.com")
	id := s.createWorkspaceForTest(t, owner, "Approval")
	s.setPolicyForTest(t, owner, id, func(policy map[string]any) { policy["teamKeyMode"] = "admin_approval" })

	s.inviteByEmailForTest(t, owner, id, joiner.email, workspaceRoleMember)
	accepted := s.acceptEmailInviteForTest(t, joiner)
	accountTestExpectStatus(t, accepted, http.StatusOK)
	if accountTestMap(t, accepted)["workspace"].(map[string]any)["status"] != workspaceStatusPending {
		t.Fatalf("admin approval mode gave status %s", accepted.Body.String())
	}
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/workspaces/"+id+"/members/"+joiner.userID+"/approve", nil, owner.token), http.StatusOK)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/workspaces/"+id+"/members/"+joiner.userID+"/approve", nil, owner.token), http.StatusConflict)
	if s.workspaceForTest(t, joiner, id)["status"] != workspaceStatusActive {
		t.Fatalf("joiner not active after approval")
	}
}

// setPolicyForTest reads the workspace policies, applies change and saves them.
func (s *accountTestServer) setPolicyForTest(t *testing.T, actor workspaceTestUser, workspaceID string, change func(map[string]any)) {
	t.Helper()
	read := accountTestMap(t, accountTestDo(t, s.mux, http.MethodGet, "/api/v1/workspaces/"+workspaceID+"/policies", nil, actor.token))
	policy := read["policies"].(map[string]any)
	change(policy)
	recorder := accountTestDo(t, s.mux, http.MethodPut, "/api/v1/workspaces/"+workspaceID+"/policies", policy, actor.token)
	accountTestExpectStatus(t, recorder, http.StatusOK)
}

func TestInviteMailsAreLimitedPerDay(t *testing.T) {
	s := newAccountTestServer(t)
	owner := s.workspaceTestUser(t, "mails-owner@example.com")
	id := s.createWorkspaceForTest(t, owner, "Mails")
	for i := range workspaceInvitesPerDay {
		if !s.accountCheckRateLimit("workspace-invite-day:"+owner.userID, workspaceInvitesPerDay, 24*time.Hour) {
			t.Fatalf("invite %d of the day is refused", i+1)
		}
	}
	refused := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/workspaces/"+id+"/invites",
		map[string]any{"email": "one-more@example.com", "role": workspaceRoleMember}, owner.token)
	accountTestExpectStatus(t, refused, http.StatusTooManyRequests)
}
