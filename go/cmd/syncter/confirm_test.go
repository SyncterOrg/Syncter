package main

import (
	"bytes"
	"io"
	"strings"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/account"
	fsconfig "github.com/rclone/rclone/fs/config"
)

// answerQuestions lets the commands ask, and answers with answer. It returns
// the questions asked.
func answerQuestions(t *testing.T, answer string) *[]string {
	t.Helper()
	oldAsk, oldLine := canAsk, askLine
	t.Cleanup(func() { canAsk, askLine = oldAsk, oldLine })
	var asked []string
	canAsk = func() bool { return true }
	askLine = func(question string) (string, error) {
		asked = append(asked, question)
		return answer, nil
	}
	return &asked
}

func TestWorkspaceLossesAskFirst(t *testing.T) {
	cases := []struct {
		name, call, inQuestion, answer string
		run                            func(c workspaceClient, yes bool, out io.Writer) error
	}{
		{"delete", "delete w1", "Acme", "Acme", func(c workspaceClient, yes bool, out io.Writer) error {
			return runWorkspaceDelete(c, "w1", yes, out)
		}},
		{"hand-over", "hand-over w1 u1", "a@example.com", "Acme", func(c workspaceClient, yes bool, out io.Writer) error {
			return runWorkspaceHandOver(c, "w1", "u1", yes, out)
		}},
		{"leave", "leave w1", "Acme", "yes", func(c workspaceClient, yes bool, out io.Writer) error {
			return runWorkspaceLeave(c, "w1", yes, out)
		}},
		{"remove", "remove w1 u1", "a@example.com", "yes", func(c workspaceClient, yes bool, out io.Writer) error {
			return runWorkspaceRemoveMember(c, "w1", "u1", yes, out)
		}},
		{"role-delete", "role-delete w1 r1", "Helpers", "yes", func(c workspaceClient, yes bool, out io.Writer) error {
			return runWorkspaceRoleDelete(c, "w1", "r1", yes, out)
		}},
		{"sso remove", "sso-delete w1", "Acme", "yes", func(c workspaceClient, yes bool, out io.Writer) error {
			return runWorkspaceSSORemove(c, "w1", yes, out)
		}},
		{"domain remove", "domain-remove w1 example.com", "example.com", "yes", func(c workspaceClient, yes bool, out io.Writer) error {
			return runWorkspaceDomainRemove(c, "w1", "example.com", yes, out)
		}},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			did := func(f *fakeWorkspaces) bool { return strings.Contains(strings.Join(f.calls, "|"), c.call) }

			f := &fakeWorkspaces{}
			if err := c.run(f, false, io.Discard); err == nil || !strings.Contains(err.Error(), "--yes") || did(f) {
				t.Fatalf("without a terminal: err = %v, calls = %v", err, f.calls)
			}
			f = &fakeWorkspaces{}
			if err := c.run(f, true, io.Discard); err != nil || !did(f) {
				t.Fatalf("with --yes: err = %v, calls = %v", err, f.calls)
			}
			asked := answerQuestions(t, "no")
			f = &fakeWorkspaces{}
			if err := c.run(f, false, io.Discard); err == nil || did(f) {
				t.Fatalf("answer no: err = %v, calls = %v", err, f.calls)
			}
			if len(*asked) != 1 || !strings.Contains((*asked)[0], c.inQuestion) {
				t.Fatalf("question = %q, want it to name %q", *asked, c.inQuestion)
			}
			answerQuestions(t, c.answer)
			f = &fakeWorkspaces{}
			if err := c.run(f, false, io.Discard); err != nil || !did(f) {
				t.Fatalf("right answer: err = %v, calls = %v", err, f.calls)
			}
		})
	}
}

// signOutStub lets the first passes answer "skipped", as while the pass the
// sign-out started still runs.
type signOutStub struct {
	stubAccount
	busyPasses int
}

func (s *signOutStub) Pass() (account.PassResult, error) {
	s.syncs++
	return account.PassResult{Skipped: s.syncs <= s.busyPasses}, nil
}

func TestDeviceSignOutTakesTheListedIDAsksAndWaitsForNewKeys(t *testing.T) {
	devices := []account.Device{
		{ID: "11111111-aaaa", Name: "Old laptop"},
		{ID: "22222222-bbbb", Name: "This one", Current: true},
	}
	stub := &signOutStub{stubAccount: stubAccount{devices: devices}, busyPasses: 1}
	if err := runAccountDeviceSignOut(stub, "11111111", false, io.Discard); err == nil || stub.signedOutDevice != "" {
		t.Fatalf("signed out without a question: %v", err)
	}
	if err := runAccountDeviceSignOut(stub, "33333333", true, io.Discard); err == nil {
		t.Fatal("an unknown device was accepted")
	}
	if err := runAccountDeviceSignOut(stub, "22222222", true, io.Discard); err == nil || stub.signedOutDevice != "" {
		t.Fatalf("this computer was signed out as another device: %v", err)
	}
	asked := answerQuestions(t, "yes")
	var out bytes.Buffer
	if err := runAccountDeviceSignOut(stub, "11111111", false, &out); err != nil {
		t.Fatal(err)
	}
	if len(*asked) != 1 || !strings.Contains((*asked)[0], "Old laptop") {
		t.Fatalf("question = %q", *asked)
	}
	if stub.signedOutDevice != "11111111-aaaa" {
		t.Fatalf("signed out %q", stub.signedOutDevice)
	}
	if stub.syncs != 2 {
		t.Fatalf("passes = %d, want to wait for the running one and then run it", stub.syncs)
	}
}

func TestPasskeyRemoveAsksFirst(t *testing.T) {
	f := &fakePasskeys{list: []account.PasskeyView{{ID: "cred-1", Name: "Laptop"}}}
	if err := runPasskeysRemove(f, "cred-1", false, nil, io.Discard); err == nil || f.removed != "" {
		t.Fatalf("removed without a question: %v", err)
	}
	asked := answerQuestions(t, "yes")
	if err := runPasskeysRemove(f, "cred-1", false, nil, io.Discard); err != nil || f.removed != "cred-1" {
		t.Fatalf("err = %v, removed = %q", err, f.removed)
	}
	if !strings.Contains((*asked)[0], "Laptop") {
		t.Fatalf("question = %q", *asked)
	}
}

func TestMatchID(t *testing.T) {
	ids := []string{"abcd1111", "abcd2222", "abc"}
	for _, c := range []struct{ ref, want string }{{"abcd1", "abcd1111"}, {"abc", "abc"}, {"abcd", ""}, {"ab", ""}, {"zzzz", ""}, {"", ""}} {
		got, err := matchID("device", c.ref, ids)
		if got != c.want || (err == nil) != (c.want != "") {
			t.Errorf("matchID(%q) = %q, %v; want %q", c.ref, got, err, c.want)
		}
	}
}

// The storage commands work on the key store, so they need the vault open.
func TestWorkspaceStorageOpensTheVault(t *testing.T) {
	newSandboxDB(t)
	t.Setenv("SYNCTER_VAULT_PASSWORD", "")
	mustRunCLI(t, "vault", "init")
	mustRunCLI(t, "workspace", "storage", "list", "w1", "--json")
	// This process still has the first vault open. A command that opens the
	// vault itself sees that this data folder has none.
	newSandboxDB(t)
	for _, args := range [][]string{
		{"workspace", "storage", "list", "w1"},
		{"workspace", "storage", "remove", "token", "--yes"},
		{"workspace", "storage", "add", "w1", "remote"},
	} {
		if _, _, err := runCLICapture(t, args...); err == nil || !strings.Contains(err.Error(), "vault") {
			t.Errorf("%v without a vault: %v", args, err)
		}
	}
}

// Another server's login under a name that is taken is replaced only with
// --reconnect, and only after the question.
func TestWorkspaceStorageReconnectAsksFirst(t *testing.T) {
	newSandboxDB(t)
	t.Setenv("SYNCTER_VAULT_PASSWORD", "")
	mustRunCLI(t, "vault", "init")
	const remote = "team-storage"
	t.Cleanup(func() { fsconfig.DeleteRemote(remote) })
	add := func(host string, reconnect, yes bool) error {
		login := `{"type":"webdav","vendor":"other","user":"u","pass":"p","url":"https://` + host + `.example.invalid"}`
		return runWorkspaceStorageAdd("", remote, reconnect, yes, strings.NewReader(login), io.Discard)
	}
	if err := add("first", true, false); err != nil {
		t.Fatalf("a free name needs no question: %v", err)
	}
	if err := add("second", false, false); err == nil || !strings.Contains(err.Error(), "--reconnect") {
		t.Fatalf("a taken name: %v", err)
	}
	if err := add("second", true, false); err == nil || fsconfig.GetValue(remote, "url") != "https://first.example.invalid" {
		t.Fatalf("replaced without a question: %v", err)
	}
	if err := add("second", true, true); err != nil || fsconfig.GetValue(remote, "url") != "https://second.example.invalid" {
		t.Fatalf("--yes: %v", err)
	}
	asked := answerQuestions(t, "yes")
	if err := add("third", true, false); err != nil || fsconfig.GetValue(remote, "url") != "https://third.example.invalid" {
		t.Fatalf("answered yes: %v", err)
	}
	if len(*asked) != 1 || !strings.Contains((*asked)[0], remote) {
		t.Fatalf("question = %q", *asked)
	}
}
