package main

import (
	"encoding/base64"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"
)

// restoreTestSetup is a workspace with restore approval on: approver is the one
// approver the policy names; requester and bystander are members.
type restoreTestSetup struct {
	s         *accountTestServer
	owner     workspaceTestUser
	approver  workspaceTestUser
	requester workspaceTestUser
	bystander workspaceTestUser
	id        string
}

func newRestoreTestSetup(t *testing.T, lifetime string) restoreTestSetup {
	t.Helper()
	s := newAccountTestServer(t)
	owner := s.workspaceTestUser(t, "restore-owner@example.com")
	approver := s.workspaceTestUser(t, "restore-approver@example.com")
	requester := s.workspaceTestUser(t, "restore-requester@example.com")
	bystander := s.workspaceTestUser(t, "restore-bystander@example.com")
	id := s.createWorkspaceForTest(t, owner, "Restores")
	s.joinWorkspaceForTest(t, owner, approver, id, workspaceRoleAdmin)
	s.joinWorkspaceForTest(t, owner, requester, id, workspaceRoleMember)
	s.joinWorkspaceForTest(t, owner, bystander, id, workspaceRoleMember)
	s.setPolicyForTest(t, owner, id, func(policy map[string]any) {
		policy["restoreApproval"] = map[string]any{
			"required":    true,
			"approverIds": []string{approver.userID},
			"lifetime":    lifetime,
		}
	})
	return restoreTestSetup{s: s, owner: owner, approver: approver, requester: requester, bystander: bystander, id: id}
}

func (r restoreTestSetup) path(suffix string) string {
	return "/api/v1/workspaces/" + r.id + "/restore-requests" + suffix
}

// fileRequest files a restore request as user and returns its id.
func (r restoreTestSetup) fileRequest(t *testing.T, user workspaceTestUser, backupID string) string {
	t.Helper()
	recorder := accountTestDo(t, r.s.mux, http.MethodPost, r.path(""), map[string]any{
		"backupId": backupID,
		"kind":     "restore",
		"details":  base64.StdEncoding.EncodeToString([]byte("locked details")),
	}, user.token)
	accountTestExpectStatus(t, recorder, http.StatusCreated)
	return accountTestMap(t, recorder)["request"].(map[string]any)["id"].(string)
}

func (r restoreTestSetup) answer(t *testing.T, user workspaceTestUser, requestID string, approve bool) *httptest.ResponseRecorder {
	t.Helper()
	action := "/deny"
	if approve {
		action = "/approve"
	}
	return accountTestDo(t, r.s.mux, http.MethodPost, r.path("/"+requestID+action), nil, user.token)
}

func (r restoreTestSetup) use(t *testing.T, user workspaceTestUser, requestID string) *httptest.ResponseRecorder {
	t.Helper()
	return accountTestDo(t, r.s.mux, http.MethodPost, r.path("/"+requestID+"/use"), nil, user.token)
}

func TestRestoreRequestsReachOnlyTheNamedApprovers(t *testing.T) {
	r := newRestoreTestSetup(t, "24h")
	id := r.fileRequest(t, r.requester, "backup-1")

	list := func(user workspaceTestUser) []any {
		t.Helper()
		recorder := accountTestDo(t, r.s.mux, http.MethodGet, r.path(""), nil, user.token)
		accountTestExpectStatus(t, recorder, http.StatusOK)
		return accountTestMap(t, recorder)["requests"].([]any)
	}
	if got := list(r.approver); len(got) != 1 || got[0].(map[string]any)["backupId"] != "backup-1" {
		t.Fatalf("approver list = %v", got)
	}
	if got := list(r.owner); len(got) != 0 {
		t.Fatalf("admin who is not a named approver sees %d requests", len(got))
	}
	if got := list(r.bystander); len(got) != 0 {
		t.Fatalf("bystander sees %d requests", len(got))
	}
	accountTestExpectStatus(t, accountTestDo(t, r.s.mux, http.MethodGet, r.path("/"+id), nil, r.bystander.token), http.StatusNotFound)
	accountTestExpectStatus(t, accountTestDo(t, r.s.mux, http.MethodGet, r.path("/"+id), nil, r.requester.token), http.StatusOK)

	// Only a named approver answers, and no one answers their own request.
	accountTestExpectStatus(t, r.answer(t, r.owner, id, true), http.StatusForbidden)
	own := r.fileRequest(t, r.approver, "backup-2")
	ownAnswer := r.answer(t, r.approver, own, true)
	accountTestExpectStatus(t, ownAnswer, http.StatusForbidden)
	if accountTestMap(t, ownAnswer)["code"] != "cannot_approve_own_request" {
		t.Fatalf("own request: %s", ownAnswer.Body.String())
	}
}

func TestRestoreRequestKinds(t *testing.T) {
	r := newRestoreTestSetup(t, "24h")
	for kind, want := range map[string]int{
		"restore": http.StatusCreated, "bulk_download": http.StatusCreated, "copy_out": http.StatusCreated,
		"password_key": http.StatusCreated, "whole_backup": http.StatusBadRequest, "": http.StatusBadRequest,
	} {
		recorder := accountTestDo(t, r.s.mux, http.MethodPost, r.path(""), map[string]any{
			"backupId": "backup-1", "kind": kind,
		}, r.requester.token)
		if recorder.Code != want {
			t.Errorf("kind %q = %d, want %d", kind, recorder.Code, want)
		}
	}
}

func TestApprovedRestoreGrantLastsPerPolicyLifetime(t *testing.T) {
	r := newRestoreTestSetup(t, "24h")
	id := r.fileRequest(t, r.requester, "backup-1")
	accountTestExpectStatus(t, r.use(t, r.requester, id), http.StatusConflict)

	approved := r.answer(t, r.approver, id, true)
	accountTestExpectStatus(t, approved, http.StatusOK)
	request := accountTestMap(t, approved)["request"].(map[string]any)
	if request["status"] != "approved" || request["lifetime"] != "24h" || request["grantExpiresAt"] == nil {
		t.Fatalf("approved request = %v", request)
	}
	accountTestExpectStatus(t, r.answer(t, r.approver, id, true), http.StatusConflict)
	accountTestExpectStatus(t, r.use(t, r.bystander, id), http.StatusNotFound)
	accountTestExpectStatus(t, r.use(t, r.requester, id), http.StatusOK)
	accountTestExpectStatus(t, r.use(t, r.requester, id), http.StatusOK)

	// A grant past its end is refused.
	if err := r.s.db.Model(&WorkspaceRestoreRequest{}).Where("id = ?", id).
		Update("grant_expires_at", time.Now().Add(-time.Minute)).Error; err != nil {
		t.Fatalf("backdate grant: %v", err)
	}
	expired := r.use(t, r.requester, id)
	accountTestExpectStatus(t, expired, http.StatusGone)
	if accountTestMap(t, expired)["code"] != "grant_expired" {
		t.Fatalf("expired grant: %s", expired.Body.String())
	}
}

func TestOneUseGrantIsConsumedByFirstUse(t *testing.T) {
	r := newRestoreTestSetup(t, "one_use")
	id := r.fileRequest(t, r.requester, "backup-1")
	accountTestExpectStatus(t, r.answer(t, r.approver, id, true), http.StatusOK)
	accountTestExpectStatus(t, r.use(t, r.requester, id), http.StatusOK)
	used := r.use(t, r.requester, id)
	accountTestExpectStatus(t, used, http.StatusConflict)
	if accountTestMap(t, used)["code"] != "grant_used" {
		t.Fatalf("second use: %s", used.Body.String())
	}
}

func TestUnlimitedAndSevenDayGrantsHaveTheirEnds(t *testing.T) {
	r := newRestoreTestSetup(t, "unlimited")
	id := r.fileRequest(t, r.requester, "backup-1")
	unlimited := accountTestMap(t, r.answer(t, r.approver, id, true))["request"].(map[string]any)
	if unlimited["grantExpiresAt"] != nil {
		t.Fatalf("unlimited grant has an end: %v", unlimited)
	}
	accountTestExpectStatus(t, r.use(t, r.requester, id), http.StatusOK)

	r.s.setPolicyForTest(t, r.owner, r.id, func(policy map[string]any) {
		policy["restoreApproval"] = map[string]any{"required": true, "approverIds": []string{r.approver.userID}, "lifetime": "7d"}
	})
	id7 := r.fileRequest(t, r.requester, "backup-7")
	seven := accountTestMap(t, r.answer(t, r.approver, id7, true))["request"].(map[string]any)
	end, err := time.Parse(time.RFC3339Nano, seven["grantExpiresAt"].(string))
	if err != nil {
		t.Fatalf("grant end %v: %v", seven["grantExpiresAt"], err)
	}
	if d := time.Until(end); d < 7*24*time.Hour-time.Minute || d > 7*24*time.Hour+time.Minute {
		t.Fatalf("7 day grant ends in %v", d)
	}
}

func TestDeniedRequestCannotBeUsedAndApprovalIsOffWhenNotRequired(t *testing.T) {
	r := newRestoreTestSetup(t, "24h")
	id := r.fileRequest(t, r.requester, "backup-1")
	accountTestExpectStatus(t, r.answer(t, r.approver, id, false), http.StatusOK)
	denied := r.use(t, r.requester, id)
	accountTestExpectStatus(t, denied, http.StatusForbidden)
	if accountTestMap(t, denied)["code"] != "request_denied" {
		t.Fatalf("denied use: %s", denied.Body.String())
	}

	r.s.setPolicyForTest(t, r.owner, r.id, func(policy map[string]any) {
		policy["restoreApproval"] = map[string]any{"required": false, "approverIds": []string{}, "lifetime": "24h"}
	})
	accountTestExpectStatus(t, accountTestDo(t, r.s.mux, http.MethodPost, r.path(""), map[string]any{
		"backupId": "backup-2", "kind": "restore",
	}, r.requester.token), http.StatusConflict)
}

func TestRestoreRequestValidation(t *testing.T) {
	r := newRestoreTestSetup(t, "24h")
	bad := []map[string]any{
		{"backupId": "", "kind": "restore"},
		{"backupId": "backup-1", "kind": "delete"},
		{"backupId": "backup-1", "kind": "restore", "details": "!!"},
	}
	for _, body := range bad {
		accountTestExpectStatus(t, accountTestDo(t, r.s.mux, http.MethodPost, r.path(""), body, r.requester.token), http.StatusBadRequest)
	}
	// A restore-only role may restore, so it may ask.
	restoreOnly := r.s.workspaceTestUser(t, "restore-only-asker@example.com")
	r.s.joinWorkspaceForTest(t, r.owner, restoreOnly, r.id, workspaceRoleRestore)
	r.fileRequest(t, restoreOnly, "backup-9")
}

func TestDeletingWorkspaceRemovesItsRestoreRequests(t *testing.T) {
	r := newRestoreTestSetup(t, "24h")
	r.fileRequest(t, r.requester, "backup-1")
	for _, member := range []workspaceTestUser{r.approver, r.requester, r.bystander} {
		accountTestExpectStatus(t, accountTestDo(t, r.s.mux, http.MethodDelete, "/api/v1/workspaces/"+r.id+"/members/"+member.userID, nil, r.owner.token), http.StatusOK)
	}
	accountTestExpectStatus(t, accountTestDo(t, r.s.mux, http.MethodDelete, "/api/v1/workspaces/"+r.id, nil, r.owner.token), http.StatusOK)
	var count int64
	r.s.db.Model(&WorkspaceRestoreRequest{}).Where("workspace_id = ?", r.id).Count(&count)
	if count != 0 {
		t.Fatalf("restore requests left after delete: %d", count)
	}
}

func TestRestoreRequestsAreLimitedPerAccount(t *testing.T) {
	r := newRestoreTestSetup(t, "24h")
	for range restoreRequestsPerHour {
		r.fileRequest(t, r.requester, "backup")
	}
	refused := accountTestDo(t, r.s.mux, http.MethodPost, r.path(""), map[string]any{"backupId": "backup", "kind": "restore"}, r.requester.token)
	accountTestExpectStatus(t, refused, http.StatusTooManyRequests)
	r.fileRequest(t, r.bystander, "backup")
}
