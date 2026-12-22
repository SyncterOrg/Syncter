//go:build linux

package drive

import (
	"os"
	"path/filepath"
	"strings"
)

// Sidebar files of the two desktops that get a bookmark.
const (
	gtkBookmarksRel = ".config/gtk-3.0/bookmarks"
	kdePlacesRel    = ".local/share/user-places.xbel"
)

// mountDrive adds the drive to the GNOME Files and KDE Dolphin sidebars. Other
// desktops get the connection address, copied by the person.
func mountDrive(_, secret string, port int, name string) (MountResult, error) {
	if !gnomeOrKDE() {
		return MountResult{Method: "address", Address: davURL("http", secret, port, name), AddressHasSecret: true}, nil
	}
	home, err := os.UserHomeDir()
	if err != nil {
		return MountResult{}, &Error{Code: "MOUNT_FAILED", Message: "the home folder is unknown"}
	}
	if err := editGtkBookmarks(filepath.Join(home, gtkBookmarksRel), gtkBookmarkLine(secret, port, name)); err != nil {
		return MountResult{}, &Error{Code: "MOUNT_FAILED", Message: "the GNOME Files bookmark could not be added"}
	}
	if err := editXbel(filepath.Join(home, kdePlacesRel), xbelBookmark(secret, port, name)); err != nil {
		return MountResult{}, &Error{Code: "MOUNT_FAILED", Message: "the Dolphin place could not be added"}
	}
	return MountResult{Method: "bookmark", Address: plainAddress(port)}, nil
}

// mountedDrive reports false: adding the same bookmark again replaces it.
func mountedDrive(mountState, int) (MountResult, bool) { return MountResult{}, false }

// unmountDrive removes only the drive's own bookmark lines and places, under
// any name they carried.
func unmountDrive(string) error {
	home, err := os.UserHomeDir()
	if err != nil {
		return err
	}
	if err := editGtkBookmarks(filepath.Join(home, gtkBookmarksRel), ""); err != nil {
		return err
	}
	return editXbel(filepath.Join(home, kdePlacesRel), "")
}

// gnomeOrKDE reports whether the session is GNOME or KDE, by XDG_CURRENT_DESKTOP.
func gnomeOrKDE() bool {
	desktop := strings.ToUpper(os.Getenv("XDG_CURRENT_DESKTOP"))
	return strings.Contains(desktop, "GNOME") || strings.Contains(desktop, "KDE")
}
