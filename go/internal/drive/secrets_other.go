//go:build !linux && !darwin && !windows

package drive

import "errors"

// NewSecrets has no secure storage on this platform: the drive is desktop only.
func NewSecrets(string) Secrets { return unsupportedSecrets{} }

type unsupportedSecrets struct{}

var errNoSecureStorage = errors.New("no secure storage on this platform")

func (unsupportedSecrets) Load() (string, bool, error) { return "", false, errNoSecureStorage }
func (unsupportedSecrets) Save(string) error           { return errNoSecureStorage }
func (unsupportedSecrets) Delete() error               { return errNoSecureStorage }
