//go:build windows

package drive

import (
	"errors"
	"fmt"
	"os/exec"
	"strings"

	"golang.org/x/sys/windows"
)

// mountDrive maps the drive with WebClient. The secret is in the URL path
// because WebClient's default BasicAuthLevel does not send Basic over HTTP.
func mountDrive(_, secret string, port int, name string) (MountResult, error) {
	if out, err := exec.Command("net", "start", "WebClient").CombinedOutput(); err != nil && !strings.Contains(string(out), "already been started") {
		return MountResult{}, &Error{Code: "MOUNT_FAILED", Message: "the WebClient service could not start"}
	}
	letter, err := freeDriveLetter()
	if err != nil {
		return MountResult{}, &Error{Code: "MOUNT_FAILED", Message: "no free drive letter"}
	}
	if err := exec.Command("net", "use", letter, windowsMountURL(secret, port, name), "/persistent:no").Run(); err != nil {
		return MountResult{}, &Error{Code: "MOUNT_FAILED", Message: "the drive could not be mapped"}
	}
	return MountResult{Method: "webclient", DriveLetter: letter, Address: plainAddress(port)}, nil
}

// unmountDrive releases the letter the mount record names, if any. The record
// itself is removed by the caller once this succeeds.
func unmountDrive(dataDir string) error {
	st, ok, err := loadMountState(dataDir)
	if err != nil || !ok || st.DriveLetter == "" {
		return err
	}
	if out, err := exec.Command("net", "use", st.DriveLetter, "/delete", "/y").CombinedOutput(); err != nil {
		return fmt.Errorf("the mapped drive could not be removed: %s", strings.TrimSpace(string(out)))
	}
	return nil
}

// freeDriveLetter returns the first unused letter from Z down.
func freeDriveLetter() (string, error) {
	mask, err := windows.GetLogicalDrives()
	if err != nil {
		return "", err
	}
	for c := 'Z'; c >= 'D'; c-- {
		if mask&(1<<uint(c-'A')) == 0 {
			return string(c) + ":", nil
		}
	}
	return "", errors.New("no free drive letter")
}
