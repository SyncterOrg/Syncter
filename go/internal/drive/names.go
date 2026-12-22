// Package drive serves the Syncter Locations over WebDAV on the loopback
// interface, so the desktop mounts them as a network drive.
package drive

import (
	"fmt"
	"strings"
)

// SnapshotLayout is the folder name of one snapshot: local time, to the minute.
// It has no ":" so that Windows accepts it.
const SnapshotLayout = "2006-01-02 15.04"

// sanitize makes a display name usable as one WebDAV path segment on every
// desktop: characters Windows forbids become "_", and so do dots and spaces
// at the end.
func sanitize(name string) string {
	var b strings.Builder
	for _, r := range name {
		switch {
		case r < 0x20 || r == 0x7f:
			b.WriteRune('_')
		case strings.ContainsRune(`/\:*?"<>|`, r):
			b.WriteRune('_')
		default:
			b.WriteRune(r)
		}
	}
	out := strings.TrimRight(b.String(), " .")
	if out == "" {
		return "_"
	}
	return out
}

// uniqueNames returns one folder name per input, in input order. A name that
// an earlier entry already has gets " (2)", then " (3)". Case is ignored,
// because Windows and macOS folders ignore it.
func uniqueNames(names []string) []string {
	used := map[string]bool{}
	out := make([]string, len(names))
	for i, name := range names {
		base := sanitize(name)
		candidate := base
		for n := 2; used[strings.ToLower(candidate)]; n++ {
			candidate = fmt.Sprintf("%s (%d)", base, n)
		}
		used[strings.ToLower(candidate)] = true
		out[i] = candidate
	}
	return out
}

// snapshotNames names snapshots given in ascending time order. Two in one
// minute get " (2)" for the later one, as with any duplicate name.
func snapshotNames(snaps []Snapshot) []string {
	labels := make([]string, len(snaps))
	for i, sn := range snaps {
		labels[i] = sn.Time.Local().Format(SnapshotLayout)
	}
	return uniqueNames(labels)
}
