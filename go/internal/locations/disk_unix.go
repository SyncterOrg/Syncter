//go:build unix

package locations

import "golang.org/x/sys/unix"

// FreeBytes returns the bytes available to this user on the disk that holds
// dir. ok is false when the system does not say.
func FreeBytes(dir string) (int64, bool) {
	var st unix.Statfs_t
	if err := unix.Statfs(dir, &st); err != nil {
		return 0, false
	}
	return int64(st.Bavail) * int64(st.Bsize), true
}
