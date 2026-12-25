package account

import (
	"encoding/json"
	"errors"
	"net/http"
	"slices"
	"strings"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/keystore"
)

// The app and the daemon use one vault. One posts the audit queue while the other adds
// an entry: the new entry stays, and the posted one does not come back.
func TestTwoProcessesKeepOneAuditQueue(t *testing.T) {
	a, _ := inTeams(t, "queue@example.com", "team")
	other := NewService(a.vaultOrNil())
	entry := func(action string) queuedAudit {
		return queuedAudit{WorkspaceID: "team", Entry: auditEntry{Action: action}}
	}
	load := func(s *Service) *state {
		st, err := s.loadState()
		mustOK(t, err)
		return st
	}
	st := load(a)
	st.AuditQueue, st.AccessKeyCleanup = []queuedAudit{entry("e1")}, []string{"backup-1"}
	mustOK(t, a.saveState(st))

	daemon, app := load(a), load(other)
	app.AuditQueue = append(app.AuditQueue, entry("e2"))
	app.AccessKeyCleanup = append(app.AccessKeyCleanup, "backup-2")
	mustOK(t, other.saveState(app))
	daemon.AuditQueue, daemon.AccessKeyCleanup = nil, nil // posted and cleaned up
	mustOK(t, a.saveState(daemon))

	check := func(s *Service, want ...string) {
		t.Helper()
		var got []string
		for _, q := range load(s).AuditQueue {
			got = append(got, q.Entry.Action)
		}
		if !slices.Equal(got, want) {
			t.Fatalf("queue = %v, want %v", got, want)
		}
	}
	check(a, "e2")
	if got := load(a).AccessKeyCleanup; !slices.Equal(got, []string{"backup-2"}) {
		t.Fatalf("clean-ups = %v, want backup-2", got)
	}
	// The process that saved last goes on with what it has now.
	daemon.AuditQueue = append(daemon.AuditQueue, entry("e3"))
	mustOK(t, a.saveState(daemon))
	check(other, "e2", "e3")
	last := load(a)
	last.AuditQueue, last.AccessKeyCleanup = nil, nil
	mustOK(t, a.saveState(last))
	check(a)
}

// A document changed on this device wins over one that a device with a fast clock wrote.
func TestDocumentChangeWinsOverAFastClock(t *testing.T) {
	f := newFakeServer(t)
	a, _ := newTestDevice(t, f)
	signUpAndSetup(t, f, a, "fast-clock@example.com")
	const kind = "appearance_settings"
	now := time.Now()
	mustOK(t, a.DocumentSet(kind, json.RawMessage(`{"theme":"dark"}`), now.Add(time.Hour)))
	b, err := a.freshBundle()
	mustOK(t, err)
	old := Bundle{Documents: keystore.Entries{kind: b.Documents[kind]}}

	mustOK(t, a.DocumentSet(kind, json.RawMessage(`{"theme":"light"}`), now))
	b, err = a.freshBundle()
	mustOK(t, err)
	mustOK(t, mergeInto(old)(&b)) // the other device sends its copy
	if got := string(b.Documents[kind].Value); got != `{"theme":"light"}` {
		t.Fatalf("document = %s, want the later change", got)
	}
}

// loseReply lets the server do matching requests and drops their answers.
type loseReply struct{ match func(*http.Request) bool }

func (l loseReply) RoundTrip(req *http.Request) (*http.Response, error) {
	res, err := http.DefaultTransport.RoundTrip(req)
	if err == nil && l.match(req) {
		res.Body.Close()
		return nil, errors.New("connection reset")
	}
	return res, err
}

// A start over whose reply was lost has made a new recovery key that nobody saw. The
// notice about it must stay, also on a device that held an older key.
func TestStartOverWithALostReplyKeepsTheRecoveryNotice(t *testing.T) {
	f := newFakeServer(t)
	const email = "lost-start-over@example.com"
	a, v := newTestDevice(t, f)
	signUpAndSetup(t, f, a, email)
	device := a.mustStatusDevice(t)

	// Another device started over, so the key on this one opens nothing any more.
	f.deleteCopy(email, "password|")
	b, _ := newTestDevice(t, f)
	signInPassword(t, f, b, email)
	f.deleteCopy(email, "device|"+device)
	_, err := b.StartOverCode()
	mustOK(t, err)
	_, err = b.StartOver(StartOverInput{Code: fakeStartOverCode})
	mustOK(t, err)
	f.deleteCopy(email, "device|"+b.mustStatusDevice(t))

	a = NewService(v)
	a.retryFor = 50 * time.Millisecond
	a.http = &http.Client{Timeout: clientTimeout, Transport: loseReply{func(r *http.Request) bool {
		return strings.HasSuffix(r.URL.Path, "/keys/start-over")
	}}}
	_, err = a.StartOverCode()
	mustOK(t, err)
	if _, err = a.StartOver(StartOverInput{Code: fakeStartOverCode}); err == nil {
		t.Fatal("start over without a reply reported success")
	}
	a.http, a.lastFailedContact = &http.Client{Timeout: clientTimeout}, time.Time{}
	for range 2 {
		runPass(a)
		status, err := a.Status()
		mustOK(t, err)
		if !status.BundleOpen || !status.RecoveryKeyUnconfirmed {
			t.Fatalf("status after the pass = %+v, want open keys and the notice", status)
		}
	}
}

// The server's order to wipe arrives while two approved devices wait for their copies.
func TestWipeOrderWhileApprovedDevicesWait(t *testing.T) {
	f := newFakeServer(t)
	const email = "wipe-approved@example.com"
	a, _ := newTestDevice(t, f)
	signUpAndSetup(t, f, a, email)
	st, err := a.loadState()
	mustOK(t, err)
	st.ApprovedDevices = map[string]approvedDevice{}
	for _, id := range []string{"request-1", "request-2"} {
		b, _ := newTestDevice(t, f)
		signInPassword(t, f, b, email)
		bst, err := b.loadState()
		mustOK(t, err)
		st.ApprovedDevices[id] = approvedDevice{DeviceID: bst.DeviceID, WrappingPublicKey: b64(bst.WrappingPublicKey)}
	}
	mustOK(t, a.saveState(st))
	f.mu.Lock()
	f.devices[st.DeviceID].wipe = true
	f.mu.Unlock()
	a.mu.Lock()
	err = a.sendApprovedCopies(st)
	a.mu.Unlock()
	mustErr(t, err, "bundle_locked")
}
