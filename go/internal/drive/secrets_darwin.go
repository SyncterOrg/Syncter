//go:build darwin

package drive

import (
	"bytes"
	"encoding/hex"
	"errors"
	"os/exec"
	"strings"
)

// The login keychain entry of the drive secret.
const (
	keychainService = "com.syncter.drive"
	keychainAccount = "secret"
	// errSecItemNotFound is the exit status of security(1) for a missing item.
	errSecItemNotFound = 44
)

// keychainSecrets keeps the secret in the login keychain. It uses the security
// tool so no cgo is needed. The value goes through stdin, never argv.
type keychainSecrets struct {
	run func(stdin string, args ...string) (string, error)
}

// NewSecrets returns the macOS keychain storage.
func NewSecrets(string) Secrets { return keychainSecrets{run: runSecurity} }

func runSecurity(stdin string, args ...string) (string, error) {
	cmd := exec.Command("/usr/bin/security", args...)
	cmd.Stdin = strings.NewReader(stdin)
	var out bytes.Buffer
	cmd.Stdout = &out
	err := cmd.Run()
	return out.String(), err
}

func (k keychainSecrets) Load() (string, bool, error) {
	out, err := k.run("", "find-generic-password", "-s", keychainService, "-a", keychainAccount, "-w")
	if isNotFound(err) {
		return "", false, nil
	}
	if err != nil {
		return "", false, errors.New("the drive secret could not be read from the keychain")
	}
	secret := strings.TrimRight(out, "\n")
	return secret, secret != "", nil
}

func (k keychainSecrets) Save(secret string) error {
	// -X takes the value as hex, so the secret stays out of the command line.
	line := "add-generic-password -U -s " + keychainService + " -a " + keychainAccount +
		" -X " + hex.EncodeToString([]byte(secret)) + "\n"
	if _, err := k.run(line, "-i"); err != nil {
		return errors.New("the drive secret could not be saved to the keychain")
	}
	return nil
}

func (k keychainSecrets) Delete() error {
	_, err := k.run("", "delete-generic-password", "-s", keychainService, "-a", keychainAccount)
	if err != nil && !isNotFound(err) {
		return errors.New("the drive secret could not be removed from the keychain")
	}
	return nil
}

func isNotFound(err error) bool {
	var ee *exec.ExitError
	return errors.As(err, &ee) && ee.ExitCode() == errSecItemNotFound
}
