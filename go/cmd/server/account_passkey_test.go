package main

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"slices"
	"strings"
	"testing"

	"github.com/descope/virtualwebauthn"
)

// passkeyTestOrigin is the public address the test server answers for. Its host is
// the relying party ID.
const passkeyTestOrigin = "https://sync.example.test"

func passkeyTestRP() virtualwebauthn.RelyingParty {
	return virtualwebauthn.RelyingParty{Name: "Syncter", ID: "sync.example.test", Origin: passkeyTestOrigin}
}

// passkeyTestKey is a software authenticator with one credential.
type passkeyTestKey struct {
	auth virtualwebauthn.Authenticator
	cred virtualwebauthn.Credential
}

func newPasskeyTestKey() *passkeyTestKey {
	return &passkeyTestKey{
		auth: virtualwebauthn.NewAuthenticator(),
		cred: virtualwebauthn.NewCredential(virtualwebauthn.KeyTypeEC2),
	}
}

func newPasskeyTestServer(t *testing.T) *accountTestServer {
	t.Helper()
	t.Setenv("SYNC_SERVER_PUBLIC_URL", passkeyTestOrigin)
	t.Setenv("WEBAUTHN_RP_ID", "")
	t.Setenv("WEBAUTHN_ORIGINS", "")
	return newAccountTestServer(t)
}

// registerPasskeyForTest runs the registration ceremony with the software key and
// returns the passkey view the server answered with. prfSalt, when set, goes in the
// creation options.
func (s *accountTestServer) registerPasskeyForTest(t *testing.T, token, kind, name, prfSalt string, key *passkeyTestKey) map[string]any {
	t.Helper()
	body := map[string]any{"kind": kind, "name": name}
	if prfSalt != "" {
		body["prfSalt"] = prfSalt
	}
	begin := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/passkeys/register/begin", body, token)
	if begin.Code == http.StatusForbidden { // another second step is on
		body["code"] = s.secondStepCodeForTest(t, token)
		begin = accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/passkeys/register/begin", body, token)
	}
	accountTestExpectStatus(t, begin, http.StatusOK)
	began := accountTestMap(t, begin)
	options, err := json.Marshal(began["options"])
	if err != nil {
		t.Fatalf("marshal options: %v", err)
	}
	parsed, err := virtualwebauthn.ParseAttestationOptions(string(options))
	if err != nil {
		t.Fatalf("parse attestation options: %v", err)
	}
	response := virtualwebauthn.CreateAttestationResponse(passkeyTestRP(), key.auth, key.cred, *parsed)
	key.auth.AddCredential(key.cred)
	finish := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/passkeys/register/finish", map[string]any{
		"ceremonyId": began["ceremonyId"],
		"credential": json.RawMessage(response),
	}, token)
	accountTestExpectStatus(t, finish, http.StatusCreated)
	return accountTestMap(t, finish)["passkey"].(map[string]any)
}

// assertionForTest answers an assertion request (the options body) with the key.
func assertionForTest(t *testing.T, options map[string]any, key *passkeyTestKey) json.RawMessage {
	t.Helper()
	raw, err := json.Marshal(options)
	if err != nil {
		t.Fatalf("marshal options: %v", err)
	}
	parsed, err := virtualwebauthn.ParseAssertionOptions(string(raw))
	if err != nil {
		t.Fatalf("parse assertion options: %v", err)
	}
	return json.RawMessage(virtualwebauthn.CreateAssertionResponse(passkeyTestRP(), key.auth, key.cred, *parsed))
}

func TestPasskeyRegisterListRenameRemove(t *testing.T) {
	s := newPasskeyTestServer(t)
	_, _, session := s.keysTestAccount(t, "passkeys-manage@example.com")
	token := sessionString(t, session, "accessToken")

	passkey := newPasskeyTestKey()
	created := s.registerPasskeyForTest(t, token, "passkey", "Work laptop", "", passkey)
	securityKey := newPasskeyTestKey()
	s.registerPasskeyForTest(t, token, "security_key", "Yubi", "", securityKey)

	list := accountTestMap(t, accountTestDo(t, s.mux, http.MethodGet, "/api/v1/accounts/passkeys", nil, token))
	if got := len(list["passkeys"].([]any)); got != 2 {
		t.Fatalf("passkeys listed = %d, want 2", got)
	}
	if created["kind"] != "passkey" || created["prfCopy"] != false {
		t.Fatalf("created view = %v", created)
	}

	id := created["id"].(string)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPatch, "/api/v1/accounts/passkeys/"+id,
		map[string]any{"name": strings.Repeat("n", 65)}, token), http.StatusBadRequest)
	renamed := accountTestMap(t, accountTestDo(t, s.mux, http.MethodPatch, "/api/v1/accounts/passkeys/"+id,
		map[string]any{"name": " Laptop "}, token))
	if renamed["passkey"].(map[string]any)["name"] != "Laptop" {
		t.Fatalf("rename = %v", renamed)
	}

	// Two-step is on through the passkeys, and the passkey step is offered.
	status := accountTestMap(t, accountTestDo(t, s.mux, http.MethodGet, "/api/v1/auth/mfa", nil, token))
	if status["enabled"] != true || !strings.Contains(stringsJoinAny(status["methods"]), "passkey") {
		t.Fatalf("mfa status = %v", status)
	}

	// A key copy goes with its passkey.
	accountTestExpectStatus(t, s.putBundleForTest(t, token, 0), http.StatusOK)
	accountTestExpectStatus(t, s.putCopyForTest(t, token, map[string]any{
		"kind": "passkey", "subject": id, "salt": keysTestBytes(t, 32),
	}), http.StatusOK)
	remove := func(id string) *httptest.ResponseRecorder {
		return accountTestDo(t, s.mux, http.MethodDelete, "/api/v1/accounts/passkeys/"+id,
			map[string]any{"code": s.secondStepCodeForTest(t, token)}, token)
	}
	// Removing a passkey takes a code from a second step, like turning one off.
	refused := accountTestDo(t, s.mux, http.MethodDelete, "/api/v1/accounts/passkeys/"+id, nil, token)
	accountTestExpectStatus(t, refused, http.StatusForbidden)
	if body := accountTestMap(t, refused); body["code"] != "second_step_required" || stringsJoinAny(body["methods"]) != "email" {
		t.Fatalf("removal without a code = %v", body)
	}
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodDelete, "/api/v1/accounts/passkeys/"+id,
		map[string]any{"code": "000000"}, token), http.StatusUnauthorized)
	accountTestExpectStatus(t, remove(id), http.StatusOK)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodGet, "/api/v1/accounts/keys/copies/passkey?subject="+id, nil, token), http.StatusNotFound)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodDelete, "/api/v1/accounts/passkeys/"+id, nil, token), http.StatusNotFound)

	// Removing the last passkey also turns two-step off when nothing else is on.
	remaining := accountTestMap(t, accountTestDo(t, s.mux, http.MethodGet, "/api/v1/accounts/passkeys", nil, token))["passkeys"].([]any)
	for _, raw := range remaining {
		other := raw.(map[string]any)["id"].(string)
		accountTestExpectStatus(t, remove(other), http.StatusOK)
	}
	status = accountTestMap(t, accountTestDo(t, s.mux, http.MethodGet, "/api/v1/auth/mfa", nil, token))
	if status["enabled"] != false {
		t.Fatalf("two-step still on after the last passkey: %v", status)
	}
}

func TestPasskeyRegisterRefusesDuplicatesAndBadKinds(t *testing.T) {
	s := newPasskeyTestServer(t)
	_, _, session := s.keysTestAccount(t, "passkeys-validation@example.com")
	token := sessionString(t, session, "accessToken")

	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/passkeys/register/begin",
		map[string]any{"kind": "password", "name": "x"}, token), http.StatusBadRequest)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/passkeys/register/begin",
		map[string]any{"kind": "passkey", "name": ""}, token), http.StatusBadRequest)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/passkeys/register/begin",
		map[string]any{"kind": "passkey", "name": "x", "prfSalt": "AAAA"}, token), http.StatusBadRequest)

	// A finish with an unknown ceremony is refused, and the ceremony is single use.
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/passkeys/register/finish",
		map[string]any{"ceremonyId": "missing", "credential": json.RawMessage(`{}`)}, token), http.StatusBadRequest)

	key := newPasskeyTestKey()
	begin := accountTestMap(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/passkeys/register/begin",
		map[string]any{"kind": "passkey", "name": "Phone"}, token))
	options, _ := json.Marshal(begin["options"])
	parsed, err := virtualwebauthn.ParseAttestationOptions(string(options))
	if err != nil {
		t.Fatalf("parse: %v", err)
	}
	response := virtualwebauthn.CreateAttestationResponse(passkeyTestRP(), key.auth, key.cred, *parsed)
	key.auth.AddCredential(key.cred)
	finishBody := map[string]any{"ceremonyId": begin["ceremonyId"], "credential": json.RawMessage(response)}
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/passkeys/register/finish", finishBody, token), http.StatusCreated)
	// The same ceremony cannot be used twice.
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/passkeys/register/finish", finishBody, token), http.StatusBadRequest)
}

func TestPasskeyRegisterIgnoresExtensionsNobodyAskedFor(t *testing.T) {
	s := newPasskeyTestServer(t)
	_, _, session := s.keysTestAccount(t, "passkeys-extensions@example.com")
	token := sessionString(t, session, "accessToken")

	begin := accountTestMap(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/passkeys/register/begin",
		map[string]any{"kind": "passkey", "name": "Phone"}, token))
	options, _ := json.Marshal(begin["options"])
	parsed, err := virtualwebauthn.ParseAttestationOptions(string(options))
	if err != nil {
		t.Fatalf("parse: %v", err)
	}
	key := newPasskeyTestKey()
	var credential map[string]any
	if err := json.Unmarshal([]byte(virtualwebauthn.CreateAttestationResponse(passkeyTestRP(), key.auth, key.cred, *parsed)), &credential); err != nil {
		t.Fatalf("read the response: %v", err)
	}
	credential["clientExtensionResults"] = map[string]any{"credProps": map[string]any{"rk": true}}
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/passkeys/register/finish",
		map[string]any{"ceremonyId": begin["ceremonyId"], "credential": credential}, token), http.StatusCreated)
}

// A passkey request from before two-step was on was given without a code, so it cannot
// add a passkey afterwards.
func TestPasskeyRequestFromBeforeTheFirstStepIsRefused(t *testing.T) {
	s := newPasskeyTestServer(t)
	_, _, session := s.keysTestAccount(t, "passkeys-early@example.com")
	token := sessionString(t, session, "accessToken")
	key := newPasskeyTestKey()
	begin := accountTestMap(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/passkeys/register/begin",
		map[string]any{"kind": "passkey", "name": "Phone"}, token))
	options, _ := json.Marshal(begin["options"])
	parsed, err := virtualwebauthn.ParseAttestationOptions(string(options))
	if err != nil {
		t.Fatalf("parse: %v", err)
	}
	enableTestTOTP(t, s, token)

	refused := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/passkeys/register/finish", map[string]any{
		"ceremonyId": begin["ceremonyId"],
		"credential": json.RawMessage(virtualwebauthn.CreateAttestationResponse(passkeyTestRP(), key.auth, key.cred, *parsed)),
	}, token)
	accountTestExpectStatus(t, refused, http.StatusBadRequest)
	if code := accountTestMap(t, refused)["code"]; code != "passkey_ceremony_invalid" {
		t.Fatalf("code = %v, want passkey_ceremony_invalid", code)
	}
	list := accountTestMap(t, accountTestDo(t, s.mux, http.MethodGet, "/api/v1/accounts/passkeys", nil, token))
	if got := len(list["passkeys"].([]any)); got != 0 {
		t.Fatalf("passkeys listed = %d, want 0", got)
	}
}

func TestPasskeyUnavailableWithoutPublicAddress(t *testing.T) {
	t.Setenv("SYNC_SERVER_PUBLIC_URL", "")
	t.Setenv("WEBAUTHN_RP_ID", "")
	t.Setenv("WEBAUTHN_ORIGINS", "")
	s := newAccountTestServer(t)
	_, _, session := s.keysTestAccount(t, "passkeys-no-address@example.com")
	token := sessionString(t, session, "accessToken")
	recorder := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/passkeys/register/begin",
		map[string]any{"kind": "passkey", "name": "Phone"}, token)
	accountTestExpectStatus(t, recorder, http.StatusServiceUnavailable)
	if code := accountTestMap(t, recorder)["code"]; code != "passkeys_unavailable" {
		t.Fatalf("code = %v", code)
	}
}

// An iPhone app answers with the RP ID as its origin, not with the server's address.
func TestPasskeyAllowsTheOriginOfTheRPID(t *testing.T) {
	t.Setenv("SYNC_SERVER_PUBLIC_URL", "https://api.example.com")
	t.Setenv("WEBAUTHN_RP_ID", "example.com")
	t.Setenv("WEBAUTHN_ORIGINS", "android:apk-key-hash:abc")
	wa, err := passkeyWebAuthn()
	if err != nil {
		t.Fatal(err)
	}
	want := []string{"https://api.example.com", "android:apk-key-hash:abc", "https://example.com"}
	if !slices.Equal(wa.Config.RPOrigins, want) {
		t.Fatalf("origins = %v, want %v", wa.Config.RPOrigins, want)
	}
}

func TestPasskeySecondStepSignIn(t *testing.T) {
	s := newPasskeyTestServer(t)
	key, _, phone := s.keysTestAccount(t, "passkeys-signin@example.com")
	phoneToken := sessionString(t, phone, "accessToken")
	passkey := newPasskeyTestKey()
	s.registerPasskeyForTest(t, phoneToken, "passkey", "Phone", "", passkey)

	laptop := newSessionTestDevice(t, "Laptop")
	begin := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/login", map[string]any{
		"email":     "passkeys-signin@example.com",
		"signInKey": key,
		"device":    laptop.reg,
	}, "")
	accountTestExpectStatus(t, begin, http.StatusOK)
	challenge := accountTestMap(t, begin)
	if challenge["mfaRequired"] != true || !strings.Contains(stringsJoinAny(challenge["methods"]), "passkey") {
		t.Fatalf("sign-in did not offer a passkey: %v", challenge)
	}
	token := challenge["challengeToken"].(string)

	// Passkeys are not a first factor: the step needs the challenge.
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/login/passkey",
		map[string]any{"challengeToken": "not-a-challenge"}, ""), http.StatusUnauthorized)

	options := accountTestMap(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/login/passkey",
		map[string]any{"challengeToken": token}, ""))
	stranger := newPasskeyTestKey()
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/login/passkey/finish", map[string]any{
		"challengeToken": token,
		"credential":     assertionForTest(t, options["options"].(map[string]any), stranger),
		"device":         laptop.reg,
	}, ""), http.StatusForbidden)

	// The wrong credential used up an attempt; the right one still completes.
	options = accountTestMap(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/login/passkey",
		map[string]any{"challengeToken": token}, ""))
	finish := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/login/passkey/finish", map[string]any{
		"challengeToken": token,
		"credential":     assertionForTest(t, options["options"].(map[string]any), passkey),
		"device":         laptop.reg,
	}, "")
	accountTestExpectStatus(t, finish, http.StatusOK)
	if _, ok := accountTestMap(t, finish)["session"].(map[string]any); !ok {
		t.Fatalf("no session after the passkey step: %s", finish.Body.String())
	}

	// The challenge is spent: a reused one is refused.
	reused := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/login/passkey/finish", map[string]any{
		"challengeToken": token,
		"credential":     assertionForTest(t, options["options"].(map[string]any), passkey),
		"device":         laptop.reg,
	}, "")
	accountTestExpectStatus(t, reused, http.StatusUnauthorized)
	if code := accountTestMap(t, reused)["code"]; code != "invalid_challenge" {
		t.Fatalf("reused challenge code = %v", code)
	}
}

func TestPasskeyUnlockNeedsCopyAndCarriesSalt(t *testing.T) {
	s := newPasskeyTestServer(t)
	_, _, phone := s.keysTestAccount(t, "passkeys-unlock@example.com")
	token := sessionString(t, phone, "accessToken")
	accountTestExpectStatus(t, s.putBundleForTest(t, token, 0), http.StatusOK)

	// No copy yet: nothing can open the keys with a passkey.
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/passkeys/unlock/begin", nil, token), http.StatusNotFound)

	// A passkey made without PRF has no copy, so it cannot open the keys either.
	noPRF := newPasskeyTestKey()
	s.registerPasskeyForTest(t, token, "passkey", "Plain", "", noPRF)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/passkeys/unlock/begin", nil, token), http.StatusNotFound)

	salt := keysTestBytes(t, 32)
	prf := newPasskeyTestKey()
	view := s.registerPasskeyForTest(t, token, "passkey", "Vault", salt, prf)
	id := view["id"].(string)
	accountTestExpectStatus(t, s.putCopyForTest(t, token, map[string]any{"kind": "passkey", "subject": id, "salt": salt}), http.StatusOK)

	begin := accountTestMap(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/passkeys/unlock/begin", nil, token))
	options := begin["options"].(map[string]any)["publicKey"].(map[string]any)
	allowed := options["allowCredentials"].([]any)
	if len(allowed) != 1 || allowed[0].(map[string]any)["id"] != id {
		t.Fatalf("allowCredentials = %v; only the passkey with a copy may be offered", allowed)
	}
	evaluated := options["extensions"].(map[string]any)["prf"].(map[string]any)["evalByCredential"].(map[string]any)
	first := evaluated[id].(map[string]any)["first"].(string)
	if first == "" {
		t.Fatalf("no PRF salt for the credential: %v", evaluated)
	}

	unlock := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/passkeys/unlock/finish", map[string]any{
		"ceremonyId": begin["ceremonyId"],
		"credential": assertionForTest(t, begin["options"].(map[string]any), prf),
	}, token)
	accountTestExpectStatus(t, unlock, http.StatusOK)
	if got := accountTestMap(t, unlock)["id"]; got != id {
		t.Fatalf("unlock id = %v, want %s", got, id)
	}

	// The challenge is single use.
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/passkeys/unlock/finish", map[string]any{
		"ceremonyId": begin["ceremonyId"],
		"credential": assertionForTest(t, begin["options"].(map[string]any), prf),
	}, token), http.StatusBadRequest)
}

func TestPasskeyUnlockRefusesPasskeyNotOnAccount(t *testing.T) {
	s := newPasskeyTestServer(t)
	_, _, phone := s.keysTestAccount(t, "passkeys-stranger@example.com")
	token := sessionString(t, phone, "accessToken")
	accountTestExpectStatus(t, s.putBundleForTest(t, token, 0), http.StatusOK)
	salt := keysTestBytes(t, 32)
	prf := newPasskeyTestKey()
	id := s.registerPasskeyForTest(t, token, "passkey", "Vault", salt, prf)["id"].(string)
	accountTestExpectStatus(t, s.putCopyForTest(t, token, map[string]any{"kind": "passkey", "subject": id, "salt": salt}), http.StatusOK)

	begin := accountTestMap(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/passkeys/unlock/begin", nil, token))
	stranger := newPasskeyTestKey()
	recorder := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/passkeys/unlock/finish", map[string]any{
		"ceremonyId": begin["ceremonyId"],
		"credential": assertionForTest(t, begin["options"].(map[string]any), stranger),
	}, token)
	accountTestExpectStatus(t, recorder, http.StatusForbidden)
	if code := accountTestMap(t, recorder)["code"]; code != "passkey_not_found" {
		t.Fatalf("code = %v", code)
	}
}

// stringsJoinAny joins a JSON string list for a substring check.
func stringsJoinAny(value any) string {
	list, _ := value.([]any)
	parts := make([]string, 0, len(list))
	for _, item := range list {
		if text, ok := item.(string); ok {
			parts = append(parts, text)
		}
	}
	return strings.Join(parts, ",")
}
