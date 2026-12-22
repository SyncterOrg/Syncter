//go:build windows

package resticops

import (
	"fmt"
	"syscall"
)

func errnoPermission() error { return fmt.Errorf("path: %w", syscall.EACCES) }
func errnoDiskFull() error   { return fmt.Errorf("path: %w", syscall.ENOSPC) }
