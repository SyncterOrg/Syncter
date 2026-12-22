//go:build darwin

package drive

import (
	"os/exec"
	"strings"
)

// mountDrive mounts the drive the way Finder's Connect to Server does. The
// script carries the address with the secret, so it goes to osascript on stdin.
// It prints the mount point, which the mount record keeps for the unmount.
func mountDrive(_, secret string, port int, name string) (MountResult, error) {
	out, err := osascriptCommand(mountScript(davURL("http", secret, port, name))).Output()
	if err != nil {
		return MountResult{}, &Error{Code: "MOUNT_FAILED", Message: "the drive could not be mounted in Finder"}
	}
	return MountResult{Method: "finder", Address: plainAddress(port), MountPoint: strings.TrimSpace(string(out))}, nil
}

// unmountDrive unmounts the volume the mount record names. Without a record,
// or without a mount point, there is nothing to remove.
func unmountDrive(dataDir string) error {
	st, ok, err := loadMountState(dataDir)
	if err != nil || !ok || st.MountPoint == "" {
		return err
	}
	if err := exec.Command("/usr/sbin/diskutil", "unmount", st.MountPoint).Run(); err != nil {
		return &Error{Code: "MOUNT_FAILED", Message: "the Finder volume could not be unmounted"}
	}
	return nil
}

// mountScript is the AppleScript behind Finder's Connect to Server. It returns
// the POSIX path of the new volume, or "" when Finder gives none.
func mountScript(address string) string {
	return `set mountPoint to ""
set theVolume to mount volume "` + strings.ReplaceAll(address, `"`, `\"`) + `"
try
	set mountPoint to POSIX path of theVolume
end try
return mountPoint`
}

// osascriptCommand runs script with osascript. "-" makes osascript read the
// script from stdin, so the process list never shows the secret.
func osascriptCommand(script string) *exec.Cmd {
	cmd := exec.Command("/usr/bin/osascript", "-")
	cmd.Stdin = strings.NewReader(script)
	return cmd
}
