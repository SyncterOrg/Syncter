package main

import (
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestWorkspaceBundleCompareAndSetAndRoles(t *testing.T) {
	s := newAccountTestServer(t)
	owner := s.workspaceTestUser(t, "bundle-owner@example.com")
	member := s.workspaceTestUser(t, "bundle-member@example.com")
	restore := s.workspaceTestUser(t, "bundle-restore@example.com")
	outsider := s.workspaceTestUser(t, "bundle-outsider@example.com")
	id := s.createWorkspaceForTest(t, owner, "Bundles")
	s.joinWorkspaceForTest(t, owner, member, id, workspaceRoleMember)
	s.joinWorkspaceForTest(t, owner, restore, id, workspaceRoleRestore)

	bundle := "/api/v1/workspaces/" + id + "/keys"
	first := accountTestDo(t, s.mux, http.MethodPut, bundle, map[string]any{"ciphertext": []byte("bundle-1"), "generation": 0}, owner.token)
	accountTestExpectStatus(t, first, http.StatusOK)
	if accountTestMap(t, first)["generation"] != float64(1) {
		t.Fatalf("first write: %s", first.Body.String())
	}

	stale := accountTestDo(t, s.mux, http.MethodPut, bundle, map[string]any{"ciphertext": []byte("bundle-x"), "generation": 0}, owner.token)
	accountTestExpectStatus(t, stale, http.StatusConflict)
	if accountTestMap(t, stale)["generation"] != float64(1) || accountTestMap(t, stale)["code"] != "generation_conflict" {
		t.Fatalf("conflict body: %s", stale.Body.String())
	}

	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPut, bundle, map[string]any{"ciphertext": []byte("bundle-2"), "generation": 1}, member.token), http.StatusOK)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPut, bundle, map[string]any{"ciphertext": []byte("bundle-3"), "generation": 1}, owner.token), http.StatusConflict)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPut, bundle, map[string]any{"ciphertext": []byte("bundle-r"), "generation": 2}, restore.token), http.StatusForbidden)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPut, bundle, map[string]any{"ciphertext": []byte("bundle-o"), "generation": 2}, outsider.token), http.StatusNotFound)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPut, bundle, map[string]any{"ciphertext": []byte{}, "generation": 2}, owner.token), http.StatusBadRequest)

	read := accountTestMap(t, accountTestDo(t, s.mux, http.MethodGet, bundle, nil, restore.token))
	if read["bundle"].(map[string]any)["generation"] != float64(2) || read["copy"] != nil {
		t.Fatalf("read bundle = %v", read)
	}
}

func TestTeamKeyCopyHandOutAndWaitingList(t *testing.T) {
	s := newAccountTestServer(t)
	owner := s.workspaceTestUser(t, "copy-owner@example.com")
	member := s.workspaceTestUser(t, "copy-member@example.com")
	noKey := s.workspaceTestUserWithoutBundle(t, "copy-nokey@example.com")
	outsider := s.workspaceTestUser(t, "copy-outsider@example.com")
	id := s.createWorkspaceForTest(t, owner, "Copies")
	keys := "/api/v1/workspaces/" + id + "/keys"
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPut, keys, map[string]any{"ciphertext": []byte("b"), "generation": 0}, owner.token), http.StatusOK)

	s.joinWorkspaceForTest(t, owner, member, id, workspaceRoleMember)
	s.inviteByEmailForTest(t, owner, id, noKey.email, workspaceRoleMember)
	accountTestExpectStatus(t, s.acceptEmailInviteForTest(t, noKey), http.StatusOK)

	ownerCopy := accountTestDo(t, s.mux, http.MethodPut, keys+"/copies", map[string]any{"userId": owner.userID, "wrappedKey": keysTestBytes(t, 48), "keyGeneration": 1}, owner.token)
	accountTestExpectStatus(t, ownerCopy, http.StatusOK)

	waiting := accountTestMap(t, accountTestDo(t, s.mux, http.MethodGet, keys+"/waiting", nil, owner.token))["members"].([]any)
	if len(waiting) != 2 {
		t.Fatalf("waiting = %d members, want 2 (member and no-key account): %v", len(waiting), waiting)
	}

	// Under company sign-in (the default) any member's device may hand out copies.
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPut, keys+"/copies", map[string]any{"userId": member.userID, "wrappedKey": keysTestBytes(t, 48), "keyGeneration": 1}, member.token), http.StatusOK)
	missingKey := accountTestDo(t, s.mux, http.MethodPut, keys+"/copies", map[string]any{"userId": noKey.userID, "wrappedKey": keysTestBytes(t, 48), "keyGeneration": 1}, owner.token)
	accountTestExpectStatus(t, missingKey, http.StatusConflict)
	if accountTestMap(t, missingKey)["code"] != "member_key_missing" {
		t.Fatalf("no-key member: %s", missingKey.Body.String())
	}
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPut, keys+"/copies", map[string]any{"userId": member.userID, "wrappedKey": "!!", "keyGeneration": 1}, owner.token), http.StatusBadRequest)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPut, keys+"/copies", map[string]any{"userId": outsider.userID, "wrappedKey": keysTestBytes(t, 48), "keyGeneration": 1}, owner.token), http.StatusNotFound)

	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPut, keys+"/copies", map[string]any{"userId": member.userID, "wrappedKey": keysTestBytes(t, 48), "keyGeneration": 1}, owner.token), http.StatusOK)
	read := accountTestMap(t, accountTestDo(t, s.mux, http.MethodGet, keys, nil, member.token))
	if read["copy"] == nil || read["copy"].(map[string]any)["keyGeneration"] != float64(1) {
		t.Fatalf("member has no copy after hand-out: %v", read)
	}
	waiting = accountTestMap(t, accountTestDo(t, s.mux, http.MethodGet, keys+"/waiting", nil, owner.token))["members"].([]any)
	if len(waiting) != 1 || waiting[0].(map[string]any)["userId"] != noKey.userID {
		t.Fatalf("waiting after hand-out = %v", waiting)
	}
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodGet, keys+"/waiting", nil, member.token), http.StatusOK)

	// Other team key modes give copies out only to members who manage members.
	s.setPolicyForTest(t, owner, id, func(policy map[string]any) { policy["teamKeyMode"] = "admin_signed_invites" })
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodGet, keys+"/waiting", nil, member.token), http.StatusForbidden)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPut, keys+"/copies", map[string]any{"userId": noKey.userID, "wrappedKey": keysTestBytes(t, 48), "keyGeneration": 1}, member.token), http.StatusForbidden)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodGet, keys+"/waiting", nil, owner.token), http.StatusOK)
}

func TestTeamKeyChangeReplacesEveryCopyAtomically(t *testing.T) {
	s := newAccountTestServer(t)
	owner := s.workspaceTestUser(t, "rotate-owner@example.com")
	member := s.workspaceTestUser(t, "rotate-member@example.com")
	pending := s.workspaceTestUser(t, "rotate-pending@example.com")
	id := s.createWorkspaceForTest(t, owner, "Rotate")
	keys := "/api/v1/workspaces/" + id + "/keys"
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPut, keys, map[string]any{"ciphertext": []byte("b1"), "generation": 0}, owner.token), http.StatusOK)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPut, keys+"/copies", map[string]any{"userId": owner.userID, "wrappedKey": keysTestBytes(t, 48), "keyGeneration": 1}, owner.token), http.StatusOK)
	s.joinWorkspaceForTest(t, owner, member, id, workspaceRoleMember)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPut, keys+"/copies", map[string]any{"userId": member.userID, "wrappedKey": keysTestBytes(t, 48), "keyGeneration": 1}, owner.token), http.StatusOK)

	s.setPolicyForTest(t, owner, id, func(policy map[string]any) { policy["teamKeyMode"] = "admin_approval" })
	s.inviteByEmailForTest(t, owner, id, pending.email, workspaceRoleMember)
	accountTestExpectStatus(t, s.acceptEmailInviteForTest(t, pending), http.StatusOK)

	rotate := keys + "/rotate"
	copies := func(users ...workspaceTestUser) []map[string]any {
		var out []map[string]any
		for _, user := range users {
			out = append(out, map[string]any{"userId": user.userID, "wrappedKey": keysTestBytes(t, 48)})
		}
		return out
	}

	missing := accountTestDo(t, s.mux, http.MethodPost, rotate, map[string]any{
		"bundle": map[string]any{"ciphertext": []byte("b2"), "generation": 1},
		"copies": copies(owner),
	}, owner.token)
	accountTestExpectStatus(t, missing, http.StatusBadRequest)
	if accountTestMap(t, missing)["code"] != "copies_mismatch" {
		t.Fatalf("missing copy: %s", missing.Body.String())
	}
	withPending := accountTestDo(t, s.mux, http.MethodPost, rotate, map[string]any{
		"bundle": map[string]any{"ciphertext": []byte("b2"), "generation": 1},
		"copies": copies(owner, member, pending),
	}, owner.token)
	accountTestExpectStatus(t, withPending, http.StatusBadRequest)

	stale := accountTestDo(t, s.mux, http.MethodPost, rotate, map[string]any{
		"bundle": map[string]any{"ciphertext": []byte("b2"), "generation": 0},
		"copies": copies(owner, member),
	}, owner.token)
	accountTestExpectStatus(t, stale, http.StatusConflict)
	if s.workspaceForTest(t, owner, id)["keyGeneration"] != float64(1) {
		t.Fatalf("conflicting rotation changed the team key generation")
	}
	var copyCount int64
	s.db.Model(&WorkspaceKeyCopy{}).Where("workspace_id = ? AND key_generation = ?", id, 1).Count(&copyCount)
	if copyCount != 2 {
		t.Fatalf("conflicting rotation changed copies: %d at generation 1, want 2", copyCount)
	}

	rotated := accountTestDo(t, s.mux, http.MethodPost, rotate, map[string]any{
		"bundle": map[string]any{"ciphertext": []byte("b2"), "generation": 1},
		"copies": copies(owner, member),
	}, owner.token)
	accountTestExpectStatus(t, rotated, http.StatusOK)
	if accountTestMap(t, rotated)["keyGeneration"] != float64(2) {
		t.Fatalf("rotation response: %s", rotated.Body.String())
	}
	var stored []WorkspaceKeyCopy
	s.db.Where("workspace_id = ?", id).Find(&stored)
	if len(stored) != 2 {
		t.Fatalf("copies after rotation = %d, want 2 (old copies removed)", len(stored))
	}
	for _, row := range stored {
		if row.KeyGeneration != 2 {
			t.Fatalf("copy kept generation %d after rotation", row.KeyGeneration)
		}
	}
	if s.workspaceForTest(t, member, id)["keyGeneration"] != float64(2) {
		t.Fatalf("workspace generation not 2 after rotation")
	}
	read := accountTestMap(t, accountTestDo(t, s.mux, http.MethodGet, keys, nil, member.token))
	if read["copy"].(map[string]any)["keyGeneration"] != float64(2) || read["bundle"].(map[string]any)["keyGeneration"] != float64(2) {
		t.Fatalf("member read after rotation = %v", read)
	}
}

// A member of the lowest role hands out copies, and can neither start a new team key
// nor touch a copy that somebody can already use.
func TestLowRoleCannotReplaceTheTeamKeys(t *testing.T) {
	s := newAccountTestServer(t)
	owner := s.workspaceTestUser(t, "low-owner@example.com")
	low := s.workspaceTestUser(t, "low-member@example.com")
	id := s.workspaceWithTeamKeyForTest(t, owner, "Acme")
	s.joinWorkspaceForTest(t, owner, low, id, workspaceRoleRestore)
	keys := "/api/v1/workspaces/" + id + "/keys"
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPut, keys+"/copies", map[string]any{"userId": low.userID, "wrappedKey": keysTestBytes(t, 48), "keyGeneration": 1}, owner.token), http.StatusOK)
	copyOf := func(user workspaceTestUser) any {
		return accountTestMap(t, accountTestDo(t, s.mux, http.MethodGet, keys, nil, user.token))["copy"].(map[string]any)["wrappedKey"]
	}
	rotation := func() map[string]any {
		return map[string]any{
			"bundle": map[string]any{"ciphertext": []byte("junk"), "generation": 1},
			"copies": []any{map[string]any{"userId": owner.userID, "wrappedKey": keysTestBytes(t, 48)}, map[string]any{"userId": low.userID, "wrappedKey": keysTestBytes(t, 48)}},
		}
	}

	refused := accountTestDo(t, s.mux, http.MethodPost, keys+"/rotate", rotation(), low.token)
	accountTestExpectStatus(t, refused, http.StatusForbidden)
	if accountTestMap(t, refused)["code"] != "permission_denied" {
		t.Fatalf("change of the team key: %s", refused.Body.String())
	}
	before := copyOf(owner)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPut, keys+"/copies", map[string]any{"userId": owner.userID, "wrappedKey": keysTestBytes(t, 48), "keyGeneration": 1}, low.token), http.StatusOK)
	if copyOf(owner) != before {
		t.Fatal("a restore-only member replaced the Owner's copy")
	}
	// Their own copy, and one somebody waits for, are theirs to write.
	mine := keysTestBytes(t, 48)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPut, keys+"/copies", map[string]any{"userId": low.userID, "wrappedKey": mine, "keyGeneration": 1}, low.token), http.StatusOK)
	if copyOf(low) != mine {
		t.Fatal("a member cannot renew their own copy")
	}

	// After somebody left, any member's device may change the key.
	gone := s.workspaceTestUser(t, "low-gone@example.com")
	s.joinWorkspaceForTest(t, owner, gone, id, workspaceRoleMember)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodDelete, "/api/v1/workspaces/"+id+"/members/"+gone.userID, nil, owner.token), http.StatusOK)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, keys+"/rotate", rotation(), low.token), http.StatusOK)
}

// Every replaced team bundle is kept, with the copies that open it.
func TestReplacedTeamBundlesAreKept(t *testing.T) {
	s := newAccountTestServer(t)
	owner := s.workspaceTestUser(t, "kept-owner@example.com")
	id := s.workspaceWithTeamKeyForTest(t, owner, "Acme")
	keys := "/api/v1/workspaces/" + id + "/keys"
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, keys+"/rotate", map[string]any{
		"bundle": map[string]any{"ciphertext": []byte("team-2"), "generation": 1},
		"copies": []any{map[string]any{"userId": owner.userID, "wrappedKey": keysTestBytes(t, 48)}},
	}, owner.token), http.StatusOK)

	var kept WorkspaceBundleArchive
	if err := s.db.First(&kept, "workspace_id = ? AND generation = 1", id).Error; err != nil {
		t.Fatalf("the replaced bundle is gone: %v", err)
	}
	if string(kept.Ciphertext) != "team-1" || kept.ReplacedBy != owner.userID || !strings.Contains(kept.Copies, owner.userID) {
		t.Fatalf("kept %q, replaced by %q, copies %q", kept.Ciphertext, kept.ReplacedBy, kept.Copies)
	}

	// A burst of writes does not push out the bundle from before it.
	s.keyWriteMax = 1000
	for generation := 2; generation < 40; generation++ {
		accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPut, keys, map[string]any{"ciphertext": []byte("junk"), "generation": generation}, owner.token), http.StatusOK)
	}
	var rows []WorkspaceBundleArchive
	if err := s.db.Order("generation").Find(&rows, "workspace_id = ?", id).Error; err != nil {
		t.Fatal(err)
	}
	if string(rows[0].Ciphertext) != "team-1" || len(rows) != workspaceArchiveNewest+1 {
		t.Fatalf("%d bundles kept, the oldest is %q", len(rows), rows[0].Ciphertext)
	}
}

func TestCopyOfAnOlderTeamKeyIsRefused(t *testing.T) {
	s := newAccountTestServer(t)
	owner := s.workspaceTestUser(t, "older-owner@example.com")
	joiner := s.workspaceTestUser(t, "older-joiner@example.com")
	id := s.workspaceWithTeamKeyForTest(t, owner, "Acme")
	keys := "/api/v1/workspaces/" + id + "/keys"
	old := s.workspaceKeyGenerationForTest(t, owner, id)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, keys+"/rotate", map[string]any{
		"bundle": map[string]any{"ciphertext": []byte("team-2"), "generation": 1},
		"copies": []any{map[string]any{"userId": owner.userID, "wrappedKey": keysTestBytes(t, 48)}},
	}, owner.token), http.StatusOK)
	s.joinWorkspaceForTest(t, owner, joiner, id, workspaceRoleMember)

	put := func(extra map[string]any) *httptest.ResponseRecorder {
		body := map[string]any{"userId": joiner.userID, "wrappedKey": keysTestBytes(t, 48)}
		for name, value := range extra {
			body[name] = value
		}
		return accountTestDo(t, s.mux, http.MethodPut, keys+"/copies", body, owner.token)
	}
	refused := put(map[string]any{"keyGeneration": old})
	accountTestExpectStatus(t, refused, http.StatusConflict)
	if accountTestMap(t, refused)["code"] != "key_generation_conflict" || s.teamCopyCountForTest(t, id, joiner.userID) != 0 {
		t.Fatalf("copy of the older key: %s", refused.Body.String())
	}
	accountTestExpectStatus(t, put(map[string]any{"keyGeneration": old + 1}), http.StatusOK)
	accountTestExpectStatus(t, put(nil), http.StatusConflict)
}

func (s *accountTestServer) workspaceKeyGenerationForTest(t *testing.T, user workspaceTestUser, workspaceID string) float64 {
	t.Helper()
	body := accountTestMap(t, accountTestDo(t, s.mux, http.MethodGet, "/api/v1/workspaces/"+workspaceID+"/keys", nil, user.token))
	return body["bundle"].(map[string]any)["keyGeneration"].(float64)
}

// Somebody without account keys, active or invited, does not hold up a key change.
func TestTeamKeyChangeDoesNotWaitForAPersonWithoutKeys(t *testing.T) {
	s := newAccountTestServer(t)
	owner := s.workspaceTestUser(t, "nokeys-owner@example.com")
	bare := s.workspaceTestUserWithoutBundle(t, "nokeys-member@example.com")
	id := s.workspaceWithTeamKeyForTest(t, owner, "Acme")
	s.joinWorkspaceForTest(t, owner, bare, id, workspaceRoleMember)
	keys := "/api/v1/workspaces/" + id + "/keys"
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, keys+"/rotate", map[string]any{
		"bundle": map[string]any{"ciphertext": []byte("team-2"), "generation": 1},
		"copies": []any{map[string]any{"userId": owner.userID, "wrappedKey": keysTestBytes(t, 48)}},
	}, owner.token), http.StatusOK)

	// They wait for a copy, and get one once they have keys.
	waiting := accountTestMap(t, accountTestDo(t, s.mux, http.MethodGet, keys+"/waiting", nil, owner.token))["members"].([]any)
	if len(waiting) != 1 || waiting[0].(map[string]any)["userId"] != bare.userID {
		t.Fatalf("waiting = %v", waiting)
	}
	accountTestExpectStatus(t, s.putBundleForTest(t, bare.token, 0), http.StatusOK)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPut, keys+"/copies", map[string]any{"userId": bare.userID, "wrappedKey": keysTestBytes(t, 48), "keyGeneration": 2}, owner.token), http.StatusOK)
}
