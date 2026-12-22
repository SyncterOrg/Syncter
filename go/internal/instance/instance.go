// Package instance holds process-lifetime exclusive locks in the data
// directory: app.lock says the desktop app is running, scheduler.lock says
// which process (the app or `syncter daemon`) runs scheduled work.
package instance

import (
	"errors"
	"io/fs"
	"os"
	"path/filepath"
	"sync"
	"time"
)

// LockFile is the name of the lock file inside the directory passed to Acquire.
const LockFile = "app.lock"

// SchedulerLockFile is held by whichever process runs scheduled backups and
// folder syncs, so the app and the daemon never both run them.
const SchedulerLockFile = "scheduler.lock"

// BackupLockFile is held by the process that owns the shared backup slot, so
// manual backups in the app never overlap scheduled backups, maintenance or
// folder sync in a headless daemon.
const BackupLockFile = "backup.lock"

// ErrHeld means another process already holds the app lock.
var ErrHeld = errors.New("app lock is held by another process")

// Acquire takes an exclusive lock on <dir>/app.lock. The returned release
// function gives the lock back; it is safe to call more than once. On ErrHeld
// or any other error, no lock is held and release is nil.
func Acquire(dir string) (release func(), err error) {
	return AcquireFile(dir, LockFile)
}

// AcquireFile is Acquire for the lock file <dir>/<name>. A process that asks
// whether the lock is held takes it for a moment, so a held lock is tried again
// for a tenth of a second.
func AcquireFile(dir, name string) (release func(), err error) {
	for try := 0; ; try++ {
		release, err = TryAcquireFile(dir, name)
		if !errors.Is(err, ErrHeld) || try == 5 {
			return release, err
		}
		time.Sleep(20 * time.Millisecond)
	}
}

// TryAcquireFile is AcquireFile with a single try, for callers that ask again
// anyway.
func TryAcquireFile(dir, name string) (release func(), err error) {
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return nil, err
	}
	f, err := os.OpenFile(filepath.Join(dir, name), os.O_RDWR|os.O_CREATE, 0o600)
	if err != nil {
		return nil, err
	}
	if err := tryLock(f); err != nil {
		_ = f.Close()
		if errors.Is(err, ErrHeld) {
			return nil, ErrHeld
		}
		return nil, err
	}
	var once sync.Once
	return func() {
		once.Do(func() {
			_ = unlock(f)
			_ = f.Close()
		})
	}, nil
}

// Held reports whether the lock file exists and is locked by another process.
// A missing lock file means the app is not running and nothing is created. Any
// unexpected error is reported as held, so callers fail safe.
func Held(dir string) bool {
	return HeldFile(dir, LockFile)
}

// HeldFile is Held for the lock file <dir>/<name>.
func HeldFile(dir, name string) bool {
	if _, err := os.Stat(filepath.Join(dir, name)); err != nil {
		return !errors.Is(err, fs.ErrNotExist)
	}
	release, err := TryAcquireFile(dir, name)
	if err == nil {
		release()
		return false
	}
	return true
}
