//go:build windows

package resticops

import (
	"fmt"
	"syscall"
	"testing"
)

func TestWindowsSharingAndLockViolationsAreInUse(t *testing.T) {
	for _, errno := range []syscall.Errno{errorSharingViolation, errorLockViolation} {
		if got := ClassifySourceError(fmt.Errorf("open: %w", errno)); got != SourceReasonInUse {
			t.Fatalf("ClassifySourceError(%d) = %q, want %q", errno, got, SourceReasonInUse)
		}
	}
}
