package account

import (
	"bytes"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"slices"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/keystore"
)

// fakeTeams answers the workspace calls of one member's device. Every other request
// goes on to the fake server.
type fakeTeams struct {
	mu    sync.Mutex
	me    string
	teams []*fakeTeam
	// lose makes the change of a matching request and drops the reply. cut drops the
	// request itself.
	lose, cut func(method, rest string) bool
	// loseThenDown cuts the connection after the first lost reply.
	loseThenDown, down bool
}

// fakeTeam is one workspace on the server.
type fakeTeam struct {
	ws               Workspace
	bundle           *workspaceBundle
	copy             *workspaceCopy
	members, waiting []Member
	// closed is the code that every call inside the workspace answers.
	closed string
	// strict refuses a key change while an active member has no account key.
	strict bool
	// sentCopies are the bodies of the team key copies handed out.
	sentCopies []map[string]any
	copyCode   string
	auditPub   string
	auditGen   int64             // 0 counts as 1 when auditPub is set
	audit      map[string]string // audit key copies of the current generation, by user
	posted     int
}

// readers are the members who may read the audit log.
func (t *fakeTeam) readers() []Member {
	var out []Member
	for _, m := range t.members {
		if m.Role == "admin" && m.Status == workspaceActive {
			out = append(out, m)
		}
	}
	return out
}

func (f *fakeTeams) team(id string) *fakeTeam {
	i := slices.IndexFunc(f.teams, func(t *fakeTeam) bool { return t.ws.ID == id })
	if i < 0 {
		return nil
	}
	return f.teams[i]
}

func (f *fakeTeams) RoundTrip(req *http.Request) (*http.Response, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if f.down {
		return nil, errors.New("network is down")
	}
	_, path, ok := strings.Cut(req.URL.Path, "/workspaces")
	if !ok {
		return http.DefaultTransport.RoundTrip(req)
	}
	id, rest, _ := strings.Cut(strings.TrimPrefix(path, "/"), "/")
	if f.cut != nil && f.cut(req.Method, rest) {
		return nil, errors.New("connection reset")
	}
	status, v := f.answer(req, id, rest)
	if f.lose != nil && f.lose(req.Method, rest) {
		f.down = f.loseThenDown
		return nil, errors.New("connection reset")
	}
	raw, _ := json.Marshal(v)
	return &http.Response{StatusCode: status, Header: http.Header{"Content-Type": {"application/json"}},
		Body: io.NopCloser(bytes.NewReader(raw)), Request: req}, nil
}

func (f *fakeTeams) answer(req *http.Request, id, rest string) (int, any) {
	refuse := func(status int, code string) (int, any) {
		return status, map[string]any{"code": code, "error": "refused"}
	}
	if id == "" {
		if req.Method == http.MethodPost {
			t := &fakeTeam{ws: Workspace{ID: "made", Role: "owner", Status: workspaceActive, KeyGeneration: 1}}
			f.teams = append(f.teams, t)
			return 201, map[string]any{"workspace": t.ws}
		}
		list := []Workspace{}
		for _, t := range f.teams {
			list = append(list, t.ws)
		}
		return 200, map[string]any{"workspaces": list}
	}
	t := f.team(id)
	if t == nil {
		return refuse(404, "workspace_not_found")
	}
	if t.closed != "" {
		return refuse(403, t.closed)
	}
	var in struct {
		Ciphertext string          `json:"ciphertext"`
		Generation int64           `json:"generation"`
		PublicKey  string          `json:"publicKey"`
		Bundle     workspaceBundle `json:"bundle"`
		Copies     []struct {
			UserID     string `json:"userId"`
			WrappedKey string `json:"wrappedKey"`
		} `json:"copies"`
	}
	var body []byte
	if req.Body != nil {
		body, _ = io.ReadAll(req.Body)
	}
	_ = json.Unmarshal(body, &in)
	switch req.Method + " " + rest {
	case "GET keys":
		return 200, workspaceKeys{Bundle: t.bundle, Copy: t.copy}
	case "PUT keys":
		var gen int64
		if t.bundle != nil {
			gen = t.bundle.Generation
		}
		if in.Generation != gen {
			return refuse(409, "generation_conflict")
		}
		t.bundle = &workspaceBundle{Generation: gen + 1, KeyGeneration: t.ws.KeyGeneration, Ciphertext: in.Ciphertext}
		return 200, workspaceBundle{Generation: gen + 1, KeyGeneration: t.ws.KeyGeneration}
	case "GET members":
		return 200, map[string]any{"members": t.members}
	case "GET keys/waiting":
		return 200, map[string]any{"members": t.waiting}
	case "PUT keys/copies":
		if t.copyCode != "" {
			return refuse(409, t.copyCode)
		}
		sent := map[string]any{}
		_ = json.Unmarshal(body, &sent)
		t.sentCopies = append(t.sentCopies, sent)
		if sent["userId"] == f.me {
			t.copy = &workspaceCopy{KeyGeneration: t.ws.KeyGeneration, WrappedKey: sent["wrappedKey"].(string)}
		}
		return 200, map[string]any{"success": true}
	case "POST keys/rotate":
		if t.strict && slices.ContainsFunc(t.members, func(m Member) bool { return m.Status == workspaceActive && m.AccountPublicKey == "" }) {
			return refuse(409, "member_key_missing")
		}
		t.ws.KeyGeneration++
		t.ws.KeyChangeNeeded = false
		t.bundle = &workspaceBundle{Generation: t.bundle.Generation + 1, KeyGeneration: t.ws.KeyGeneration, Ciphertext: in.Bundle.Ciphertext}
		for _, c := range in.Copies {
			if c.UserID == f.me {
				t.copy = &workspaceCopy{KeyGeneration: t.ws.KeyGeneration, WrappedKey: c.WrappedKey}
			}
		}
		return 200, map[string]any{"success": true, "generation": t.bundle.Generation, "keyGeneration": t.bundle.KeyGeneration}
	case "GET audit-key":
		if t.auditPub == "" {
			return 200, map[string]any{}
		}
		return 200, map[string]any{"auditKey": map[string]any{"generation": max(t.auditGen, 1), "publicKey": t.auditPub}}
	case "GET audit-key/copy":
		if t.audit[f.me] == "" {
			return 200, map[string]any{"copy": nil}
		}
		return 200, map[string]any{"copy": map[string]any{"generation": max(t.auditGen, 1), "wrappedKey": t.audit[f.me]}}
	case "GET roles":
		return 200, RoleList{Presets: []Role{{ID: "admin", Permissions: []string{permViewAuditLog}}, {ID: "member"}}}
	case "GET audit-key/waiting":
		waiting := []Member{}
		for _, m := range t.readers() {
			if t.audit[m.UserID] == "" {
				waiting = append(waiting, m)
			}
		}
		return 200, map[string]any{"readers": waiting}
	case "PUT audit-key/copies":
		var c struct {
			UserID        string `json:"userId"`
			WrappedKey    string `json:"wrappedKey"`
			KeyGeneration int64  `json:"keyGeneration"`
		}
		_ = json.Unmarshal(body, &c)
		if c.KeyGeneration != max(t.auditGen, 1) {
			return refuse(409, "generation_conflict")
		}
		t.audit[c.UserID] = c.WrappedKey
		return 200, map[string]any{"success": true}
	case "PUT audit-key":
		copies := map[string]string{}
		for _, c := range in.Copies {
			copies[c.UserID] = c.WrappedKey
		}
		expected := 0
		for _, m := range t.readers() {
			if m.AccountPublicKey != "" {
				expected++
				if copies[m.UserID] == "" {
					return refuse(400, "copies_mismatch")
				}
			}
		}
		if len(copies) != expected {
			return refuse(400, "copies_mismatch")
		}
		if in.Generation != max(t.auditGen, 1) {
			return refuse(409, "generation_conflict")
		}
		t.auditGen, t.auditPub, t.audit = in.Generation+1, in.PublicKey, copies
		t.ws.AuditKeyChangeNeeded = false
		return 200, map[string]any{"success": true}
	case "POST audit":
		t.posted++
		return 200, map[string]any{"success": true}
	}
	return refuse(403, "permission_denied")
}

// inTeams signs up a device whose account is a member of the named workspaces. Each
// workspace has one backup, "<name>-backup", with the access key "k1".
func inTeams(t *testing.T, email string, names ...string) (*Service, *fakeTeams) {
	t.Helper()
	f := newFakeServer(t)
	a, _ := newTestDevice(t, f)
	a.retryFor = 50 * time.Millisecond
	signUpAndSetup(t, f, a, email)
	st, err := a.loadState()
	mustOK(t, err)
	pub := a.bundle.bundle.Account.PublicKey
	teams := &fakeTeams{me: st.UserID}
	for _, name := range names {
		key, err := randomBytes(teamKeyBytes)
		mustOK(t, err)
		b := emptyTeamBundle()
		putBackupKeyAt(&b, name+"-backup", "k1", 1000)
		raw, err := json.Marshal(keystore.BackupSettings{Name: name, Path: "/x", StorageType: "sftp", Connection: "c", SourceFolders: []string{}})
		mustOK(t, err)
		b.BackupSettings.Put(name+"-backup", raw, 1000)
		sealed, err := encodeBundle(key, b)
		mustOK(t, err)
		wrapped, err := sealForDevice(unb64(pub), key)
		mustOK(t, err)
		teams.teams = append(teams.teams, &fakeTeam{
			ws:      Workspace{ID: name, Role: "admin", Status: workspaceActive, KeyGeneration: 1},
			bundle:  &workspaceBundle{Generation: 1, KeyGeneration: 1, Ciphertext: sealed},
			copy:    &workspaceCopy{KeyGeneration: 1, WrappedKey: wrapped},
			members: []Member{{UserID: st.UserID, Email: email, Role: "admin", Status: workspaceActive, AccountPublicKey: pub}},
		})
	}
	a.http = &http.Client{Transport: teams, Timeout: clientTimeout}
	return a, teams
}

// otherMember is a member with account keys.
func otherMember(t *testing.T, id, status string) Member {
	t.Helper()
	pub, _, err := newX25519()
	mustOK(t, err)
	return Member{UserID: id, Email: id + "@example.com", Status: status, AccountPublicKey: b64(pub)}
}

func teamKeyIDs(t *testing.T, s *Service, id string) []string {
	t.Helper()
	k, err := KeySource(s).Read(id, false)
	mustOK(t, err)
	return liveIDs(k)
}

// A removed member must lose the team key, also while somebody who was invited has not
// signed up yet.
func TestInvitedPersonWithoutKeysDoesNotHoldTheKeyChange(t *testing.T) {
	a, teams := inTeams(t, "invited-no-key@example.com", "team")
	tm := teams.teams[0]
	tm.ws.KeyChangeNeeded = true
	tm.members = append(tm.members, Member{UserID: "invited", Status: workspaceInvited}, otherMember(t, "other", workspaceActive))
	res, err := a.SyncWorkspaces()
	mustOK(t, err)
	if tm.ws.KeyGeneration != 2 || !slices.Equal(res.Rotated, []string{"team"}) || len(res.Blocked) != 0 {
		t.Fatalf("key generation %d, result %+v; want a new team key", tm.ws.KeyGeneration, res)
	}
	// The workspace's backups stay readable when the connection drops right after.
	teams.down = true
	if ids := teamKeyIDs(t, a, "team"); !slices.Equal(ids, []string{"team-backup"}) {
		t.Fatalf("offline after the key change: %v", ids)
	}
}

// When the server cannot change the key yet, the result names who it waits for, and
// new members still get the key there is.
func TestBlockedKeyChangeNamesTheMembersAndHandsOutCopies(t *testing.T) {
	a, teams := inTeams(t, "blocked@example.com", "team")
	tm := teams.teams[0]
	tm.strict, tm.ws.KeyChangeNeeded = true, true
	tm.members = append(tm.members, Member{UserID: "late", Email: "late@example.com", Status: workspaceActive})
	tm.waiting = []Member{otherMember(t, "new", workspaceActive)}
	res, err := a.SyncWorkspaces()
	mustOK(t, err)
	if len(res.Blocked) != 1 || res.Blocked[0].WorkspaceID != "team" || !slices.Equal(res.Blocked[0].Members, []string{"late@example.com"}) {
		t.Fatalf("blocked = %+v", res.Blocked)
	}
	if res.HandedOut != 1 || len(tm.sentCopies) != 1 {
		t.Fatalf("handed out %d copies, server got %d; want 1", res.HandedOut, len(tm.sentCopies))
	}
	if gen := tm.sentCopies[0]["keyGeneration"]; gen != float64(1) {
		t.Fatalf("the copy names key generation %v, want 1", gen)
	}
}

// Another device changed the team key while this one handed out copies.
func TestHandOutStopsWhenTheTeamKeyChanged(t *testing.T) {
	a, teams := inTeams(t, "hand-out-race@example.com", "team")
	tm := teams.teams[0]
	tm.waiting = []Member{otherMember(t, "new", workspaceActive)}
	tm.copyCode = "key_generation_conflict"
	res, err := a.SyncWorkspaces()
	mustOK(t, err)
	if res.HandedOut != 0 {
		t.Fatalf("handed out %d copies of the old key", res.HandedOut)
	}
}

// The server changed the team key but its reply got lost. The access keys that the
// removed member knew must still be replaced.
func TestLostKeyChangeReplyStillReplacesAccessKeys(t *testing.T) {
	a, teams := inTeams(t, "lost-change@example.com", "team")
	tm := teams.teams[0]
	tm.ws.KeyChangeNeeded = true
	teams.lose = func(_, rest string) bool { return rest == "keys/rotate" }
	if _, err := a.SyncWorkspaces(); err == nil {
		t.Fatal("setup: the lost reply gave no error")
	}
	if tm.ws.KeyGeneration != 2 {
		t.Fatalf("setup: key generation %d", tm.ws.KeyGeneration)
	}
	teams.lose, a.lastFailedContact = nil, time.Time{}
	_, err := a.SyncWorkspaces()
	mustOK(t, err)
	b, err := a.freshScope("team")
	mustOK(t, err)
	if n := pendingAccessKeyCount(b); n != 1 {
		t.Fatalf("%d access keys wait for a replacement, want 1", n)
	}
}

// The workspace got a backup's new access key, the reply was lost and the network went
// away. The backup must open with the key the workspace holds.
func TestLostReplyNeverRemovesTheAccessKeyTheTeamHolds(t *testing.T) {
	a, teams := inTeams(t, "lost-key-reply@example.com", "team")
	a.SetBackupStorage(ownDiskStorage)
	tm := teams.teams[0]
	dir := makeRepo(t, "k1")
	_, err := a.SyncWorkspaces()
	mustOK(t, err)
	st, err := a.loadState()
	mustOK(t, err)
	device := a.keyDeviceID()
	mustOK(t, a.changeWorkspaceForTest(st, "team", func(b *Bundle) error {
		raw, err := json.Marshal(keystore.BackupSettings{Name: "team", OwnerDeviceID: device, Path: dir, StorageType: "local", SourceFolders: []string{}})
		b.BackupSettings.Put("team-backup", raw, 2000)
		b.SignedOutAt = time.Now().UnixMilli()
		return err
	}))
	b, err := a.freshScope("team")
	mustOK(t, err)
	jobs := dueScopedAccessKeys(b, device, "team")
	if len(jobs) != 1 {
		t.Fatalf("setup: %d jobs", len(jobs))
	}
	teams.lose = func(method, rest string) bool { return method == "PUT" && rest == "keys" }
	teams.loseThenDown = true
	if err := a.replaceAccessKey(jobs[0]); err == nil {
		t.Fatal("the unknown outcome gave no error")
	}
	teamKey, err := a.teamKey("team")
	mustOK(t, err)
	stored, err := decodeBundle(teamKey, tm.bundle.Ciphertext)
	mustOK(t, err)
	cur := accessKeyOf(stored, "team-backup")
	if cur == "k1" {
		t.Fatal("setup: the new key did not reach the server")
	}
	if !canOpen(t, dir, cur) {
		t.Fatal("the workspace holds a key that does not open the backup")
	}
}

// changeWorkspaceForTest is changeWorkspaceLocked for a test that does not hold the lock.
func (s *Service) changeWorkspaceForTest(st *state, id string, mutate func(*Bundle) error) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.changeWorkspaceLocked(st, id, mutate)
}

// One workspace asks for two-step sign-in and this account has none. The other
// workspaces and this device's own backups work as usual.
func TestTwoStepWorkspaceLeavesTheOthersAlone(t *testing.T) {
	a, teams := inTeams(t, "one-strict@example.com", "plain", "strict")
	_, err := a.SyncWorkspaces()
	mustOK(t, err)
	teams.team("strict").closed = "two_factor_required"
	other := otherMember(t, "new", workspaceActive)
	teams.team("plain").waiting = []Member{other}

	list, err := a.ListWorkspaces()
	mustOK(t, err)
	if len(list) != 2 || list[0].TwoFactorRequired || !list[1].TwoFactorRequired {
		t.Fatalf("list = %+v", list)
	}
	res, err := a.SyncWorkspaces()
	mustOK(t, err)
	if res.HandedOut != 1 || len(res.Removed) != 0 {
		t.Fatalf("result = %+v, want the pass to go on and to remove nothing", res)
	}
	if _, err := a.teamKey("strict"); err != nil {
		t.Fatalf("the closed workspace's key is gone: %v", err)
	}
	ks := keystore.NewWithSource(a.vaultOrNil, KeySource(a))
	if err := ks.CreatePassword("my-backup"); err != nil {
		t.Fatalf("a new personal backup is refused: %v", err)
	}
	if err := ks.CreatePasswordIn("strict-new", "strict"); err == nil {
		t.Fatal("a backup was made in the closed workspace")
	}
}

// The pass names the backups that leave this device with their workspace.
func TestPassNamesTheBackupsOfARemovedWorkspace(t *testing.T) {
	a, teams := inTeams(t, "left-team@example.com", "stays", "goes")
	_, err := a.SyncWorkspaces()
	mustOK(t, err)
	teams.teams = teams.teams[:1]
	res, _ := a.Pass()
	if !slices.Equal(res.RemovedWorkspaceIDs, []string{"goes"}) || !slices.Equal(res.RemovedBackupIDs, []string{"goes-backup"}) {
		t.Fatalf("removed workspaces %v, backups %v", res.RemovedWorkspaceIDs, res.RemovedBackupIDs)
	}
	if got := teamKeyIDs(t, a, "stays"); !slices.Equal(got, []string{"stays-backup"}) {
		t.Fatalf("the other workspace has %v", got)
	}
}

// The connection drops while a workspace is made. It exists, and the next pass
// finishes its keys.
func TestInterruptedWorkspaceCreationFinishesLater(t *testing.T) {
	put := func(want string) func(string, string) bool {
		return func(method, rest string) bool { return method == "PUT" && rest == want }
	}
	for name, breakLine := range map[string]func(*fakeTeams){
		"bundle not sent":   func(f *fakeTeams) { f.cut = put("keys") },
		"bundle reply lost": func(f *fakeTeams) { f.lose = put("keys") },
		"copy not sent":     func(f *fakeTeams) { f.cut = put("keys/copies") },
	} {
		t.Run(name, func(t *testing.T) {
			a, teams := inTeams(t, "half-made@example.com")
			breakLine(teams)
			ws, err := a.CreateWorkspace("Family")
			mustOK(t, err)
			if ws.ID != "made" || !ws.WaitingForTeam {
				t.Fatalf("workspace = %+v, want it to wait for its keys", ws)
			}
			teams.cut, teams.lose, a.lastFailedContact = nil, nil, time.Time{}
			_, err = a.SyncWorkspaces()
			mustOK(t, err)
			list, err := a.ListWorkspaces()
			mustOK(t, err)
			if len(list) != 1 || list[0].WaitingForTeam {
				t.Fatalf("list = %+v, want one ready workspace", list)
			}
			mustOK(t, KeySource(a).Change("made", func(k *keystore.Keys) error {
				setKey(k.BackupKeys, "first", "k")
				return nil
			}))
			if got := teamKeyIDs(t, a, "made"); !slices.Equal(got, []string{"first"}) {
				t.Fatalf("the workspace has %v", got)
			}
		})
	}
}

// A bundle that does not open replaces neither the team key nor the last good copy.
func TestTeamBundleThatDoesNotOpenKeepsTheLastGoodOne(t *testing.T) {
	a, teams := inTeams(t, "bad-bundle@example.com", "team")
	_, err := a.SyncWorkspaces()
	mustOK(t, err)
	before, err := a.teamKey("team")
	mustOK(t, err)
	other, err := randomBytes(teamKeyBytes)
	mustOK(t, err)
	tm := teams.teams[0]
	tm.ws.KeyGeneration, tm.copy.KeyGeneration = 2, 2
	tm.copy.WrappedKey, err = sealForDevice(unb64(a.bundle.bundle.Account.PublicKey), other)
	mustOK(t, err)
	tm.bundle.Generation, tm.bundle.KeyGeneration = 2, 2
	if _, err := a.SyncWorkspaces(); err == nil {
		t.Fatal("a bundle that does not open gave no error")
	}
	after, err := a.teamKey("team")
	mustOK(t, err)
	if !bytes.Equal(before, after) {
		t.Fatal("the team key was replaced by one that opens nothing")
	}
	teams.down = true
	if got := teamKeyIDs(t, a, "team"); !slices.Equal(got, []string{"team-backup"}) {
		t.Fatalf("offline the workspace has %v", got)
	}
}

// The server went back to an older backup, and the team key changed since. Entries
// that only this device has are written back under the new key.
func TestNewTeamKeyKeepsEntriesTheServerLost(t *testing.T) {
	a, teams := inTeams(t, "restored-new-key@example.com", "team")
	_, err := a.SyncWorkspaces()
	mustOK(t, err)
	tm := teams.teams[0]
	old := *tm.bundle
	mustOK(t, KeySource(a).Change("team", func(k *keystore.Keys) error {
		setKey(k.BackupKeys, "newer", "k2")
		return nil
	}))
	mustOK(t, KeySource(a).Change("team", func(k *keystore.Keys) error {
		setKey(k.BackupKeys, "newest", "k3")
		return nil
	}))
	oldKey, err := a.teamKey("team")
	mustOK(t, err)
	b, err := decodeBundle(oldKey, old.Ciphertext)
	mustOK(t, err)
	next, err := randomBytes(teamKeyBytes)
	mustOK(t, err)
	sealed, err := encodeBundle(next, b)
	mustOK(t, err)
	tm.bundle = &workspaceBundle{Generation: 2, KeyGeneration: 2, Ciphertext: sealed}
	tm.ws.KeyGeneration = 2
	wrapped, err := sealForDevice(unb64(a.bundle.bundle.Account.PublicKey), next)
	mustOK(t, err)
	tm.copy = &workspaceCopy{KeyGeneration: 2, WrappedKey: wrapped}

	_, err = a.SyncWorkspaces()
	mustOK(t, err)
	got, err := decodeBundle(next, tm.bundle.Ciphertext)
	mustOK(t, err)
	for id, pw := range map[string]string{"team-backup": "k1", "newer": "k2", "newest": "k3"} {
		if accessKeyOf(got, id) != pw {
			t.Fatalf("the server lacks the access key of %q", id)
		}
	}
}

// Entries for the audit log go out although this account's own copy of the audit key
// does not open. Posting needs only the public key.
func TestAuditEntriesGoOutWithoutAReadableCopy(t *testing.T) {
	a, teams := inTeams(t, "audit-copy@example.com", "team")
	pub, _, err := newX25519()
	mustOK(t, err)
	tm := teams.teams[0]
	tm.auditPub = b64(pub)
	sealed, err := sealForDevice(pub, []byte("{}"))
	mustOK(t, err)
	tm.audit = map[string]string{teams.me: sealed}
	st, err := a.loadState()
	mustOK(t, err)
	st.AuditQueue = []queuedAudit{{WorkspaceID: "team", Entry: auditEntry{Kind: auditMember, Action: actMemberRemoved}}}
	mustOK(t, a.saveState(st))
	if _, err := a.SyncWorkspaces(); err == nil {
		t.Fatal("the copy that does not open is not reported")
	}
	st, err = a.loadState()
	mustOK(t, err)
	if tm.posted != 1 || len(st.AuditQueue) != 0 {
		t.Fatalf("posted %d entries, %d left; want the queue empty", tm.posted, len(st.AuditQueue))
	}
}

// Old access keys of a backup whose workspace cannot be read now are removed later.
func TestAccessKeyCleanupWaitsForItsWorkspace(t *testing.T) {
	a, teams := inTeams(t, "cleanup-waits@example.com", "team")
	_, err := a.SyncWorkspaces()
	mustOK(t, err)
	a.markAccessKeyCleanup("team-backup")
	teams.teams[0].closed = "two_factor_required"
	if err := a.cleanupAccessKey("team-backup"); err == nil {
		t.Fatal("the workspace that could not be read gave no error")
	}
	st, err := a.loadState()
	mustOK(t, err)
	if !slices.Contains(st.AccessKeyCleanup, "team-backup") {
		t.Fatal("the cleanup was dropped")
	}
}

// auditReader is a member who may read the log, with the private half of their key.
func auditReader(t *testing.T, id string) (Member, []byte) {
	t.Helper()
	pub, priv, err := newX25519()
	mustOK(t, err)
	return Member{UserID: id, Role: "admin", Status: workspaceActive, AccountPublicKey: b64(pub)}, priv
}

// setAudit gives tm an audit key of the first generation with copies for readers.
func setAudit(t *testing.T, tm *fakeTeam, readers ...Member) (priv []byte) {
	t.Helper()
	pub, priv, err := newX25519()
	mustOK(t, err)
	tm.auditPub, tm.audit = b64(pub), map[string]string{}
	for _, m := range readers {
		tm.audit[m.UserID], err = sealAuditKeys(m.AccountPublicKey, auditKeys{1: priv})
		mustOK(t, err)
	}
	return priv
}

// A reader who has not made account keys yet does not hold the change of the audit key
// after somebody left, and gets a copy once they have keys.
func TestReaderWithoutKeysDoesNotHoldTheAuditKeyChange(t *testing.T) {
	a, teams := inTeams(t, "audit-change@example.com", "team")
	tm := teams.teams[0]
	first := setAudit(t, tm, tm.members[0])
	late, latePriv := auditReader(t, "late")
	pub := late.AccountPublicKey
	late.AccountPublicKey = ""
	tm.members = append(tm.members, late)
	tm.ws.AuditKeyChangeNeeded = true
	_, err := a.SyncWorkspaces()
	mustOK(t, err)
	if tm.auditGen != 2 || tm.ws.AuditKeyChangeNeeded || tm.audit["late"] != "" {
		t.Fatalf("audit key generation %d, change still needed %v; want a new key", tm.auditGen, tm.ws.AuditKeyChangeNeeded)
	}
	tm.members[1].AccountPublicKey = pub
	_, err = a.SyncWorkspaces()
	mustOK(t, err)
	keys, err := openAuditKeys(latePriv, tm.audit["late"])
	mustOK(t, err)
	if len(keys) != 2 || !bytes.Equal(keys[1], first) {
		t.Fatalf("the late reader holds %d keys, want the whole history", len(keys))
	}
}

// The only reader started over and nobody can hand them the audit key. They make a new
// one, so the log goes on. While another reader has the key, they wait for a copy.
func TestSoleAuditReaderAfterStartOverMakesANewKey(t *testing.T) {
	a, teams := inTeams(t, "audit-alone@example.com", "team")
	tm := teams.teams[0]
	other, _ := auditReader(t, "other")
	tm.members = append(tm.members, other)
	setAudit(t, tm, other)
	_, err := a.SyncWorkspaces()
	mustOK(t, err)
	if tm.auditGen > 1 {
		t.Fatal("a new audit key was made although another reader has the present one")
	}
	delete(tm.audit, "other")
	_, err = a.SyncWorkspaces()
	mustOK(t, err)
	if tm.auditGen != 2 || tm.audit[teams.me] == "" || tm.audit["other"] == "" {
		t.Fatalf("audit key generation %d, copies %d; want a new key for both readers", tm.auditGen, len(tm.audit))
	}
	_, err = a.SyncWorkspaces()
	mustOK(t, err)
	if tm.auditGen != 2 {
		t.Fatal("the next pass changed the key again")
	}
}

// A copy that this account cannot open is not "nobody has the key": the key stays.
func TestAuditCopyThatDoesNotOpenChangesNoKey(t *testing.T) {
	a, teams := inTeams(t, "audit-closed@example.com", "team")
	tm := teams.teams[0]
	other, _ := auditReader(t, "other")
	setAudit(t, tm, other)
	tm.audit = map[string]string{teams.me: tm.audit["other"]}
	_, _ = a.SyncWorkspaces()
	if tm.auditGen > 1 {
		t.Fatal("the audit key changed")
	}
}
