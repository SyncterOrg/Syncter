//go:build !windows

package drive

// WindowsFileSizeLimit exists only on Windows.
func WindowsFileSizeLimit() (int64, error) {
	return 0, &Error{Code: "MOUNT_UNSUPPORTED", Message: "the file size limit is a Windows setting"}
}

// FixWindowsFileSizeLimit exists only on Windows.
func FixWindowsFileSizeLimit() (string, error) {
	return "", &Error{Code: "MOUNT_UNSUPPORTED", Message: "the file size limit is a Windows setting"}
}
