//go:build darwin && !cgo

package trash

// moveToTrash has no trash call without cgo. The delete is refused, not made
// permanent.
func moveToTrash(string) error { return ErrUnsupported }
