package account

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
)

// The app takes a password or a recovery key as proof of who is there, also while the
// keys are open.
func TestUnlockChecksTheSecretWhileTheKeysAreOpen(t *testing.T) {
	f := newFakeServer(t)
	a, _ := newTestDevice(t, f)
	recovery := signUpAndSetup(t, f, a, "proof@example.com")
	open := a.bundle
	key := b64(open.key)
	same := func(after string) {
		t.Helper()
		if a.bundle != open || b64(a.bundle.key) != key {
			t.Fatalf("the open keys changed after %s", after)
		}
	}
	mustErr(t, a.UnlockWithPassword("this is the wrong password"), "password_wrong")
	same("a wrong password")
	mustErr(t, a.UnlockWithPassword(""), "password_wrong")
	same("an empty password")
	mustErr(t, a.UnlockWithRecoveryKey("23456789ABCDEFGHJKMNPQRSTUVWXYZ2"), "recovery_key_wrong")
	same("a wrong recovery key")
	mustErr(t, a.UnlockWithRecoveryKey("anything"), "recovery_key_invalid")
	same("text that is no recovery key")
	mustOK(t, a.UnlockWithPassword(testPassword))
	same("the right password")
	mustOK(t, a.UnlockWithRecoveryKey(recovery))
	same("the right recovery key")
	addKey(t, a, "backup-1", "k1")
	wantKeys(t, a, "backup-1")
}

func TestPasskeyUnlockChecksThePasskeyWhileTheKeysAreOpen(t *testing.T) {
	f := newFakeServer(t)
	a, _ := newTestDevice(t, f)
	signUpAndSetup(t, f, a, "passkey-proof@example.com")
	a.passkey = &pendingPasskey{mode: passkeyUnlock, ceremonyID: "ceremony"}
	mustErr(t, a.PasskeyUnlockFinish(json.RawMessage(`{"id":"cred-1"}`)), "passkey_prf_missing")
	if !a.BundleOpen() {
		t.Fatal("a refused passkey closed the keys")
	}
}

// The code goes to the server, and the server's answer comes back with its own code.
func TestPasskeyRemoveSendsTheCode(t *testing.T) {
	f := newFakeServer(t)
	a, _ := newTestDevice(t, f)
	signUpAndSetup(t, f, a, "passkey-remove@example.com")
	var path string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		path = r.Method + " " + r.URL.Path
		var in struct {
			Code string `json:"code"`
		}
		_ = json.NewDecoder(r.Body).Decode(&in)
		switch in.Code {
		case "":
			fakeError(w, 403, "second_step_required", "Enter a code from a second step to make this change")
		case "123456":
			writeFakeJSON(w, 200, map[string]any{"success": true})
		default:
			fakeError(w, 401, "invalid_code", "Invalid code")
		}
	}))
	t.Cleanup(srv.Close)
	st, err := a.loadState()
	mustOK(t, err)
	st.ServerURL = srv.URL
	mustOK(t, a.saveState(st))

	mustErr(t, a.PasskeyRemove("cred-1", ""), "second_step_required")
	mustErr(t, a.PasskeyRemove("cred-1", "999999"), "invalid_code")
	mustOK(t, a.PasskeyRemove("cred-1", " 123456 "))
	if path != "DELETE /api/v1/accounts/passkeys/cred-1" {
		t.Fatalf("request = %s", path)
	}
}
