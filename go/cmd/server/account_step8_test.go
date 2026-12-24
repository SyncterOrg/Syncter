package main

import (
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

// putPolicyForTest saves the workspace policy with the restore approval set as given.
func (s *accountTestServer) putPolicyForTest(t *testing.T, actor workspaceTestUser, workspaceID string, approval restoreApprovalPolicy) {
	t.Helper()
	s.setPolicyForTest(t, actor, workspaceID, func(p map[string]any) { p["restoreApproval"] = approval })
}

// createRoleForTest makes a custom role and returns its id.
func (s *accountTestServer) createRoleForTest(t *testing.T, actor workspaceTestUser, workspaceID, name string, permissions []string) string {
	t.Helper()
	recorder := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/workspaces/"+workspaceID+"/roles",
		map[string]any{"name": name, "permissions": permissions}, actor.token)
	accountTestExpectStatus(t, recorder, http.StatusCreated)
	return accountTestMap(t, recorder)["role"].(map[string]any)["id"].(string)
}

// auditGenerationForTest reads the workspace audit key generation as the given user sees it.
func (s *accountTestServer) auditGenerationForTest(t *testing.T, user workspaceTestUser, workspaceID string) float64 {
	t.Helper()
	recorder := accountTestDo(t, s.mux, http.MethodGet, "/api/v1/workspaces/"+workspaceID+"/audit-key", nil, user.token)
	accountTestExpectStatus(t, recorder, http.StatusOK)
	key, _ := accountTestMap(t, recorder)["auditKey"].(map[string]any)
	if key == nil {
		return 0
	}
	return key["generation"].(float64)
}

// changeAuditKeyForTest rotates the audit key to the given readers, with a copy each.
func (s *accountTestServer) changeAuditKeyForTest(t *testing.T, actor workspaceTestUser, workspaceID string, readers ...workspaceTestUser) {
	t.Helper()
	generation := s.auditGenerationForTest(t, actor, workspaceID)
	copies := make([]map[string]any, 0, len(readers))
	for _, reader := range readers {
		copies = append(copies, map[string]any{"userId": reader.userID, "wrappedKey": keysTestBytes(t, 48)})
	}
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPut, "/api/v1/workspaces/"+workspaceID+"/audit-key",
		map[string]any{"publicKey": keysTestBytes(t, 32), "generation": int64(generation), "copies": copies}, actor.token), http.StatusOK)
}

func (s *accountTestServer) workspaceFlagForTest(t *testing.T, user workspaceTestUser, workspaceID, field string) bool {
	t.Helper()
	return s.workspaceForTest(t, user, workspaceID)[field] == true
}

func TestRestoreApproversAreListedToRestoreMembersOnly(t *testing.T) {
	s := newAccountTestServer(t)
	owner := s.workspaceTestUser(t, "approvers-owner@example.com")
	approver := s.workspaceTestUser(t, "approvers-approver@example.com")
	plain := s.workspaceTestUser(t, "approvers-plain@example.com")
	id := s.createWorkspaceForTest(t, owner, "Approvers")
	s.joinWorkspaceForTest(t, owner, approver, id, workspaceRoleAdmin)
	s.joinWorkspaceForTest(t, owner, plain, id, workspaceRoleRestore)
	noRestore := s.createRoleForTest(t, owner, id, "Sharer", []string{permShare})
	accountTestExpectStatus(t, s.setMemberRoleForTest(t, owner, id, plain, noRestore), http.StatusOK)

	path := "/api/v1/workspaces/" + id + "/restore-approvers"
	s.putPolicyForTest(t, owner, id, restoreApprovalPolicy{Required: true, ApproverIDs: []string{approver.userID}, Lifetime: "24h"})

	recorder := accountTestDo(t, s.mux, http.MethodGet, path, nil, owner.token)
	accountTestExpectStatus(t, recorder, http.StatusOK)
	if accountTestMap(t, recorder)["required"] != true {
		t.Fatal("required is not set while restore approval is on")
	}
	approvers := mapList(t, accountTestMap(t, recorder), "approvers")
	if len(approvers) != 1 || approvers[0]["userId"] != approver.userID || approvers[0]["email"] != approver.email ||
		approvers[0]["accountPublicKey"] == "" {
		t.Fatalf("approvers = %v", approvers)
	}

	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodGet, path, nil, plain.token), http.StatusForbidden)

	s.putPolicyForTest(t, owner, id, restoreApprovalPolicy{Required: false, ApproverIDs: []string{approver.userID}, Lifetime: "24h"})
	recorder = accountTestDo(t, s.mux, http.MethodGet, path, nil, owner.token)
	accountTestExpectStatus(t, recorder, http.StatusOK)
	if got := mapList(t, accountTestMap(t, recorder), "approvers"); len(got) != 0 {
		t.Fatalf("approvers with approval off = %v, want none", got)
	}
	if accountTestMap(t, recorder)["required"] != false {
		t.Fatal("required is set while restore approval is off")
	}

	// Approval on, but the only approver is no longer a member: the list is
	// empty and required stays set, so the app stops the restore.
	s.putPolicyForTest(t, owner, id, restoreApprovalPolicy{Required: true, ApproverIDs: []string{approver.userID}, Lifetime: "24h"})
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodDelete,
		"/api/v1/workspaces/"+id+"/members/"+approver.userID, nil, owner.token), http.StatusOK)
	recorder = accountTestDo(t, s.mux, http.MethodGet, path, nil, owner.token)
	accountTestExpectStatus(t, recorder, http.StatusOK)
	if got := mapList(t, accountTestMap(t, recorder), "approvers"); len(got) != 0 || accountTestMap(t, recorder)["required"] != true {
		t.Fatalf("approval on with no member approver = %v, want an empty list and required", accountTestMap(t, recorder))
	}
}

func TestTeamKeyChangeSkipsInvitedPeopleWithoutAccountKey(t *testing.T) {
	s := newAccountTestServer(t)
	owner := s.workspaceTestUser(t, "rotate-owner@example.com")
	invitedKeyed := s.workspaceTestUser(t, "rotate-keyed@example.com")
	id := s.workspaceWithTeamKeyForTest(t, owner, "Rotate")
	rotate := "/api/v1/workspaces/" + id + "/keys/rotate"
	ownerCopy := map[string]any{"userId": owner.userID, "wrappedKey": keysTestBytes(t, 48)}

	// An invited address with no account is skipped.
	s.inviteByEmailForTest(t, owner, id, "rotate-nobody@example.com", workspaceRoleMember)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, rotate, map[string]any{
		"bundle": map[string]any{"ciphertext": []byte("team-2"), "generation": 1},
		"copies": []any{ownerCopy},
	}, owner.token), http.StatusOK)

	// An invited person with an account key needs a copy; the active owner's copy alone is refused.
	s.inviteByEmailForTest(t, owner, id, invitedKeyed.email, workspaceRoleMember)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, rotate, map[string]any{
		"bundle": map[string]any{"ciphertext": []byte("team-3"), "generation": 2},
		"copies": []any{ownerCopy},
	}, owner.token), http.StatusBadRequest)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, rotate, map[string]any{
		"bundle": map[string]any{"ciphertext": []byte("team-3"), "generation": 2},
		"copies": []any{ownerCopy, map[string]any{"userId": invitedKeyed.userID, "wrappedKey": keysTestBytes(t, 48)}},
	}, owner.token), http.StatusOK)
}

func TestAuditKeyCreateCopyWaitingAndChange(t *testing.T) {
	s := newAccountTestServer(t)
	owner := s.workspaceTestUser(t, "audit-owner@example.com")
	admin := s.workspaceTestUser(t, "audit-admin@example.com")
	plain := s.workspaceTestUser(t, "audit-plain@example.com")
	id := s.createWorkspaceForTest(t, owner, "Audit keys")
	s.joinWorkspaceForTest(t, owner, admin, id, workspaceRoleAdmin)
	s.joinWorkspaceForTest(t, owner, plain, id, workspaceRoleMember)
	key := "/api/v1/workspaces/" + id + "/audit-key"

	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, key,
		map[string]any{"publicKey": keysTestBytes(t, 32), "wrappedKey": keysTestBytes(t, 48)}, plain.token), http.StatusForbidden)
	create := map[string]any{"publicKey": keysTestBytes(t, 32), "wrappedKey": keysTestBytes(t, 48)}
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, key, create, owner.token), http.StatusOK)
	recorder := accountTestDo(t, s.mux, http.MethodPost, key, create, owner.token)
	accountTestExpectStatus(t, recorder, http.StatusConflict)
	if accountTestMap(t, recorder)["code"] != "generation_conflict" {
		t.Fatalf("second create = %s", recorder.Body.String())
	}
	if got := s.auditGenerationForTest(t, plain, id); got != 1 {
		t.Fatalf("audit generation for member = %v, want 1", got)
	}

	copyPath := key + "/copy"
	recorder = accountTestDo(t, s.mux, http.MethodGet, copyPath, nil, owner.token)
	accountTestExpectStatus(t, recorder, http.StatusOK)
	if accountTestMap(t, recorder)["copy"] == nil {
		t.Fatal("owner has no audit copy after create")
	}
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodGet, copyPath, nil, plain.token), http.StatusForbidden)

	waiting := "/api/v1/workspaces/" + id + "/audit-key/waiting"
	recorder = accountTestDo(t, s.mux, http.MethodGet, waiting, nil, owner.token)
	accountTestExpectStatus(t, recorder, http.StatusOK)
	readers := mapList(t, accountTestMap(t, recorder), "readers")
	if len(readers) != 1 || readers[0]["userId"] != admin.userID {
		t.Fatalf("waiting readers = %v, want only the admin", readers)
	}

	copies := key + "/copies"
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPut, copies,
		map[string]any{"userId": plain.userID, "wrappedKey": keysTestBytes(t, 48), "keyGeneration": 1}, owner.token), http.StatusConflict)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPut, copies,
		map[string]any{"userId": admin.userID, "wrappedKey": keysTestBytes(t, 48), "keyGeneration": 1}, owner.token), http.StatusOK)

	// A change needs one copy per current reader and a matching generation.
	change := map[string]any{"publicKey": keysTestBytes(t, 32), "generation": int64(0), "copies": []any{}}
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPut, key, change, owner.token), http.StatusConflict)
	change["generation"] = int64(1)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPut, key, change, owner.token), http.StatusBadRequest)
	change["copies"] = []any{
		map[string]any{"userId": owner.userID, "wrappedKey": keysTestBytes(t, 48)},
		map[string]any{"userId": admin.userID, "wrappedKey": keysTestBytes(t, 48)},
	}
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPut, key, change, owner.token), http.StatusOK)
	if got := s.auditGenerationForTest(t, owner, id); got != 2 {
		t.Fatalf("generation after change = %v, want 2", got)
	}
	var count int64
	s.db.Model(&WorkspaceAuditKeyCopy{}).Where("workspace_id = ?", id).Count(&count)
	if count != 2 {
		t.Fatalf("audit copies after change = %d, want 2", count)
	}
	var old int64
	s.db.Model(&WorkspaceAuditKeyCopy{}).Where("workspace_id = ? AND generation = ?", id, 1).Count(&old)
	if old != 0 {
		t.Fatalf("old generation copies left = %d", old)
	}
}

func TestAuditFlagIsSetByEachReaderEventAndClearedByAChange(t *testing.T) {
	s := newAccountTestServer(t)
	owner := s.workspaceTestUser(t, "flag-owner@example.com")
	admin := s.workspaceTestUser(t, "flag-admin@example.com")
	leaver := s.workspaceTestUser(t, "flag-leaver@example.com")
	auditor := s.workspaceTestUser(t, "flag-auditor@example.com")
	id := s.createWorkspaceForTest(t, owner, "Flags")
	s.joinWorkspaceForTest(t, owner, admin, id, workspaceRoleAdmin)
	s.joinWorkspaceForTest(t, owner, leaver, id, workspaceRoleAdmin)
	auditorRole := s.createRoleForTest(t, owner, id, "Auditor", []string{permViewAuditLog, permRestore})
	s.joinWorkspaceForTest(t, owner, auditor, id, auditorRole)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/workspaces/"+id+"/audit-key",
		map[string]any{"publicKey": keysTestBytes(t, 32), "wrappedKey": keysTestBytes(t, 48)}, owner.token), http.StatusOK)
	s.changeAuditKeyForTest(t, owner, id, owner, admin, leaver, auditor)
	if s.workspaceFlagForTest(t, owner, id, "auditKeyChangeNeeded") {
		t.Fatal("flag set right after a change")
	}

	// A reader leaves: the flag is set.
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/workspaces/"+id+"/leave", nil, leaver.token), http.StatusOK)
	if !s.workspaceFlagForTest(t, owner, id, "auditKeyChangeNeeded") {
		t.Fatal("flag not set when a reader left")
	}
	s.changeAuditKeyForTest(t, owner, id, owner, admin, auditor)
	if s.workspaceFlagForTest(t, owner, id, "auditKeyChangeNeeded") {
		t.Fatal("flag not cleared by the change")
	}

	// A reader is removed: the flag is set and the remove reply says so.
	recorder := accountTestDo(t, s.mux, http.MethodDelete, "/api/v1/workspaces/"+id+"/members/"+admin.userID, nil, owner.token)
	accountTestExpectStatus(t, recorder, http.StatusOK)
	if accountTestMap(t, recorder)["auditKeyChangeNeeded"] != true {
		t.Fatalf("remove reply = %s, want auditKeyChangeNeeded true", recorder.Body.String())
	}
	s.changeAuditKeyForTest(t, owner, id, owner, auditor)

	// The auditor's role loses view_audit_log: the flag is set.
	s.createRoleForTest(t, owner, id, "Restorer", []string{permRestore})
	accountTestExpectStatus(t, s.setMemberRoleForTest(t, owner, id, auditor, workspaceRoleRestore), http.StatusOK)
	if !s.workspaceFlagForTest(t, owner, id, "auditKeyChangeNeeded") {
		t.Fatal("flag not set when a reader's role lost view_audit_log")
	}
	s.changeAuditKeyForTest(t, owner, id, owner)

	// A custom role loses view_audit_log while members hold it: the flag is set.
	roleID := s.createRoleForTest(t, owner, id, "Watchers", []string{permViewAuditLog})
	accountTestExpectStatus(t, s.setMemberRoleForTest(t, owner, id, auditor, roleID), http.StatusOK)
	s.changeAuditKeyForTest(t, owner, id, owner, auditor)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPut, "/api/v1/workspaces/"+id+"/roles/"+roleID,
		map[string]any{"name": "Watchers", "permissions": []string{permRestore}}, owner.token), http.StatusOK)
	if !s.workspaceFlagForTest(t, owner, id, "auditKeyChangeNeeded") {
		t.Fatal("flag not set when a role edit removed view_audit_log from a role with members")
	}
}

func TestAuditEntriesKeepTheirAuditKeyGeneration(t *testing.T) {
	s := newAccountTestServer(t)
	owner := s.workspaceTestUser(t, "gen-owner@example.com")
	id := s.createWorkspaceForTest(t, owner, "Generations")
	path := "/api/v1/workspaces/" + id + "/audit"
	recorder := accountTestDo(t, s.mux, http.MethodPost, path, map[string]any{
		"kind": auditKindOther, "ciphertext": keysTestBytes(t, 32), "auditKeyGeneration": int64(3),
	}, owner.token)
	accountTestExpectStatus(t, recorder, http.StatusCreated)
	if accountTestMap(t, recorder)["entry"].(map[string]any)["auditKeyGeneration"] != float64(3) {
		t.Fatalf("append reply = %s", recorder.Body.String())
	}
	recorder = accountTestDo(t, s.mux, http.MethodGet, path, nil, owner.token)
	accountTestExpectStatus(t, recorder, http.StatusOK)
	entries := mapList(t, accountTestMap(t, recorder), "entries")
	if len(entries) != 1 || entries[0]["auditKeyGeneration"] != float64(3) {
		t.Fatalf("entries = %v", entries)
	}
}

func TestKeyWriteLimitIsReadFromTheSetting(t *testing.T) {
	t.Setenv("SYNC_SERVER_KEY_WRITE_LIMIT", "")
	if got, err := accountKeyWriteLimitFromEnv(); err != nil || got != 30 {
		t.Fatalf("unset limit = %d, %v; want 30", got, err)
	}
	t.Setenv("SYNC_SERVER_KEY_WRITE_LIMIT", "500")
	if got, err := accountKeyWriteLimitFromEnv(); err != nil || got != 500 {
		t.Fatalf("limit 500 = %d, %v", got, err)
	}
	if (&SyncServer{keyWriteMax: 500}).keyWriteLimit() != 500 {
		t.Fatal("server did not use the configured limit")
	}
	if (&SyncServer{}).keyWriteLimit() != accountKeyWriteLimitDefault {
		t.Fatal("server without a setting does not use the default")
	}
	for _, bad := range []string{"0", "-4", "many"} {
		t.Setenv("SYNC_SERVER_KEY_WRITE_LIMIT", bad)
		if _, err := accountKeyWriteLimitFromEnv(); err == nil {
			t.Fatalf("limit %q accepted", bad)
		}
	}
}

func TestHandoverWindowsAreOneHourToSignInAndSevenDaysToSend(t *testing.T) {
	h := newHandoverTestAccount(t, "windows@example.com")
	userID := h.userIDForTest(t)
	var awaiting KeyHandover
	if err := h.s.db.First(&awaiting, "user_id = ? AND status = ?", userID, keyHandoverAwaiting).Error; err != nil {
		t.Fatalf("awaiting handover: %v", err)
	}
	if d := time.Until(awaiting.ExpiresAt); d < 59*time.Minute || d > 61*time.Minute {
		t.Fatalf("awaiting window = %v, want about 1 hour", d)
	}

	tabletToken, _ := h.signInTablet(t)
	var pending KeyHandover
	if err := h.s.db.First(&pending, "id = ?", awaiting.ID).Error; err != nil {
		t.Fatalf("pending handover: %v", err)
	}
	if pending.Status != keyHandoverPending {
		t.Fatalf("status after sign-in = %s", pending.Status)
	}
	if d := time.Until(pending.ExpiresAt); d < 7*24*time.Hour-time.Minute || d > 7*24*time.Hour+time.Minute {
		t.Fatalf("pending window = %v, want 7 days", d)
	}

	// The receiving device learns the expiry from GET /accounts/keys.
	h.fresh()
	recorder := accountTestDo(t, h.s.mux, http.MethodGet, "/api/v1/accounts/keys", nil, tabletToken)
	accountTestExpectStatus(t, recorder, http.StatusOK)
	waiting, _ := accountTestMap(t, recorder)["handover"].(map[string]any)
	if waiting == nil || waiting["id"] != awaiting.ID || waiting["expiresAt"] != float64(pending.ExpiresAt.Unix()) {
		t.Fatalf("handover for the waiting device = %v", waiting)
	}
}

func TestSignInAfterTheHourGetsNoHandover(t *testing.T) {
	h := newHandoverTestAccount(t, "late-sign-in@example.com")
	if err := h.s.db.Model(&KeyHandover{}).Where("user_id = ? AND status = ?", h.userIDForTest(t), keyHandoverAwaiting).
		Update("expires_at", time.Now().Add(-time.Minute)).Error; err != nil {
		t.Fatalf("expire window: %v", err)
	}
	h.signInTablet(t)
	if got := h.listHandovers(t, h.phoneToken); len(got) != 0 {
		t.Fatalf("handovers after the hour = %v, want none", got)
	}
}

func TestWasntMeGrantLetsThisDeviceSetAPasswordOnce(t *testing.T) {
	h := newHandoverTestAccount(t, "grant@example.com")
	tabletToken, _ := h.signInTablet(t)
	handoverID := h.listHandovers(t, h.phoneToken)[0]["id"].(string)
	accountTestExpectStatus(t, h.seal(t, h.laptopToken, handoverID, keysTestBytes(t, 48)), http.StatusOK)
	accountTestExpectStatus(t, h.notMe(t, h.phoneToken, handoverID), http.StatusOK)

	withoutKey := func() map[string]any {
		return map[string]any{
			"signInKey":    h.newKey,
			"kdf":          sessionTestKDF(t),
			"passwordCopy": map[string]any{"wrappedKey": keysTestBytes(t, 48)},
			"generation":   int64(1),
		}
	}

	// The receiving device was signed out by "This wasn't me", so it cannot use the endpoint.
	h.fresh()
	accountTestExpectStatus(t, accountTestDo(t, h.s.mux, http.MethodPost, "/api/v1/accounts/password/change", withoutKey(), tabletToken), http.StatusUnauthorized)

	// The phone holds one: the change needs no old key, and the grant is spent.
	h.fresh()
	accountTestExpectStatus(t, accountTestDo(t, h.s.mux, http.MethodPost, "/api/v1/accounts/password/change", withoutKey(), h.phoneToken), http.StatusOK)
	h.fresh()
	recorder := accountTestDo(t, h.s.mux, http.MethodPost, "/api/v1/accounts/password/change", withoutKey(), h.phoneToken)
	accountTestExpectStatus(t, recorder, http.StatusConflict)
	if accountTestMap(t, recorder)["code"] != "grant_used" {
		t.Fatalf("second use = %s", recorder.Body.String())
	}

	// A grant past its 15 minutes is refused. The grant is issued again by the same call.
	if err := h.s.db.Model(&PasswordChangeGrant{}).Where("device_id = ?", h.phoneID).
		Updates(map[string]any{"used_at": nil, "expires_at": time.Now().Add(-time.Second)}).Error; err != nil {
		t.Fatalf("expire grant: %v", err)
	}
	h.fresh()
	recorder = accountTestDo(t, h.s.mux, http.MethodPost, "/api/v1/accounts/password/change", withoutKey(), h.phoneToken)
	accountTestExpectStatus(t, recorder, http.StatusGone)
	if accountTestMap(t, recorder)["code"] != "grant_expired" {
		t.Fatalf("expired grant = %s", recorder.Body.String())
	}
}

func TestPasswordChangeWithoutGenerationIsRefused(t *testing.T) {
	a := newPasswordTestAccount(t, "no-generation@example.com")
	a.fresh()
	accountTestExpectStatus(t, accountTestDo(t, a.s.mux, http.MethodPost, "/api/v1/accounts/password/change", map[string]any{
		"currentSignInKey": a.key,
		"signInKey":        sessionTestSignInKey(t),
		"kdf":              sessionTestKDF(t),
		"passwordCopy":     map[string]any{"wrappedKey": keysTestBytes(t, 48)},
	}, a.phoneToken), http.StatusBadRequest)
}

func TestNewAlertTextsHaveNoPlaceholdersLeft(t *testing.T) {
	s := newAccountTestServer(t)
	_, _, session := s.keysTestAccount(t, "texts@example.com")
	userID := session["userId"].(string)
	for kind := range accountAlertTexts {
		s.accountRecordAlert(userID, kind, accountAlertSource{DeviceName: "Phone", City: "Pune", RefID: "ref", State: "off"})
		message := s.mailer.LastAlert(kind)
		if message == nil {
			t.Fatalf("no mail for %s", kind)
		}
		for _, text := range []string{message.Subject, message.Body} {
			for _, placeholder := range []string{"{device}", "{city}", "{time}", "{state}"} {
				if strings.Contains(text, placeholder) {
					t.Fatalf("%s still has %s: %q", kind, placeholder, text)
				}
			}
		}
	}
	if message := s.mailer.LastAlert(alertTwoFactorChanged); message == nil || !strings.Contains(message.Body, "is now off for") {
		t.Fatalf("two-factor text does not name the state: %v", message)
	}
}

func TestStartOverAlertIsStoredAndNotShownToTheDeviceThatStartedIt(t *testing.T) {
	a := newStartOverTestAccount(t, "started-over@example.com")
	code := a.requestCode(t)
	accountTestExpectStatus(t, a.startOver(t, a.startOverBody(t, code)), http.StatusOK)

	message := a.s.mailer.LastAlert(alertKeysStartedOver)
	if message == nil || message.Subject != "New keys were made for your Syncter account" {
		t.Fatalf("start over mail = %v", message)
	}
	var alerts []AccountAlert
	a.s.db.Where("kind = ?", alertKeysStartedOver).Find(&alerts)
	if len(alerts) != 1 {
		t.Fatalf("stored start over alerts = %d", len(alerts))
	}
	if visible, _ := a.s.visibleAlerts(a.s.db, alerts[0].UserID, a.phoneID); len(visible) != 0 {
		t.Fatal("the device that started over lists its own alert")
	}
	if visible, _ := a.s.visibleAlerts(a.s.db, alerts[0].UserID, "other-device"); len(visible) != 1 {
		t.Fatal("another device does not list the start over alert")
	}
}

// userIDForTest returns the id of the account the handover test signed in.
func (h handoverTestAccount) userIDForTest(t *testing.T) string {
	t.Helper()
	var user User
	if err := h.s.db.First(&user, "email = ?", h.email).Error; err != nil {
		t.Fatalf("account for %s: %v", h.email, err)
	}
	return user.ID
}

// A reader without account keys does not hold up an audit key change, and a copy of an
// older audit key is refused.
func TestAuditKeyChangeSkipsAReaderWithoutKeys(t *testing.T) {
	s := newAccountTestServer(t)
	owner := s.workspaceTestUser(t, "audit-skip-owner@example.com")
	bare := s.workspaceTestUserWithoutBundle(t, "audit-skip-admin@example.com")
	id := s.createWorkspaceForTest(t, owner, "Audit")
	s.joinWorkspaceForTest(t, owner, bare, id, workspaceRoleAdmin)
	key := "/api/v1/workspaces/" + id + "/audit-key"
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, key,
		map[string]any{"publicKey": keysTestBytes(t, 32), "wrappedKey": keysTestBytes(t, 48)}, owner.token), http.StatusOK)
	s.changeAuditKeyForTest(t, owner, id, owner)

	accountTestExpectStatus(t, s.putBundleForTest(t, bare.token, 0), http.StatusOK)
	put := func(generation int) *httptest.ResponseRecorder {
		return accountTestDo(t, s.mux, http.MethodPut, key+"/copies",
			map[string]any{"userId": bare.userID, "wrappedKey": keysTestBytes(t, 48), "keyGeneration": generation}, owner.token)
	}
	refused := put(1)
	accountTestExpectStatus(t, refused, http.StatusConflict)
	if accountTestMap(t, refused)["code"] != "generation_conflict" {
		t.Fatalf("copy of the older audit key: %s", refused.Body.String())
	}
	accountTestExpectStatus(t, put(2), http.StatusOK)
}

// After start over the account's audit key copy no longer opens. It leaves the
// server's list, so another reader's device sends a new one, and stays with the
// previous keys.
func TestStartOverPutsAnAuditReaderBackOnTheWaitingList(t *testing.T) {
	a := newStartOverTestAccount(t, "start-over-reader@example.com")
	reader := workspaceTestUser{email: a.email, token: a.token, userID: a.userIDForTest(t)}
	a.s.forgetSignUpLimit()
	owner := a.s.workspaceTestUser(t, "start-over-owner@example.com")
	id := a.s.createWorkspaceForTest(t, owner, "Audit")
	a.s.joinWorkspaceForTest(t, owner, reader, id, workspaceRoleAdmin)
	key := "/api/v1/workspaces/" + id + "/audit-key"
	accountTestExpectStatus(t, accountTestDo(t, a.s.mux, http.MethodPost, key,
		map[string]any{"publicKey": keysTestBytes(t, 32), "wrappedKey": keysTestBytes(t, 48)}, owner.token), http.StatusOK)
	wrapped := keysTestBytes(t, 48)
	accountTestExpectStatus(t, accountTestDo(t, a.s.mux, http.MethodPut, key+"/copies",
		map[string]any{"userId": reader.userID, "wrappedKey": wrapped, "keyGeneration": 1}, owner.token), http.StatusOK)

	accountTestExpectStatus(t, a.startOver(t, a.startOverBody(t, a.requestCode(t))), http.StatusOK)

	waiting := mapList(t, accountTestMap(t, accountTestDo(t, a.s.mux, http.MethodGet, key+"/waiting", nil, owner.token)), "readers")
	if len(waiting) != 1 || waiting[0]["userId"] != reader.userID {
		t.Fatalf("waiting readers = %v", waiting)
	}
	var kept KeyBundleArchive
	if err := a.s.db.First(&kept, "user_id = ?", reader.userID).Error; err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(kept.Copies, wrapped) {
		t.Fatal("the audit key copy is not among the previous keys")
	}
}

// The person may leave the page for the new password: until the 15 minutes are over, or the
// password is set, the same answer opens it again.
func TestWasntMeCanBeAskedAgainForTheNewPassword(t *testing.T) {
	h := newHandoverTestAccount(t, "again-not-me@example.com")
	h.signInTablet(t)
	handoverID := h.listHandovers(t, h.phoneToken)[0]["id"].(string)
	accountTestExpectStatus(t, h.notMe(t, h.phoneToken, handoverID), http.StatusOK)
	cancelled := func() (n int64) {
		h.s.db.Model(&AccountAlert{}).Where("kind = ?", alertRecoveryCancelled).Count(&n)
		return n
	}
	first := cancelled()

	accountTestExpectStatus(t, h.notMe(t, h.phoneToken, handoverID), http.StatusOK)
	if got := cancelled(); got != first {
		t.Fatalf("alerts after the second answer = %d, want %d", got, first)
	}
	// Another device did not answer, so it may not set a password.
	accountTestExpectStatus(t, h.notMe(t, h.laptopToken, handoverID), http.StatusConflict)

	if err := h.s.db.Model(&PasswordChangeGrant{}).Where("device_id = ?", h.phoneID).
		Update("expires_at", time.Now().Add(-time.Second)).Error; err != nil {
		t.Fatal(err)
	}
	accountTestExpectStatus(t, h.notMe(t, h.phoneToken, handoverID), http.StatusConflict)
}

// "This wasn't me" stays open for a week after a finished handover.
func TestWasntMeEndsAWeekAfterTheHandover(t *testing.T) {
	h := newHandoverTestAccount(t, "late-not-me@example.com")
	h.signInTablet(t)
	handoverID := h.listHandovers(t, h.phoneToken)[0]["id"].(string)
	accountTestExpectStatus(t, h.seal(t, h.laptopToken, handoverID, keysTestBytes(t, 48)), http.StatusOK)
	finished := func(ago time.Duration) {
		t.Helper()
		if err := h.s.db.Model(&KeyHandover{}).Where("id = ?", handoverID).UpdateColumn("updated_at", time.Now().Add(-ago)).Error; err != nil {
			t.Fatal(err)
		}
	}
	finished(keyHandoverNotMeWindow + time.Hour)
	late := h.notMe(t, h.phoneToken, handoverID)
	accountTestExpectStatus(t, late, http.StatusConflict)
	if accountTestMap(t, late)["code"] != "handover_resolved" {
		t.Fatalf("late answer: %s", late.Body.String())
	}
	finished(keyHandoverNotMeWindow - time.Hour)
	accountTestExpectStatus(t, h.notMe(t, h.phoneToken, handoverID), http.StatusOK)
}

// Both halves of a role edit are saved, or none: a second try would no longer see that the
// role could read the audit log.
func TestRoleEditThatFailsHalfwayChangesNothing(t *testing.T) {
	s := newAccountTestServer(t)
	owner := s.workspaceTestUser(t, "half-owner@example.com")
	auditor := s.workspaceTestUser(t, "half-auditor@example.com")
	id := s.createWorkspaceForTest(t, owner, "Half")
	roleID := s.createRoleForTest(t, owner, id, "Watchers", []string{permViewAuditLog})
	s.joinWorkspaceForTest(t, owner, auditor, id, roleID)
	edit := func() int {
		return accountTestDo(t, s.mux, http.MethodPut, "/api/v1/workspaces/"+id+"/roles/"+roleID,
			map[string]any{"name": "Watchers", "permissions": []string{permRestore}}, owner.token).Code
	}

	if err := s.db.Exec("CREATE TRIGGER full BEFORE UPDATE ON workspaces BEGIN SELECT RAISE(ABORT, 'full'); END").Error; err != nil {
		t.Fatal(err)
	}
	if got := edit(); got != http.StatusInternalServerError {
		t.Fatalf("edit = %d, want 500", got)
	}
	if err := s.db.Exec("DROP TRIGGER full").Error; err != nil {
		t.Fatal(err)
	}
	if got := edit(); got != http.StatusOK {
		t.Fatalf("second edit = %d", got)
	}
	if !s.workspaceFlagForTest(t, owner, id, "auditKeyChangeNeeded") {
		t.Fatal("the audit key is not marked for a change")
	}
}
