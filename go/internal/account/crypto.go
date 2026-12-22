// Package account holds the account keys and talks to the Syncter account
// endpoints. Keys stay in this package and the device vault; callers get only
// non-secret results.
package account

import (
	"crypto/ed25519"
	"crypto/hkdf"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"io"
	"strings"

	"golang.org/x/crypto/argon2"
	"golang.org/x/crypto/chacha20poly1305"
	"golang.org/x/crypto/nacl/box"
)

const (
	infoSignIn         = "syncter-account-sign-in-v1"
	infoPasswordCopy   = "syncter-account-password-copy-v1"
	infoRecoveryCopy   = "syncter-account-recovery-copy-v1"
	infoPasskeyCopy    = "syncter-account-passkey-copy-v1"
	aadBundle          = "syncter-bundle-v1"
	aadPasswordCopy    = "syncter-copy-password-v1"
	aadRecoveryCopy    = "syncter-copy-recovery-v1"
	aadPasskeyCopy     = "syncter-copy-passkey-v1"
	refreshSignContext = "syncter-session-refresh-v1"
)

// KDF is the Argon2id object the server stores with a salt.
type KDF struct {
	Algorithm   string `json:"algorithm"`
	Salt        string `json:"salt"`
	MemoryKiB   int    `json:"memoryKiB"`
	Iterations  int    `json:"iterations"`
	Parallelism int    `json:"parallelism"`
}

// signUpKDF returns the production parameters for a new account.
func signUpKDF() (KDF, error) {
	salt, err := randomBytes(16)
	if err != nil {
		return KDF{}, err
	}
	return KDF{
		Algorithm:   "argon2id",
		Salt:        base64.StdEncoding.EncodeToString(salt),
		MemoryKiB:   65536,
		Iterations:  3,
		Parallelism: 4,
	}, nil
}

// checkKDF refuses parameters outside the server's bounds, so a server cannot
// make the device run a weak KDF.
func checkKDF(k KDF) error {
	salt, err := base64.StdEncoding.DecodeString(k.Salt)
	if k.Algorithm != "argon2id" || err != nil || len(salt) < 16 || len(salt) > 64 ||
		k.MemoryKiB < 19456 || k.MemoryKiB > 262144 ||
		k.Iterations < 2 || k.Iterations > 10 ||
		k.Parallelism < 1 || k.Parallelism > 8 {
		return fail("kdf_invalid")
	}
	return nil
}

// derivePasswordKeys runs one Argon2id pass and splits the output into the
// sign-in key (sent to the server) and the password copy key (never sent).
// The caller wipes both.
func derivePasswordKeys(password string, k KDF) (signIn, copyKey []byte, err error) {
	if err := checkKDF(k); err != nil {
		return nil, nil, err
	}
	salt, _ := base64.StdEncoding.DecodeString(k.Salt)
	master := argon2.IDKey([]byte(password), salt,
		uint32(k.Iterations), uint32(k.MemoryKiB), uint8(k.Parallelism), 32)
	defer zero(master)
	signIn, err = hkdf.Key(sha256.New, master, nil, infoSignIn, 32)
	if err != nil {
		return nil, nil, err
	}
	copyKey, err = hkdf.Key(sha256.New, master, nil, infoPasswordCopy, 32)
	if err != nil {
		zero(signIn)
		return nil, nil, err
	}
	return signIn, copyKey, nil
}

// errOpen is the one failure for every authenticated decryption, so callers
// cannot tell a wrong key from a changed value.
var errOpen = fail("open_failed")

// sealAEAD returns base64(nonce || ciphertext+tag) under XChaCha20-Poly1305.
func sealAEAD(key []byte, aad string, plain []byte) (string, error) {
	aead, err := chacha20poly1305.NewX(key)
	if err != nil {
		return "", err
	}
	nonce, err := randomBytes(chacha20poly1305.NonceSizeX)
	if err != nil {
		return "", err
	}
	out := aead.Seal(nonce, nonce, plain, []byte(aad))
	return base64.StdEncoding.EncodeToString(out), nil
}

// openAEAD reverses sealAEAD. Any failure returns errOpen.
func openAEAD(key []byte, aad, sealed string) ([]byte, error) {
	raw, err := base64.StdEncoding.DecodeString(sealed)
	if err != nil {
		return nil, errOpen
	}
	aead, err := chacha20poly1305.NewX(key)
	if err != nil || len(raw) < chacha20poly1305.NonceSizeX+aead.Overhead() {
		return nil, errOpen
	}
	plain, err := aead.Open(nil, raw[:chacha20poly1305.NonceSizeX], raw[chacha20poly1305.NonceSizeX:], []byte(aad))
	if err != nil {
		return nil, errOpen
	}
	return plain, nil
}

// sealForDevice seals a key to an X25519 public key: an ephemeral key pair,
// then box.Seal. Output is base64(ephemeralPublic || nonce || box).
func sealForDevice(recipient, plain []byte) (string, error) {
	if len(recipient) != 32 {
		return "", fail("device_key_invalid")
	}
	var rpub, epub, epriv [32]byte
	copy(rpub[:], recipient)
	ePub, ePriv, err := box.GenerateKey(rand.Reader)
	if err != nil {
		return "", err
	}
	epub, epriv = *ePub, *ePriv
	defer zero(epriv[:])
	nonceBytes, err := randomBytes(24)
	if err != nil {
		return "", err
	}
	var nonce [24]byte
	copy(nonce[:], nonceBytes)
	out := make([]byte, 0, 32+24+len(plain)+box.Overhead)
	out = append(out, epub[:]...)
	out = append(out, nonce[:]...)
	out = box.Seal(out, plain, &nonce, &rpub, &epriv)
	return base64.StdEncoding.EncodeToString(out), nil
}

// openFromDevice opens a sealForDevice value with the device's X25519 private key.
func openFromDevice(private []byte, sealed string) ([]byte, error) {
	raw, err := base64.StdEncoding.DecodeString(sealed)
	if err != nil || len(raw) < 32+24+box.Overhead || len(private) != 32 {
		return nil, errOpen
	}
	var epub, spriv [32]byte
	var nonce [24]byte
	copy(epub[:], raw[:32])
	copy(nonce[:], raw[32:56])
	copy(spriv[:], private)
	defer zero(spriv[:])
	plain, ok := box.Open(nil, raw[56:], &nonce, &epub, &spriv)
	if !ok {
		return nil, errOpen
	}
	return plain, nil
}

// deviceKeys are this device's keys. Private halves never leave the vault
// setting or engine memory.
type deviceKeys struct {
	SigningPublicKey   []byte `json:"signingPublicKey"`
	SigningPrivateKey  []byte `json:"signingPrivateKey"`
	WrappingPublicKey  []byte `json:"wrappingPublicKey"`
	WrappingPrivateKey []byte `json:"wrappingPrivateKey"`
}

func newDeviceKeys() (deviceKeys, error) {
	sPub, sPriv, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		return deviceKeys{}, err
	}
	wPub, wPriv, err := box.GenerateKey(rand.Reader)
	if err != nil {
		return deviceKeys{}, err
	}
	return deviceKeys{
		SigningPublicKey:   append([]byte(nil), sPub...),
		SigningPrivateKey:  append([]byte(nil), sPriv...),
		WrappingPublicKey:  append([]byte(nil), wPub[:]...),
		WrappingPrivateKey: append([]byte(nil), wPriv[:]...),
	}, nil
}

// wipe clears the private halves in memory.
func (k *deviceKeys) wipe() {
	zero(k.SigningPrivateKey)
	zero(k.WrappingPrivateKey)
}

// recoveryAlphabet leaves out the look-alikes I, L, O, U and 0, 1. A typed U
// is read as V (see parseRecoveryKey).
const (
	recoveryAlphabet = "23456789ABCDEFGHJKMNPQRSTVWXYZ"
	recoveryLength   = 32
	recoveryMaxByte  = 240 // 8 * len(recoveryAlphabet): larger bytes would bias the choice
)

// newRecoveryKey returns the display form and the normalized 32 characters.
func newRecoveryKey() (display string, normalized []byte, err error) {
	normalized = make([]byte, 0, recoveryLength)
	buf := make([]byte, 64)
	for len(normalized) < recoveryLength {
		if _, err := io.ReadFull(rand.Reader, buf); err != nil {
			return "", nil, err
		}
		for _, b := range buf {
			if b >= recoveryMaxByte {
				continue
			}
			normalized = append(normalized, recoveryAlphabet[int(b)%len(recoveryAlphabet)])
			if len(normalized) == recoveryLength {
				break
			}
		}
	}
	var sb strings.Builder
	for i := 0; i < recoveryLength; i += 4 {
		if i > 0 {
			sb.WriteByte('-')
		}
		sb.Write(normalized[i : i+4])
	}
	return sb.String(), normalized, nil
}

// parseRecoveryKey accepts any case, spaces and dashes. A U is read as V,
// because U is not in the alphabet and is easy to mistype for V. It returns
// the 32 normalized characters or recovery_key_invalid.
func parseRecoveryKey(input string) ([]byte, error) {
	out := make([]byte, 0, recoveryLength)
	for i := 0; i < len(input); i++ {
		c := input[i]
		switch {
		case c == ' ' || c == '-':
			continue
		case c >= 'a' && c <= 'z':
			c -= 'a' - 'A'
		}
		if c == 'U' {
			c = 'V'
		}
		out = append(out, c)
	}
	if len(out) != recoveryLength {
		return nil, fail("recovery_key_invalid")
	}
	for _, c := range out {
		if strings.IndexByte(recoveryAlphabet, c) < 0 {
			return nil, fail("recovery_key_invalid")
		}
	}
	return out, nil
}

// recoveryCopyKey derives the key that locks the recovery copy.
func recoveryCopyKey(normalized []byte) ([]byte, error) {
	return hkdf.Key(sha256.New, normalized, nil, infoRecoveryCopy, 32)
}

// passkeyCopyKey derives the key that locks one passkey's copy from its PRF
// output. The credential id is in the label, so each passkey has its own key.
func passkeyCopyKey(prf []byte, credentialID string) ([]byte, error) {
	return hkdf.Key(sha256.New, prf, nil, infoPasskeyCopy+"\x00"+credentialID, 32)
}

// refreshSignature signs one session refresh challenge.
func refreshSignature(priv ed25519.PrivateKey, deviceID, challenge string) string {
	msg := refreshSignContext + "\n" + deviceID + "\n" + challenge
	return base64.StdEncoding.EncodeToString(ed25519.Sign(priv, []byte(msg)))
}

func newX25519() (pub, priv []byte, err error) {
	p, s, err := box.GenerateKey(rand.Reader)
	if err != nil {
		return nil, nil, err
	}
	return append([]byte(nil), p[:]...), append([]byte(nil), s[:]...), nil
}

func b64(b []byte) string { return base64.StdEncoding.EncodeToString(b) }

// unb64 decodes standard base64; bad input gives nil, which callers reject by length.
func unb64(s string) []byte {
	b, _ := base64.StdEncoding.DecodeString(s)
	return b
}

func randomBytes(n int) ([]byte, error) {
	b := make([]byte, n)
	if _, err := io.ReadFull(rand.Reader, b); err != nil {
		return nil, err
	}
	return b, nil
}

// zero overwrites a buffer. Go gives no guarantee about copies made by the
// runtime, so this removes only the copies the package holds.
func zero(b []byte) {
	for i := range b {
		b[i] = 0
	}
}
