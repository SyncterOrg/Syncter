//go:build !windows && !js

package resticops

import (
	"errors"
	"syscall"
)

func platformPermissionError(err error) bool {
	return errors.Is(err, syscall.EACCES) || errors.Is(err, syscall.EPERM) || errors.Is(err, syscall.EROFS)
}

func platformDiskFullError(err error) bool {
	return errors.Is(err, syscall.ENOSPC) || errors.Is(err, syscall.EDQUOT)
}

func platformSourceReason(err error) string {
	switch {
	case errors.Is(err, syscall.EBUSY), errors.Is(err, syscall.ETXTBSY):
		return SourceReasonInUse
	case errors.Is(err, syscall.ENOTDIR), errors.Is(err, syscall.ESTALE):
		return SourceReasonMissing
	}
	return ""
}
