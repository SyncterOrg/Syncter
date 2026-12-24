//go:build !unix && !windows

package locations

// FreeBytes returns the bytes available on the disk that holds dir. ok is
// false on this system: the low-space warning is then not shown.
func FreeBytes(dir string) (int64, bool) {
	return 0, false
}
