//go:build !unix && !windows

package vault

import "os"

func lockFile(f *os.File) error   { return nil }
func unlockFile(f *os.File) error { return nil }

func tryLockFile(f *os.File) error { return nil }
