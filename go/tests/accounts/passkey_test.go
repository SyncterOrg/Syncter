package accounts

import (
	"bytes"
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"net/http"
	"strings"
	"testing"

	"github.com/descope/virtualwebauthn"

	"github.com/SyncterOrg/Syncter/go/internal/account"
)

// passkeyOrigin is the public address the test server is started with. Its host is
// the relying party ID.
const passkeyOrigin = "https://sync.example.test"

func passkeyRP() virtualwebauthn.RelyingParty {
	return virtualwebauthn.RelyingParty{Name: "Syncter", ID: "sync.example.test", Origin: passkeyOrigin}
}

// passkeyKey is a software authenticator with one credential. prf is the PRF output
// it returns (nil for a platform that gives none). The software authenticator
// cannot run the PRF itself, so the output is fixed per authenticator.
type passkeyKey struct {
	auth virtualwebauthn.Authenticator
	cred virtualwebauthn.Credential
}

func newPasskeyKey(t *testing.T, prf []byte) *passkeyKey {
	t.Helper()
	opts := virtualwebauthn.AuthenticatorOptions{}
	if prf != nil {
		opts.ClientExtensionResults = map[string]any{
			"prf": map[string]any{"results": map[string]any{"first": base64.RawURLEncoding.EncodeToString(prf)}},
		}
	}
	return &passkeyKey{
		auth: virtualwebauthn.NewAuthenticatorWithOptions(opts),
		cred: virtualwebauthn.NewCredential(virtualwebauthn.KeyTypeEC2),
	}
}

// sameCredentialWithPRF is the same passkey on a device that returns another PRF
// output (or none, when prf is nil).
func (k *passkeyKey) sameCredentialWithPRF(t *testing.T, prf []byte) *passkeyKey {
	t.Helper()
	other := newPasskeyKey(t, prf)
	other.cred = k.cred
	other.auth.AddCredential(k.cred)
	return other
}

func randomPasskeyBytes(t *testing.T, n int) []byte {
	t.Helper()
	raw := make([]byte, n)
	if _, err := rand.Read(raw); err != nil {
		t.Fatalf("random bytes: %v", err)
	}
	return raw
}

// registerPasskeyOn runs the registration ceremony through the engine.
func registerPasskeyOn(t *testing.T, d device, kind, name string, key *passkeyKey) account.PasskeyRegisterResult {
	t.Helper()
	opts, err := d.svc.PasskeyRegisterBegin(kind, name, "")
	must(t, err)
	parsed, err := virtualwebauthn.ParseAttestationOptions(string(opts.Options))
	must(t, err)
	response := virtualwebauthn.CreateAttestationResponse(passkeyRP(), key.auth, key.cred, *parsed)
	key.auth.AddCredential(key.cred)
	res, err := d.svc.PasskeyRegisterFinish(json.RawMessage(response))
	must(t, err)
	return res
}

// assertPasskey answers an options object from the engine with the key.
func assertPasskey(t *testing.T, options json.RawMessage, key *passkeyKey) json.RawMessage {
	t.Helper()
	parsed, err := virtualwebauthn.ParseAssertionOptions(string(options))
	must(t, err)
	return json.RawMessage(virtualwebauthn.CreateAssertionResponse(passkeyRP(), key.auth, key.cred, *parsed))
}

// TestPasskeyAgainstRealServer runs a passkey through the real server: a passkey
// with PRF makes a key copy, a second device signs in with it as the second step,
// locks, and opens the keys with the same PRF output, then gets its own copy. A
// wrong PRF output fails cleanly and leaves the keys closed.
func TestPasskeyAgainstRealServer(t *testing.T) {
	root, logs := startServerWithEnv(t, buildServer(t), "SYNC_SERVER_PUBLIC_URL="+passkeyOrigin)
	const email = "passkeys-real@example.com"
	owner := signedUp(t, root, logs, email)

	prf := randomPasskeyBytes(t, 32)
	key := newPasskeyKey(t, prf)
	res := registerPasskeyOn(t, owner, "passkey", "Phone key", key)
	if !res.PRFSupported || !res.Passkey.PRFCopy || res.Passkey.Kind != "passkey" {
		t.Fatalf("register with PRF = %+v, want a passkey with a copy", res)
	}
	// Nothing secret comes back: not the PRF output, and not the key it locks.
	reply, err := json.Marshal(res)
	must(t, err)
	if strings.Contains(string(reply), base64.RawURLEncoding.EncodeToString(prf)) ||
		strings.Contains(string(reply), base64.StdEncoding.EncodeToString(prf)) {
		t.Fatalf("register reply carries the PRF output: %s", reply)
	}

	// A second device: the passkey is offered, and it completes the sign-in.
	c := newDevice(t)
	first := signInOn(t, c, root, email, accountPassword)
	if first.Status != "mfa_required" || !containsAll(first.Methods, "passkey") {
		t.Fatalf("sign-in = %+v, want mfa_required with passkey", first)
	}
	opts, err := c.svc.SignInPasskeyBegin()
	must(t, err)
	done, err := c.svc.SignInPasskeyFinish(assertPasskey(t, opts.Options, key))
	must(t, err)
	if done.Status != "signed_in" || !opened(done) {
		t.Fatalf("passkey sign-in = %+v, want signed in with the keys open", done)
	}

	// Locked, then opened with the passkey and its PRF output.
	c.svc.Lock()
	wrong := key.sameCredentialWithPRF(t, randomPasskeyBytes(t, 32))
	unlock, err := c.svc.PasskeyUnlockBegin()
	must(t, err)
	err = c.svc.PasskeyUnlockFinish(assertPasskey(t, unlock.Options, wrong))
	wantCode(t, err, "passkey_prf_wrong")
	if c.svc.BundleOpen() {
		t.Fatal("a wrong PRF output opened the keys")
	}

	unlock, err = c.svc.PasskeyUnlockBegin()
	must(t, err)
	must(t, c.svc.PasskeyUnlockFinish(assertPasskey(t, unlock.Options, key)))
	if !c.svc.BundleOpen() {
		t.Fatal("the passkey did not open the keys")
	}
	// The device got its own copy of the keys, as the recovery key makes one.
	token, _ := c.accessToken(t)
	status, body := call(t, http.MethodGet, root+"/api/v1/accounts/keys", token, nil)
	if status != http.StatusOK || !bytes.Contains(body, []byte(`"deviceCopy":{`)) {
		t.Fatalf("device copy after unlock: status %d body %s", status, body)
	}
}

// TestPasskeyWithoutPRFIsSecondStepOnly checks a passkey that gives no PRF output:
// no copy, the app is told so, and it cannot open the keys.
func TestPasskeyWithoutPRFIsSecondStepOnly(t *testing.T) {
	root, logs := startServerWithEnv(t, buildServer(t), "SYNC_SERVER_PUBLIC_URL="+passkeyOrigin)
	const email = "passkeys-noprf@example.com"
	owner := signedUp(t, root, logs, email)

	plain := newPasskeyKey(t, nil)
	res := registerPasskeyOn(t, owner, "security_key", "Key", plain)
	if res.PRFSupported || res.Passkey.PRFCopy {
		t.Fatalf("register without PRF = %+v, want no copy", res)
	}
	list, err := owner.svc.PasskeyList()
	must(t, err)
	if len(list) != 1 || list[0].PRFCopy || list[0].Kind != "security_key" {
		t.Fatalf("list = %+v", list)
	}

	// Still a second step: a second device sees the security key offered.
	c := newDevice(t)
	first := signInOn(t, c, root, email, accountPassword)
	if first.Status != "mfa_required" || !containsAll(first.Methods, "passkey") {
		t.Fatalf("sign-in = %+v, want mfa_required with passkey", first)
	}

	opts, err := c.svc.SignInPasskeyBegin()
	must(t, err)
	_, err = c.svc.SignInPasskeyFinish(assertPasskey(t, opts.Options, plain))
	must(t, err)

	// Without a copy, the key cannot open the keys.
	c.svc.Lock()
	_, err = c.svc.PasskeyUnlockBegin()
	wantCode(t, err, "passkey_copy_missing")

	// Removing it needs a code from a second step and removes the list entry.
	wantCode(t, owner.svc.PasskeyRemove(list[0].ID, ""), "second_step_required")
	_, err = owner.svc.TwoStepEmailSend()
	must(t, err)
	must(t, owner.svc.PasskeyRemove(list[0].ID, waitCode(t, logs, email, "mfa_email")))
	list, err = owner.svc.PasskeyList()
	must(t, err)
	if len(list) != 0 {
		t.Fatalf("list after remove = %+v", list)
	}
}

// TestPasskeyUnlockRefusals checks the refusals a device meets: a passkey whose
// result has no PRF output, a passkey that is not on the account, and a prompt the
// person closed.
func TestPasskeyUnlockRefusals(t *testing.T) {
	root, logs := startServerWithEnv(t, buildServer(t), "SYNC_SERVER_PUBLIC_URL="+passkeyOrigin)
	const email = "passkeys-refusals@example.com"
	owner := signedUp(t, root, logs, email)

	prf := randomPasskeyBytes(t, 32)
	key := newPasskeyKey(t, prf)
	registerPasskeyOn(t, owner, "passkey", "Vault", key)

	c := newDevice(t)
	signInOn(t, c, root, email, accountPassword)
	opts, err := c.svc.SignInPasskeyBegin()
	must(t, err)
	_, err = c.svc.SignInPasskeyFinish(assertPasskey(t, opts.Options, key))
	must(t, err)
	c.svc.Lock()

	// The prompt gave no PRF output: refused before the server is asked.
	unlock, err := c.svc.PasskeyUnlockBegin()
	must(t, err)
	err = c.svc.PasskeyUnlockFinish(assertPasskey(t, unlock.Options, key.sameCredentialWithPRF(t, nil)))
	wantCode(t, err, "passkey_prf_missing")

	// A passkey that is not on this account.
	unlock, err = c.svc.PasskeyUnlockBegin()
	must(t, err)
	stranger := newPasskeyKey(t, prf)
	err = c.svc.PasskeyUnlockFinish(assertPasskey(t, unlock.Options, stranger))
	wantCode(t, err, "passkey_not_found")

	// The person closed the prompt: the engine forgets the unlock, the keys stay closed.
	_, err = c.svc.PasskeyUnlockBegin()
	must(t, err)
	wantCode(t, c.svc.PasskeyCancelled(), "passkey_cancelled")
	if c.svc.BundleOpen() {
		t.Fatal("keys opened after a refusal")
	}
}
