//go:build ios && arm64

package main

import _ "unsafe"

// storj.io/common/internal/hmacsha512 references internal/cpu.sysctlEnabled
// without an !ios build constraint. Go's ios internal/cpu package does not
// define that symbol. iOS does not expose the macOS sysctl CPU-feature probe
// used by the reference implementation, so provide a safe false result.
//
//go:linkname sysctlEnabled internal/cpu.sysctlEnabled
func sysctlEnabled(name []byte) bool { return false }

func init() {
	_ = sysctlEnabled
}
