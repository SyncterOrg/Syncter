//go:build !windows

package clipboard

import (
	"errors"
	"time"
)

// CopySecret works on Windows only.
func CopySecret(string, time.Duration) error {
	return errors.New("the app copies secrets itself on this system")
}
