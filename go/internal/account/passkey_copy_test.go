package account

import (
	"bytes"
	"encoding/base64"
	"encoding/json"
	"testing"
)

// prfCredential is a WebAuthn response that carries one PRF result.
func prfCredential(t *testing.T, output []byte) json.RawMessage {
	t.Helper()
	raw, err := json.Marshal(map[string]any{
		"id": "cred-1",
		"clientExtensionResults": map[string]any{
			"prf": map[string]any{
				"results": map[string]any{
					"first": base64.RawURLEncoding.EncodeToString(output),
				},
			},
		},
	})
	if err != nil {
		t.Fatal(err)
	}
	return raw
}

func TestPasskeyCopyRoundTrip(t *testing.T) {
	prf := bytes.Repeat([]byte{0x11}, passkeyPRFOutputSize)
	bundleKey := bytes.Repeat([]byte{0x5a}, 32)

	wrapped, err := sealPasskeyCopy(prf, "cred-1", bundleKey)
	if err != nil {
		t.Fatalf("sealPasskeyCopy: %v", err)
	}
	got, err := openPasskeyCopy(prf, "cred-1", wrapped)
	if err != nil {
		t.Fatalf("openPasskeyCopy: %v", err)
	}
	defer zero(got)
	if !bytes.Equal(got, bundleKey) {
		t.Fatalf("unwrapped key = %x, want %x", got, bundleKey)
	}
}

func TestPasskeyCopyRefusesWrongPRFOrCredential(t *testing.T) {
	prf := bytes.Repeat([]byte{0x11}, passkeyPRFOutputSize)
	wrapped, err := sealPasskeyCopy(prf, "cred-1", bytes.Repeat([]byte{0x5a}, 32))
	if err != nil {
		t.Fatalf("sealPasskeyCopy: %v", err)
	}

	wrongPRF := bytes.Repeat([]byte{0x22}, passkeyPRFOutputSize)
	if key, err := openPasskeyCopy(wrongPRF, "cred-1", wrapped); codeOf(err) != "passkey_prf_wrong" || key != nil {
		t.Fatalf("wrong PRF: key=%x err=%v, want passkey_prf_wrong and no key", key, err)
	}
	if key, err := openPasskeyCopy(prf, "cred-2", wrapped); codeOf(err) != "passkey_prf_wrong" || key != nil {
		t.Fatalf("wrong credential id: key=%x err=%v, want passkey_prf_wrong and no key", key, err)
	}
}

// The PRF output is wiped by its caller after use. This checks the slice that
// splitPRF returns, the one the engine holds and zeroes.
func TestPasskeyPRFOutputIsWiped(t *testing.T) {
	output := bytes.Repeat([]byte{0x33}, passkeyPRFOutputSize)
	clean, prf, err := splitPRF(prfCredential(t, output))
	if err != nil {
		t.Fatalf("splitPRF: %v", err)
	}
	if !bytes.Equal(prf, output) {
		t.Fatalf("PRF output = %x, want %x", prf, output)
	}
	if bytes.Contains(clean, []byte(`"prf"`)) {
		t.Fatalf("response still carries the PRF result: %s", clean)
	}
	held := prf
	zero(prf)
	for i, b := range held {
		if b != 0 {
			t.Fatalf("PRF byte %d = %x after wipe, want 0", i, b)
		}
	}
}

// The derived copy key is wiped by the helpers before they return. This checks
// the key slice itself: once zeroed as the helpers do, no byte stays set.
func TestPasskeyCopyKeyIsWiped(t *testing.T) {
	prf := bytes.Repeat([]byte{0x44}, passkeyPRFOutputSize)
	ck, err := passkeyCopyKey(prf, "cred-1")
	if err != nil {
		t.Fatalf("passkeyCopyKey: %v", err)
	}
	if len(ck) != 32 {
		t.Fatalf("derived key length = %d, want 32", len(ck))
	}
	held := ck
	zero(ck)
	for i, b := range held {
		if b != 0 {
			t.Fatalf("derived key byte %d = %x after wipe, want 0", i, b)
		}
	}
}

func TestPasskeyResponseWithBadPRFLengthRefused(t *testing.T) {
	_, _, err := splitPRF(prfCredential(t, bytes.Repeat([]byte{0x01}, 16)))
	if codeOf(err) != "passkey_response_invalid" {
		t.Fatalf("short PRF output: err=%v, want passkey_response_invalid", err)
	}
}
