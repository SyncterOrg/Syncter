//go:build !darwin && !linux && !windows

package trash

// moveToTrash has no trash on this platform.
func moveToTrash(string) error { return ErrUnsupported }
