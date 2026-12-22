package account

import (
	"errors"
	"net/http"
	"strings"
	"testing"
)

// hookTransport runs before ahead of every request. An error from it fails the request.
type hookTransport struct {
	before func(*http.Request) error
}

func (h hookTransport) RoundTrip(req *http.Request) (*http.Response, error) {
	if err := h.before(req); err != nil {
		return nil, err
	}
	return http.DefaultTransport.RoundTrip(req)
}

func hookRequests(s *Service, before func(*http.Request) error) {
	s.http = &http.Client{Transport: hookTransport{before}, Timeout: clientTimeout}
}

func isKeys(req *http.Request, method string) bool {
	return req.Method == method && strings.HasSuffix(req.URL.Path, "/accounts/keys")
}

func isPasswordCopy(req *http.Request, method string) bool {
	return req.Method == method && strings.HasSuffix(req.URL.Path, "/copies/password")
}

// accountWithoutKeys makes a confirmed account whose keys were never made.
func accountWithoutKeys(t *testing.T, f *fakeServer, email string) {
	t.Helper()
	s, _ := newTestDevice(t, f)
	_, err := s.SignUp(SignUpInput{Email: email, Password: testPassword, DeviceName: "Mac", Platform: "macos", ServerURL: f.url()})
	mustOK(t, err)
	f.mu.Lock()
	defer f.mu.Unlock()
	f.users[email].verified = true
}

func isOpen(r SignInResult) bool { return r.BundleOpen != nil && *r.BundleOpen }

// Signing in to an account without keys makes them, shows the recovery key and takes
// this device's backups along.
func TestSignInMakesTheFirstKeys(t *testing.T) {
	f := newFakeServer(t)
	const email = "first-keys@example.com"
	accountWithoutKeys(t, f, email)

	a, v := newTestDevice(t, f)
	seedNoAccountKeys(t, v)
	res := signInPassword(t, f, a, email)
	if !isOpen(res) || res.RecoveryKey == "" || res.BackupsMoved != 1 {
		t.Fatalf("sign-in = open %v, recovery key shown %v, moved %d; want open keys, a recovery key and 1 backup",
			isOpen(res), res.RecoveryKey != "", res.BackupsMoved)
	}
	wantKeys(t, a, "backup-1")

	b, _ := newTestDevice(t, f)
	if r := signInPassword(t, f, b, email); !isOpen(r) || r.RecoveryKey != "" {
		t.Fatalf("second device = open %v, recovery key shown %v; want open keys and no new recovery key", isOpen(r), r.RecoveryKey != "")
	}
	wantKeys(t, b, "backup-1")

	f.dropCopy(email, "password")
	c, _ := newTestDevice(t, f)
	signInPassword(t, f, c, email)
	mustOK(t, c.UnlockWithRecoveryKey(res.RecoveryKey))
	wantKeys(t, c, "backup-1")
}

// Two devices make the first keys at the same time. The server takes one bundle; the
// other device opens that one, adds its own backups and shows no recovery key.
func TestTwoDevicesMakeTheFirstKeysAtOnce(t *testing.T) {
	for name, tc := range map[string]struct {
		lateReads int // password copy reads that still find nothing
		open      bool
	}{
		"copy is there":      {0, true},
		"copy comes later":   {2, true},
		"copy after sign-in": {1000, false},
	} {
		t.Run(name, func(t *testing.T) {
			f := newFakeServer(t)
			const email = "race@example.com"
			accountWithoutKeys(t, f, email)
			winner, wv := newTestDevice(t, f)
			seedNoAccountKeys(t, wv)
			loser, lv := newTestDevice(t, f)
			mustOK(t, vaultOnly(lv).PutPassword("backup-2", "pw-2"))

			var won SignInResult
			var held map[string]any
			show := func() {
				f.mu.Lock()
				defer f.mu.Unlock()
				if held != nil {
					f.users[email].copies["password|"] = held
					held = nil
				}
			}
			reads, wrote := 0, false
			hookRequests(loser, func(req *http.Request) error {
				if isKeys(req, http.MethodPut) && !wrote {
					wrote = true
					won = signInPassword(t, f, winner, email)
					f.mu.Lock()
					held = f.users[email].copies["password|"]
					delete(f.users[email].copies, "password|")
					f.mu.Unlock()
				}
				if wrote && isPasswordCopy(req, http.MethodGet) {
					if reads++; reads > tc.lateReads {
						show()
					}
				}
				return nil
			})
			lost := signInPassword(t, f, loser, email)
			if !isOpen(won) || won.RecoveryKey == "" {
				t.Fatal("the first device did not make the keys")
			}
			if isOpen(lost) != tc.open || lost.RecoveryKey != "" {
				t.Fatalf("second device = open %v, recovery key shown %v; want open %v and no recovery key", isOpen(lost), lost.RecoveryKey != "", tc.open)
			}
			if !tc.open {
				hookRequests(loser, func(*http.Request) error { return nil })
				show()
				runPass(loser)
			}
			wantKeys(t, loser, "backup-1", "backup-2")
			wantKeys(t, winner, "backup-1", "backup-2")
			st, err := loser.Status()
			mustOK(t, err)
			if st.RecoveryKeyUnconfirmed {
				t.Fatal("the second device asks for a recovery key it never made")
			}
			f.dropCopy(email, "password")
			c, _ := newTestDevice(t, f)
			signInPassword(t, f, c, email)
			mustOK(t, c.UnlockWithRecoveryKey(won.RecoveryKey))
		})
	}
}

// Only the server's own "no keys" makes new ones. Any other answer leaves the account's
// keys alone.
func TestSignInMakesNoKeysWithoutTheServersAnswer(t *testing.T) {
	f := newFakeServer(t)
	const email = "no-answer@example.com"
	a, _ := newTestDevice(t, f)
	signUpAndSetup(t, f, a, email)
	addKey(t, a, "backup-1", "k1")

	b, _ := newTestDevice(t, f)
	hookRequests(b, func(req *http.Request) error {
		if isKeys(req, http.MethodPut) {
			t.Error("the device sent a new bundle")
		}
		if isKeys(req, http.MethodGet) {
			return errors.New("connection lost")
		}
		return nil
	})
	if r := signInPassword(t, f, b, email); isOpen(r) || r.RecoveryKey != "" {
		t.Fatalf("sign-in = open %v, recovery key shown %v; want closed keys and no recovery key", isOpen(r), r.RecoveryKey != "")
	}
	hookRequests(b, func(*http.Request) error { return nil })
	mustOK(t, b.UnlockWithPassword(testPassword))
	wantKeys(t, b, "backup-1")
}

// The server stored the first keys and its reply was lost. A later pass makes the
// password copy from the password key this device kept.
func TestPasswordCopyFollowsAfterALostFirstWrite(t *testing.T) {
	f := newFakeServer(t)
	const email = "lost-first@example.com"
	accountWithoutKeys(t, f, email)
	f.mu.Lock()
	f.keyWritesLost = 1
	f.mu.Unlock()
	a, v := newTestDevice(t, f)
	seedNoAccountKeys(t, v)
	if r := signInPassword(t, f, a, email); r.RecoveryKey != "" {
		t.Fatal("the sign-in shows a recovery key although it does not know whether the server has it")
	}
	a.lastFailedContact = a.lastFailedContact.AddDate(-1, 0, 0)
	runPass(a)
	runPass(a)
	wantKeys(t, a, "backup-1")
	st, err := a.Status()
	mustOK(t, err)
	if !st.RecoveryKeyUnconfirmed {
		t.Fatal("nobody saw the recovery key and the status does not say so")
	}
	b, _ := newTestDevice(t, f)
	if r := signInPassword(t, f, b, email); !isOpen(r) {
		t.Fatal("the password does not open the keys on another device")
	}
	wantKeys(t, b, "backup-1")
}

// A server restored from an older backup lost the bundle. The device that still has the
// keys gives them back instead of starting with an empty bundle.
func TestSignInGivesALostBundleBack(t *testing.T) {
	f := newFakeServer(t)
	const email = "lost-bundle@example.com"
	a, _ := newTestDevice(t, f)
	signUpAndSetup(t, f, a, email)
	addKey(t, a, "backup-1", "k1")
	f.endSessions()
	runPass(a)
	f.mu.Lock()
	f.users[email].bundle = nil
	f.users[email].copies = map[string]map[string]any{}
	f.mu.Unlock()

	a.lastFailedContact = a.lastFailedContact.AddDate(-1, 0, 0)
	if r := signInPassword(t, f, a, email); !isOpen(r) || r.RecoveryKey == "" {
		t.Fatalf("sign-in = open %v, recovery key shown %v; want both", isOpen(r), r.RecoveryKey != "")
	}
	wantKeys(t, a, "backup-1")
}

// An account that never got keys does not hold this device: its backups are still in
// the device's own vault.
func TestSignOutOfAnAccountWithoutKeys(t *testing.T) {
	f := newFakeServer(t)
	const email = "leave@example.com"
	accountWithoutKeys(t, f, email)
	f.mu.Lock()
	f.keyWritesFail = 100
	f.mu.Unlock()
	a, v := newTestDevice(t, f)
	seedNoAccountKeys(t, v)
	if r := signInPassword(t, f, a, email); isOpen(r) {
		t.Fatal("the keys opened although the server refused them")
	}
	a.lastFailedContact = a.lastFailedContact.AddDate(-1, 0, 0)
	_, err := a.SignOutThisDevice()
	mustOK(t, err)
	if pw, err := vaultOnly(v).Password("backup-1"); err != nil || pw != "pw-1" {
		t.Fatalf("the backup's key is not in the vault any more: %v", err)
	}
}
