package keystore

import (
	"encoding/json"
	"errors"
	"slices"
	"sort"
	"time"
)

// ErrOffline means the account server is not reachable and this device has no
// copy of the bundle to read or change.
var ErrOffline = errors.New("keystore: the account server is not reachable and this device has no copy of the keys")

// ClosedError means the server lets this account read nothing in a workspace for now,
// because the workspace asks for two-step sign-in.
type ClosedError struct {
	// BackupIDs are the workspace's backups that this device knows.
	BackupIDs []string
	Err       error
}

func (e *ClosedError) Error() string { return e.Err.Error() }
func (e *ClosedError) Unwrap() error { return e.Err }

// ErrNotOwner means another device owns the backup's settings. Only the owning
// device writes them; other devices read them.
var ErrNotOwner = errors.New("keystore: another device owns these backup settings")

// Keys holds the parts of one account bundle the key store reads and writes.
// Cached is set when the keys came from this device's copy and not from the
// server, so a miss can be checked against the server once.
type Keys struct {
	BackupKeys     Entries
	StorageLogins  Entries
	BackupSettings Entries
	Cached         bool
}

// Source is the account bundle behind the key store. The account package
// implements it. A scope is "" for the personal bundle, or a workspace ID for
// that workspace's bundle.
type Source interface {
	// Available reports whether the bundle can be used: signed in, with the
	// bundle open or its key kept on this device.
	Available() bool
	// DeviceID is this device's ID. It owns the backup settings it writes.
	DeviceID() string
	// Workspaces lists the workspaces whose bundle this device can open.
	Workspaces() []string
	// Read returns the keys of one bundle. With fresh false, a copy this
	// device kept recently may answer (Keys.Cached is then true); with fresh
	// true the server is asked. Offline, it returns the last copy kept here.
	Read(scope string, fresh bool) (Keys, error)
	// Change applies mutate to one bundle and saves it. mutate must not use the
	// Source: it is locked until Change returns.
	Change(scope string, mutate func(*Keys) error) error
}

// BackupSettings is what a backup's settings entry holds. The owning device
// writes it when the backup is created, changed or run. The fields are typed,
// so no access key or login can be stored here by accident.
type BackupSettings struct {
	Name          string `json:"name"`
	OwnerDeviceID string `json:"ownerDeviceId,omitempty"`
	Connection    string `json:"connection,omitempty"`
	// Path is the backup's folder on its storage. Another device opens the
	// backup from it. The app writes it.
	Path string `json:"path,omitempty"`
	// StorageType and StorageName say where the backup lives, for other devices
	// to show. The app writes them; the engine reads them only for the list.
	StorageType string `json:"storageType,omitempty"`
	StorageName string `json:"storageName,omitempty"`
	// WorkspaceID names the workspace whose bundle holds the entry. A caller sets it
	// only to say where a new entry goes.
	WorkspaceID   string          `json:"workspaceId,omitempty"`
	SourceFolders []string        `json:"sourceFolders"`
	Schedule      json.RawMessage `json:"schedule,omitempty"`
	Retention     json.RawMessage `json:"retention,omitempty"`
	// ExcludeRules is the app's rules object. The engine keeps it as it is.
	ExcludeRules json.RawMessage `json:"excludeRules,omitempty"`
	LastStatus   *LastStatus     `json:"lastStatus,omitempty"`
}

// LastStatus is the summary of the backup's last run.
type LastStatus struct {
	At     int64  `json:"at"`
	Size   int64  `json:"size"`
	Result string `json:"result"`
}

// LoginRemoteName is the login key that keeps the rclone remote name the login
// was registered under. The login token is a hash of that name, so another
// device can register the remote from the token alone. It is not a secret and
// is never passed to rclone as a config value.
const LoginRemoteName = "remoteName"

// hasID reports whether a bundle holds any entry for id, live or marker. A
// deletion marker counts, so a backup that was deleted is not found again.
func hasID(k Keys, id string) bool {
	_, keyOK := k.BackupKeys[id]
	_, settingsOK := k.BackupSettings[id]
	return keyOK || settingsOK
}

// maybeElsewhere returns an error when backupID, which no readable bundle has, may be
// in a workspace that cannot be read now. An entry made in scope would then hide the
// backup's real one. A closed workspace other than scope is in the way only when this
// device knows that it has the backup.
func maybeElsewhere(src Source, backupID, scope string) error {
	for _, ws := range src.Workspaces() {
		_, err := src.Read(ws, false)
		var closed *ClosedError
		if err == nil || ws != scope && errors.As(err, &closed) && !slices.Contains(closed.BackupIDs, backupID) {
			continue
		}
		return err
	}
	return nil
}

// readUntil reads one bundle. A copy that has no entry for hit is read again
// from the server once, so a missing key is never reported from a stale copy.
func readUntil(src Source, scope string, hit func(Keys) bool) (Keys, error) {
	k, err := src.Read(scope, false)
	if err != nil || hit(k) || !k.Cached {
		return k, err
	}
	return src.Read(scope, true)
}

// locate finds the bundle that holds backupID: the personal bundle first, then
// each workspace bundle this device can open. A workspace that cannot be read
// is skipped. A personal bundle that cannot be read is an error. Not found
// returns the personal scope.
func locate(src Source, backupID string) (string, Keys, bool, error) {
	return locateWith(src, backupID, false)
}

// locateWith is locate. With fresh true every bundle is read from the server,
// never from a copy kept on this device.
func locateWith(src Source, backupID string, fresh bool) (string, Keys, bool, error) {
	return findIn(src, fresh, func(k Keys) bool { return hasID(k, backupID) })
}

// findIn returns the bundle whose keys satisfy hit: the personal bundle first,
// then each workspace bundle this device can open. A workspace that cannot be
// read is skipped. Not found returns the personal scope and false.
func findIn(src Source, fresh bool, hit func(Keys) bool) (string, Keys, bool, error) {
	read := func(scope string) (Keys, error) {
		if fresh {
			return src.Read(scope, true)
		}
		return readUntil(src, scope, hit)
	}
	personal, err := read("")
	if err != nil {
		return "", Keys{}, false, err
	}
	if hit(personal) {
		return "", personal, true, nil
	}
	ids := append([]string(nil), src.Workspaces()...)
	sort.Strings(ids)
	for _, ws := range ids {
		k, err := read(ws)
		if err != nil {
			continue
		}
		if hit(k) {
			return ws, k, true, nil
		}
	}
	return "", personal, false, nil
}

// liveJSON returns the live value of id, if any.
func liveJSON(e Entries, id string) (json.RawMessage, bool) {
	entry, ok := e[id]
	if !ok || entry.Deleted {
		return nil, false
	}
	return entry.Value, true
}

// nowMillis is the change time written with every bundle entry.
func nowMillis() int64 { return time.Now().UnixMilli() }
