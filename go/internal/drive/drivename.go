package drive

import (
	"errors"
	"strings"
	"unicode/utf8"

	"github.com/SyncterOrg/Syncter/go/internal/store"
)

// PrefName holds the drive name the desktop shows.
const PrefName = "drive.name"

// DefaultName is the drive name until the person renames it.
const DefaultName = "Syncter"

const (
	maxNameLength = 64
	// nameForbidden are the characters Windows and the desktop file managers
	// refuse in a folder name, and that break mount and bookmark addresses.
	nameForbidden = `/\:*?"<>|`
)

// ValidateName reports why name cannot be the drive name, with a stable error
// code for each reason. It returns nil for a usable name.
func ValidateName(name string) error {
	if n := utf8.RuneCountInString(name); n < 1 || n > maxNameLength {
		return &Error{Code: "DRIVE_NAME_LENGTH", Message: "the drive name must be 1 to 64 characters"}
	}
	for _, r := range name {
		if r < 0x20 || r == 0x7f || strings.ContainsRune(nameForbidden, r) {
			return &Error{Code: "DRIVE_NAME_CHARACTER", Message: "the drive name has a character that is not allowed"}
		}
	}
	if strings.HasPrefix(name, " ") || strings.HasSuffix(name, " ") ||
		strings.HasPrefix(name, ".") || strings.HasSuffix(name, ".") {
		return &Error{Code: "DRIVE_NAME_EDGE", Message: "the drive name cannot start or end with a space or a dot"}
	}
	for _, reserved := range []string{topConnections, topPairs, topBackups} {
		if strings.EqualFold(name, reserved) {
			return &Error{Code: "DRIVE_NAME_RESERVED", Message: "the drive name is the name of one of the drive's folders"}
		}
	}
	return nil
}

// Name returns the drive name, or DefaultName when none is saved.
func (d *Drive) Name() (string, error) {
	var name string
	err := d.withStore(func(st *store.Store) error {
		v, err := st.Preference(PrefName)
		if errors.Is(err, store.ErrNotFound) {
			name = DefaultName
			return nil
		}
		if err != nil {
			return err
		}
		name = v
		return nil
	})
	return name, err
}

// Rename saves a new drive name. A drive that runs keeps serving; the desktop
// mount moves to the new name on the next Mount.
func (d *Drive) Rename(name string) (Status, error) {
	if err := ValidateName(name); err != nil {
		return Status{}, err
	}
	err := d.withStore(func(st *store.Store) error {
		return st.SetPreference(PrefName, name)
	})
	if err != nil {
		return Status{}, &Error{Code: "STORE_ERROR", Message: err.Error()}
	}
	d.refreshNames()
	return d.statusOrEmpty(), nil
}
