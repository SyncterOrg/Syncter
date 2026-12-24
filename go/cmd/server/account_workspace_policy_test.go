package main

import (
	"net/http"
	"testing"
	"time"
)

func TestPolicyDefaultsAndValidation(t *testing.T) {
	s := newAccountTestServer(t)
	owner := s.workspaceTestUser(t, "policy-owner@example.com")
	outsider := s.workspaceTestUser(t, "policy-outsider@example.com")
	id := s.createWorkspaceForTest(t, owner, "Policy")

	read := accountTestMap(t, accountTestDo(t, s.mux, http.MethodGet, "/api/v1/workspaces/"+id+"/policies", nil, owner.token))
	policy := read["policies"].(map[string]any)
	checks := map[string]any{
		"require2FA":        false,
		"retentionLockDays": float64(0),
		"sharing":           "public",
		"blockWebApp":       false,
		"teamKeyMode":       "company_sign_in",
		"ssoAutoJoin":       "approve_once",
		"auditLog":          true,
	}
	for key, want := range checks {
		if policy[key] != want {
			t.Fatalf("default %s = %v, want %v", key, policy[key], want)
		}
	}
	restore := policy["restoreApproval"].(map[string]any)
	if restore["required"] != false || restore["lifetime"] != "24h" {
		t.Fatalf("restore approval default = %v", restore)
	}
	devices := policy["devices"].(map[string]any)
	if devices["limit"] != float64(0) || devices["signInDays"] != float64(0) {
		t.Fatalf("device defaults = %v", devices)
	}
	if len(policy["allowedStorageTypes"].([]any)) != 0 {
		t.Fatalf("storage types should default to all (empty list)")
	}

	bad := accountTestDo(t, s.mux, http.MethodPut, "/api/v1/workspaces/"+id+"/policies", withPolicy(read, "sharing", "everyone"), owner.token)
	accountTestExpectStatus(t, bad, http.StatusBadRequest)
	if accountTestMap(t, bad)["code"] != "policy_invalid" {
		t.Fatalf("bad sharing: %s", bad.Body.String())
	}
	// Somebody outside the workspace cannot approve, so that name is not kept.
	outside := accountTestDo(t, s.mux, http.MethodPut, "/api/v1/workspaces/"+id+"/policies",
		withRestoreApprovers(read, outsider.userID), owner.token)
	accountTestExpectStatus(t, outside, http.StatusOK)
	read = accountTestMap(t, outside)
	approval := read["policies"].(map[string]any)["restoreApproval"].(map[string]any)
	if len(approval["approverIds"].([]any)) != 0 || approval["required"] != true {
		t.Fatalf("approver outside workspace: %s", outside.Body.String())
	}

	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPut, "/api/v1/workspaces/"+id+"/policies",
		withPolicy(read, "sharing", "inside_workspace"), owner.token), http.StatusOK)
	if got := accountTestMap(t, accountTestDo(t, s.mux, http.MethodGet, "/api/v1/workspaces/"+id+"/policies", nil, owner.token))["policies"].(map[string]any)["sharing"]; got != "inside_workspace" {
		t.Fatalf("policy change did not stick: %v", got)
	}
}

// withPolicy returns a copy of a policy read with one top-level field changed.
func withPolicy(read map[string]any, key string, value any) map[string]any {
	policy := map[string]any{}
	for k, v := range read["policies"].(map[string]any) {
		policy[k] = v
	}
	policy[key] = value
	return policy
}

// withRestoreApprovers returns a copy of a policy read with one approver in place.
func withRestoreApprovers(read map[string]any, approver string) map[string]any {
	policy := withPolicy(read, "restoreApproval", map[string]any{"required": true, "approverIds": []string{approver}, "lifetime": "24h"})
	return policy
}

func TestOnlyAdminsChangePolicies(t *testing.T) {
	s := newAccountTestServer(t)
	owner := s.workspaceTestUser(t, "policy-admin-owner@example.com")
	member := s.workspaceTestUser(t, "policy-admin-member@example.com")
	id := s.createWorkspaceForTest(t, owner, "Admins")
	s.joinWorkspaceForTest(t, owner, member, id, workspaceRoleMember)

	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodGet, "/api/v1/workspaces/"+id+"/policies", nil, member.token), http.StatusForbidden)
	read := accountTestMap(t, accountTestDo(t, s.mux, http.MethodGet, "/api/v1/workspaces/"+id+"/policies", nil, owner.token))
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPut, "/api/v1/workspaces/"+id+"/policies",
		withPolicy(read, "blockWebApp", true), member.token), http.StatusForbidden)
}

func TestTwoFactorRequiredRefusesMembersWithoutIt(t *testing.T) {
	s := newAccountTestServer(t)
	owner := s.workspaceTestUser(t, "twofa-owner@example.com")
	member := s.workspaceTestUser(t, "twofa-member@example.com")
	joiner := s.workspaceTestUser(t, "twofa-joiner@example.com")
	id := s.createWorkspaceForTest(t, owner, "Two factor")
	s.joinWorkspaceForTest(t, owner, member, id, workspaceRoleMember)

	read := accountTestMap(t, accountTestDo(t, s.mux, http.MethodGet, "/api/v1/workspaces/"+id+"/policies", nil, owner.token))
	// The owner cannot require 2FA while the owner has none: that would lock the owner out.
	needsOwnMFA := accountTestDo(t, s.mux, http.MethodPut, "/api/v1/workspaces/"+id+"/policies", withPolicy(read, "require2FA", true), owner.token)
	accountTestExpectStatus(t, needsOwnMFA, http.StatusConflict)
	if accountTestMap(t, needsOwnMFA)["code"] != "two_factor_not_enabled" {
		t.Fatalf("owner without 2FA: %s", needsOwnMFA.Body.String())
	}

	s.setTwoFactorForTest(t, owner.userID)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPut, "/api/v1/workspaces/"+id+"/policies",
		withPolicy(read, "require2FA", true), owner.token), http.StatusOK)

	refused := accountTestDo(t, s.mux, http.MethodGet, "/api/v1/workspaces/"+id, nil, member.token)
	accountTestExpectStatus(t, refused, http.StatusForbidden)
	if accountTestMap(t, refused)["code"] != "two_factor_required" {
		t.Fatalf("member without 2FA: %s", refused.Body.String())
	}
	s.setTwoFactorForTest(t, member.userID)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodGet, "/api/v1/workspaces/"+id, nil, member.token), http.StatusOK)

	// An invite cannot be accepted by someone without 2FA either.
	s.inviteByEmailForTest(t, owner, id, joiner.email, workspaceRoleMember)
	accountTestExpectStatus(t, s.acceptEmailInviteForTest(t, joiner), http.StatusForbidden)
}

func TestDeviceRulesApplyAtSignIn(t *testing.T) {
	s := newAccountTestServer(t)
	owner := s.workspaceTestUser(t, "rules-owner@example.com")
	member := s.workspaceTestUser(t, "rules-member@example.com")
	id := s.createWorkspaceForTest(t, owner, "Rules")
	s.joinWorkspaceForTest(t, owner, member, id, workspaceRoleMember)

	read := accountTestMap(t, accountTestDo(t, s.mux, http.MethodGet, "/api/v1/workspaces/"+id+"/policies", nil, owner.token))
	s.setPolicyForTest(t, owner, id, func(p map[string]any) { p["blockWebApp"] = true })

	web := newSessionTestDevice(t, "Browser")
	web.reg.Platform = "web"
	blocked := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/login", map[string]any{
		"email": member.email, "signInKey": member.key, "device": web.reg,
	}, "")
	accountTestExpectStatus(t, blocked, http.StatusForbidden)
	if accountTestMap(t, blocked)["code"] != "web_app_blocked" {
		t.Fatalf("web sign-in: %s", blocked.Body.String())
	}

	// A device limit of two counts the signup device and one more.
	_ = read
	s.setPolicyForTest(t, owner, id, func(p map[string]any) {
		p["blockWebApp"] = false
		p["devices"] = map[string]any{"limit": 2, "adminApproval": false, "signInDays": 0}
	})
	second := newSessionTestDevice(t, "Laptop")
	s.loginForTest(t, member.email, second, member.key)
	third := newSessionTestDevice(t, "Tablet")
	limited := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/login", map[string]any{
		"email": member.email, "signInKey": member.key, "device": third.reg,
	}, "")
	accountTestExpectStatus(t, limited, http.StatusForbidden)
	if accountTestMap(t, limited)["code"] != "device_limit_reached" {
		t.Fatalf("device limit: %s", limited.Body.String())
	}
}

func TestSignInLengthEndsDeviceSession(t *testing.T) {
	s := newAccountTestServer(t)
	owner := s.workspaceTestUser(t, "length-owner@example.com")
	member := s.workspaceTestUser(t, "length-member@example.com")
	id := s.createWorkspaceForTest(t, owner, "Length")
	s.joinWorkspaceForTest(t, owner, member, id, workspaceRoleMember)
	s.setPolicyForTest(t, owner, id, func(p map[string]any) {
		p["devices"] = map[string]any{"limit": 0, "adminApproval": false, "signInDays": 1}
	})

	signedIn := s.loginForTest(t, member.email, member.device, member.key)
	deviceID := sessionDeviceID(t, signedIn)
	refreshToken := sessionString(t, signedIn, "refreshToken")
	refreshed := s.refreshForTest(t, deviceID, refreshToken, member.device)
	accountTestExpectStatus(t, refreshed, http.StatusOK)
	limit := time.Now().Add(24 * time.Hour).Unix()
	if got := accountTestMap(t, refreshed)["refreshTokenExpiresAt"].(float64); int64(got) > limit+5 {
		t.Fatalf("refresh token outlives the sign-in length: %v > %v", int64(got), limit)
	}

	if err := s.db.Model(&Device{}).Where("id = ?", deviceID).
		Update("signed_in_at", time.Now().Add(-48*time.Hour)).Error; err != nil {
		t.Fatalf("backdate sign-in: %v", err)
	}
	next := accountTestMap(t, refreshed)["refreshToken"].(string)
	ended := s.refreshForTest(t, deviceID, next, member.device)
	accountTestExpectStatus(t, ended, http.StatusUnauthorized)
	if accountTestMap(t, ended)["code"] != "session_ended" {
		t.Fatalf("sign-in length passed: %s", ended.Body.String())
	}
}

// The list of approvers is checked in the only write transaction SQLite allows, so its
// length must not decide how long everybody else waits.
func TestLongApproverListIsReadOnceAndCleaned(t *testing.T) {
	s := newAccountTestServer(t)
	owner := s.workspaceTestUser(t, "long-list-owner@example.com")
	id := s.createWorkspaceForTest(t, owner, "Long list")
	approvers := []string{owner.userID, "nobody", owner.userID}
	for range 200_000 {
		approvers = append(approvers, "a")
	}
	start := time.Now()
	s.setPolicyForTest(t, owner, id, func(policy map[string]any) {
		policy["restoreApproval"] = map[string]any{"required": true, "lifetime": "24h", "approverIds": approvers}
	})
	if took := time.Since(start); took > 3*time.Second {
		t.Fatalf("saving a long list took %v", took)
	}
	read := accountTestMap(t, accountTestDo(t, s.mux, http.MethodGet, "/api/v1/workspaces/"+id+"/policies", nil, owner.token))
	stored := read["policies"].(map[string]any)["restoreApproval"].(map[string]any)["approverIds"]
	if got := stringsJoinAny(stored); got != owner.userID {
		t.Fatalf("stored approvers = %.100s, want only the active member, once", got)
	}
}
