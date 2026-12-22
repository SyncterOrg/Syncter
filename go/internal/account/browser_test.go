package account

import (
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"sync"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/vault"
)

// browserStub answers the browser sign-in endpoints of the server. Each start
// makes a new state; a complete needs the state of the sign-in in progress and
// the code "good". It never signs anyone in: a passing complete asks for a
// two-step code, which keeps the test to the sign-in state.
type browserStub struct {
	srv *httptest.Server
	mu  sync.Mutex

	starts    int
	state     string
	lastStart map[string]any
	completes []map[string]any
}

func newBrowserStub(t *testing.T) *browserStub {
	t.Helper()
	b := &browserStub{}
	mux := http.NewServeMux()
	mux.HandleFunc("GET /api/v1/accounts/social/providers", func(w http.ResponseWriter, r *http.Request) {
		writeStubJSON(w, map[string]any{"providers": []string{"google"}})
	})
	mux.HandleFunc("POST /api/v1/accounts/social/start", b.start)
	mux.HandleFunc("POST /api/v1/accounts/sso/start", b.start)
	mux.HandleFunc("POST /api/v1/accounts/social/complete", b.complete)
	mux.HandleFunc("POST /api/v1/accounts/sso/complete", b.complete)
	b.srv = httptest.NewServer(mux)
	t.Cleanup(b.srv.Close)
	return b
}

func writeStubJSON(w http.ResponseWriter, payload any) {
	w.Header().Set("Content-Type", "application/json")
	_ = json.NewEncoder(w).Encode(payload)
}

func (b *browserStub) start(w http.ResponseWriter, r *http.Request) {
	var body map[string]any
	_ = json.NewDecoder(r.Body).Decode(&body)
	b.mu.Lock()
	defer b.mu.Unlock()
	b.starts++
	b.lastStart = body
	b.state = fmt.Sprintf("state-secret-%d-%s", b.starts, strings.Repeat("x", 20))
	writeStubJSON(w, map[string]any{
		"state":            b.state,
		"authorizationUrl": "https://provider.example/authorize?state=" + b.state,
		"expiresIn":        600,
	})
}

func (b *browserStub) complete(w http.ResponseWriter, r *http.Request) {
	var body map[string]any
	_ = json.NewDecoder(r.Body).Decode(&body)
	b.mu.Lock()
	defer b.mu.Unlock()
	b.completes = append(b.completes, body)
	if body["state"] != b.state || body["code"] != "good" {
		w.Header().Set("Content-Type", "application/json")
		w.WriteHeader(http.StatusBadRequest)
		writeStubJSON(w, map[string]any{"error": "This sign-in is unknown or already used.", "code": "social_state_invalid"})
		return
	}
	writeStubJSON(w, map[string]any{"mfaRequired": true, "challengeToken": "challenge", "methods": []string{"totp"}, "expiresIn": 300})
}

// completeCount is the number of complete calls the server has seen.
func (b *browserStub) completeCount() int {
	b.mu.Lock()
	defer b.mu.Unlock()
	return len(b.completes)
}

// stateSent is the state the server last returned from start.
func (b *browserStub) stateSent() string {
	b.mu.Lock()
	defer b.mu.Unlock()
	return b.state
}

func newBrowserTestService(t *testing.T, serverURL string) *Service {
	t.Helper()
	v, err := vault.CreateWithKey(filepath.Join(t.TempDir(), "vault.json"), testVaultKey, testVaultKey, nil)
	if err != nil {
		t.Fatalf("create vault: %v", err)
	}
	s := NewService(v)
	s.lookupHost = func(string) ([]string, error) { return []string{"127.0.0.1"}, nil }
	return s
}

// startBrowser starts a Google sign-in on s against the stub.
func startBrowser(t *testing.T, s *Service, root string) BrowserSignInStarted {
	t.Helper()
	res, err := s.BrowserSignInStart(BrowserSignInInput{
		Method: "google", ReturnTo: "http://127.0.0.1:9/callback", DeviceName: "Unit test",
		Platform: "linux", ServerURL: root,
	})
	if err != nil {
		t.Fatalf("start: %v", err)
	}
	return res
}

// TestBrowserStateNeverLeavesTheService checks that the server's state appears
// in no reply, in no account setting and in no error text.
func TestBrowserStateNeverLeavesTheService(t *testing.T) {
	stub := newBrowserStub(t)
	s := newBrowserTestService(t, stub.srv.URL)

	started := startBrowser(t, s, stub.srv.URL)
	state := stub.stateSent()
	// The provider's address carries the state as its own query value, which
	// the browser needs. Nothing else in the reply may carry it.
	out, err := json.Marshal(started)
	if err != nil {
		t.Fatal(err)
	}
	if strings.Contains(strings.Replace(string(out), started.AuthorizationURL, "", 1), state) {
		t.Fatalf("start reply carries the state outside the provider address: %s", out)
	}

	// Finish with a wrong code: the refusal names no state.
	_, err = s.BrowserSignInFinish("wrong", "")
	if err == nil || strings.Contains(err.Error(), state) {
		t.Fatalf("refusal = %v, want an error that names no state", err)
	}

	// Finish with the right code: a two-step wait. Only the code is sent.
	res, err := s.BrowserSignInFinish("good", "")
	if err != nil {
		t.Fatalf("finish: %v", err)
	}
	out, err = json.Marshal(res)
	if err != nil {
		t.Fatal(err)
	}
	if strings.Contains(string(out), state) || res.Status != "mfa_required" {
		t.Fatalf("finish reply = %s, want mfa_required and no state", out)
	}

	// The saved account setting holds no state either. The vault seals the
	// setting; this checks the value before sealing.
	st, err := s.Status()
	if err != nil {
		t.Fatal(err)
	}
	if out, _ := json.Marshal(st); strings.Contains(string(out), state) {
		t.Fatalf("status carries the state: %s", out)
	}
	if raw, ok := s.vaultOrNil().Setting(settingKey); ok {
		if out, _ := json.Marshal(raw); strings.Contains(string(out), state) {
			t.Fatal("account setting carries the state")
		}
	}
	if got := stub.completeCount(); got != 2 {
		t.Fatalf("complete calls = %d, want 2", got)
	}
}

// TestBrowserFinishWithoutStartSendsNothing: no sign-in in progress answers
// no_sign_in and the server is not called.
func TestBrowserFinishWithoutStartSendsNothing(t *testing.T) {
	stub := newBrowserStub(t)
	s := newBrowserTestService(t, stub.srv.URL)

	_, err := s.BrowserSignInFinish("good", "")
	if codeOf(err) != "no_sign_in" {
		t.Fatalf("finish with no start = %v, want no_sign_in", err)
	}
	_, err = s.BrowserSignInFinish("", "social_denied")
	if codeOf(err) != "no_sign_in" {
		t.Fatalf("error finish with no start = %v, want no_sign_in", err)
	}
	if got := stub.completeCount(); got != 0 {
		t.Fatalf("complete calls = %d, want 0", got)
	}
}

// TestBrowserNewStartReplacesTheOldOne: the code of an earlier sign-in is
// refused once a newer one starts, and the newer one still finishes.
func TestBrowserNewStartReplacesTheOldOne(t *testing.T) {
	stub := newBrowserStub(t)
	s := newBrowserTestService(t, stub.srv.URL)

	startBrowser(t, s, stub.srv.URL)
	startBrowser(t, s, stub.srv.URL)
	if _, err := s.BrowserSignInFinish("good", ""); err != nil {
		t.Fatalf("finish with the newest start: %v", err)
	}
	if got := stub.completeCount(); got != 1 {
		t.Fatalf("complete calls = %d, want 1", got)
	}
}

// TestBrowserErrorEndsTheSignIn: an error from the browser gives its text and
// ends the sign-in; nothing is sent.
func TestBrowserErrorEndsTheSignIn(t *testing.T) {
	stub := newBrowserStub(t)
	s := newBrowserTestService(t, stub.srv.URL)

	startBrowser(t, s, stub.srv.URL)
	_, err := s.BrowserSignInFinish("", "social_denied")
	if codeOf(err) != "social_denied" || err.Error() != "Social sign-in was cancelled or refused." {
		t.Fatalf("error finish = %v, want social_denied with its text", err)
	}
	_, err = s.BrowserSignInFinish("good", "")
	if codeOf(err) != "no_sign_in" {
		t.Fatalf("finish after the error = %v, want no_sign_in", err)
	}
	if got := stub.completeCount(); got != 0 {
		t.Fatalf("complete calls = %d, want 0", got)
	}
}

// TestBrowserStartRefusesBadInput: an unknown method, a company sign-in with no
// email and a missing return address are refused before anything is sent.
func TestBrowserStartRefusesBadInput(t *testing.T) {
	stub := newBrowserStub(t)
	s := newBrowserTestService(t, stub.srv.URL)
	cases := map[string]BrowserSignInInput{
		"unknown method":   {Method: "myspace", ReturnTo: "http://127.0.0.1:9/callback", DeviceName: "x"},
		"company no email": {Method: "company", ReturnTo: "http://127.0.0.1:9/callback", DeviceName: "x"},
		"no return":        {Method: "google", DeviceName: "x"},
	}
	for name, in := range cases {
		in.ServerURL = stub.srv.URL
		if _, err := s.BrowserSignInStart(in); err == nil {
			t.Fatalf("%s: start succeeded", name)
		}
	}
	if stub.stateSent() != "" {
		t.Fatal("a refused start reached the server")
	}
}

// TestBrowserProvidersEndWithCompany: the providers the server configures come
// first; company sign-in is always offered.
func TestBrowserProvidersEndWithCompany(t *testing.T) {
	stub := newBrowserStub(t)
	s := newBrowserTestService(t, stub.srv.URL)
	got, err := s.BrowserProviders(stub.srv.URL)
	if err != nil {
		t.Fatal(err)
	}
	if strings.Join(got, ",") != "google,company" {
		t.Fatalf("providers = %v", got)
	}
}

// TestBrowserCompanyStartSendsEmailAndReturn: company sign-in starts with the
// email the person typed and the return address, and the email is normalized.
func TestBrowserCompanyStartSendsEmailAndReturn(t *testing.T) {
	stub := newBrowserStub(t)
	s := newBrowserTestService(t, stub.srv.URL)
	if _, err := s.BrowserSignInStart(BrowserSignInInput{
		Method: "company", Email: "  Person@Company.Example ", ReturnTo: "http://127.0.0.1:9/callback",
		DeviceName: "Unit test", ServerURL: stub.srv.URL,
	}); err != nil {
		t.Fatalf("company start: %v", err)
	}
	stub.mu.Lock()
	got := stub.lastStart
	stub.mu.Unlock()
	if got["email"] != "person@company.example" || got["returnTo"] != "http://127.0.0.1:9/callback" {
		t.Fatalf("company start body = %v", got)
	}
	if _, ok := got["provider"]; ok {
		t.Fatalf("company start names a provider: %v", got)
	}
}

// TestInterruptedBrowserSetupFinishesLater: the first sign-in of an account
// without a password stops while its keys are written, once before and once after
// the server stored them. The next pass or unlock opens the keys, this device
// keeps its copy, and the recovery key still has to be saved.
func TestInterruptedBrowserSetupFinishesLater(t *testing.T) {
	cases := map[string]struct {
		breakWrite func(*fakeServer)
		resume     func(*Service) error
	}{
		"refused, then a pass": {func(f *fakeServer) { f.keyWritesFail = 1 }, func(s *Service) error {
			// The fake server has no workspaces, so the pass ends with an error after the keys.
			_, _ = s.Pass()
			return nil
		}},
		"refused, then an unlock": {func(f *fakeServer) { f.keyWritesFail = 1 }, (*Service).Unlock},
		"reply lost":              {func(f *fakeServer) { f.keyWritesLost = 1 }, (*Service).Unlock},
	}
	for name, tc := range cases {
		t.Run(name, func(t *testing.T) {
			f := newFakeServer(t)
			s, _ := newTestDevice(t, f)
			const email = "interrupted@example.com"
			_, err := s.SignUp(SignUpInput{Email: email, Password: testPassword, DeviceName: "Test Mac", Platform: "macos", ServerURL: f.url()})
			mustOK(t, err)
			mustOK(t, s.authed("POST", "/accounts/email/confirm", map[string]string{"code": fakeSignUpCode}, nil))
			st, err := s.loadState()
			mustOK(t, err)
			st.EmailVerified, st.NoPassword, st.PendingPasswordKey, st.PendingKDF = true, true, nil, nil
			mustOK(t, s.saveState(st))

			tc.breakWrite(f)
			if _, _, err := s.openBrowserKeys(st); err == nil {
				t.Fatal("the broken key write gave no error")
			}
			if s.BundleOpen() {
				t.Fatal("keys open after a broken write")
			}

			mustOK(t, tc.resume(s))
			got, err := s.Status()
			mustOK(t, err)
			if !got.BundleOpen || !got.RecoveryKeyUnconfirmed {
				t.Fatalf("status after the resumed set-up = %+v", got)
			}
			if _, ok := f.users[email].copies["device|"+st.DeviceID]; !ok {
				t.Fatalf("this device has no key copy: %v", f.users[email].copies)
			}
			recovery, err := s.RenewRecoveryKey()
			if err != nil || recovery == "" {
				t.Fatalf("new recovery key: %q, %v", recovery, err)
			}
		})
	}
}
