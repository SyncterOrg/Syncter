package accounts

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"net/http/httputil"
	"net/url"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/account"
)

// auditGate forwards to the server and refuses audit posts while it is
// blocked, as a network outage would.
type auditGate struct {
	srv     *httptest.Server
	mu      sync.Mutex
	blocked bool
}

func newAuditGate(t *testing.T, target string) *auditGate {
	t.Helper()
	u, err := url.Parse(target)
	if err != nil {
		t.Fatalf("parse server address: %v", err)
	}
	rp := httputil.NewSingleHostReverseProxy(u)
	g := &auditGate{}
	g.srv = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		g.mu.Lock()
		down := g.blocked
		g.mu.Unlock()
		if down && r.Method == http.MethodPost && strings.HasSuffix(r.URL.Path, "/audit") {
			w.Header().Set("Content-Type", "application/json")
			w.WriteHeader(http.StatusServiceUnavailable)
			_, _ = w.Write([]byte(`{"error":"Try again later.","code":"unavailable"}`))
			return
		}
		rp.ServeHTTP(w, r)
	}))
	t.Cleanup(g.srv.Close)
	return g
}

func (g *auditGate) block(on bool) {
	g.mu.Lock()
	defer g.mu.Unlock()
	g.blocked = on
}

// noKeyText fails when the JSON of v carries a key, a wrapped copy or a sealed
// value. Outputs show codes and fields only.
func noKeyText(t *testing.T, v any) {
	t.Helper()
	raw, err := json.Marshal(v)
	must(t, err)
	for _, bad := range []string{"privateKey", "PrivateKey", "wrappedKey", "ciphertext", "passwordCopy", "accessToken"} {
		if strings.Contains(string(raw), bad) {
			t.Fatalf("output carries %q", bad)
		}
	}
}

// countAction counts the entries of a page with this action code.
func countAction(page account.AuditPage, action string) int {
	n := 0
	for _, e := range page.Entries {
		if e.Action == action {
			n++
		}
	}
	return n
}

// TestAuditLogAgainstRealServer runs the audit key life cycle on the real
// server: the first admin's device makes the key, a plain member cannot read,
// an admin added later reads the older entries after the hand-out, removing an
// admin makes a new key that the removed admin cannot read, and a later admin
// reads the whole history.
func TestAuditLogAgainstRealServer(t *testing.T) {
	root, logs := startServer(t, buildServer(t))
	owner := signedUp(t, root, logs, "audit-owner@example.test")
	member := signedUp(t, root, logs, "audit-member@example.test")
	admin := signedUp(t, root, logs, "audit-admin@example.test")
	later := signedUp(t, root, logs, "audit-later@example.test")

	ws, err := owner.svc.CreateWorkspace("Audit team")
	must(t, err)
	wsID := ws.ID

	// The creator reads its own entries from the start.
	first, err := owner.svc.ListAudit(wsID, account.AuditQuery{Limit: 50})
	must(t, err)
	if countAction(first, "workspace_created") != 1 {
		t.Fatalf("creator's log lacks the creation: %+v", first.Entries)
	}
	if first.Entries[0].AuditKeyGeneration != 1 {
		t.Fatalf("entry generation = %d, want 1", first.Entries[0].AuditKeyGeneration)
	}
	noKeyText(t, first)

	// A plain member cannot read the log.
	memberToken, err := owner.svc.InviteLink(wsID, "member")
	must(t, err)
	_, err = member.svc.AcceptInvite(memberToken)
	must(t, err)
	if _, err := member.svc.ListAudit(wsID, account.AuditQuery{Limit: 10}); codeOf(err) != "permission_denied" {
		t.Fatalf("plain member audit error = %v, want permission_denied", err)
	}

	// An admin joins after the entries exist. The owner's pass hands the audit
	// copy out, and the admin reads the older entries.
	adminToken, err := owner.svc.InviteLink(wsID, "admin")
	must(t, err)
	_, err = admin.svc.AcceptInvite(adminToken)
	must(t, err)
	_, err = owner.svc.RenameWorkspace(wsID, "Audit team, renamed")
	must(t, err)
	syncOnce(t, owner.svc)
	syncOnce(t, admin.svc)
	seen, err := admin.svc.ListAudit(wsID, account.AuditQuery{Limit: 50})
	must(t, err)
	if countAction(seen, "workspace_created") != 1 || countAction(seen, "workspace_renamed") != 1 {
		t.Fatalf("admin added later does not read the older entries: %+v", seen.Entries)
	}
	if seen.Entries[0].Actor.Email != "audit-owner@example.test" {
		t.Fatalf("actor = %+v, want the owner", seen.Entries[0].Actor)
	}

	// Removing the admin makes a new audit key. The removed admin cannot read
	// entries written after the change.
	adminID := userIDFor(t, owner.svc, wsID, "audit-admin@example.test")
	_, err = owner.svc.RemoveMember(wsID, adminID)
	must(t, err)
	if !workspaceFor(t, owner.svc, wsID).AuditKeyChangeNeeded {
		t.Fatal("removing an admin did not flag the audit key for a change")
	}
	syncOnce(t, owner.svc)
	if workspaceFor(t, owner.svc, wsID).AuditKeyChangeNeeded {
		t.Fatal("audit key change still flagged after the pass")
	}
	_, err = owner.svc.RenameWorkspace(wsID, "Audit team, after removal")
	must(t, err)
	after, err := owner.svc.ListAudit(wsID, account.AuditQuery{Limit: 50})
	must(t, err)
	if after.Entries[0].AuditKeyGeneration != 2 {
		t.Fatalf("entry after the change has generation %d, want 2", after.Entries[0].AuditKeyGeneration)
	}
	if page, err := admin.svc.ListAudit(wsID, account.AuditQuery{Limit: 50}); err == nil {
		for _, e := range page.Entries {
			if e.AuditKeyGeneration == 2 {
				t.Fatal("the removed admin reads an entry written after the change")
			}
		}
	}

	// A later admin gets the copy with every older key, so it reads both
	// generations.
	laterToken, err := owner.svc.InviteLink(wsID, "admin")
	must(t, err)
	_, err = later.svc.AcceptInvite(laterToken)
	must(t, err)
	syncOnce(t, owner.svc)
	syncOnce(t, later.svc)
	history, err := later.svc.ListAudit(wsID, account.AuditQuery{Limit: 50})
	must(t, err)
	gens := map[int64]bool{}
	for _, e := range history.Entries {
		gens[e.AuditKeyGeneration] = true
	}
	if !gens[1] || !gens[2] {
		t.Fatalf("later admin reads generations %v, want 1 and 2", gens)
	}
	noKeyText(t, history)
}

// TestRestoreApprovalWithStructuredDetailsAgainstRealServer runs a plain
// member's restore request: the member reads the approver list, seals the
// structured details for the approver, the approver reads them and approves,
// and the grant is used once. The audit entries name the codes and fields.
func TestRestoreApprovalWithStructuredDetailsAgainstRealServer(t *testing.T) {
	root, logs := startServer(t, buildServer(t))
	owner := signedUp(t, root, logs, "restore-owner@example.test")
	member := signedUp(t, root, logs, "restore-member@example.test")
	approver := signedUp(t, root, logs, "restore-approver@example.test")

	ws, err := owner.svc.CreateWorkspace("Restore team")
	must(t, err)
	wsID := ws.ID
	memberToken, err := owner.svc.InviteLink(wsID, "member")
	must(t, err)
	_, err = member.svc.AcceptInvite(memberToken)
	must(t, err)
	approverToken, err := owner.svc.InviteLink(wsID, "admin")
	must(t, err)
	_, err = approver.svc.AcceptInvite(approverToken)
	must(t, err)
	syncOnce(t, owner.svc)
	syncOnce(t, approver.svc)

	approverID := userIDFor(t, owner.svc, wsID, "restore-approver@example.test")
	setPolicy(t, owner.svc, wsID, func(p map[string]any) {
		p["restoreApproval"] = map[string]any{"required": true, "approverIds": []string{approverID}, "lifetime": "one_use"}
	})

	approvers, err := member.svc.RestoreApprovers(wsID)
	must(t, err)
	if len(approvers) != 1 || approvers[0].Email != "restore-approver@example.test" {
		t.Fatalf("approver list for the member = %+v", approvers)
	}

	versionAt := time.Date(2026, 12, 1, 9, 0, 0, 0, time.UTC)
	req, err := member.svc.RequestRestore(wsID, account.RestoreDetails{
		BackupID: "backup-photos", BackupName: "Photos", VersionAt: versionAt,
		Scope: account.ScopeBulkDownload, Paths: []string{"a.jpg", "b.jpg", "c.jpg"}, TotalSize: 4096,
	})
	must(t, err)

	pending, err := approver.svc.RestoreRequests(wsID)
	must(t, err)
	if len(pending) != 1 || pending[0].Details == nil {
		t.Fatalf("approver sees %+v, want one request with details", pending)
	}
	d := pending[0].Details
	if d.BackupName != "Photos" || d.Scope != account.ScopeBulkDownload || d.ItemCount != 3 || d.TotalSize != 4096 ||
		len(d.Paths) != 3 || !d.VersionAt.Equal(versionAt) {
		t.Fatalf("structured details = %+v", d)
	}
	noKeyText(t, pending)

	answered, err := approver.svc.AnswerRestoreRequest(wsID, req.ID, true)
	must(t, err)
	if answered.Status != "approved" {
		t.Fatalf("status = %q, want approved", answered.Status)
	}
	_, err = member.svc.UseRestoreGrant(wsID, req.ID)
	must(t, err)
	_, err = member.svc.UseRestoreGrant(wsID, req.ID)
	wantCode(t, err, "grant_used")

	page, err := approver.svc.ListAudit(wsID, account.AuditQuery{Limit: 50, Kind: "restore"})
	must(t, err)
	if countAction(page, "restore_requested") != 1 || countAction(page, "restore_approved") != 1 {
		t.Fatalf("restore entries = %+v", page.Entries)
	}
	for _, e := range page.Entries {
		if e.Action == "restore_used" {
			continue // the requester knows only the backup id
		}
		if e.Target == nil || e.Target.BackupName != "Photos" || e.FileCount != 3 {
			t.Fatalf("restore entry lacks its fields: %+v", e)
		}
	}
}

// TestAuditWriteRetriedOnNextPassAgainstRealServer refuses the audit post while
// the network is down. The entry waits on the device and is posted on the next
// team pass, once, and never twice.
func TestAuditWriteRetriedOnNextPassAgainstRealServer(t *testing.T) {
	root, logs := startServer(t, buildServer(t))
	gate := newAuditGate(t, root)
	owner := signedUp(t, gate.srv.URL, logs, "retry-owner@example.test")

	gate.block(true)
	ws, err := owner.svc.CreateWorkspace("Retry team")
	must(t, err)
	before, err := owner.svc.ListAudit(ws.ID, account.AuditQuery{Limit: 50})
	must(t, err)
	if countAction(before, "workspace_created") != 0 {
		t.Fatal("the entry posted while the network was down")
	}

	gate.block(false)
	syncOnce(t, owner.svc)
	syncOnce(t, owner.svc)
	after, err := owner.svc.ListAudit(ws.ID, account.AuditQuery{Limit: 50})
	must(t, err)
	if n := countAction(after, "workspace_created"); n != 1 {
		t.Fatalf("creation entry count = %d after the retry, want 1", n)
	}
}

// TestNotMeGrantSetsNewPasswordAgainstRealServer runs a reset, the handover to
// a new device, "This wasn't me" on another device, a new password set with
// the one-time grant and no current password, and a sign-in with it on a third
// device. A second use of the grant is refused.
func TestNotMeGrantSetsNewPasswordAgainstRealServer(t *testing.T) {
	root, logs := startServer(t, buildServer(t))
	const email = "grant-owner@example.com"
	const grantPassword = "grant password 2027"

	owner := signedUp(t, root, logs, email)
	keeper := newDevice(t)
	if !opened(signInOn(t, keeper, root, email, accountPassword)) {
		t.Fatal("second device did not open the keys with the password")
	}
	_, err := owner.svc.RequestPasswordReset(email, root)
	must(t, err)
	must(t, owner.svc.ResetPassword(account.ResetPasswordInput{
		Email: email, Code: waitCode(t, logs, email, "password_reset"), Password: resetAccountPassword, ServerURL: root,
	}))
	newcomer := newDevice(t)
	if opened(signInOn(t, newcomer, root, email, resetAccountPassword)) {
		t.Fatal("new device opened the keys before any handover")
	}
	pass, err := owner.svc.Pass()
	must(t, err)
	if pass.HandedOver != 1 {
		t.Fatalf("handed over = %d, want 1", pass.HandedOver)
	}
	_, err = newcomer.svc.Pass()
	must(t, err)

	list, err := keeper.svc.Alerts()
	must(t, err)
	var handoverID string
	for _, a := range list.Alerts {
		if a.Kind == "keys_handed_over" {
			handoverID = a.RefID
		}
	}
	if handoverID == "" {
		t.Fatal("keeper lists no keys_handed_over alert")
	}
	_, err = keeper.svc.HandoverNotMe(handoverID)
	must(t, err)
	if _, err := newcomer.svc.Pass(); err == nil {
		t.Fatal("the device that received the keys was not signed out")
	}

	// The keeper sets a password with the grant and no current password.
	must(t, keeper.svc.SetPasswordAfterNotMe(grantPassword))
	fresh := newDevice(t)
	if !opened(signInOn(t, fresh, root, email, grantPassword)) {
		t.Fatal("sign-in with the grant password did not open the keys on another device")
	}
	wantCode(t, keeper.svc.SetPasswordAfterNotMe("another password 2027"), "grant_used")
}
