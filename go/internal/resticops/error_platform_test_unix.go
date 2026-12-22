//go:build !windows && !js

package resticops

import "syscall"

func errnoPermission() error { return &pathError{err: syscall.EACCES} }
func errnoDiskFull() error   { return &pathError{err: syscall.ENOSPC} }

type pathError struct{ err error }

func (e *pathError) Error() string { return "path: " + e.err.Error() }
func (e *pathError) Unwrap() error { return e.err }
