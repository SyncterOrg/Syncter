package devicekey

import (
	"bytes"
	"encoding/base64"
	"errors"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
)

// fakeCredentials is an in-memory credential store. failSet makes it behave
// like a locked store.
type fakeCredentials struct {
	items   map[string]string
	failSet bool
	getErr  error
}

func (f *fakeCredentials) Get(service, account string) (string, error) {
	if f.getErr != nil {
		return "", f.getErr
	}
	v, ok := f.items[service+"/"+account]
	if !ok {
		return "", ErrNotFound
	}
	return v, nil
}

func (f *fakeCredentials) Set(service, account, secret string) error {
	if f.failSet {
		return errors.New("store locked")
	}
	f.items[service+"/"+account] = secret
	return nil
}

func TestEnsureStoresKeyInCredentialStore(t *testing.T) {
	dir := t.TempDir()
	fake := &fakeCredentials{items: map[string]string{}}
	b := backend{creds: fake}

	key, err := b.ensure(dir)
	if err != nil || len(key) != KeySize {
		t.Fatalf("ensure: %v, %d bytes", err, len(key))
	}
	again, err := b.ensure(dir)
	if err != nil || string(again) != string(key) {
		t.Fatalf("second ensure changed the key: %v", err)
	}
	if _, err := os.Stat(filepath.Join(dir, keyFileName)); !errors.Is(err, os.ErrNotExist) {
		t.Fatalf("a key file was written beside a working credential store")
	}
	if len(fake.items) != 1 {
		t.Fatalf("want one credential entry, got %d", len(fake.items))
	}
}

func TestReplaceMakesNewKey(t *testing.T) {
	dir := t.TempDir()
	b := backend{file: true}
	old, err := b.ensure(dir)
	if err != nil {
		t.Fatal(err)
	}
	fresh, err := b.replace(dir)
	if err != nil {
		t.Fatal(err)
	}
	if string(old) == string(fresh) {
		t.Fatal("replace returned the old key")
	}
	read, err := b.read(dir)
	if err != nil || string(read) != string(fresh) {
		t.Fatalf("stored key is not the replaced one: %v", err)
	}
}

func TestKeyFileIsUserOnly(t *testing.T) {
	if runtime.GOOS == "windows" {
		t.Skip("file modes are not checked on Windows")
	}
	dir := t.TempDir()
	b := backend{file: true}
	if _, err := b.ensure(dir); err != nil {
		t.Fatal(err)
	}
	info, err := os.Stat(filepath.Join(dir, keyFileName))
	if err != nil {
		t.Fatal(err)
	}
	if info.Mode().Perm() != 0o600 {
		t.Fatalf("key file mode %v, want 0600", info.Mode().Perm())
	}
	// A file that was made wider is tightened on read.
	if err := os.Chmod(filepath.Join(dir, keyFileName), 0o644); err != nil {
		t.Fatal(err)
	}
	if _, err := b.read(dir); err != nil {
		t.Fatal(err)
	}
	info, _ = os.Stat(filepath.Join(dir, keyFileName))
	if info.Mode().Perm() != 0o600 {
		t.Fatalf("read left mode %v, want 0600", info.Mode().Perm())
	}
}

func TestFallsBackToFileWhenStoreFails(t *testing.T) {
	dir := t.TempDir()
	b := backend{creds: &fakeCredentials{items: map[string]string{}, failSet: true}, file: true}
	key, err := b.ensure(dir)
	if err != nil {
		t.Fatalf("ensure with failing store: %v", err)
	}
	read, err := b.read(dir)
	if err != nil || string(read) != string(key) {
		t.Fatalf("file fallback did not read back: %v", err)
	}
}

func TestWindowsStyleStoreHasNoFileFallback(t *testing.T) {
	dir := t.TempDir()
	b := backend{creds: &fakeCredentials{items: map[string]string{}, failSet: true}, file: false}
	if _, err := b.ensure(dir); !errors.Is(err, ErrUnavailable) {
		t.Fatalf("want ErrUnavailable, got %v", err)
	}
	if _, err := os.Stat(filepath.Join(dir, keyFileName)); !errors.Is(err, os.ErrNotExist) {
		t.Fatal("a key file was written without a file fallback")
	}
}

func TestDamagedKeyIsRefusedWithoutEchoingIt(t *testing.T) {
	dir := t.TempDir()
	damaged := "not-a-key-but-secret-looking-text"
	if err := os.WriteFile(filepath.Join(dir, keyFileName), []byte(damaged), 0o600); err != nil {
		t.Fatal(err)
	}
	_, err := backend{file: true}.read(dir)
	if err == nil {
		t.Fatal("damaged key file was accepted")
	}
	if strings.Contains(err.Error(), damaged) {
		t.Fatalf("error shows the file content: %v", err)
	}
}

func TestErrorsNeverShowKey(t *testing.T) {
	dir := t.TempDir()
	b := backend{file: true}
	key, err := b.ensure(dir)
	if err != nil {
		t.Fatal(err)
	}
	encoded := base64.StdEncoding.EncodeToString(key)
	if err := os.WriteFile(filepath.Join(dir, keyFileName), []byte(encoded[:10]), 0o600); err != nil {
		t.Fatal(err)
	}
	if _, err := b.read(dir); err != nil && strings.Contains(err.Error(), encoded) {
		t.Fatal("error shows the key")
	}
}

// The Keychain does not answer for a moment. The key it holds is not "missing": nothing
// may replace it.
func TestStoreThatDoesNotAnswerKeepsItsKey(t *testing.T) {
	dir := t.TempDir()
	creds := &fakeCredentials{items: map[string]string{}}
	b := backend{creds: creds, file: true}
	want, err := b.ensure(dir)
	if err != nil {
		t.Fatal(err)
	}
	creds.getErr = errors.New("the keychain does not answer")
	if _, err := b.read(dir); !errors.Is(err, ErrUnavailable) {
		t.Fatalf("read = %v, want ErrUnavailable", err)
	}
	made, err := b.ensure(dir)
	if err != nil {
		t.Fatal(err)
	}
	creds.getErr = nil
	if secret := creds.items[service+"/"+account(dir)]; secret != base64.StdEncoding.EncodeToString(want) {
		t.Fatal("the key in the credential store was replaced")
	}
	// The new key opens what was made with it, also when the store answers again.
	if got, err := b.read(dir); err != nil || !bytes.Equal(got, made) {
		t.Fatalf("read does not give the key that ensure returned: %v", err)
	}
}
