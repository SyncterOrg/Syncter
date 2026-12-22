package main

import (
	"bytes"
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
	"strings"
)

// The format of a share is the app's: sharing_service.dart seals and opens the
// same bytes. A change there or here must go into both.

// shareInfo is the label the key between two people is made with.
const shareInfo = "syncter-share-v1"

// sealedBox is AES-256-GCM output with its parts apart.
type sealedBox struct {
	Nonce  []byte `json:"nonce"`
	Cipher []byte `json:"cipher"`
	MAC    []byte `json:"mac"`
}

func shareCipher(key []byte) (cipher.AEAD, error) {
	block, err := aes.NewCipher(key)
	if err != nil {
		return nil, err
	}
	return cipher.NewGCM(block)
}

// seal encrypts plain, which it overwrites.
func seal(key, plain []byte) (sealedBox, error) {
	aead, err := shareCipher(key)
	if err != nil {
		return sealedBox{}, err
	}
	nonce := make([]byte, aead.NonceSize())
	if _, err := rand.Read(nonce); err != nil {
		return sealedBox{}, err
	}
	out := aead.Seal(plain[:0], nonce, plain, nil)
	end := len(out) - aead.Overhead()
	return sealedBox{Nonce: nonce, Cipher: out[:end], MAC: out[end:]}, nil
}

func (b sealedBox) open(key []byte) ([]byte, error) {
	aead, err := shareCipher(key)
	if err != nil {
		return nil, err
	}
	if len(b.Nonce) != aead.NonceSize() {
		return nil, errors.New("invalid nonce")
	}
	return aead.Open(nil, b.Nonce, append(b.Cipher, b.MAC...), nil)
}

// sealShare encrypts a file and its name with key. It overwrites content.
func sealShare(name string, content, key []byte) ([]byte, error) {
	sealedName, err := seal(key, []byte(name))
	if err != nil {
		return nil, err
	}
	sealed, err := seal(key, content)
	if err != nil {
		return nil, err
	}
	head := mustJSON(map[string]any{"nonce": sealed.Nonce, "mac": sealed.MAC, "name": sealedName})
	var out bytes.Buffer
	out.Grow(len(head) + base64.StdEncoding.EncodedLen(len(sealed.Cipher)) + 16)
	out.WriteString(strings.TrimSuffix(head, "}") + `,"cipher":"`)
	enc := base64.NewEncoder(base64.StdEncoding, &out)
	_, _ = enc.Write(sealed.Cipher)
	_ = enc.Close()
	out.WriteString(`"}`)
	return out.Bytes(), nil
}

// openShare opens what sealShare or the app made.
func openShare(payload, key []byte) (name string, content []byte, err error) {
	var in struct {
		sealedBox
		Name sealedBox `json:"name"`
	}
	if err := json.Unmarshal(payload, &in); err != nil {
		return "", nil, errors.New("this is not a share")
	}
	damaged := errors.New("the key does not open this share")
	rawName, err := in.Name.open(key)
	if err != nil {
		return "", nil, damaged
	}
	if content, err = in.open(key); err != nil {
		return "", nil, damaged
	}
	return string(rawName), content, nil
}

// wrapShareKey locks a share's key for each of the recipient's devices. The
// sender's half of the exchange is made for this one share and thrown away: the
// recipient only needs its public part.
func wrapShareKey(key []byte, recipients []string) (string, error) {
	sender, err := ecdh.X25519().GenerateKey(rand.Reader)
	if err != nil {
		return "", err
	}
	wraps := make([]sealedBox, 0, len(recipients))
	for _, encoded := range recipients {
		raw, err := base64.StdEncoding.DecodeString(encoded)
		if err != nil {
			return "", fmt.Errorf("the recipient's key cannot be read: %w", err)
		}
		public, err := ecdh.X25519().NewPublicKey(raw)
		if err != nil {
			return "", fmt.Errorf("the recipient's key cannot be read: %w", err)
		}
		shared, err := sharedShareKey(sender, public)
		if err != nil {
			return "", err
		}
		box, err := seal(shared, bytes.Clone(key))
		if err != nil {
			return "", err
		}
		wraps = append(wraps, box)
	}
	return mustJSON(map[string]any{"sender": sender.PublicKey().Bytes(), "wraps": wraps}), nil
}

func sharedShareKey(own *ecdh.PrivateKey, other *ecdh.PublicKey) ([]byte, error) {
	secret, err := own.ECDH(other)
	if err != nil {
		return nil, err
	}
	return hkdf.Key(sha256.New, secret, nil, shareInfo, 32)
}
