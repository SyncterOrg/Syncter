// Package recoverykms implements the software-only Cloud Recovery KMS used by
// the Syncter recovery service.
//
// # Production note
//
// The Cloud Recovery escrow specification requires an HSM/TPM-backed KMS with
// non-exportable root keys (PKCS#11 for Syncter Cloud and for self-host, with a
// TPM-sealed key as the self-host minimum). This package is intentionally a
// small, dependency-free seam for that backend: it exposes exactly the two
// operations the recovery service needs (OpenEscrow and SealToClient) over a
// static X25519 key, and it refuses to invent a key when none is configured.
//
// Running this software backend keeps the private key in process memory. A
// server compromise or a memory dump therefore exposes every escrow blob
// enrolled against that key. Replace the implementation with a PKCS#11/HSM
// client before operating Cloud Recovery in production; keep the same
// Envelope wire format and the same operation semantics so the HTTP service
// does not change.
//
// # Envelope format
//
// An escrow envelope is JSON with three base64 fields:
//
//	{
//	  "ephemeralPublicKey": "<32-byte X25519 public key>",
//	  "nonce": "<12-byte AES-GCM nonce>",
//	  "ciphertext": "<AES-256-GCM ciphertext + tag>"
//	}
//
// OpenEscrow performs X25519(ECDH) between the KMS static private key and the
// envelope ephemeral public key, derives an AES-256 key with HKDF-SHA256 using
// the info string "syncter-recovery-escrow-v1", and decrypts the ciphertext.
//
// SealToClient performs the mirror operation: it does ECDH with the KMS static
// private key and the client's ephemeral public key, derives an AES-256 key
// with HKDF-SHA256 using "syncter-recovery-return-v1", and encrypts the vault
// key. The returned envelope carries the KMS public key in ephemeralPublicKey;
// the client uses its ephemeral private key (never sent to Syncter) plus that
// public key to decrypt the returned vault key. The client ephemeral key
// provides freshness; no additional server-side ephemeral key is needed.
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
	"errors"
	"fmt"
	"os"
	"runtime"
	"strings"
)

const (
	// EnvPrivateKey is the environment variable that holds the base64-encoded
	// 32-byte X25519 KMS private key. There is deliberately no development or
	// production fallback: a missing key is a configuration error.
	EnvPrivateKey     = "RECOVERY_KMS_PRIVATE_KEY_B64"
	EnvPrivateKeyFile = "RECOVERY_KMS_KEY_FILE"

	// EscrowInfo is the HKDF info string used to derive the escrow blob key.
	// It is part of the wire contract and must not change without a version bump.
	EscrowInfo = "syncter-recovery-escrow-v1"

	// ReturnInfo is the HKDF info string used to derive the key that wraps the
	// vault key back to the recovering client. It is domain-separated from
	// EscrowInfo even though both use the same KMS static key.
	ReturnInfo = "syncter-recovery-return-v1"

	privateKeySize = 32
	nonceSize      = 12
	aeadKeySize    = 32

	// maxEnvelopeBytes bounds attacker-controlled JSON before parsing.
	maxEnvelopeBytes = 1 << 20

	// maxPlaintextBytes bounds what callers may seal to a client. A vault key
	// is normally 32 bytes; the larger limit leaves room for a small key bundle.
	maxPlaintextBytes = 64 << 10
)

var (
	// ErrKeyNotConfigured means no KMS private key was supplied. Callers must
	// fail closed; they must never generate a replacement key at runtime.
	ErrKeyNotConfigured = errors.New("recovery KMS private key is not configured")

	// ErrInvalidEnvelope means the envelope was empty, too large, malformed, or
	// contained fields of the wrong size.
	ErrInvalidEnvelope = errors.New("invalid recovery escrow envelope")

	// ErrDecrypt means the envelope could not be authenticated with this KMS
	// key. This covers a wrong key, tampering, or a nonce/ciphertext swap.
	ErrDecrypt = errors.New("recovery escrow envelope could not be decrypted")
)

// Envelope is the JSON wire format shared by escrow uploads and recovery
// responses. All three fields are standard base64. The plaintext is never
// included in the envelope.
type Envelope struct {
	EphemeralPublicKey string `json:"ephemeralPublicKey"`
	Nonce              string `json:"nonce"`
	Ciphertext         string `json:"ciphertext"`
}

// KMS holds the in-process software key. A future HSM backend should expose the
// same PublicKey/OpenEscrow/SealToClient methods without holding raw key bytes.
type KMS struct {
	privateKey *ecdh.PrivateKey
	publicKey  string
}

// NewFromEnv loads the KMS private key from RECOVERY_KMS_PRIVATE_KEY_B64 or,
// when that is empty, from the base64 contents of RECOVERY_KMS_KEY_FILE.
//
// It returns ErrKeyNotConfigured when neither is set. It never falls back to a
// generated key: silently generating a production key would make previously
// stored escrow blobs permanently unrecoverable and would hide a deployment
// misconfiguration.
func NewFromEnv() (*KMS, error) {
	encoded := strings.TrimSpace(os.Getenv(EnvPrivateKey))
	if encoded != "" {
		return NewFromBase64(encoded)
	}
	path := strings.TrimSpace(os.Getenv(EnvPrivateKeyFile))
	if path == "" {
		return nil, fmt.Errorf("%w: set %s or %s", ErrKeyNotConfigured, EnvPrivateKey, EnvPrivateKeyFile)
	}
	raw, err := os.ReadFile(path)
	if err != nil {
		return nil, fmt.Errorf("%w: read %s: %v", ErrKeyNotConfigured, EnvPrivateKeyFile, err)
	}
	return NewFromBase64(strings.TrimSpace(string(raw)))
}

// NewFromBase64 constructs a KMS from a base64-encoded 32-byte X25519 private
// key. Standard, URL-safe, padded, and unpadded base64 are accepted so operators
// can paste secrets produced by common tools.
func NewFromBase64(encoded string) (*KMS, error) {
	raw, err := decodeBase64(strings.TrimSpace(encoded))
	if err != nil {
		return nil, fmt.Errorf("%w: decode private key: %v", ErrKeyNotConfigured, err)
	}
	defer zeroize(raw)
	if len(raw) != privateKeySize {
		return nil, fmt.Errorf("%w: private key is %d bytes, want %d", ErrKeyNotConfigured, len(raw), privateKeySize)
	}

	privateKey, err := ecdh.X25519().NewPrivateKey(raw)
	if err != nil {
		return nil, fmt.Errorf("%w: parse private key: %v", ErrKeyNotConfigured, err)
	}

	publicKey := base64.StdEncoding.EncodeToString(privateKey.PublicKey().Bytes())
	return &KMS{privateKey: privateKey, publicKey: publicKey}, nil
}

// NewGenerated creates a KMS with a fresh random private key. This is intended
// for tests and local throwaway environments only. Production code must use
// NewFromEnv so that the KMS identity survives restarts and is HSM-backed.
func NewGenerated() (*KMS, error) {
	privateKey, err := ecdh.X25519().GenerateKey(rand.Reader)
	if err != nil {
		return nil, fmt.Errorf("generate recovery KMS key: %w", err)
	}
	publicKey := base64.StdEncoding.EncodeToString(privateKey.PublicKey().Bytes())
	return &KMS{privateKey: privateKey, publicKey: publicKey}, nil
}

// PublicKey returns the base64-encoded X25519 public key that clients use to
// build escrow blobs. It is safe to expose publicly.
func (k *KMS) PublicKey() string {
	if k == nil {
		return ""
	}
	return k.publicKey
}

// OpenEscrow decrypts an escrow envelope and returns the enclosed vault key.
//
// The returned slice contains secret key material. Callers must use it only to
// seal the response to the client and must zero it (for example with
// ZeroizeBytes) as soon as possible. They must never persist it or log it.
func (k *KMS) OpenEscrow(envelope string) ([]byte, error) {
	if k == nil || k.privateKey == nil {
		return nil, ErrKeyNotConfigured
	}

	parsed, err := ParseEnvelope(envelope)
	if err != nil {
		return nil, err
	}

	ephemeralPublicKey, err := parsePublicKey(parsed.EphemeralPublicKey)
	if err != nil {
		return nil, fmt.Errorf("%w: %v", ErrInvalidEnvelope, err)
	}
	nonce, err := decodeBase64(parsed.Nonce)
	if err != nil || len(nonce) != nonceSize {
		return nil, fmt.Errorf("%w: invalid nonce", ErrInvalidEnvelope)
	}
	ciphertext, err := decodeBase64(parsed.Ciphertext)
	if err != nil || len(ciphertext) <= 16 {
		return nil, fmt.Errorf("%w: invalid ciphertext", ErrInvalidEnvelope)
	}

	sharedSecret, err := k.privateKey.ECDH(ephemeralPublicKey)
	if err != nil {
		return nil, fmt.Errorf("%w: ECDH failed", ErrInvalidEnvelope)
	}
	defer zeroize(sharedSecret)

	key, err := deriveKey(sharedSecret, EscrowInfo)
	if err != nil {
		return nil, fmt.Errorf("derive escrow key: %w", err)
	}
	defer zeroize(key)

	plaintext, err := openAESGCM(key, nonce, ciphertext)
	if err != nil {
		return nil, fmt.Errorf("%w: authentication failed", ErrDecrypt)
	}
	if len(plaintext) == 0 {
		zeroize(plaintext)
		return nil, fmt.Errorf("%w: empty plaintext", ErrDecrypt)
	}
	return plaintext, nil
}

// SealToClient encrypts plaintext (normally the vault key) to a client's
// ephemeral X25519 public key and returns an escrow-format envelope.
//
// The KMS derives the wrapping key from its static private key and the client's
// fresh public key, so the client can decrypt with its private key and the KMS
// public key in the envelope. The returned envelope is the only place the
// wrapped vault key is allowed to leave the service; the plaintext must be
// zeroized by the caller afterwards.
func (k *KMS) SealToClient(plaintext []byte, clientEphemeralPublicKey string) (string, error) {
	if k == nil || k.privateKey == nil {
		return "", ErrKeyNotConfigured
	}
	if len(plaintext) == 0 {
		return "", fmt.Errorf("%w: empty plaintext", ErrInvalidEnvelope)
	}
	if len(plaintext) > maxPlaintextBytes {
		return "", fmt.Errorf("%w: plaintext too large", ErrInvalidEnvelope)
	}

	clientPublicKey, err := parsePublicKey(strings.TrimSpace(clientEphemeralPublicKey))
	if err != nil {
		return "", fmt.Errorf("%w: invalid client public key", ErrInvalidEnvelope)
	}

	sharedSecret, err := k.privateKey.ECDH(clientPublicKey)
	if err != nil {
		return "", fmt.Errorf("%w: ECDH failed", ErrInvalidEnvelope)
	}
	defer zeroize(sharedSecret)

	key, err := deriveKey(sharedSecret, ReturnInfo)
	if err != nil {
		return "", fmt.Errorf("derive return key: %w", err)
	}
	defer zeroize(key)

	nonce := make([]byte, nonceSize)
	if _, err := rand.Read(nonce); err != nil {
		return "", fmt.Errorf("generate return nonce: %w", err)
	}
	ciphertext, err := sealAESGCM(key, nonce, plaintext)
	if err != nil {
		return "", fmt.Errorf("encrypt return envelope: %w", err)
	}

	envelope := Envelope{
		EphemeralPublicKey: k.publicKey,
		Nonce:              base64.StdEncoding.EncodeToString(nonce),
		Ciphertext:         base64.StdEncoding.EncodeToString(ciphertext),
	}
	encoded, err := json.Marshal(envelope)
	if err != nil {
		return "", fmt.Errorf("encode return envelope: %w", err)
	}
	return string(encoded), nil
}

// ParseEnvelope validates the JSON shape of an envelope without attempting
// decryption. It rejects oversized input and missing fields. It deliberately
// permits unknown fields so a future envelope version can add metadata.
func ParseEnvelope(raw string) (Envelope, error) {
	if len(strings.TrimSpace(raw)) == 0 {
		return Envelope{}, fmt.Errorf("%w: empty", ErrInvalidEnvelope)
	}
	if len(raw) > maxEnvelopeBytes {
		return Envelope{}, fmt.Errorf("%w: too large", ErrInvalidEnvelope)
	}

	var envelope Envelope
	if err := json.Unmarshal([]byte(raw), &envelope); err != nil {
		return Envelope{}, fmt.Errorf("%w: invalid JSON", ErrInvalidEnvelope)
	}
	if strings.TrimSpace(envelope.EphemeralPublicKey) == "" ||
		strings.TrimSpace(envelope.Nonce) == "" ||
		strings.TrimSpace(envelope.Ciphertext) == "" {
		return Envelope{}, fmt.Errorf("%w: missing fields", ErrInvalidEnvelope)
	}
	return envelope, nil
}

// ZeroizeBytes best-effort clears a byte slice that held key material. Go does
// not guarantee that copies made by the runtime, compiler, or crypto packages
// are wiped, so this is defense in depth rather than a hard memory guarantee.
func ZeroizeBytes(value []byte) {
	zeroize(value)
}

func deriveKey(sharedSecret []byte, info string) ([]byte, error) {
	key, err := hkdf.Key(sha256.New, sharedSecret, nil, info, aeadKeySize)
	if err != nil {
		return nil, err
	}
	return key, nil
}

func sealAESGCM(key, nonce, plaintext []byte) ([]byte, error) {
	block, err := aes.NewCipher(key)
	if err != nil {
		return nil, err
	}
	gcm, err := cipher.NewGCM(block)
	if err != nil {
		return nil, err
	}
	return gcm.Seal(nil, nonce, plaintext, nil), nil
}

func openAESGCM(key, nonce, ciphertext []byte) ([]byte, error) {
	block, err := aes.NewCipher(key)
	if err != nil {
		return nil, err
	}
	gcm, err := cipher.NewGCM(block)
	if err != nil {
		return nil, err
	}
	return gcm.Open(nil, nonce, ciphertext, nil)
}

func parsePublicKey(encoded string) (*ecdh.PublicKey, error) {
	raw, err := decodeBase64(strings.TrimSpace(encoded))
	if err != nil {
		return nil, err
	}
	if len(raw) != privateKeySize {
		return nil, fmt.Errorf("public key is %d bytes, want %d", len(raw), privateKeySize)
	}
	allZero := true
	for _, b := range raw {
		if b != 0 {
			allZero = false
			break
		}
	}
	if allZero {
		return nil, errors.New("public key is the identity point")
	}
	return ecdh.X25519().NewPublicKey(raw)
}

func decodeBase64(value string) ([]byte, error) {
	value = strings.TrimSpace(value)
	if value == "" {
		return nil, errors.New("empty base64 value")
	}
	var lastErr error
	for _, encoding := range []*base64.Encoding{
		base64.StdEncoding,
		base64.RawStdEncoding,
		base64.URLEncoding,
		base64.RawURLEncoding,
	} {
		decoded, err := encoding.DecodeString(value)
		if err == nil {
			return decoded, nil
		}
		lastErr = err
	}
	return nil, lastErr
}

func zeroize(value []byte) {
	for i := range value {
		value[i] = 0
	}
	// Prevent the compiler from proving the slice dead before the loop runs.
	runtime.KeepAlive(value)
}
