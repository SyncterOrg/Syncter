//go:build !darwin && !windows && !linux

package drive

// mountDrive has no mount step on this platform: the drive is desktop only.
func mountDrive(string, string, int, string) (MountResult, error) {
	return MountResult{}, &Error{Code: "MOUNT_UNSUPPORTED", Message: "the drive cannot be mounted on this platform"}
}

func unmountDrive(string) error { return nil }

func mountedDrive(mountState, int) (MountResult, bool) { return MountResult{}, false }
