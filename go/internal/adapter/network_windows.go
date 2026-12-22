package adapter

import (
	"errors"

	"golang.org/x/sys/windows"
)

// isNetworkPathError reports a Windows share that does not answer. Go counts
// ERROR_BAD_NETPATH as "does not exist".
func isNetworkPathError(err error) bool {
	for _, code := range []error{windows.ERROR_BAD_NETPATH, windows.ERROR_BAD_NET_NAME, windows.ERROR_NETNAME_DELETED, windows.ERROR_NETWORK_UNREACHABLE, windows.ERROR_HOST_UNREACHABLE} {
		if errors.Is(err, code) {
			return true
		}
	}
	return false
}
