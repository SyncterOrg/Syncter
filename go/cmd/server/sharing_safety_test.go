package main

import (
	"net/http"
	"strings"
	"testing"
)

func (s *accountTestServer) sentShareForTest(t *testing.T, from, to workspaceTestUser, name string) string {
	t.Helper()
	id := s.createShareForTest(t, from.token, map[string]any{
		"kind": "account", "file_path": name, "recipient_email": to.email, "wrapped_key": "sealed",
	})
	accountTestExpectStatus(t, s.uploadShareForTest(t, from.token, id, strings.NewReader("ciphertext")), http.StatusOK)
	return id
}

func TestAShareNeedsTheTermsOnce(t *testing.T) {
	s := newShareAPITestServer(t)
	owner := s.workspaceTestUser(t, "terms-owner@example.com")
	body := map[string]any{"kind": "public", "file_path": "a.pdf"}

	refused := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/shares", body, owner.token)
	accountTestExpectStatus(t, refused, http.StatusForbidden)
	if accountTestMap(t, refused)["code"] != "terms_required" {
		t.Fatalf("a share before the terms: %s", refused.Body.String())
	}
	s.agreeToShareTermsForTest(t, owner.token)
	for range 2 {
		accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/shares", body, owner.token), http.StatusCreated)
	}
}

func TestABlockHidesTheSharesOfOnePerson(t *testing.T) {
	s := newShareAPITestServer(t)
	sender := s.workspaceTestUser(t, "block-sender@example.com")
	friend := s.workspaceTestUser(t, "block-friend@example.com")
	me := s.workspaceTestUser(t, "block-me@example.com")
	unwanted := s.sentShareForTest(t, sender, me, "unwanted.zip")
	s.sentShareForTest(t, friend, me, "wanted.zip")

	names := func() string {
		var list []string
		for _, share := range s.sharesForTest(t, me.token) {
			list = append(list, share["file_path"].(string)+" from "+share["owner_email"].(string))
		}
		return strings.Join(list, ", ")
	}
	both := "wanted.zip from " + friend.email + ", unwanted.zip from " + sender.email
	if got := names(); got != both {
		t.Fatalf("before the block: %s", got)
	}

	// Only the person who got the share can block with it.
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/shares/"+unwanted+"/block", nil, friend.token), http.StatusNotFound)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/shares/"+unwanted+"/block", nil, sender.token), http.StatusNotFound)
	for range 2 {
		accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/shares/"+unwanted+"/block", nil, me.token), http.StatusOK)
	}
	// The sender is not told, and new shares stay out too.
	s.sentShareForTest(t, sender, me, "again.zip")
	if got := names(); got != "wanted.zip from "+friend.email {
		t.Fatalf("after the block: %s", got)
	}

	blocks := mapList(t, accountTestMap(t, accountTestDo(t, s.mux, http.MethodGet, "/api/v1/shares/blocks", nil, me.token)), "blocks")
	if len(blocks) != 1 || blocks[0]["email"] != sender.email {
		t.Fatalf("blocked people: %v", blocks)
	}
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodDelete, "/api/v1/shares/blocks/"+blocks[0]["id"].(string), nil, me.token), http.StatusOK)
	if got := names(); got != "again.zip from "+sender.email+", "+both {
		t.Fatalf("after the block ended: %s", got)
	}
}

// The list of blocked people names them, and a link does not say who made it.
func TestALinkDoesNotNameItsMaker(t *testing.T) {
	s := newShareAPITestServer(t)
	owner := s.workspaceTestUser(t, "link-owner@example.com")
	other := s.workspaceTestUser(t, "link-other@example.com")
	id := s.createShareForTest(t, owner.token, map[string]any{"kind": "public", "file_path": "a.pdf"})
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/shares/"+id+"/block", nil, other.token), http.StatusBadRequest)
}

func TestAReportGoesToTheOperatorOnce(t *testing.T) {
	t.Setenv("ABUSE_EMAIL", "abuse@example.com")
	s := newShareAPITestServer(t)
	sender := s.workspaceTestUser(t, "report-sender@example.com")
	me := s.workspaceTestUser(t, "report-me@example.com")
	id := s.sentShareForTest(t, sender, me, "prize\r\nBcc: x.zip")
	report := func(token, reason string) int {
		return accountTestDo(t, s.mux, http.MethodPost, "/api/v1/shares/"+id+"/report", map[string]any{"reason": reason}, token).Code
	}

	if got := report(me.token, "boring"); got != http.StatusBadRequest {
		t.Fatalf("an unknown reason: %d", got)
	}
	if got := report(sender.token, "spam"); got != http.StatusNotFound {
		t.Fatalf("a report by the sender: %d", got)
	}
	for range 2 {
		if got := report(me.token, "malware"); got != http.StatusOK {
			t.Fatalf("report: %d", got)
		}
	}
	mail := s.mailer.LastAlert("share_report")
	if mail == nil || mail.To != "abuse@example.com" {
		t.Fatalf("mail to the operator: %+v", mail)
	}
	for _, want := range []string{"A virus or a scam", sender.email, me.email, id, `"prize\r\nBcc: x.zip"`} {
		if !strings.Contains(mail.Body, want) {
			t.Errorf("the mail does not say %q: %s", want, mail.Body)
		}
	}
	// Nobody pastes an address that a stranger chose into a shell.
	if !strings.Contains(mail.Body, "stop-sharing "+sender.userID) {
		t.Errorf("the command does not use the account's ID: %s", mail.Body)
	}
	var count int64
	s.db.Model(&ShareReport{}).Count(&count)
	if count != 1 {
		t.Errorf("reports = %d, want 1", count)
	}
}

func TestStopSharingEndsTheSharesOfAnAccount(t *testing.T) {
	s := newShareAPITestServer(t)
	sender := s.workspaceTestUser(t, "stop-sender@example.com")
	me := s.workspaceTestUser(t, "stop-me@example.com")
	id := s.sentShareForTest(t, sender, me, "scam.zip")

	if code := runSharingCommand(s.db, []string{"stop-sharing", " STOP-sender@example.com"}); code != 0 {
		t.Fatalf("stop-sharing exit code = %d", code)
	}
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodGet, "/api/v1/shares/"+id+"/download", nil, me.token), http.StatusGone)
	body := map[string]any{"kind": "public", "file_path": "a.pdf"}
	refused := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/shares", body, sender.token)
	accountTestExpectStatus(t, refused, http.StatusForbidden)
	if accountTestMap(t, refused)["code"] != "sharing_stopped" {
		t.Fatalf("a share while sharing is off: %s", refused.Body.String())
	}

	// A share that was created in the same moment gets no content.
	late := Share{ID: "late", OwnerID: sender.userID, Kind: "public", FilePath: "late.zip", ObjectName: "late.bin"}
	if err := s.db.Create(&late).Error; err != nil {
		t.Fatal(err)
	}
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPut, "/api/v1/shares/late/content", map[string]any{"a": 1}, sender.token), http.StatusForbidden)

	if code := runSharingCommand(s.db, []string{"allow-sharing", sender.userID}); code != 0 {
		t.Fatalf("allow-sharing exit code = %d", code)
	}
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/shares", body, sender.token), http.StatusCreated)

	for _, args := range [][]string{{"serve"}, {"stop-sharing"}, {"stop-sharing", "nobody@example.com"}, {"stop-sharing", "nobody"}} {
		if runSharingCommand(s.db, args) == 0 {
			t.Errorf("%v did not fail", args)
		}
	}
}
