package main

import (
	"net/http"
	"strings"
	"testing"
)

func TestInviteEmailNamesTheInviterAndTheWorkspace(t *testing.T) {
	s := newAccountTestServer(t)
	owner := s.workspaceTestUser(t, "mail-owner@example.com")
	joiner := s.workspaceTestUser(t, "mail-joiner@example.com")
	id := s.createWorkspaceForTest(t, owner, "Studio")

	s.inviteByEmailForTest(t, owner, id, joiner.email, workspaceRoleMember)
	mail := s.mailer.LastInvite()
	if mail == nil {
		t.Fatalf("no invite mail sent")
	}
	if mail.To != joiner.email || mail.Inviter != owner.email || mail.Workspace != "Studio" || mail.Code == "" {
		t.Fatalf("invite mail = %+v", mail)
	}
	accountTestExpectStatus(t, s.acceptEmailInviteForTest(t, joiner), http.StatusOK)
}

func TestInviteEmailTextAndLink(t *testing.T) {
	subject := accountInviteSubject("Ana", "Studio")
	if subject != "Ana invited you to Studio on Syncter" {
		t.Fatalf("subject = %q", subject)
	}
	t.Setenv("SYNC_SERVER_PUBLIC_URL", "https://sync.test")
	link, err := accountInviteLink("TOKEN")
	if err != nil {
		t.Fatalf("invite link: %v", err)
	}
	body := accountInviteBody("Ana", "Studio", link)
	want := "Ana invited you to join the Studio workspace on Syncter. " +
		"Open the invite to accept: https://sync.test/invite/TOKEN. " +
		"The invite expires in 7 days. If you weren't expecting it, you can ignore this email."
	if body != want {
		t.Fatalf("body = %q", body)
	}
	message := string(accountBuildInviteEmail("from@example.com", "to@example.com", "Ana", "Studio", link))
	if !strings.Contains(message, "Subject: Ana invited you to Studio on Syncter\r\n") || !strings.Contains(message, want) {
		t.Fatalf("message = %q", message)
	}
}

// TestInviteLinkIsHTTPSOnThePublicAddress checks the link format, the required
// SYNC_SERVER_PUBLIC_URL, and the startup check of its value.
func TestInviteLinkIsHTTPSOnThePublicAddress(t *testing.T) {
	t.Setenv("SYNC_SERVER_PUBLIC_URL", "https://sync.test/")
	if link, err := accountInviteLink("TOKEN"); err != nil || link != "https://sync.test/invite/TOKEN" {
		t.Fatalf("link = %q, %v", link, err)
	}
	t.Setenv("SYNC_SERVER_PUBLIC_URL", "")
	if _, err := accountInviteLink("TOKEN"); err == nil {
		t.Fatalf("invite link built without a public address")
	}
	for raw, ok := range map[string]bool{
		"":                             true,
		"https://sync.example.com":     true,
		"http://localhost:8080":        true,
		"http://sync.example.com":      false,
		"sync.example.com":             false,
		"https://sync.example.com?x=1": false,
	} {
		if err := validateAccountPublicBaseURL(raw); (err == nil) != ok {
			t.Fatalf("validateAccountPublicBaseURL(%q) = %v, want ok=%v", raw, err, ok)
		}
	}
}
