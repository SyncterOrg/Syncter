package main

import (
	"bytes"
	"io"
	"os"
	"strings"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/account"
)

// TestTapSignInWaitsThenFinishesHeadless checks that a device tap works with
// --password-stdin: no code is read, the number goes to status, and the answer
// is sent as method device with an empty code.
func TestTapSignInWaitsThenFinishesHeadless(t *testing.T) {
	tapPollInterval = 0
	stub := &stubAccount{
		signIn:      account.SignInResult{Status: "mfa_required", Methods: []string{"device"}},
		tapNumber:   "42",
		tapStatuses: []string{"waiting", "approved"},
	}
	p := noTerminal()
	p.stdin = strings.NewReader(testAccountPassword + "\n")
	var status, out bytes.Buffer
	p.status = &status
	if err := runAccountSignIn(stub, stdinOptions, p, &out); err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(status.String(), "42") {
		t.Fatalf("status text lacks the number: %q", status.String())
	}
	if len(stub.mfaMethods) != 1 || stub.mfaMethods[0] != "device" || stub.mfaCalls[0] != "" {
		t.Fatalf("MFA calls = %v %v", stub.mfaMethods, stub.mfaCalls)
	}
	if stub.tapCalls != 2 {
		t.Fatalf("status polls = %d, want 2", stub.tapCalls)
	}
	if strings.Contains(out.String(), "42") {
		t.Fatal("the tap number leaked into the result on stdout")
	}
}

// TestTapSignInDeniedEnds checks that a denied tap ends the sign-in with no MFA call.
func TestTapSignInDeniedEnds(t *testing.T) {
	tapPollInterval = 0
	stub := &stubAccount{
		signIn:      account.SignInResult{Status: "mfa_required", Methods: []string{"device"}},
		tapNumber:   "07",
		tapStatuses: []string{"denied"},
	}
	p := noTerminal()
	p.stdin = strings.NewReader(testAccountPassword + "\n")
	err := runAccountSignIn(stub, stdinOptions, p, &bytes.Buffer{})
	if err == nil || !strings.Contains(err.Error(), "not approved") {
		t.Fatalf("error = %v", err)
	}
	if len(stub.mfaCalls) != 0 {
		t.Fatal("MFA sent after a denied tap")
	}
}

// fakeTwoStep is an account whose server wants code for another second step; "" is an
// account without one. Calls that no test here makes are left to the nil interface.
type fakeTwoStep struct {
	twoStepClient
	code    string
	enabled []string
}

func (f *fakeTwoStep) refuses(code string) error {
	if code != f.code {
		return &account.Error{Code: "second_step_required", Message: "Enter a code"}
	}
	return nil
}

func (f *fakeTwoStep) TwoStepAppSetup(code string) (account.TOTPSetup, error) {
	return account.TOTPSetup{Secret: "SETUPKEY"}, f.refuses(code)
}

func (f *fakeTwoStep) TwoStepAppEnable(code string) (account.TwoStepStatus, error) {
	f.enabled = append(f.enabled, "app "+code)
	return account.TwoStepStatus{TOTPEnabled: true}, nil
}

func (f *fakeTwoStep) TwoStepDeviceEnable(code string) (account.TwoStepStatus, error) {
	if err := f.refuses(code); err != nil {
		return account.TwoStepStatus{}, err
	}
	f.enabled = append(f.enabled, "device")
	return account.TwoStepStatus{DeviceEnabled: true}, nil
}

// TestAnotherSecondStepAsksForACode checks that the first second step turns on without
// a question, and that another one asks for a code from a step that is on.
func TestAnotherSecondStepAsksForACode(t *testing.T) {
	prompts := func(codes ...string) twoStepPrompts {
		return twoStepPrompts{terminal: true, code: func() (string, error) {
			if len(codes) == 0 {
				t.Fatal("a code was asked for once too often")
			}
			next := codes[0]
			codes = codes[1:]
			return next, nil
		}}
	}
	first := &fakeTwoStep{}
	if err := runTwoStepDeviceOn(first, prompts(), io.Discard); err != nil || len(first.enabled) != 1 {
		t.Fatalf("the first step: err = %v, turned on %v", err, first.enabled)
	}

	f := &fakeTwoStep{code: "111111"}
	var status bytes.Buffer
	if err := runTwoStepAppOn(f, prompts("111111", "222222"), io.Discard, &status); err != nil {
		t.Fatal(err)
	}
	if err := runTwoStepDeviceOn(f, prompts("111111"), io.Discard); err != nil {
		t.Fatal(err)
	}
	if got := strings.Join(f.enabled, ","); got != "app 222222,device" {
		t.Fatalf("turned on %q", got)
	}
	if !strings.Contains(status.String(), "SETUPKEY") {
		t.Fatalf("status text lacks the setup key: %q", status.String())
	}

	// Without a way to ask, nothing is turned on.
	f.enabled = nil
	err := runTwoStepDeviceOn(f, twoStepPrompts{}, io.Discard)
	if err == nil || !strings.Contains(err.Error(), "--code-stdin") || len(f.enabled) != 0 {
		t.Fatalf("without a code source: err = %v, turned on %v", err, f.enabled)
	}
	if accountTwoStepDeviceOnCmd.InheritedFlags().Lookup("code-stdin") == nil {
		t.Fatal("two-step device on has no --code-stdin")
	}
}

// TestTwoStepFlagPicksOfferedStep checks the --two-step names and the offered list.
func TestTwoStepFlagPicksOfferedStep(t *testing.T) {
	cases := []struct {
		want    string
		offered []string
		method  string
		bad     bool
	}{
		{"", []string{"email", "totp"}, "email", false},
		{"", nil, "totp", false},
		{"app", []string{"totp"}, "totp", false},
		{"backup-code", []string{"recovery_code"}, "recovery_code", false},
		{"device", []string{"totp"}, "", true},
		{"sms", []string{"totp"}, "", true},
	}
	for _, c := range cases {
		got, err := pickSecondStep(c.want, c.offered)
		if (err != nil) != c.bad || got != c.method {
			t.Errorf("pickSecondStep(%q, %v) = %q, %v", c.want, c.offered, got, err)
		}
	}
}

// TestEmailSecondStepSendsCodeFirst checks that the email step sends a code and
// then asks for it.
func TestEmailSecondStepSendsCodeFirst(t *testing.T) {
	stub := &stubAccount{signIn: account.SignInResult{Status: "mfa_required", Methods: []string{"email"}}}
	p := noTerminal()
	p.stdin = strings.NewReader(testAccountPassword + "\n123456\n")
	p.interactive = true
	p.code = func() (string, error) { return "123456", nil }
	p.password = func() (string, error) { return testAccountPassword, nil }
	var status bytes.Buffer
	p.status = &status
	if err := runAccountSignIn(stub, signInOptions{Server: "https://s.example.com", Email: "a@example.com", TwoStep: "email"}, p, &bytes.Buffer{}); err != nil {
		t.Fatal(err)
	}
	if stub.emailSends != 1 || len(stub.mfaCalls) != 1 || stub.mfaCalls[0] != "123456" || stub.mfaMethods[0] != "email" {
		t.Fatalf("sends=%d calls=%v methods=%v", stub.emailSends, stub.mfaCalls, stub.mfaMethods)
	}
}

// TestCodeStdinReadsSecondLine checks that --password-stdin with --code-stdin
// reads the password and then the code from one stdin.
func TestCodeStdinReadsSecondLine(t *testing.T) {
	stub := &stubAccount{signIn: account.SignInResult{Status: "mfa_required", Methods: []string{"totp"}}}
	p := noTerminal()
	p.stdin = strings.NewReader(testAccountPassword + "\n654321\n")
	opt := stdinOptions
	opt.CodeStdin = true
	if err := runAccountSignIn(stub, opt, p, &bytes.Buffer{}); err != nil {
		t.Fatal(err)
	}
	if len(stub.mfaCalls) != 1 || stub.mfaCalls[0] != "654321" || stub.mfaMethods[0] != "totp" {
		t.Fatalf("calls=%v methods=%v", stub.mfaCalls, stub.mfaMethods)
	}
}

// fakeApprovals records approval answers.
type fakeApprovals struct {
	list      []account.Approval
	answers   [][3]string
	notMeSeen bool
}

func (f *fakeApprovals) ApprovalList() ([]account.Approval, error) { return f.list, nil }

func (f *fakeApprovals) ApprovalRespond(id, number string, notMe bool) (string, error) {
	f.answers = append(f.answers, [3]string{id, number, map[bool]string{true: "not_me", false: ""}[notMe]})
	return "answered", nil
}

// TestApprovalsAnswerNeedsNumberOrNotMe checks that an answer needs exactly one of
// a number or --not-me.
func TestApprovalsAnswerNeedsNumberOrNotMe(t *testing.T) {
	f := &fakeApprovals{list: []account.Approval{{ID: "req-1-full-id"}, {ID: "req-2-full-id"}}}
	var out bytes.Buffer
	if err := runApprovalsAnswer(f, "req-1", "", false, &out); err == nil {
		t.Fatal("no number and no --not-me accepted")
	}
	if err := runApprovalsAnswer(f, "req-1", "42", true, &out); err == nil {
		t.Fatal("number and --not-me accepted together")
	}
	if err := runApprovalsAnswer(f, "req-1", "42", false, &out); err != nil {
		t.Fatal(err)
	}
	if err := runApprovalsAnswer(f, "req-2", "", true, &out); err != nil {
		t.Fatal(err)
	}
	// The list prints short IDs, so the short ID has to work.
	if len(f.answers) != 2 || f.answers[0][0] != "req-1-full-id" || f.answers[0][1] != "42" || f.answers[1][2] != "not_me" {
		t.Fatalf("answers = %v", f.answers)
	}
}

// TestApprovalsListShowsKind checks that the list names a sign-in tap.
func TestApprovalsListShowsKind(t *testing.T) {
	f := &fakeApprovals{list: []account.Approval{{ID: "abcdef123456", Kind: "sign_in", DeviceName: "Laptop", Platform: "macos", City: "Pune", Numbers: []string{"12", "34", "56"}}}}
	var out bytes.Buffer
	if err := runApprovalsList(f, &out); err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(out.String(), "sign-in") || !strings.Contains(out.String(), "Laptop") {
		t.Fatalf("list output = %q", out.String())
	}
}

// A sign-in that made the account's first keys shows the recovery key once, on stderr
// and not in the result.
func TestSignInShowsTheFirstRecoveryKey(t *testing.T) {
	open := true
	stub := &stubAccount{signIn: account.SignInResult{Status: "signed_in", BundleOpen: &open, RecoveryKey: "FIRST-KEY"}}
	p := noTerminal()
	p.stdin = strings.NewReader(testAccountPassword + "\n")
	r, w, err := os.Pipe()
	if err != nil {
		t.Fatal(err)
	}
	stderr := os.Stderr
	os.Stderr = w
	var out bytes.Buffer
	err = runAccountSignIn(stub, stdinOptions, p, &out)
	os.Stderr = stderr
	w.Close()
	shown, _ := io.ReadAll(r)
	r.Close()
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(string(shown), "FIRST-KEY") {
		t.Fatalf("stderr lacks the recovery key: %q", shown)
	}
	if strings.Contains(out.String(), "FIRST-KEY") {
		t.Fatal("the recovery key is in the result on stdout")
	}
}
