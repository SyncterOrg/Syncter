//go:build unix

package vault

import (
	"os"

	"golang.org/x/sys/unix"
)

// lockFile takes a whole-file blocking exclusive fcntl lock. This is the same
// mechanism the Dart app uses (F_SETLKW, F_WRLCK); flock locks do not
// interoperate with it.
func lockFile(f *os.File) error {
	for {
		err := unix.FcntlFlock(f.Fd(), unix.F_SETLKW, &unix.Flock_t{
			Type:   unix.F_WRLCK,
			Whence: 0,
			Start:  0,
			Len:    0,
		})
		if err == unix.EINTR {
			continue
		}
		return err
	}
}

// tryLockFile is lockFile without the wait: it fails when another process holds the
// lock.
func tryLockFile(f *os.File) error {
	return unix.FcntlFlock(f.Fd(), unix.F_SETLK, &unix.Flock_t{Type: unix.F_WRLCK})
}

// unlockFile releases the whole-file fcntl lock.
func unlockFile(f *os.File) error {
	for {
		err := unix.FcntlFlock(f.Fd(), unix.F_SETLK, &unix.Flock_t{
			Type:   unix.F_UNLCK,
			Whence: 0,
			Start:  0,
			Len:    0,
		})
		if err == unix.EINTR {
			continue
		}
		return err
	}
}
