//go:build windows

package resticops

import (
	"errors"
	"syscall"
)

const (
	errorSharingViolation syscall.Errno = 32
	errorLockViolation    syscall.Errno = 33
	errorDiskFull         syscall.Errno = 112
	errorHandleDiskFull   syscall.Errno = 39
)

func platformPermissionError(err error) bool {
	return errors.Is(err, syscall.EACCES) || errors.Is(err, syscall.EPERM) ||
		errors.Is(err, errorSharingViolation) || errors.Is(err, errorLockViolation)
}

func platformDiskFullError(err error) bool {
	return errors.Is(err, errorDiskFull) || errors.Is(err, errorHandleDiskFull) ||
		errors.Is(err, syscall.ENOSPC)
}

func platformSourceReason(err error) string {
	switch {
	case errors.Is(err, errorSharingViolation), errors.Is(err, errorLockViolation),
		errors.Is(err, syscall.EBUSY):
		return SourceReasonInUse
	case errors.Is(err, syscall.ENOTDIR), errors.Is(err, syscall.ENOENT):
		return SourceReasonMissing
	}
	return ""
}
