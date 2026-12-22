//go:build darwin || windows

package devicekey

import (
	"errors"
	"runtime"

	"github.com/zalando/go-keyring"
)

// keyringCredentials keeps device keys in the macOS Keychain or the Windows
// Credential Manager.
type keyringCredentials struct{}

func (keyringCredentials) Get(service, account string) (string, error) {
	secret, err := keyring.Get(service, account)
	if errors.Is(err, keyring.ErrNotFound) {
		return "", ErrNotFound
	}
	return secret, err
}

func (keyringCredentials) Set(service, account, secret string) error {
	return keyring.Set(service, account, secret)
}

// platform keeps the key in the credential store. macOS also keeps a file
// fallback for when the Keychain does not answer. Windows has no file: the
// file would need a user-only ACL, which this engine does not set.
func platform() backend {
	return backend{creds: keyringCredentials{}, file: runtime.GOOS == "darwin"}
}
