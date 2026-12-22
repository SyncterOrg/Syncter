package main

import (
	"net/http"
	"net/http/httptest"
	"strconv"
	"testing"
)

type auditEntryForTest struct {
	ID     float64 `json:"id"`
	Kind   string  `json:"kind"`
	Writer string  `json:"writerUserId"`
}

func auditPathForTest(workspaceID, query string) string {
	if query == "" {
		return "/api/v1/workspaces/" + workspaceID + "/audit"
	}
	return "/api/v1/workspaces/" + workspaceID + "/audit?" + query
}

func TestAuditEntriesAppendAndPageNewestFirst(t *testing.T) {
	s := newAccountTestServer(t)
	owner := s.workspaceTestUser(t, "audit-owner@example.com")
	admin := s.workspaceTestUser(t, "audit-admin@example.com")
	member := s.workspaceTestUser(t, "audit-member@example.com")
	restore := s.workspaceTestUser(t, "audit-restore@example.com")
	outsider := s.workspaceTestUser(t, "audit-outsider@example.com")
	id := s.createWorkspaceForTest(t, owner, "Audit")
	s.joinWorkspaceForTest(t, owner, admin, id, workspaceRoleAdmin)
	s.joinWorkspaceForTest(t, owner, member, id, workspaceRoleMember)
	s.joinWorkspaceForTest(t, owner, restore, id, workspaceRoleRestore)
	entries := "/api/v1/workspaces/" + id + "/audit"

	postEntry := func(user workspaceTestUser, kind string) *httptest.ResponseRecorder {
		t.Helper()
		return accountTestDo(t, s.mux, http.MethodPost, entries, map[string]any{
			"kind": kind, "ciphertext": []byte("sealed-" + kind),
		}, user.token)
	}
	written := []string{"restore", "delete", "member", "other", "restore"}
	for _, kind := range written {
		accountTestExpectStatus(t, postEntry(member, kind), http.StatusCreated)
	}
	accountTestExpectStatus(t, postEntry(outsider, "restore"), http.StatusNotFound)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, entries, map[string]any{"kind": "bogus", "ciphertext": []byte("x")}, member.token), http.StatusBadRequest)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, entries, map[string]any{"kind": "restore", "ciphertext": []byte{}}, member.token), http.StatusBadRequest)

	// Admins page through newest first, two at a time, with no repeats.
	var seen []auditEntryForTest
	before := ""
	for pages := 0; pages < 10; pages++ {
		query := "limit=2"
		if before != "" {
			query += "&before=" + before
		}
		page := accountTestMap(t, accountTestDo(t, s.mux, http.MethodGet, auditPathForTest(id, query), nil, owner.token))
		for _, raw := range page["entries"].([]any) {
			item := raw.(map[string]any)
			seen = append(seen, auditEntryForTest{ID: item["id"].(float64), Kind: item["kind"].(string), Writer: item["writerUserId"].(string)})
		}
		next, _ := page["nextBefore"].(float64)
		if next == 0 {
			break
		}
		before = strconv.FormatUint(uint64(next), 10)
	}
	if len(seen) != len(written) {
		t.Fatalf("paged %d entries, want %d", len(seen), len(written))
	}
	for i := 1; i < len(seen); i++ {
		if seen[i].ID >= seen[i-1].ID {
			t.Fatalf("entries not newest first: %v", seen)
		}
	}
	for i, kind := range []string{"restore", "other", "member", "delete", "restore"} {
		if seen[i].Kind != kind || seen[i].Writer != member.userID {
			t.Fatalf("entry %d = %v, want kind %s by the writer", i, seen[i], kind)
		}
	}

	restores := accountTestMap(t, accountTestDo(t, s.mux, http.MethodGet, auditPathForTest(id, "kind=restore"), nil, admin.token))["entries"].([]any)
	if len(restores) != 2 {
		t.Fatalf("restore chip shows %d entries, want 2", len(restores))
	}
	for _, raw := range restores {
		if raw.(map[string]any)["kind"] != "restore" {
			t.Fatalf("restore chip shows %v", raw)
		}
	}

	// Members and restore-only roles cannot read the log.
	denied := accountTestDo(t, s.mux, http.MethodGet, auditPathForTest(id, ""), nil, member.token)
	accountTestExpectStatus(t, denied, http.StatusForbidden)
	if accountTestMap(t, denied)["code"] != "permission_denied" {
		t.Fatalf("member read: %s", denied.Body.String())
	}
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodGet, auditPathForTest(id, ""), nil, restore.token), http.StatusForbidden)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodGet, auditPathForTest(id, "kind=bogus"), nil, admin.token), http.StatusBadRequest)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodGet, auditPathForTest(id, "limit=0"), nil, admin.token), http.StatusBadRequest)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodGet, auditPathForTest(id, "limit=201"), nil, admin.token), http.StatusBadRequest)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodGet, auditPathForTest(id, "before=x"), nil, admin.token), http.StatusBadRequest)
}

func TestAuditLogOffRefusesEntriesAndReads(t *testing.T) {
	s := newAccountTestServer(t)
	owner := s.workspaceTestUser(t, "audit-off-owner@example.com")
	member := s.workspaceTestUser(t, "audit-off-member@example.com")
	id := s.createWorkspaceForTest(t, owner, "Audit off")
	s.joinWorkspaceForTest(t, owner, member, id, workspaceRoleMember)
	s.setPolicyForTest(t, owner, id, func(policy map[string]any) { policy["auditLog"] = false })

	refused := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/workspaces/"+id+"/audit", map[string]any{
		"kind": "restore", "ciphertext": []byte("x"),
	}, member.token)
	accountTestExpectStatus(t, refused, http.StatusConflict)
	if accountTestMap(t, refused)["code"] != "audit_log_off" {
		t.Fatalf("append while off: %s", refused.Body.String())
	}
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodGet, auditPathForTest(id, ""), nil, owner.token), http.StatusConflict)
}

// One member must not be able to fill the server's disk with audit entries, nor stop
// the others from writing theirs.
func TestAuditEntriesAreLimitedPerMember(t *testing.T) {
	s := newAccountTestServer(t)
	owner := s.workspaceTestUser(t, "audit-limit-owner@example.com")
	member := s.workspaceTestUser(t, "audit-limit-member@example.com")
	id := s.createWorkspaceForTest(t, owner, "Audit limit")
	s.joinWorkspaceForTest(t, owner, member, id, workspaceRoleMember)
	post := func(user workspaceTestUser) int {
		return accountTestDo(t, s.mux, http.MethodPost, auditPathForTest(id, ""),
			map[string]any{"kind": "restore", "ciphertext": []byte("sealed")}, user.token).Code
	}
	last := 0
	for range auditAppendLimit + 1 {
		if last = post(member); last != http.StatusCreated {
			break
		}
	}
	if last != http.StatusTooManyRequests {
		t.Fatalf("last entry answers %d, want 429", last)
	}
	if got := post(owner); got != http.StatusCreated {
		t.Fatalf("another member's entry answers %d", got)
	}
	var stored int64
	if err := s.db.Model(&WorkspaceAuditEntry{}).Where("writer_id = ?", member.userID).Count(&stored).Error; err != nil || stored != auditAppendLimit {
		t.Fatalf("stored %d entries (%v), want %d", stored, err, auditAppendLimit)
	}
}
