//go:build linux

package drive

import (
	"io"
	"os"
	"syscall"
)

// NewSecrets returns the Linux secure storage: the shared key file in dataDir.
// No keyring is used on Linux.
func NewSecrets(dataDir string) Secrets {
	return keyFileSecrets{dir: dataDir, lock: fcntlLock}
}

// fcntlLock takes the exclusive record lock the app takes on the key file's
// lock file, so both sides take turns.
func fcntlLock(f *os.File) (func(), error) {
	if err := syscall.FcntlFlock(f.Fd(), syscall.F_SETLKW, &syscall.Flock_t{
		Type:   syscall.F_WRLCK,
		Whence: io.SeekStart,
	}); err != nil {
		return nil, err
	}
	return func() {}, nil
}
