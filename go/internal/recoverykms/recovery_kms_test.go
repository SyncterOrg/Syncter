package recoverykms

import (
	"crypto/aes"
	"crypto/cipher"
	"crypto/ecdh"
	"crypto/hkdf"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"strings"
	"testing"
)

func mustClientKey(t *testing.T) *ecdh.PrivateKey {
	t.Helper()
	privateKey, err := ecdh.X25519().GenerateKey(rand.Reader)
	if err != nil {
		t.Fatalf("generate client key: %v", err)
	}
	return privateKey
}

func deriveTestKey(t *testing.T, sharedSecret []byte, info string) []byte {
	t.Helper()
	key, err := hkdf.Key(sha256.New, sharedSecret, nil, info, aeadKeySize)
	if err != nil {
		t.Fatalf("derive key: %v", err)
	}
	return key
}

func sealToKMSForTest(t *testing.T, kms *KMS, plaintext []byte) string {
	t.Helper()
	publicRaw, err := base64.StdEncoding.DecodeString(kms.PublicKey())
	if err != nil {
		t.Fatalf("decode KMS public key: %v", err)
	}
	publicKey, err := ecdh.X25519().NewPublicKey(publicRaw)
	if err != nil {
		t.Fatalf("parse KMS public key: %v", err)
	}
	ephemeral, err := ecdh.X25519().GenerateKey(rand.Reader)
	if err != nil {
		t.Fatalf("generate ephemeral key: %v", err)
	}
	sharedSecret, err := ephemeral.ECDH(publicKey)
	if err != nil {
		t.Fatalf("ECDH: %v", err)
	}
	key := deriveTestKey(t, sharedSecret, EscrowInfo)

	block, err := aes.NewCipher(key)
	if err != nil {
		t.Fatalf("new cipher: %v", err)
	}
	gcm, err := cipher.NewGCM(block)
	if err != nil {
		t.Fatalf("new GCM: %v", err)
	}
	nonce := make([]byte, nonceSize)
	if _, err := rand.Read(nonce); err != nil {
		t.Fatalf("nonce: %v", err)
	}
	ciphertext := gcm.Seal(nil, nonce, plaintext, nil)
	envelope := Envelope{
		EphemeralPublicKey: base64.StdEncoding.EncodeToString(ephemeral.PublicKey().Bytes()),
		Nonce:              base64.StdEncoding.EncodeToString(nonce),
		Ciphertext:         base64.StdEncoding.EncodeToString(ciphertext),
	}
	encoded, err := json.Marshal(envelope)
	if err != nil {
		t.Fatalf("marshal envelope: %v", err)
	}
	return string(encoded)
}

func openSealedToClientForTest(t *testing.T, envelope string, clientPrivate *ecdh.PrivateKey) []byte {
	t.Helper()
	var parsed Envelope
	if err := json.Unmarshal([]byte(envelope), &parsed); err != nil {
		t.Fatalf("unmarshal envelope: %v", err)
	}
	ephemeralRaw, err := base64.StdEncoding.DecodeString(parsed.EphemeralPublicKey)
	if err != nil {
		t.Fatalf("decode ephemeral public key: %v", err)
	}
	ephemeralPublic, err := ecdh.X25519().NewPublicKey(ephemeralRaw)
	if err != nil {
		t.Fatalf("parse ephemeral public key: %v", err)
	}
	sharedSecret, err := clientPrivate.ECDH(ephemeralPublic)
	if err != nil {
		t.Fatalf("client ECDH: %v", err)
	}
	key := deriveTestKey(t, sharedSecret, ReturnInfo)
	nonce, err := base64.StdEncoding.DecodeString(parsed.Nonce)
	if err != nil {
		t.Fatalf("decode nonce: %v", err)
	}
	ciphertext, err := base64.StdEncoding.DecodeString(parsed.Ciphertext)
	if err != nil {
		t.Fatalf("decode ciphertext: %v", err)
	}
	block, err := aes.NewCipher(key)
	if err != nil {
		t.Fatalf("new cipher: %v", err)
	}
	gcm, err := cipher.NewGCM(block)
	if err != nil {
		t.Fatalf("new GCM: %v", err)
	}
	plaintext, err := gcm.Open(nil, nonce, ciphertext, nil)
	if err != nil {
		t.Fatalf("open GCM: %v", err)
	}
	return plaintext
}

func TestKMSOpenEscrowRoundTrip(t *testing.T) {
	kms, err := NewGenerated()
	if err != nil {
		t.Fatal(err)
	}
	vaultKey := []byte("0123456789abcdef0123456789abcdef")
	envelope := sealToKMSForTest(t, kms, vaultKey)

	opened, err := kms.OpenEscrow(envelope)
	if err != nil {
		t.Fatalf("OpenEscrow: %v", err)
	}
	if string(opened) != string(vaultKey) {
		t.Fatalf("opened vault key = %x, want %x", opened, vaultKey)
	}
}

func TestKMSOpenEscrowWrongKeyFails(t *testing.T) {
	first, err := NewGenerated()
	if err != nil {
		t.Fatal(err)
	}
	second, err := NewGenerated()
	if err != nil {
		t.Fatal(err)
	}

	envelope := sealToKMSForTest(t, first, []byte("vault-key-material-32-bytes-ok!!"))
	if _, err := second.OpenEscrow(envelope); err == nil {
		t.Fatal("OpenEscrow with the wrong KMS key succeeded, want error")
	}

	valid, err := first.OpenEscrow(envelope)
	if err != nil {
		t.Fatalf("OpenEscrow with the right key failed: %v", err)
	}
	if string(valid) != "vault-key-material-32-bytes-ok!!" {
		t.Fatalf("unexpected plaintext %q", valid)
	}
}

func TestKMSOpenEscrowTamperFails(t *testing.T) {
	kms, err := NewGenerated()
	if err != nil {
		t.Fatal(err)
	}
	envelope := sealToKMSForTest(t, kms, []byte("vault-key-material"))

	var parsed Envelope
	if err := json.Unmarshal([]byte(envelope), &parsed); err != nil {
		t.Fatal(err)
	}
	raw, err := base64.StdEncoding.DecodeString(parsed.Ciphertext)
	if err != nil {
		t.Fatal(err)
	}
	raw[0] ^= 0xff
	parsed.Ciphertext = base64.StdEncoding.EncodeToString(raw)
	tampered, err := json.Marshal(parsed)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := kms.OpenEscrow(string(tampered)); err == nil {
		t.Fatal("OpenEscrow accepted a tampered ciphertext")
	}
}

func TestKMSSealToClientRoundTrip(t *testing.T) {
	kms, err := NewGenerated()
	if err != nil {
		t.Fatal(err)
	}
	clientPrivate := mustClientKey(t)
	clientPublic := base64.StdEncoding.EncodeToString(clientPrivate.PublicKey().Bytes())
	vaultKey := []byte("returned-vault-key-32-bytes-here!")

	envelope, err := kms.SealToClient(vaultKey, clientPublic)
	if err != nil {
		t.Fatalf("SealToClient: %v", err)
	}
	var parsed Envelope
	if err := json.Unmarshal([]byte(envelope), &parsed); err != nil {
		t.Fatalf("envelope is not JSON: %v", err)
	}
	if parsed.EphemeralPublicKey == "" || parsed.Nonce == "" || parsed.Ciphertext == "" {
		t.Fatalf("incomplete envelope: %+v", parsed)
	}
	// The return envelope carries the KMS public key; a client can derive the
	// same shared secret from its ephemeral private key and that public key.
	if parsed.EphemeralPublicKey != kms.PublicKey() {
		t.Fatalf("return envelope public key = %q, want KMS public key %q", parsed.EphemeralPublicKey, kms.PublicKey())
	}
	nonce, err := base64.StdEncoding.DecodeString(parsed.Nonce)
	if err != nil || len(nonce) != nonceSize {
		t.Fatalf("nonce length = %d, err %v; want %d", len(nonce), err, nonceSize)
	}

	opened := openSealedToClientForTest(t, envelope, clientPrivate)
	if string(opened) != string(vaultKey) {
		t.Fatalf("returned vault key = %x, want %x", opened, vaultKey)
	}
}

func TestKMSSealToClientWrongClientKeyFails(t *testing.T) {
	kms, err := NewGenerated()
	if err != nil {
		t.Fatal(err)
	}
	clientPrivate := mustClientKey(t)
	otherPrivate := mustClientKey(t)
	clientPublic := base64.StdEncoding.EncodeToString(clientPrivate.PublicKey().Bytes())

	envelope, err := kms.SealToClient([]byte("secret"), clientPublic)
	if err != nil {
		t.Fatal(err)
	}

	var parsed Envelope
	if err := json.Unmarshal([]byte(envelope), &parsed); err != nil {
		t.Fatal(err)
	}
	ephemeralRaw, err := base64.StdEncoding.DecodeString(parsed.EphemeralPublicKey)
	if err != nil {
		t.Fatal(err)
	}
	ephemeralPublic, err := ecdh.X25519().NewPublicKey(ephemeralRaw)
	if err != nil {
		t.Fatal(err)
	}
	sharedSecret, err := otherPrivate.ECDH(ephemeralPublic)
	if err != nil {
		t.Fatal(err)
	}
	key := deriveTestKey(t, sharedSecret, ReturnInfo)
	nonce, err := base64.StdEncoding.DecodeString(parsed.Nonce)
	if err != nil {
		t.Fatal(err)
	}
	ciphertext, err := base64.StdEncoding.DecodeString(parsed.Ciphertext)
	if err != nil {
		t.Fatal(err)
	}
	block, err := aes.NewCipher(key)
	if err != nil {
		t.Fatal(err)
	}
	gcm, err := cipher.NewGCM(block)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := gcm.Open(nil, nonce, ciphertext, nil); err == nil {
		t.Fatal("wrong client key decrypted the return envelope")
	}
}

func TestNewFromEnvRequiresConfiguredKey(t *testing.T) {
	t.Setenv(EnvPrivateKey, "")
	if _, err := NewFromEnv(); err == nil {
		t.Fatal("NewFromEnv succeeded without a key")
	} else if !strings.Contains(err.Error(), EnvPrivateKey) {
		t.Fatalf("error %q does not name %s", err, EnvPrivateKey)
	}

	t.Setenv(EnvPrivateKey, "not-base64")
	if _, err := NewFromEnv(); err == nil {
		t.Fatal("NewFromEnv accepted an invalid key")
	}

	generated, err := NewGenerated()
	if err != nil {
		t.Fatal(err)
	}
	t.Setenv(EnvPrivateKey, base64.StdEncoding.EncodeToString(generated.privateKey.Bytes()))
	fromEnv, err := NewFromEnv()
	if err != nil {
		t.Fatalf("NewFromEnv with valid key: %v", err)
	}
	if fromEnv.PublicKey() != generated.PublicKey() {
		t.Fatalf("public key mismatch: %s vs %s", fromEnv.PublicKey(), generated.PublicKey())
	}
}

func TestNewFromBase64AcceptsURLAndUnpaddedKeys(t *testing.T) {
	generated, err := NewGenerated()
	if err != nil {
		t.Fatal(err)
	}
	raw := generated.privateKey.Bytes()
	urlEncoded := base64.RawURLEncoding.EncodeToString(raw)
	parsed, err := NewFromBase64(urlEncoded)
	if err != nil {
		t.Fatalf("NewFromBase64(url-safe): %v", err)
	}
	if parsed.PublicKey() != generated.PublicKey() {
		t.Fatal("url-safe key parsed to a different public key")
	}
}

func TestParseEnvelopeRejectsMalformedInput(t *testing.T) {
	cases := []string{
		"",
		"not json",
		`{"ephemeralPublicKey":"","nonce":"","ciphertext":""}`,
		`{"ephemeralPublicKey":"abc"}`,
	}
	for _, input := range cases {
		if _, err := ParseEnvelope(input); err == nil {
			t.Fatalf("ParseEnvelope(%q) succeeded, want error", input)
		}
	}
}

func TestNilKMSFailsClosed(t *testing.T) {
	var kms *KMS
	if _, err := kms.OpenEscrow("{}"); err == nil {
		t.Fatal("nil KMS OpenEscrow succeeded")
	}
	if _, err := kms.SealToClient([]byte("x"), ""); err == nil {
		t.Fatal("nil KMS SealToClient succeeded")
	}
	if kms.PublicKey() != "" {
		t.Fatal("nil KMS PublicKey should be empty")
	}
}
