//go:build windows

package drive

import (
	"context"
	"errors"
	"fmt"
	"os/exec"
	"strconv"
	"strings"
	"time"

	"golang.org/x/sys/windows"
)

// mountDrive maps the drive with WebClient. The secret is in the URL path
// because WebClient's default BasicAuthLevel does not send Basic over HTTP.
func mountDrive(_, secret string, port int, name string) (MountResult, error) {
	if out, err := runNet(mountTimeout, "start", "WebClient"); err != nil && !strings.Contains(string(out), "already been started") {
		return MountResult{}, &Error{Code: "MOUNT_FAILED", Message: "the WebClient service could not start"}
	}
	letter, err := freeDriveLetter()
	if err != nil {
		return MountResult{}, &Error{Code: "MOUNT_FAILED", Message: "no free drive letter"}
	}
	if _, err := runNet(mountTimeout, "use", letter, windowsMountURL(secret, port, name), "/persistent:no"); err != nil {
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
	if out, err := runNet(unmountTimeout, "use", st.DriveLetter, "/delete", "/y"); err != nil {
		return fmt.Errorf("the mapped drive could not be removed: %s", strings.TrimSpace(string(out)))
	}
	return nil
}

// mountedDrive finds the letter of an earlier mount that still leads to this
// server, so opening the drive again does not take another letter.
func mountedDrive(st mountState, port int) (MountResult, bool) {
	if st.DriveLetter == "" {
		return MountResult{}, false
	}
	out, err := runNet(unmountTimeout, "use", st.DriveLetter)
	if err != nil || !strings.Contains(string(out), strconv.Itoa(port)) {
		return MountResult{}, false
	}
	return MountResult{Method: "webclient", DriveLetter: st.DriveLetter, Address: plainAddress(port)}, true
}

// runNet runs the Windows net command and ends it after limit.
func runNet(limit time.Duration, args ...string) ([]byte, error) {
	ctx, cancel := context.WithTimeout(context.Background(), limit)
	defer cancel()
	cmd := exec.CommandContext(ctx, "net", args...)
	cmd.WaitDelay = time.Second // net leaves its output open to the program it starts
	return cmd.CombinedOutput()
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
