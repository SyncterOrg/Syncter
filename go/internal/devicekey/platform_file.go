//go:build !darwin && !windows

package devicekey

// platform keeps the key only in the key file on Linux and other systems. No
// keyring is read: Linux keeps Syncter's values in its own private files.
func platform() backend {
	return backend{file: true}
}
