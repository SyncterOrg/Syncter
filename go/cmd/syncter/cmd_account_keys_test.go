package main

import (
	"bytes"
	"io"
	"os"
	"strings"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/account"
)

const testRecoveryKey = "AAAA-BBBB-CCCC-DDDD"

// fakeAccountKeys records the calls of the commands that make an account and open
// its keys. Its Unlock fails with locked until something opens the keys.
type fakeAccountKeys struct {
	calls    []string
	signUp   account.SignUpInput
	codeSent bool
	resets   []account.ResetPasswordInput
	starts   []account.StartOverInput
	twoStep  bool
	locked   string
	statuses []account.ApprovalStatusResult
	statErrs []error
	passes   int
}

func (f *fakeAccountKeys) call(name string) { f.calls = append(f.calls, name) }

func (f *fakeAccountKeys) SignUp(in account.SignUpInput) (account.SignUpResult, error) {
	f.call("sign-up")
	f.signUp = in
	return account.SignUpResult{EmailCodeSent: f.codeSent, Email: in.Email}, nil
}

func (f *fakeAccountKeys) ConfirmEmail(code string) (account.ConfirmResult, error) {
	f.call("confirm " + code)
	if code != "123456" {
		return account.ConfirmResult{}, account.Fail("code_required")
	}
	return account.ConfirmResult{EmailVerified: true, SetupDone: true, RecoveryKey: testRecoveryKey}, nil
}

func (f *fakeAccountKeys) ResendCode() (account.ResendResult, error) {
	f.call("resend")
	return account.ResendResult{EmailCodeSent: f.codeSent, ExpiresIn: 600}, nil
}

func (f *fakeAccountKeys) RequestPasswordReset(email, serverURL string) (account.CodeSentResult, error) {
	f.call("reset-code")
	return account.CodeSentResult{ExpiresIn: 600}, nil
}

func (f *fakeAccountKeys) ResetPassword(in account.ResetPasswordInput) error {
	f.resets = append(f.resets, in)
	if f.twoStep && in.MFAMethod == "" {
		return account.Fail("mfa_required")
	}
	return nil
}

func (f *fakeAccountKeys) Unlock() error {
	if f.locked != "" {
		return account.Fail(f.locked)
	}
	return nil
}

func (f *fakeAccountKeys) UnlockWithPassword(password string) error {
	f.call("unlock-password " + password)
	return nil
}

func (f *fakeAccountKeys) UnlockWithRecoveryKey(key string) error {
	f.call("unlock-recovery " + key)
	return nil
}

func (f *fakeAccountKeys) RequestApproval() (account.ApprovalRequest, error) {
	f.call("request")
	return account.ApprovalRequest{ApprovalID: "a1", Number: "42", ExpiresAt: time.Now().Add(time.Minute).Unix()}, nil
}

func (f *fakeAccountKeys) ApprovalStatus(id string) (account.ApprovalStatusResult, error) {
	if len(f.statErrs) > 0 {
		err := f.statErrs[0]
		f.statErrs = f.statErrs[1:]
		return account.ApprovalStatusResult{}, err
	}
	st := f.statuses[0]
	f.statuses = f.statuses[1:]
	return st, nil
}

func (f *fakeAccountKeys) StartOverCode() (account.CodeSentResult, error) {
	f.call("start-over-code")
	return account.CodeSentResult{ExpiresIn: 600}, nil
}

func (f *fakeAccountKeys) StartOver(in account.StartOverInput) (account.StartOverResult, error) {
	f.starts = append(f.starts, in)
	if f.twoStep && in.MFAMethod == "" {
		return account.StartOverResult{}, account.Fail("mfa_required")
	}
	return account.StartOverResult{RecoveryKey: testRecoveryKey}, nil
}

func (f *fakeAccountKeys) RenewRecoveryKey() (string, error) {
	f.call("renew")
	return testRecoveryKey, nil
}

func (f *fakeAccountKeys) TryPreviousRecoveryKey(key string) (account.PreviousKeys, error) {
	f.call("try-old " + key)
	return account.PreviousKeys{BackupCount: 3, RestoredBackups: []string{"b1", "b2"}}, nil
}

func (f *fakeAccountKeys) RenameDevice(id, name string) (account.Device, error) {
	f.call("rename " + id + " " + name)
	return account.Device{ID: id, Name: name}, nil
}

func (f *fakeAccountKeys) ListDevices() ([]account.Device, error) {
	return []account.Device{{ID: "abcdef0123456789"}, {ID: "99999999"}}, nil
}

func (f *fakeAccountKeys) Pass() (account.PassResult, error) {
	f.passes++
	return account.PassResult{}, nil
}

// answers gives one answer per question and records the questions.
func answers(lines ...string) (secretReader, *[]string) {
	var asked []string
	return func(label string) (string, error) {
		asked = append(asked, label)
		if len(lines) == 0 {
			return "", io.ErrUnexpectedEOF
		}
		line := lines[0]
		lines = lines[1:]
		return line, nil
	}, &asked
}

// keepsSecrets fails when the output repeats a secret. The recovery key may be on
// stderr only.
func keepsSecrets(t *testing.T, out string, secrets ...string) {
	t.Helper()
	for _, secret := range append(secrets, testRecoveryKey) {
		if strings.Contains(out, secret) {
			t.Fatal("the output repeats a secret")
		}
	}
}

func TestAccountCreateAsksTwiceAndConfirmsTheEmail(t *testing.T) {
	f := &fakeAccountKeys{codeSent: true}
	ask, asked := answers(testAccountPassword, testAccountPassword, "123456")
	var out, status bytes.Buffer
	var err error
	stderr := captureStderrOf(t, func() {
		err = runAccountCreate(f, signInOptions{Email: "person@example.com", Server: "https://s.example.com"}, ask, &out, &status)
	})
	if err != nil || strings.Join(f.calls, ",") != "sign-up,confirm 123456" || len(*asked) != 3 {
		t.Fatalf("err = %v, calls = %v, asked = %q", err, f.calls, *asked)
	}
	if f.signUp.Password != testAccountPassword || f.signUp.DeviceName != defaultDeviceName() || f.signUp.ServerURL != "https://s.example.com" {
		t.Fatal("the sign-up did not get the typed values")
	}
	if strings.Count(stderr, testRecoveryKey) != 1 || !strings.Contains(stderr, "recovery-key saved") {
		t.Fatal("the recovery key is not shown once with the way to confirm it")
	}
	keepsSecrets(t, out.String()+status.String(), testAccountPassword)

	f = &fakeAccountKeys{codeSent: true}
	ask, _ = answers(testAccountPassword, "another password")
	if err := runAccountCreate(f, signInOptions{Email: "person@example.com"}, ask, &out, &status); err == nil || len(f.calls) != 0 {
		t.Fatalf("two different passwords: err = %v, calls = %v", err, f.calls)
	}
}

func TestAccountCreateFromStdinStopsBeforeTheCode(t *testing.T) {
	f := &fakeAccountKeys{codeSent: true}
	ask, asked := answers(testAccountPassword)
	var out, status bytes.Buffer
	if err := runAccountCreate(f, signInOptions{Email: "person@example.com", PasswordStdin: true}, ask, &out, &status); err != nil {
		t.Fatal(err)
	}
	if strings.Join(f.calls, ",") != "sign-up" || len(*asked) != 1 || !strings.Contains(status.String(), "confirm-email --code-stdin") {
		t.Fatalf("calls = %v, status = %q", f.calls, status.String())
	}
	if err := runAccountCreate(f, signInOptions{Email: "person@example.com"}, nil, &out, &status); err == nil || !strings.Contains(err.Error(), "--password-stdin") {
		t.Fatalf("without a terminal: %v", err)
	}
}

func TestAccountConfirmEmailResends(t *testing.T) {
	f := &fakeAccountKeys{codeSent: true}
	var out, status bytes.Buffer
	if err := runAccountConfirmEmail(f, true, nil, &out, &status); err != nil || strings.Join(f.calls, ",") != "resend" {
		t.Fatalf("err = %v, calls = %v", err, f.calls)
	}
	if err := runAccountConfirmEmail(f, false, nil, &out, &status); err == nil || !strings.Contains(err.Error(), "--code-stdin") {
		t.Fatalf("without a terminal: %v", err)
	}
	f.codeSent = false
	if err := runAccountConfirmEmail(f, true, nil, &out, &status); err == nil || !strings.Contains(err.Error(), "confirmed already") {
		t.Fatalf("a confirmed email: %v", err)
	}
}

func TestAccountPasswordReset(t *testing.T) {
	const next = "a new long password"
	opt := passwordResetOptions{Email: "person@example.com", TwoStep: "app", CodeStdin: true}
	f := &fakeAccountKeys{twoStep: true}
	ask, _ := answers("111111", next, "222222")
	var out, status bytes.Buffer
	if err := runAccountPasswordReset(f, opt, ask, &out, &status); err != nil {
		t.Fatal(err)
	}
	if len(f.calls) != 0 || len(f.resets) != 2 {
		t.Fatalf("calls = %v, resets = %d; want no new code and a second try", f.calls, len(f.resets))
	}
	if last := f.resets[1]; last.Code != "111111" || last.Password != next || last.MFAMethod != "totp" || last.MFACode != "222222" {
		t.Fatal("the second try does not carry the second step")
	}
	keepsSecrets(t, out.String()+status.String(), next, "111111", "222222")

	// The email step is the code that was typed already.
	f, opt.TwoStep = &fakeAccountKeys{twoStep: true}, "email"
	ask, asked := answers("111111", next)
	if err := runAccountPasswordReset(f, opt, ask, &out, &status); err != nil || len(*asked) != 2 || f.resets[1].MFAMethod != "email" {
		t.Fatalf("email step: err = %v, asked = %q", err, *asked)
	}

	// Without a terminal the command only sends the code.
	f, opt.CodeStdin = &fakeAccountKeys{}, false
	if err := runAccountPasswordReset(f, opt, nil, &out, &status); err != nil || strings.Join(f.calls, ",") != "reset-code" || len(f.resets) != 0 {
		t.Fatalf("err = %v, calls = %v, resets = %d", err, f.calls, len(f.resets))
	}
	opt.TwoStep = "device"
	if err := runAccountPasswordReset(f, opt, nil, &out, &status); err == nil {
		t.Fatal("--two-step device was accepted")
	}
}

func TestAccountUnlockWays(t *testing.T) {
	tapPollInterval = 0
	for _, c := range []struct{ with, want string }{
		{"password", "unlock-password the secret"},
		{"recovery-key", "unlock-recovery the secret"},
	} {
		f := &fakeAccountKeys{locked: "device_copy_missing"}
		ask, _ := answers("the secret")
		var out bytes.Buffer
		if err := runAccountUnlock(f, c.with, ask, &out, io.Discard); err != nil || strings.Join(f.calls, ",") != c.want || f.passes != 1 {
			t.Fatalf("%s: err = %v, calls = %v, passes = %d", c.with, err, f.calls, f.passes)
		}
		keepsSecrets(t, out.String(), "the secret")
		if err := runAccountUnlock(f, c.with, nil, &out, io.Discard); err == nil || !strings.Contains(err.Error(), "--secret-stdin") {
			t.Fatalf("%s without a terminal: %v", c.with, err)
		}
	}

	// A lost connection does not end the wait for the other device.
	f := &fakeAccountKeys{
		locked:   "device_copy_missing",
		statErrs: []error{account.Fail("network_error")},
		statuses: []account.ApprovalStatusResult{{Status: "pending"}, {Status: "approved", BundleOpen: true}},
	}
	var out, status bytes.Buffer
	if err := runAccountUnlock(f, "device", nil, &out, &status); err != nil || !strings.Contains(status.String(), "42") {
		t.Fatalf("device: err = %v, status = %q", err, status.String())
	}
	for _, end := range []string{"denied", "expired"} {
		f.statuses = []account.ApprovalStatusResult{{Status: end}}
		if err := runAccountUnlock(f, "device", nil, &out, &status); err == nil {
			t.Fatalf("%s opened the keys", end)
		}
	}

	if err := runAccountUnlock(f, "", nil, &out, &status); err == nil || !strings.Contains(err.Error(), "--with device") {
		t.Fatalf("no way given: %v", err)
	}
	// Keys this computer can open need nothing else.
	f = &fakeAccountKeys{}
	if err := runAccountUnlock(f, "password", nil, &out, &status); err != nil || len(f.calls) != 0 {
		t.Fatalf("open keys: err = %v, calls = %v", err, f.calls)
	}
}

func TestAccountStartOver(t *testing.T) {
	opt := startOverOptions{TwoStep: "app", CodeStdin: true}
	var out, status bytes.Buffer
	f := &fakeAccountKeys{locked: "device_copy_missing", twoStep: true}
	ask, _ := answers("111111", "222222")
	if err := runAccountStartOver(f, opt, ask, &out, &status); err == nil || !strings.Contains(err.Error(), "--yes") || len(f.starts) != 0 {
		t.Fatalf("without --yes: err = %v, starts = %d", err, len(f.starts))
	}
	opt.Yes = true
	var err error
	stderr := captureStderrOf(t, func() { err = runAccountStartOver(f, opt, ask, &out, &status) })
	if err != nil || len(f.starts) != 2 || f.starts[1] != (account.StartOverInput{Code: "111111", MFAMethod: "totp", MFACode: "222222"}) {
		t.Fatalf("err = %v, starts = %d", err, len(f.starts))
	}
	if strings.Count(stderr, testRecoveryKey) != 1 {
		t.Fatal("the new recovery key is not shown once")
	}
	keepsSecrets(t, out.String()+status.String(), "111111", "222222")

	f, opt.CodeStdin = &fakeAccountKeys{locked: "device_copy_missing"}, false
	if err := runAccountStartOver(f, opt, nil, &out, &status); err != nil || strings.Join(f.calls, ",") != "start-over-code" || len(f.starts) != 0 {
		t.Fatalf("without a terminal: err = %v, calls = %v", err, f.calls)
	}
	// Keys that open here are never replaced.
	f = &fakeAccountKeys{}
	mustAccountErr(t, runAccountStartOver(f, opt, nil, &out, &status), "start_over_not_needed")
	if len(f.calls)+len(f.starts) != 0 {
		t.Fatalf("calls = %v", f.calls)
	}
}

func TestAccountRecoveryKeyAndDeviceName(t *testing.T) {
	f := &fakeAccountKeys{}
	var out bytes.Buffer
	if err := runAccountRecoveryRenew(f, false, &out); err == nil || len(f.calls) != 0 {
		t.Fatalf("renewed without --yes: %v", err)
	}
	var err error
	stderr := captureStderrOf(t, func() { err = runAccountRecoveryRenew(f, true, &out) })
	if err != nil || strings.Count(stderr, testRecoveryKey) != 1 {
		t.Fatalf("renew: %v", err)
	}
	ask, _ := answers("an old key")
	if err := runAccountRecoveryTryOld(f, ask, &out); err != nil || f.calls[1] != "try-old an old key" {
		t.Fatalf("try-old: err = %v, calls = %v", err, f.calls)
	}
	keepsSecrets(t, out.String(), "an old key")
	if err := runAccountDeviceRename(f, "abcdef01", "Attic", &out); err != nil || f.calls[2] != "rename abcdef0123456789 Attic" {
		t.Fatalf("rename: err = %v, calls = %v", err, f.calls)
	}
}

// captureStderrOf runs fn and returns what it wrote to stderr.
func captureStderrOf(t *testing.T, fn func()) string {
	t.Helper()
	r, w, err := os.Pipe()
	if err != nil {
		t.Fatal(err)
	}
	old := os.Stderr
	os.Stderr = w
	fn()
	os.Stderr = old
	w.Close()
	text, err := io.ReadAll(r)
	if err != nil {
		t.Fatal(err)
	}
	return string(text)
}
