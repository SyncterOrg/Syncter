package account

import (
	"bytes"
	"encoding/base64"
	"encoding/json"
	"path/filepath"
	"regexp"
	"strings"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/vault"
)

const (
	testPassword = "correct horse battery staple"
)

// testVaultKey opens every vault made in these tests.
var testVaultKey = bytes.Repeat([]byte{7}, 32)

// newTestDevice makes a service on a fresh vault in a temporary folder.
func newTestDevice(t *testing.T, f *fakeServer) (*Service, *vault.Vault) {
	t.Helper()
	path := filepath.Join(t.TempDir(), "syncter-vault.json")
	v, err := vault.CreateWithKey(path, testVaultKey, testVaultKey, nil)
	if err != nil {
		t.Fatalf("create vault: %v", err)
	}
	s := NewService(v)
	s.retryEvery = 5 * time.Millisecond
	s.retryFor = 2 * time.Second
	_ = f
	return s, v
}

func mustErr(t *testing.T, err error, code string) {
	t.Helper()
	if err == nil {
		t.Fatalf("want error %q, got nil", code)
	}
	if got := codeOf(err); got != code {
		t.Fatalf("error code = %q (%v), want %q", got, err, code)
	}
}

func mustOK(t *testing.T, err error) {
	t.Helper()
	if err != nil {
		t.Fatalf("unexpected error: %v", err)
	}
}

// signUpAndSetup signs up on s and confirms the email. It returns the recovery
// key shown at setup.
func signUpAndSetup(t *testing.T, f *fakeServer, s *Service, email string) string {
	t.Helper()
	res, err := s.SignUp(SignUpInput{Email: email, Password: testPassword, DeviceName: "Test Mac", Platform: "macos", ServerURL: f.url()})
	mustOK(t, err)
	if !res.EmailCodeSent || res.Email != email || res.EmailVerified {
		t.Fatalf("sign-up result = %+v", res)
	}
	conf, err := s.ConfirmEmail(fakeSignUpCode)
	mustOK(t, err)
	if !conf.EmailVerified || !conf.SetupDone || conf.RecoveryKey == "" {
		t.Fatalf("confirm result = %+v", conf)
	}
	return conf.RecoveryKey
}

// signInPassword signs a new device in with the password.
func signInPassword(t *testing.T, f *fakeServer, s *Service, email string) SignInResult {
	t.Helper()
	res, err := s.SignIn(SignInInput{Email: email, Password: testPassword, DeviceName: "Test Phone", Platform: "android", ServerURL: f.url()})
	mustOK(t, err)
	return res
}

func boolPtr(v bool) *bool { return &v }

func TestSignUpConfirmSetsUpCopies(t *testing.T) {
	f := newFakeServer(t)
	s, _ := newTestDevice(t, f)
	const email = "person@example.com"
	recovery := signUpAndSetup(t, f, s, email)

	if !regexp.MustCompile(`^([2-9A-HJ-KM-NP-TV-Z]{4}-){7}[2-9A-HJ-KM-NP-TV-Z]{4}$`).MatchString(recovery) {
		t.Fatalf("recovery key format = %q", recovery)
	}
	st, err := s.Status()
	mustOK(t, err)
	if !st.SignedIn || !st.EmailVerified || st.SetupPending || !st.BundleOpen || st.Email != email {
		t.Fatalf("status after setup = %+v", st)
	}
	f.mu.Lock()
	copies := f.users[email].copies
	f.mu.Unlock()
	for _, k := range []string{"password|", "recovery|", "device|" + st.DeviceID} {
		if _, ok := copies[k]; !ok {
			t.Errorf("copy %q missing on server", k)
		}
	}

	// A second confirm finishes nothing and shows no new recovery key.
	again, err := s.ConfirmEmail(fakeSignUpCode)
	mustOK(t, err)
	if !again.SetupDone || again.RecoveryKey != "" {
		t.Fatalf("second confirm = %+v", again)
	}
}

func TestSignUpErrors(t *testing.T) {
	f := newFakeServer(t)
	s, _ := newTestDevice(t, f)
	signUpAndSetup(t, f, s, "taken@example.com")

	other, _ := newTestDevice(t, f)
	_, err := other.SignUp(SignUpInput{Email: "taken@example.com", Password: testPassword, DeviceName: "Phone", ServerURL: f.url()})
	mustErr(t, err, "email_taken")
	if err.Error() != "This email already has an account. Sign in instead." {
		t.Errorf("email_taken message = %q", err.Error())
	}
	_, err = other.SignUp(SignUpInput{Email: "new@example.com", Password: "short", DeviceName: "Phone", ServerURL: f.url()})
	mustErr(t, err, "password_too_short")
	_, err = other.SignUp(SignUpInput{Email: "no-at-sign", Password: testPassword, DeviceName: "Phone", ServerURL: f.url()})
	mustErr(t, err, "email_invalid")
	_, err = other.SignUp(SignUpInput{Email: "new@example.com", Password: testPassword, DeviceName: "   ", ServerURL: f.url()})
	mustErr(t, err, "device_name_invalid")
	_, err = other.SignUp(SignUpInput{Email: "new@example.com", Password: testPassword, DeviceName: "Phone", ServerURL: "ftp://x"})
	mustErr(t, err, "server_url_invalid")
}

func TestSignInOnSecondDeviceByPassword(t *testing.T) {
	f := newFakeServer(t)
	a, _ := newTestDevice(t, f)
	const email = "two@example.com"
	signUpAndSetup(t, f, a, email)
	aBundle, err := a.Bundle()
	mustOK(t, err)

	b, _ := newTestDevice(t, f)
	res := signInPassword(t, f, b, email)
	if res.Status != "signed_in" || res.BundleOpen == nil || !*res.BundleOpen {
		t.Fatalf("sign-in result = %+v", res)
	}
	bBundle, err := b.Bundle()
	mustOK(t, err)
	if bBundle.Account != aBundle.Account {
		t.Fatalf("second device sees a different account key pair")
	}

	// Unlock after a lock uses this device's device copy once the cached key is gone.
	st, err := b.loadState()
	mustOK(t, err)
	st.BundleKey = nil
	mustOK(t, b.saveState(st))
	b.Lock()
	mustOK(t, b.Unlock())
	if !b.BundleOpen() {
		t.Fatal("bundle not open after unlock with device copy")
	}

	// Refresh stays valid: the access token is dropped, then Unlock uses the refresh.
	b.access = ""
	b.accessExp = 0
	b.Lock()
	mustOK(t, b.Unlock())
	if _, err := b.RefreshSession(); err != nil {
		t.Fatalf("refresh: %v", err)
	}

	_, err = b.SignIn(SignInInput{Email: email, Password: testPassword, DeviceName: "Phone", ServerURL: f.url()})
	mustErr(t, err, "already_signed_in")
}

func TestSignInWrongPassword(t *testing.T) {
	f := newFakeServer(t)
	a, _ := newTestDevice(t, f)
	signUpAndSetup(t, f, a, "wrong@example.com")

	b, _ := newTestDevice(t, f)
	_, err := b.SignIn(SignInInput{Email: "wrong@example.com", Password: "not the password at all", DeviceName: "Phone", ServerURL: f.url()})
	mustErr(t, err, "invalid_credentials")
	st, err := b.Status()
	mustOK(t, err)
	if st.SignedIn {
		t.Fatal("wrong password left a session")
	}
}

func TestUnlockWithPasswordWrongAndRight(t *testing.T) {
	f := newFakeServer(t)
	a, _ := newTestDevice(t, f)
	const email = "pw@example.com"
	signUpAndSetup(t, f, a, email)
	a.Lock()
	mustErr(t, a.UnlockWithPassword("this is the wrong password"), "password_wrong")
	mustOK(t, a.UnlockWithPassword(testPassword))
	if !a.BundleOpen() {
		t.Fatal("bundle not open after password unlock")
	}
}

func TestSignInByApprovalRightAndWrongNumber(t *testing.T) {
	f := newFakeServer(t)
	a, _ := newTestDevice(t, f)
	const email = "approve@example.com"
	signUpAndSetup(t, f, a, email)
	f.dropCopy(email, "password") // a social account: no password copy

	b, _ := newTestDevice(t, f)
	res := signInPassword(t, f, b, email)
	if res.BundleOpen == nil || *res.BundleOpen {
		t.Fatalf("bundle opened without a password copy: %+v", res)
	}

	req, err := b.RequestApproval()
	mustOK(t, err)
	if len(req.Number) != 2 {
		t.Fatalf("number = %q", req.Number)
	}

	list, err := a.ApprovalList()
	mustOK(t, err)
	if len(list) != 1 || len(list[0].Numbers) != 3 {
		t.Fatalf("approval list = %+v", list)
	}
	raw, _ := json.Marshal(list)
	if strings.Contains(string(raw), "deviceId") || strings.Contains(string(raw), "wrappingPublicKey") {
		t.Fatal("approval list exposes the new device's keys or id")
	}
	var wrong string
	for _, n := range list[0].Numbers {
		if n != req.Number {
			wrong = n
			break
		}
	}
	got, err := a.ApprovalRespond(list[0].ID, wrong, false)
	mustOK(t, err)
	if got != "denied" {
		t.Fatalf("wrong number status = %q", got)
	}
	st, err := b.ApprovalStatus(req.ApprovalID)
	mustOK(t, err)
	if st.Status != "denied" || st.BundleOpen {
		t.Fatalf("after wrong number: %+v", st)
	}

	// "Request again" replaces the request, then the right number approves.
	req2, err := b.RequestApproval()
	mustOK(t, err)
	list, err = a.ApprovalList()
	mustOK(t, err)
	if len(list) != 1 {
		t.Fatalf("approval list after request again = %+v", list)
	}
	got, err = a.ApprovalRespond(list[0].ID, req2.Number, false)
	mustOK(t, err)
	if got != "approved" {
		t.Fatalf("right number status = %q", got)
	}
	st, err = b.ApprovalStatus(req2.ApprovalID)
	mustOK(t, err)
	if st.Status != "approved" || !st.BundleOpen {
		t.Fatalf("after right number: %+v", st)
	}
}

func TestApprovalNeedsOpenBundleAndNumberShape(t *testing.T) {
	f := newFakeServer(t)
	a, _ := newTestDevice(t, f)
	const email = "locked@example.com"
	signUpAndSetup(t, f, a, email)
	f.dropCopy(email, "password")
	b, _ := newTestDevice(t, f)
	signInPassword(t, f, b, email)
	req, err := b.RequestApproval()
	mustOK(t, err)
	list, err := a.ApprovalList()
	mustOK(t, err)

	a.Lock()
	_, err = a.ApprovalRespond(list[0].ID, req.Number, false)
	mustErr(t, err, "bundle_locked")
	mustOK(t, a.Unlock())
	_, err = a.ApprovalRespond(list[0].ID, "1", false)
	mustErr(t, err, "number_invalid")
	_, err = a.ApprovalRespond("apr-missing", req.Number, false)
	mustErr(t, err, "approval_not_found")
}

func TestSignInByRecoveryKey(t *testing.T) {
	f := newFakeServer(t)
	a, _ := newTestDevice(t, f)
	const email = "recover@example.com"
	recovery := signUpAndSetup(t, f, a, email)
	f.dropCopy(email, "password")

	b, _ := newTestDevice(t, f)
	res := signInPassword(t, f, b, email)
	if res.BundleOpen == nil || *res.BundleOpen {
		t.Fatalf("bundle opened without a password copy: %+v", res)
	}

	// The recovery key is accepted in any case, with spaces or dashes removed.
	typed := strings.ToLower(strings.ReplaceAll(recovery, "-", " "))
	mustErr(t, b.UnlockWithRecoveryKey("23456789ABCDEFGHJKMNPQRSTUVWXYZ2"), "recovery_key_wrong")
	mustErr(t, b.UnlockWithRecoveryKey("0000-0000-0000-0000-0000-0000-0000-0000"), "recovery_key_invalid")
	mustOK(t, b.UnlockWithRecoveryKey(typed))
	if !b.BundleOpen() {
		t.Fatal("bundle not open after recovery key")
	}
}

func TestRefreshRetriesTransientFailures(t *testing.T) {
	f := newFakeServer(t)
	a, _ := newTestDevice(t, f)
	const email = "retry@example.com"
	signUpAndSetup(t, f, a, email)

	// Server down for two attempts, then back.
	f.mu.Lock()
	f.refreshFails = 2
	f.mu.Unlock()
	_, err := a.RefreshSession()
	mustOK(t, err)

	// The reply is lost after the rotation. The retry uses the old token,
	// which the server still accepts inside its window of one minute.
	f.mu.Lock()
	f.refreshLost = 1
	f.mu.Unlock()
	exp, err := a.RefreshSession()
	mustOK(t, err)
	if exp <= time.Now().Unix() {
		t.Fatalf("access token expiry = %d", exp)
	}
	st, err := a.Status()
	mustOK(t, err)
	if !st.SignedIn {
		t.Fatal("retry ended the session")
	}
}

func TestReplayedRefreshAfterAMinuteEndsSession(t *testing.T) {
	f := newFakeServer(t)
	a, _ := newTestDevice(t, f)
	const email = "replay@example.com"
	signUpAndSetup(t, f, a, email)

	before, err := a.loadState()
	mustOK(t, err)
	oldToken := before.RefreshToken
	_, err = a.RefreshSession()
	mustOK(t, err)

	// The old token is presented 61 s later: the server ends the session.
	f.mu.Lock()
	clock := f.now
	f.now = func() time.Time { return clock().Add(61 * time.Second) }
	f.mu.Unlock()
	st, err := a.loadState()
	mustOK(t, err)
	st.RefreshToken = oldToken
	mustOK(t, a.saveState(st))

	_, err = a.RefreshSession()
	mustErr(t, err, "session_ended")
	status, err := a.Status()
	mustOK(t, err)
	if !status.SignedIn || !status.SessionExpired {
		t.Fatalf("status after a reused refresh token = %+v, want an expired session with the account kept", status)
	}
}

func TestSelfSignOutClearsKeys(t *testing.T) {
	f := newFakeServer(t)
	a, v := newTestDevice(t, f)
	signUpAndSetup(t, f, a, "out@example.com")

	serverSignedOut, err := a.SignOutThisDevice()
	mustOK(t, err)
	if !serverSignedOut {
		t.Fatal("server did not confirm the sign-out")
	}
	if _, ok := v.Setting(settingKey); ok {
		t.Fatal("account setting still in the vault")
	}
	st, err := a.Status()
	mustOK(t, err)
	if st.SignedIn || st.BundleOpen || st.SetupPending {
		t.Fatalf("status after sign-out = %+v", st)
	}
	_, err = a.ListDevices()
	mustErr(t, err, "not_signed_in")
}

func TestSignOutEvenWhenServerFails(t *testing.T) {
	f := newFakeServer(t)
	a, v := newTestDevice(t, f)
	signUpAndSetup(t, f, a, "offline@example.com")
	st, err := a.loadState()
	mustOK(t, err)
	st.ServerURL = "http://127.0.0.1:1" // nothing listens here
	mustOK(t, a.saveState(st))
	a.http.Timeout = time.Second

	serverSignedOut, err := a.SignOutThisDevice()
	mustOK(t, err)
	if serverSignedOut {
		t.Fatal("server confirmed without a server")
	}
	if _, ok := v.Setting(settingKey); ok {
		t.Fatal("local keys kept after a failed server sign-out")
	}
}

func TestMFASignInWithWrongThenRightCode(t *testing.T) {
	f := newFakeServer(t)
	a, _ := newTestDevice(t, f)
	const email = "mfa@example.com"
	signUpAndSetup(t, f, a, email)
	f.mu.Lock()
	f.users[email].mfaOn = true
	f.mu.Unlock()

	b, _ := newTestDevice(t, f)
	res, err := b.SignIn(SignInInput{Email: email, Password: testPassword, DeviceName: "Phone", ServerURL: f.url()})
	mustOK(t, err)
	if res.Status != "mfa_required" || len(res.Methods) == 0 || res.ExpiresIn != 300 {
		t.Fatalf("mfa result = %+v", res)
	}
	_, err = b.SignInMFA("000000", "")
	mustErr(t, err, "invalid_code")
	st, err := b.Status()
	mustOK(t, err)
	if !st.MFAPending {
		t.Fatal("wrong code ended the MFA step")
	}
	done, err := b.SignInMFA(fakeMFACode, "totp")
	mustOK(t, err)
	if done.Status != "signed_in" || done.BundleOpen == nil || !*done.BundleOpen {
		t.Fatalf("mfa done = %+v", done)
	}
	_, err = b.SignInMFA(fakeMFACode, "")
	mustErr(t, err, "no_mfa_pending")
}

func TestRenameAndSignOutAnotherDevice(t *testing.T) {
	f := newFakeServer(t)
	a, _ := newTestDevice(t, f)
	const email = "devices@example.com"
	signUpAndSetup(t, f, a, email)
	b, _ := newTestDevice(t, f)
	signInPassword(t, f, b, email)

	list, err := a.ListDevices()
	mustOK(t, err)
	if len(list) != 2 {
		t.Fatalf("devices = %+v", list)
	}
	var bID string
	for _, d := range list {
		if !d.Current {
			bID = d.ID
		}
	}
	renamed, err := a.RenameDevice(bID, "  Work tablet ")
	mustOK(t, err)
	if renamed.Name != "Work tablet" {
		t.Fatalf("renamed = %q", renamed.Name)
	}
	_, err = a.RenameDevice(bID, "")
	mustErr(t, err, "device_name_invalid")

	signedOut, err := a.SignOutDevice(bID)
	mustOK(t, err)
	if signedOut != bID {
		t.Fatalf("signed out %q, want %q", signedOut, bID)
	}
	wipedNow := make(chan struct{})
	b.SetOnWiped(func() { close(wipedNow) })
	_, err = b.ListDevices()
	mustErr(t, err, "device_wipe_required")
	select {
	case <-wipedNow:
	case <-time.After(5 * time.Second):
		t.Fatal("nothing was told that the keys are gone")
	}
	st, err := b.Status()
	mustOK(t, err)
	if st.SignedIn {
		t.Fatal("wiped device kept its session")
	}
}

func TestTamperedBundleIsDetected(t *testing.T) {
	f := newFakeServer(t)
	a, _ := newTestDevice(t, f)
	const email = "tamper@example.com"
	signUpAndSetup(t, f, a, email)

	f.mu.Lock()
	bundle := f.users[email].bundle
	raw, err := base64.StdEncoding.DecodeString(bundle.ciphertext)
	mustOK(t, err)
	raw[len(raw)/2] ^= 0x01
	bundle.ciphertext = base64.StdEncoding.EncodeToString(raw)
	f.mu.Unlock()

	a.Lock()
	st, err := a.loadState()
	mustOK(t, err)
	st.BundleKey = nil
	mustOK(t, a.saveState(st))
	mustErr(t, a.Unlock(), "bundle_tampered")
}

func TestDerivedKeysDifferAndFollowPassword(t *testing.T) {
	kdf, err := signUpKDF()
	mustOK(t, err)
	signIn, copyKey, err := derivePasswordKeys(testPassword, kdf)
	mustOK(t, err)
	if string(signIn) == string(copyKey) {
		t.Fatal("sign-in key equals the password copy key")
	}
	signIn2, copyKey2, err := derivePasswordKeys(testPassword, kdf)
	mustOK(t, err)
	if string(signIn) != string(signIn2) || string(copyKey) != string(copyKey2) {
		t.Fatal("derivation is not deterministic")
	}
	other, _, err := derivePasswordKeys(testPassword+"!", kdf)
	mustOK(t, err)
	if string(other) == string(signIn) {
		t.Fatal("a different password gives the same sign-in key")
	}
	weak := kdf
	weak.MemoryKiB = 1024
	_, _, err = derivePasswordKeys(testPassword, weak)
	mustErr(t, err, "kdf_invalid")
}

func TestRecoveryKeyFormatAndParsing(t *testing.T) {
	display, normalized, err := newRecoveryKey()
	mustOK(t, err)
	if len(strings.Split(display, "-")) != 8 || len(normalized) != 32 {
		t.Fatalf("display %q", display)
	}
	back, err := parseRecoveryKey(display)
	mustOK(t, err)
	if string(back) != string(normalized) {
		t.Fatal("parse does not invert display")
	}
	for _, bad := range []string{"0", "O", "1", "I", "L"} {
		mustErr(t, errOf(parseRecoveryKey(strings.Repeat(bad, 32))), "recovery_key_invalid")
	}
	mustErr(t, errOf(parseRecoveryKey(display[:len(display)-1])), "recovery_key_invalid")
	seen := map[string]bool{}
	for i := 0; i < 200; i++ {
		d, _, err := newRecoveryKey()
		mustOK(t, err)
		if seen[d] {
			t.Fatal("duplicate recovery key")
		}
		seen[d] = true
	}
}

func errOf[T any](_ T, err error) error { return err }

func TestSealedValuesRejectWrongKeyAndAAD(t *testing.T) {
	key := make([]byte, 32)
	for i := range key {
		key[i] = byte(i)
	}
	sealed, err := sealAEAD(key, aadPasswordCopy, []byte("bundle key"))
	mustOK(t, err)
	plain, err := openAEAD(key, aadPasswordCopy, sealed)
	mustOK(t, err)
	if string(plain) != "bundle key" {
		t.Fatal("round trip failed")
	}
	_, err = openAEAD(key, aadRecoveryCopy, sealed)
	mustErr(t, err, "open_failed")

	k, err := newDeviceKeys()
	mustOK(t, err)
	box, err := sealForDevice(k.WrappingPublicKey, key)
	mustOK(t, err)
	got, err := openFromDevice(k.WrappingPrivateKey, box)
	mustOK(t, err)
	if string(got) != string(key) {
		t.Fatal("device seal round trip failed")
	}
	other, err := newDeviceKeys()
	mustOK(t, err)
	_, err = openFromDevice(other.WrappingPrivateKey, box)
	mustErr(t, err, "open_failed")
}

func TestBundleVersionRefused(t *testing.T) {
	key := make([]byte, 32)
	b, err := newBundle()
	mustOK(t, err)
	b.Version = bundleVersion + 1
	sealed, err := encodeBundle(key, b)
	mustOK(t, err)
	_, err = decodeBundle(key, sealed)
	mustErr(t, err, "bundle_version_unsupported")
}

func TestBundleTypedUpdateWithCompareAndSet(t *testing.T) {
	f := newFakeServer(t)
	a, _ := newTestDevice(t, f)
	const email = "bundle@example.com"
	signUpAndSetup(t, f, a, email)

	mustOK(t, a.UpdateBundle(func(b *Bundle) error {
		putBackupKey(b, "backup-1", "restic password")
		b.TeamKeys["ws-1"] = base64.StdEncoding.EncodeToString(make([]byte, 32))
		return nil
	}))
	got, err := a.Bundle()
	mustOK(t, err)
	if backupKeyOf(got, "backup-1") != "restic password" || len(got.TeamKeys) != 1 {
		t.Fatalf("bundle after update = %+v", got)
	}
	f.mu.Lock()
	gen := f.users[email].bundle.gen
	f.mu.Unlock()
	if gen != 2 {
		t.Fatalf("generation = %d, want 2", gen)
	}

	// The server generation moved on: the update reads it again before writing.
	f.mu.Lock()
	f.users[email].bundle.gen = 5
	f.mu.Unlock()
	mustOK(t, a.UpdateBundle(func(b *Bundle) error {
		putBackupKey(b, "backup-2", "second")
		return nil
	}))
}

// TestNoSecretInOutputs scans the JSON of every non-secret result for the
// keys and passwords this device holds.
func TestNoSecretInOutputs(t *testing.T) {
	f := newFakeServer(t)
	a, _ := newTestDevice(t, f)
	const email = "secrets@example.com"
	signUpAndSetup(t, f, a, email)
	f.mu.Lock()
	kdf := f.users[email].kdf
	f.mu.Unlock()
	signIn, copyKey, err := derivePasswordKeys(testPassword, kdf)
	mustOK(t, err)

	st, err := a.loadState()
	mustOK(t, err)
	secrets := []string{
		testPassword, b64(testVaultKey),
		b64(signIn), b64(copyKey), b64(st.BundleKey),
		b64(st.SigningPrivateKey), b64(st.WrappingPrivateKey), st.RefreshToken,
	}
	a.mu.Lock()
	secrets = append(secrets, a.access)
	a.mu.Unlock()

	status, err := a.Status()
	mustOK(t, err)
	devices, err := a.ListDevices()
	mustOK(t, err)
	b, _ := newTestDevice(t, f)
	f.dropCopy(email, "password")
	signIn2 := signInPassword(t, f, b, email)
	req, err := b.RequestApproval()
	mustOK(t, err)
	list, err := a.ApprovalList()
	mustOK(t, err)
	approved := ApprovalStatusResult{}
	for _, v := range []any{status, devices, signIn2, req, list, approved} {
		raw, err := json.Marshal(v)
		mustOK(t, err)
		for _, s := range secrets {
			if s != "" && strings.Contains(string(raw), s) {
				t.Fatalf("output %s contains a secret", raw)
			}
		}
	}
}

func TestUnreachableServerIsNetworkError(t *testing.T) {
	f := newFakeServer(t)
	s, _ := newTestDevice(t, f)
	s.http.Timeout = 2 * time.Second
	_, err := s.SignUp(SignUpInput{Email: "net@example.com", Password: testPassword, DeviceName: "Phone", ServerURL: "http://127.0.0.1:1"})
	mustErr(t, err, "network_error")
	if err.Error() != "Could not reach Syncter. Check your connection." {
		t.Errorf("network message = %q", err.Error())
	}
}
