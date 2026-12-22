package drive

import (
	"context"
	"errors"
	"io"
	"os"
	"strings"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/locations"
)

// Top-level folder names. They are fixed on every platform.
const (
	topConnections = "Connections"
	topPairs       = "Sync pairs"
	topBackups     = "Backups"
	latestName     = "Latest"
)

// Named is one item of a folder: its display name and the key the engine
// uses for it (connection remote name, pair ID or repository token).
type Named struct {
	Name string
	Key  string
}

// Snapshot is one backup snapshot. ID is its hex ID.
type Snapshot struct {
	ID   string
	Time time.Time
}

// Catalog gives the names the drive shows. The engine reads them from the app
// database and the vault. Lists are in display order.
type Catalog interface {
	Connections(ctx context.Context) ([]Named, error)
	SyncPairs(ctx context.Context) ([]Named, error)
	// PairSides lists one pair's folders: each source, then each destination,
	// keyed by their side keys ("a0", "b0", ...).
	PairSides(ctx context.Context, pairKey string) ([]Named, error)
	Backups(ctx context.Context) ([]Named, error)
	// Snapshots lists one repository's snapshots in ascending time order. It
	// returns none when the engine does not hold the repository's password.
	Snapshots(ctx context.Context, repo string) ([]Snapshot, error)
}

// Entry is one item inside a Location, as the drive sees it.
type Entry struct {
	Name    string
	IsDir   bool
	Size    int64
	ModTime time.Time
}

// Files is the Location operations the drive needs. Each method takes a
// Location ID. The engine checks capabilities, the write-block and policy
// inside these methods, so every write reaches the same checks as the app.
type Files interface {
	Stat(ctx context.Context, id string) (Entry, error)
	List(ctx context.Context, id string) ([]Entry, error)
	// Open returns the content from offset on.
	Open(ctx context.Context, id string, offset int64) (io.ReadCloser, error)
	// Create writes body to the file id, replacing any file there. The old file
	// stays when body ends with an error.
	Create(ctx context.Context, id string, body io.Reader) error
	Mkdir(ctx context.Context, id string) error
	Remove(ctx context.Context, id string, isDir bool) error
	Move(ctx context.Context, from, to string, isDir bool) error
	// Replace moves from to to and takes the place of the item there, which
	// goes only once from has arrived.
	Replace(ctx context.Context, from, to string) error
	// Same reports whether two IDs name one item, also through two routes or in
	// two letter cases.
	Same(ctx context.Context, a, b string) bool
}

// place is what a WebDAV path names: a virtual folder of the drive, or a
// Location. A Location path is returned even when nothing exists there yet,
// so a create can name it; Files reports the missing folder.
type place struct {
	virtual bool
	names   []string // virtual folder: child names, all folders
	id      string   // Location ID
}

// place maps the path parts of a WebDAV name to the drive's places.
func (d *Drive) place(ctx context.Context, parts []string) (place, error) {
	if len(parts) == 0 {
		return place{virtual: true, names: []string{topConnections, topPairs, topBackups}}, nil
	}
	switch parts[0] {
	case topConnections:
		return d.connectionsPlace(ctx, parts[1:])
	case topPairs:
		return d.pairsPlace(ctx, parts[1:])
	case topBackups:
		return d.backupsPlace(ctx, parts[1:])
	}
	return place{}, os.ErrNotExist
}

func (d *Drive) connectionsPlace(ctx context.Context, parts []string) (place, error) {
	items, err := d.cat.Connections(ctx)
	if err != nil {
		return place{}, err
	}
	if len(parts) == 0 {
		return place{virtual: true, names: namesOf(items)}, nil
	}
	key, ok := findKey(items, parts[0])
	if !ok {
		return place{}, os.ErrNotExist
	}
	return place{id: connectionID(key, parts[1:])}, nil
}

func (d *Drive) pairsPlace(ctx context.Context, parts []string) (place, error) {
	items, err := d.cat.SyncPairs(ctx)
	if err != nil {
		return place{}, err
	}
	if len(parts) == 0 {
		return place{virtual: true, names: namesOf(items)}, nil
	}
	key, ok := findKey(items, parts[0])
	if !ok {
		return place{}, os.ErrNotExist
	}
	sides, err := d.cat.PairSides(ctx, key)
	if err != nil {
		return place{}, err
	}
	if len(parts) == 1 {
		return place{virtual: true, names: namesOf(sides)}, nil
	}
	side, ok := findKey(sides, parts[1])
	if !ok {
		return place{}, os.ErrNotExist
	}
	return place{id: locations.ID{Kind: locations.KindPair, Head: key, Side: side, Rel: relOf(parts[2:])}.Format()}, nil
}

func (d *Drive) backupsPlace(ctx context.Context, parts []string) (place, error) {
	items, err := d.cat.Backups(ctx)
	if err != nil {
		return place{}, err
	}
	if len(parts) == 0 {
		return place{virtual: true, names: namesOf(items)}, nil
	}
	key, ok := findKey(items, parts[0])
	if !ok {
		return place{}, os.ErrNotExist
	}
	snaps, err := d.snapshots(ctx, key)
	if err != nil {
		return place{}, err
	}
	if len(parts) == 1 {
		return place{virtual: true, names: snapshotFolderNames(snaps)}, nil
	}
	snapID, ok := snapshotForName(snaps, parts[1])
	if !ok {
		return place{}, os.ErrNotExist
	}
	return place{id: locations.ID{Kind: locations.KindSnap, Head: key, Snapshot: snapID, Rel: relOf(parts[2:])}.Format()}, nil
}

// snapshotsKept is how long a backup's snapshot list is used again. One folder
// opened on the desktop asks for it many times in a row.
const snapshotsKept = 15 * time.Second

type snapshotList struct {
	snaps []Snapshot
	at    time.Time
}

// snapshots reads a backup's snapshot list, or takes the one read a moment ago.
func (d *Drive) snapshots(ctx context.Context, key string) ([]Snapshot, error) {
	d.mu.Lock()
	last, ok := d.snaps[key]
	d.mu.Unlock()
	if ok && time.Since(last.at) < snapshotsKept {
		return last.snaps, nil
	}
	snaps, err := d.cat.Snapshots(ctx, key)
	if err != nil || len(snaps) == 0 {
		return snaps, err // an empty list may only mean that the password is not known yet
	}
	d.mu.Lock()
	defer d.mu.Unlock()
	if d.snaps == nil {
		d.snaps = map[string]snapshotList{}
	}
	d.snaps[key] = snapshotList{snaps: snaps, at: time.Now()}
	return snaps, nil
}

// snapshotFolderNames lists the snapshot folders of a backup, then Latest when
// there is a snapshot.
func snapshotFolderNames(snaps []Snapshot) []string {
	names := snapshotNames(snaps)
	if len(snaps) > 0 {
		names = append(names, latestName)
	}
	return names
}

// snapshotForName maps a snapshot folder name, or Latest, to a snapshot ID.
func snapshotForName(snaps []Snapshot, name string) (string, bool) {
	if len(snaps) == 0 {
		return "", false
	}
	if name == latestName {
		return snaps[len(snaps)-1].ID, true
	}
	names := snapshotNames(snaps)
	for i, n := range names {
		if strings.EqualFold(n, name) {
			return snaps[i].ID, true
		}
	}
	return "", false
}

// connectionID is the Location ID of a connection's root plus the rest of
// the path.
func connectionID(remote string, rest []string) string {
	return locations.ID{Kind: locations.KindConn, Head: locations.ConnectionToken(remote), Rel: relOf(rest)}.Format()
}

// relOf joins path parts into the relative path a Location ID carries.
func relOf(parts []string) string { return strings.Join(parts, "/") }

// namesOf returns the display names of a list, made unique in order.
func namesOf(items []Named) []string {
	raw := make([]string, len(items))
	for i, it := range items {
		raw[i] = it.Name
	}
	return uniqueNames(raw)
}

// findKey returns the key of the item whose unique display name is name.
func findKey(items []Named, name string) (string, bool) {
	names := namesOf(items)
	for i, n := range names {
		if strings.EqualFold(n, name) {
			return items[i].Key, true
		}
	}
	return "", false
}

// splitName cuts a WebDAV path into its parts. "/" gives none.
func splitName(name string) []string {
	var out []string
	for _, p := range strings.Split(name, "/") {
		if p != "" && p != "." {
			out = append(out, p)
		}
	}
	return out
}

// Error is a failure from Files, with the Location error code the engine
// reports (NOT_FOUND, CAPABILITY_DENIED, REPOSITORY_WRITE_BLOCKED, ...).
type Error struct {
	Code    string
	Message string
}

func (e *Error) Error() string { return e.Message }

// toOSError maps a failure to the error the WebDAV handler turns into an HTTP
// status: missing paths are 404, refused writes 403.
func toOSError(err error) error {
	var de *Error
	if !errors.As(err, &de) {
		return err
	}
	switch de.Code {
	case "NOT_FOUND", "UNKNOWN_LOCATION", "LISTING_NOT_FOUND":
		return os.ErrNotExist
	case "CAPABILITY_DENIED", "REPOSITORY_WRITE_BLOCKED", "PATH_ESCAPE", "INVALID_LOCATION", "INVALID_NAME", "INVALID_INPUT",
		"PROTECTED_FOLDER", "TRASH_FAILED":
		return os.ErrPermission
	case "NAME_EXISTS":
		return os.ErrExist
	}
	return err
}
