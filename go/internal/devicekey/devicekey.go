// Package devicekey holds the device key that opens a password-free vault on
// this machine. The key lives in the OS credential store where one exists,
// and in a file readable only by the user otherwise. The engine reads and
// writes it itself; the app never receives it on desktop.
package devicekey

import (
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"errors"
	"io"
	"os"
	"path/filepath"
	"strings"
	"sync"
)

// KeySize is the length of a device key in bytes.
const KeySize = 32

const (
	keyFileName = "device.key"
	// service is the fixed credential-store service name for every data folder.
	service = "Syncter device key"
)

// ErrNotFound means no device key is stored for the data folder.
var ErrNotFound = errors.New("devicekey: no device key on this device")

// ErrUnavailable means the credential store could not be used and no key file
// takes its place.
var ErrUnavailable = errors.New("devicekey: the device key store could not be used")

// Credentials is an OS credential store. Get returns ErrNotFound when no
// entry exists.
type Credentials interface {
	Get(service, account string) (string, error)
	Set(service, account, secret string) error
}

var (
	overrideMu sync.Mutex
	override   *backend
)

// Use replaces the platform's stores with creds (nil for none) and file, until
// the returned function runs. Tests use it to keep device keys out of the OS
// credential store.
func Use(creds Credentials, file bool) (restore func()) {
	overrideMu.Lock()
	defer overrideMu.Unlock()
	prev := override
	b := backend{creds: creds, file: file}
	override = &b
	return func() {
		overrideMu.Lock()
		defer overrideMu.Unlock()
		override = prev
	}
}

// NewMemoryCredentials returns an in-memory credential store for Use.
func NewMemoryCredentials() Credentials {
	return &memoryCredentials{items: map[string]string{}}
}

type memoryCredentials struct {
	mu    sync.Mutex
	items map[string]string
}

func (m *memoryCredentials) Get(service, account string) (string, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	v, ok := m.items[service+"/"+account]
	if !ok {
		return "", ErrNotFound
	}
	return v, nil
}

func (m *memoryCredentials) Set(service, account, secret string) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.items[service+"/"+account] = secret
	return nil
}

// current is the store in use: the override when Use set one.
func current() backend {
	overrideMu.Lock()
	defer overrideMu.Unlock()
	if override != nil {
		return *override
	}
	return platform()
}

// backend describes where keys live on this platform.
type backend struct {
	creds Credentials
	// file allows the key file in the data folder, as the fallback when the
	// credential store has no entry or fails, or as the only store.
	file bool
}

// Ensure returns the device key of the data folder dir, making and storing
// one when none exists. It never replaces a key that is stored.
func Ensure(dir string) ([]byte, error) {
	return current().ensure(dir)
}

// Replace makes a new device key for dir and stores it in place of the old one.
func Replace(dir string) ([]byte, error) {
	return current().replace(dir)
}

// Generate makes a new random device key without storing it. A caller stores
// it with Save once the vault it opens is written.
func Generate() ([]byte, error) {
	key := make([]byte, KeySize)
	if _, err := io.ReadFull(rand.Reader, key); err != nil {
		return nil, err
	}
	return key, nil
}

// Save stores key as the device key of dir, in place of any stored key.
func Save(dir string, key []byte) error {
	if len(key) != KeySize {
		return errors.New("devicekey: the device key has the wrong length")
	}
	return current().store(dir, key)
}

// Read returns the stored device key of dir, or ErrNotFound.
func Read(dir string) ([]byte, error) {
	return current().read(dir)
}

func (b backend) ensure(dir string) ([]byte, error) {
	key, err := b.read(dir)
	if err == nil {
		return key, nil
	}
	if b.file && errors.Is(err, ErrUnavailable) {
		// The credential store may hold a key it cannot give now. The new one goes to the
		// file and replaces nothing.
		return backend{file: true}.replace(dir)
	}
	if !errors.Is(err, ErrNotFound) {
		return nil, err
	}
	return b.replace(dir)
}

func (b backend) replace(dir string) ([]byte, error) {
	key, err := Generate()
	if err != nil {
		return nil, err
	}
	if err := b.store(dir, key); err != nil {
		wipe(key)
		return nil, err
	}
	return key, nil
}

func (b backend) read(dir string) ([]byte, error) {
	if b.file {
		// A key file is there only when the newest key went to it (see store).
		key, err := readFile(filepath.Join(dir, keyFileName))
		if b.creds == nil || !errors.Is(err, ErrNotFound) {
			return key, err
		}
	}
	secret, err := b.creds.Get(service, account(dir))
	switch {
	case err == nil:
		return decode(secret)
	case errors.Is(err, ErrNotFound):
		return nil, ErrNotFound
	}
	// Not "no key": a caller would make a new one in place of the one that is there.
	return nil, ErrUnavailable
}

func (b backend) store(dir string, key []byte) error {
	if b.creds != nil {
		err := b.creds.Set(service, account(dir), base64.StdEncoding.EncodeToString(key))
		if err == nil {
			// A key file left by an earlier fallback would be read instead of this key.
			if err := os.Remove(filepath.Join(dir, keyFileName)); err != nil && !errors.Is(err, os.ErrNotExist) {
				return err
			}
			return nil
		}
		if !b.file {
			return ErrUnavailable
		}
	}
	return writeFile(filepath.Join(dir, keyFileName), key)
}

// account names the credential entry of one data folder. The folder is
// hashed so the path does not show in the keychain.
func account(dir string) string {
	abs, err := filepath.Abs(dir)
	if err != nil {
		abs = dir
	}
	sum := sha256.Sum256([]byte(filepath.Clean(abs)))
	return "data-folder-" + hex.EncodeToString(sum[:16])
}

func decode(encoded string) ([]byte, error) {
	key, err := base64.StdEncoding.DecodeString(strings.TrimSpace(encoded))
	if err != nil || len(key) != KeySize {
		return nil, errors.New("devicekey: the stored device key is damaged")
	}
	return key, nil
}

// readFile reads the key file. The file must be readable only by the user;
// a wider mode is tightened rather than trusted.
func readFile(path string) ([]byte, error) {
	info, err := os.Stat(path)
	if errors.Is(err, os.ErrNotExist) {
		return nil, ErrNotFound
	}
	if err != nil {
		return nil, err
	}
	if info.Mode().Perm()&0o077 != 0 {
		if err := os.Chmod(path, 0o600); err != nil {
			return nil, err
		}
	}
	raw, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}
	return decode(string(raw))
}

// writeFile replaces the key file atomically with mode 0600.
func writeFile(path string, key []byte) error {
	dir := filepath.Dir(path)
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return err
	}
	tmp, err := os.CreateTemp(dir, keyFileName+".tmp-*")
	if err != nil {
		return err
	}
	tmpName := tmp.Name()
	defer func() { _ = os.Remove(tmpName) }()
	if err := tmp.Chmod(0o600); err != nil {
		tmp.Close()
		return err
	}
	if _, err := tmp.WriteString(base64.StdEncoding.EncodeToString(key)); err != nil {
		tmp.Close()
		return err
	}
	if err := tmp.Sync(); err != nil {
		tmp.Close()
		return err
	}
	if err := tmp.Close(); err != nil {
		return err
	}
	return os.Rename(tmpName, path)
}

func wipe(b []byte) {
	for i := range b {
		b[i] = 0
	}
}
