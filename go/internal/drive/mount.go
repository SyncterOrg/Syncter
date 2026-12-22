package drive

import (
	"fmt"
	"net/url"
	"time"
)

// The mount commands of a system can wait on a dialog or on a server that is
// gone, so each one has an end.
const (
	mountTimeout   = 2 * time.Minute
	unmountTimeout = 20 * time.Second
)

// MountResult says how the drive was added to the desktop. Address carries the
// secret only for method "address", the one case where the person copies a
// connection string; every other result is secret free.
type MountResult struct {
	Method      string `json:"method"`
	DriveLetter string `json:"drive_letter,omitempty"`
	Address     string `json:"address"`
	// AddressHasSecret is true only when Address is the connection string
	// with the secret, for the copy button on other Linux desktops.
	AddressHasSecret bool `json:"address_has_secret"`
	// MountPoint is where macOS put the volume. It is recorded for the next
	// unmount and never returned to the app.
	MountPoint string `json:"-"`
}

// plainAddress is the server address with no secret.
func plainAddress(port int) string {
	return fmt.Sprintf("http://127.0.0.1:%d/", port)
}

// davURL is a WebDAV URL with the secret as the Basic password, at the drive
// name's folder. The desktop names the mount after that folder. scheme is
// "http", "dav" (GNOME) or "webdav" (KDE).
func davURL(scheme, secret string, port int, name string) string {
	u := url.URL{
		Scheme: scheme,
		User:   url.UserPassword(DriveUser, secret),
		Host:   fmt.Sprintf("127.0.0.1:%d", port),
		Path:   "/" + name + "/",
	}
	return u.String()
}

// windowsMountURL is the WebClient address: the secret is the first path
// segment, because WebClient does not send Basic over plain HTTP.
func windowsMountURL(secret string, port int, name string) string {
	u := url.URL{
		Scheme: "http",
		Host:   fmt.Sprintf("127.0.0.1:%d", port),
		Path:   "/" + secret + "/" + name + "/",
	}
	return u.String()
}
