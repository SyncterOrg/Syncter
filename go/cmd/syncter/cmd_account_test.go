package main

import (
	"bytes"
	"errors"
	"strings"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/account"
)

const testAccountPassword = "correct horse battery staple"

// stubAccount records the calls the account commands make.
type stubAccount struct {
	signIn      account.SignInResult
	signInErr   error
	mfaCalls    []string
	signInInput account.SignInInput
	signInCalls int
	status      account.Status
	syncs       int
	refreshes   int
	refreshErr  error
	signOutRes  bool
	emailSends  int
	tapNumber   string
	tapStatuses []string
	tapCalls    int
	mfaMethods  []string

	passRes         account.PassResult
	passErr         error
	devices         []account.Device
	signedOutDevice string
	passwordChanges [][2]string
	grantPasswords  []string
	alerts          account.AlertList
	readIDs         []string
	notMeID         string
}

func (s *stubAccount) SignIn(in account.SignInInput) (account.SignInResult, error) {
	s.signInCalls++
	s.signInInput = in
	return s.signIn, s.signInErr
}

func (s *stubAccount) SignInMFA(code, method string) (account.SignInResult, error) {
	s.mfaMethods = append(s.mfaMethods, method)
	s.mfaCalls = append(s.mfaCalls, code)
	open := true
	return account.SignInResult{Status: "signed_in", BundleOpen: &open}, nil
}

func (s *stubAccount) SignInSendEmailCode() (account.CodeSentResult, error) {
	s.emailSends++
	return account.CodeSentResult{ExpiresIn: 300}, nil
}

func (s *stubAccount) SignInRequestTap() (account.SignInTapResult, error) {
	return account.SignInTapResult{Number: s.tapNumber, ExpiresIn: 300}, nil
}

func (s *stubAccount) SignInTapStatus() (account.SignInTapStatusResult, error) {
	s.tapCalls++
	status := "waiting"
	if len(s.tapStatuses) > 0 {
		status, s.tapStatuses = s.tapStatuses[0], s.tapStatuses[1:]
	}
	return account.SignInTapStatusResult{Status: status}, nil
}

func (s *stubAccount) Status() (account.Status, error) { return s.status, nil }

func (s *stubAccount) SignOutThisDevice() (bool, error) { return s.signOutRes, nil }

func (s *stubAccount) RefreshSession() (int64, error) {
	s.refreshes++
	return 0, s.refreshErr
}

func (s *stubAccount) Pass() (account.PassResult, error) {
	s.syncs++
	return s.passRes, s.passErr
}

func (s *stubAccount) ListDevices() ([]account.Device, error) {
	return s.devices, nil
}

func (s *stubAccount) SignOutDevice(id string) (string, error) {
	s.signedOutDevice = id
	return id, nil
}

func (s *stubAccount) ChangePassword(current, next string) error {
	s.passwordChanges = append(s.passwordChanges, [2]string{current, next})
	return nil
}

func (s *stubAccount) SetPasswordAfterNotMe(next string) error {
	s.grantPasswords = append(s.grantPasswords, next)
	return nil
}

func (s *stubAccount) Alerts() (account.AlertList, error) {
	return s.alerts, nil
}

func (s *stubAccount) MarkAlertsRead(ids []string) (int, error) {
	s.readIDs = ids
	return len(ids), nil
}

func (s *stubAccount) HandoverNotMe(id string) (string, error) {
	s.notMeID = id
	return "device-of-receiver", nil
}

func noTerminal() signInPrompts {
	return signInPrompts{
		password: func() (string, error) { panic("terminal password asked") },
		code:     func() (string, error) { panic("terminal code asked") },
	}
}

var stdinOptions = signInOptions{Server: "http://127.0.0.1:8080", Email: "person@example.com", PasswordStdin: true}

// TestSignInReadsPasswordFromStdin checks the headless path: the password comes
// from stdin as typed, minus the line break, and never reaches the output.
func TestSignInReadsPasswordFromStdin(t *testing.T) {
	open := true
	stub := &stubAccount{signIn: account.SignInResult{Status: "signed_in", BundleOpen: &open}}
	p := noTerminal()
	p.stdin = strings.NewReader("  " + testAccountPassword + "  \r\n")
	var out bytes.Buffer
	if err := runAccountSignIn(stub, stdinOptions, p, &out); err != nil {
		t.Fatalf("sign-in: %v", err)
	}
	if stub.signInInput.Password != "  "+testAccountPassword+"  " {
		t.Fatalf("password passed = %q", stub.signInInput.Password)
	}
	if stub.signInInput.ServerURL != stdinOptions.Server || stub.signInInput.DeviceName != defaultDeviceName() {
		t.Fatalf("sign-in input = %+v", stub.signInInput)
	}
	if strings.Contains(out.String(), testAccountPassword) {
		t.Fatal("output contains the password")
	}
	if !strings.Contains(out.String(), "keys open") || !strings.Contains(out.String(), "yes") {
		t.Fatalf("output = %q", out.String())
	}
}

// TestSignInTerminalPasswordAndMFACode checks the terminal path: no echo for
// the password, then the two-factor code is asked for and sent.
func TestSignInTerminalPasswordAndMFACode(t *testing.T) {
	stub := &stubAccount{signIn: account.SignInResult{Status: "mfa_required", Methods: []string{"totp"}, ExpiresIn: 300}}
	p := signInPrompts{
		interactive: true,
		password:    func() (string, error) { return testAccountPassword, nil },
		code:        func() (string, error) { return "654321", nil },
	}
	var out bytes.Buffer
	opt := signInOptions{Server: "https://syncter.example.com", Email: "person@example.com", DeviceName: "Home server"}
	if err := runAccountSignIn(stub, opt, p, &out); err != nil {
		t.Fatalf("sign-in: %v", err)
	}
	if len(stub.mfaCalls) != 1 || stub.mfaCalls[0] != "654321" {
		t.Fatalf("MFA calls = %v", stub.mfaCalls)
	}
	if stub.signInInput.DeviceName != "Home server" {
		t.Fatalf("device name = %q", stub.signInInput.DeviceName)
	}
	if strings.Contains(out.String(), testAccountPassword) || strings.Contains(out.String(), "654321") {
		t.Fatal("output contains the password or the code")
	}
}

// TestSignInWithStdinAndMFAFailsClearly checks that --password-stdin cannot
// finish a two-factor sign-in, and that the code prompt never runs.
func TestSignInWithStdinAndMFAFailsClearly(t *testing.T) {
	stub := &stubAccount{signIn: account.SignInResult{Status: "mfa_required"}}
	p := noTerminal()
	p.stdin = strings.NewReader(testAccountPassword + "\n")
	err := runAccountSignIn(stub, stdinOptions, p, &bytes.Buffer{})
	if err == nil || !strings.Contains(err.Error(), "two-factor") || !strings.Contains(err.Error(), "terminal") {
		t.Fatalf("error = %v", err)
	}
	if len(stub.mfaCalls) != 0 {
		t.Fatal("MFA code sent without a code")
	}
}

func TestSignInNeedsAPasswordSource(t *testing.T) {
	stub := &stubAccount{}
	err := runAccountSignIn(stub, signInOptions{Server: "https://s.example.com", Email: "a@example.com"}, signInPrompts{}, &bytes.Buffer{})
	if err == nil || !strings.Contains(err.Error(), "--password-stdin") {
		t.Fatalf("no terminal error = %v", err)
	}
	p := noTerminal()
	p.stdin = strings.NewReader("\n")
	if err := runAccountSignIn(stub, stdinOptions, p, &bytes.Buffer{}); err == nil {
		t.Fatal("empty stdin password accepted")
	}
	if stub.signInCalls != 0 {
		t.Fatal("sign-in reached the service without a password")
	}
}

func TestSignInErrorTextHasNoSecret(t *testing.T) {
	stub := &stubAccount{signInErr: account.Fail("password_wrong")}
	p := noTerminal()
	p.stdin = strings.NewReader(testAccountPassword + "\n")
	err := runAccountSignIn(stub, stdinOptions, p, &bytes.Buffer{})
	mustAccountErr(t, err, "password_wrong")
	if strings.Contains(err.Error(), testAccountPassword) {
		t.Fatal("error contains the password")
	}
}

func TestSignInNeedsEmail(t *testing.T) {
	stub := &stubAccount{}
	err := runAccountSignIn(stub, signInOptions{PasswordStdin: true}, noTerminal(), &bytes.Buffer{})
	if err == nil || stub.signInCalls != 0 {
		t.Fatalf("missing email accepted: %v", err)
	}
}

// TestSignInDefaultsToHostedServer checks that no --server means the
// hosted address.
func TestSignInDefaultsToHostedServer(t *testing.T) {
	open := true
	stub := &stubAccount{signIn: account.SignInResult{Status: "signed_in", BundleOpen: &open}}
	p := noTerminal()
	p.stdin = strings.NewReader(testAccountPassword + "\n")
	if err := runAccountSignIn(stub, signInOptions{Email: "person@example.com", PasswordStdin: true}, p, &bytes.Buffer{}); err != nil {
		t.Fatalf("sign-in: %v", err)
	}
	if stub.signInInput.ServerURL != defaultAccountServer {
		t.Fatalf("server = %q, want %q", stub.signInInput.ServerURL, defaultAccountServer)
	}
}

func TestStatusShowsWarningForPlainHTTP(t *testing.T) {
	var out bytes.Buffer
	st := account.Status{SignedIn: true, Email: "person@example.com", BundleOpen: true, InsecureTransport: true, RecoveryKeyUnconfirmed: true}
	if err := writeAccountStatus(&out, st); err != nil {
		t.Fatal(err)
	}
	for _, want := range []string{"signed in", "warning", "https://", "recovery key unconfirmed"} {
		if !strings.Contains(out.String(), want) {
			t.Fatalf("status output missing %q: %q", want, out.String())
		}
	}
}

// TestRefreshAccountSessionOnlyWhenSignedIn checks the daemon's schedule step:
// a computer without an account does nothing, a signed-in one refreshes, and
// a failure is logged without a secret.
func TestRefreshAccountSessionOnlyWhenSignedIn(t *testing.T) {
	var logs []string
	logf := func(format string, args ...any) { logs = append(logs, format) }

	out := &stubAccount{}
	refreshAccountSession(out, logf)
	if out.refreshes != 0 {
		t.Fatal("refreshed without a session")
	}

	in := &stubAccount{status: account.Status{SignedIn: true}}
	refreshAccountSession(in, logf)
	if in.refreshes != 1 {
		t.Fatalf("refreshes = %d, want 1", in.refreshes)
	}

	failing := &stubAccount{status: account.Status{SignedIn: true}, refreshErr: account.Fail("session_ended")}
	refreshAccountSession(failing, logf)
	if len(logs) != 1 || strings.Contains(strings.Join(logs, " "), "token") {
		t.Fatalf("logs = %v", logs)
	}
}

func mustAccountErr(t *testing.T, err error, code string) {
	t.Helper()
	var ae *account.Error
	if !errors.As(err, &ae) || ae.Code != code {
		t.Fatalf("error = %v, want code %q", err, code)
	}
}

// TestSyncAccountPassRunsForSignedInDevice checks that the daemon runs one
// account pass for a signed-in device, and none when signed out.
func TestSyncAccountPassRunsForSignedInDevice(t *testing.T) {
	signedOut := &stubAccount{}
	syncAccountPass(signedOut, func(string, ...any) {})
	if signedOut.syncs != 0 {
		t.Fatal("pass ran without a session")
	}
	in := &stubAccount{status: account.Status{SignedIn: true}}
	syncAccountPass(in, func(string, ...any) {})
	if in.syncs != 1 {
		t.Fatalf("passes = %d, want 1", in.syncs)
	}
}

// TestSyncAccountPassQuietWhileWaiting checks that a device still waiting for
// its keys is not logged every minute.
func TestSyncAccountPassQuietWhileWaiting(t *testing.T) {
	var logs []string
	stub := &stubAccount{status: account.Status{SignedIn: true}, passErr: account.Fail("bundle_locked")}
	syncAccountPass(stub, func(format string, _ ...any) { logs = append(logs, format) })
	if len(logs) != 0 {
		t.Fatalf("logs = %v, want none", logs)
	}
}

// TestAccountPassDueEveryMinute drives the daemon's clock seam: the pass is due
// at the first round and then once a minute, not before.
func TestAccountPassDueEveryMinute(t *testing.T) {
	start := time.Date(2026, 12, 20, 9, 0, 0, 0, time.UTC)
	if !accountPassDue(time.Time{}, start) {
		t.Fatal("first pass not due")
	}
	if accountPassDue(start, start.Add(59*time.Second)) {
		t.Fatal("pass due before a minute")
	}
	if !accountPassDue(start, start.Add(time.Minute)) {
		t.Fatal("pass not due after a minute")
	}
}

func TestPassesDevicesAlertsAndPasswordWithoutKeys(t *testing.T) {
	stub := &stubAccount{
		devices: []account.Device{{ID: "abcdef0123456789", Name: "Laptop", Platform: "macos", Current: true}},
		alerts:  account.AlertList{Alerts: []account.Alert{{ID: "a1", Kind: "keys_handed_over", RefID: "h1"}}},
	}
	var out bytes.Buffer
	if err := runAccountDevices(stub, &out); err != nil || !strings.Contains(out.String(), "Laptop") {
		t.Fatalf("devices: %v %q", err, out.String())
	}
	out.Reset()
	if err := runAccountAlerts(stub, &out); err != nil || !strings.Contains(out.String(), "keys_handed_over") || !strings.Contains(out.String(), "ref h1") {
		t.Fatalf("alerts: %v %q", err, out.String())
	}
	out.Reset()
	if err := runAccountAlertsRead(stub, []string{"a1"}, &out); err != nil || len(stub.readIDs) != 1 {
		t.Fatalf("alerts read: %v", err)
	}
	if err := runAccountNotMe(stub, "h1", &out); err != nil || stub.notMeID != "h1" {
		t.Fatalf("not-me: %v", err)
	}
	if err := runAccountDeviceSignOut(stub, "abcdef0123456789", &out); err != nil || stub.signedOutDevice != "abcdef0123456789" {
		t.Fatalf("device sign-out: %v", err)
	}
	p := passwordChangePrompts{fromStdin: true, stdin: strings.NewReader("old pass phrase 1\nnew pass phrase 2\n")}
	out.Reset()
	if err := runAccountPasswordChange(stub, p, &out); err != nil {
		t.Fatalf("password change: %v", err)
	}
	if len(stub.passwordChanges) != 1 || stub.passwordChanges[0] != [2]string{"old pass phrase 1", "new pass phrase 2"} {
		t.Fatalf("password calls = %v", stub.passwordChanges)
	}
	for _, secret := range []string{"old pass phrase 1", "new pass phrase 2"} {
		if strings.Contains(out.String(), secret) {
			t.Fatal("output contains a password")
		}
	}
}

// TestSetPasswordAfterNotMeReadsOneStdinLine checks that the new password comes
// from one stdin line and that the output does not repeat it.
func TestSetPasswordAfterNotMeReadsOneStdinLine(t *testing.T) {
	stub := &stubAccount{}
	var out bytes.Buffer
	err := runAccountPasswordSetAfterNotMe(stub, passwordChangePrompts{
		stdin:     strings.NewReader("a new long password\nignored\n"),
		fromStdin: true,
	}, &out)
	if err != nil {
		t.Fatal(err)
	}
	if len(stub.grantPasswords) != 1 || stub.grantPasswords[0] != "a new long password" {
		t.Fatalf("grant passwords = %q", stub.grantPasswords)
	}
	if strings.Contains(out.String(), "a new long password") {
		t.Fatal("output repeats the password")
	}
}

// TestSetPasswordAfterNotMeNeedsTerminalOrStdin checks that the command refuses
// to take the password from anywhere else.
func TestSetPasswordAfterNotMeNeedsTerminalOrStdin(t *testing.T) {
	stub := &stubAccount{}
	err := runAccountPasswordSetAfterNotMe(stub, passwordChangePrompts{}, &bytes.Buffer{})
	if err == nil || len(stub.grantPasswords) != 0 {
		t.Fatalf("err = %v, passwords = %q; want a refusal and no call", err, stub.grantPasswords)
	}
}
