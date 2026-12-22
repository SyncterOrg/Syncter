package locations

import (
	"path"
	"path/filepath"
	"strings"
)

// Repository is a connected restic repository, by the address the engine
// uses for it. Remote is "local" for repositories on this device.
type Repository struct {
	Remote string
	Path   string
}

// Sources is what the engine knows about places. Resolve and GuardWrite read
// it; the engine implements it, tests fake it.
type Sources interface {
	// LocalPlaces maps each local place key to its absolute folder.
	LocalPlaces() map[string]string
	// Remotes lists the rclone remote names the engine holds.
	Remotes() []string
	// RemoteType returns the rclone backend type of a remote.
	RemoteType(remote string) string
	// Repositories lists the repositories connected or parked in the engine.
	Repositories() []Repository
	// Pair returns the Location IDs (without a path) of a sync pair's two sides.
	Pair(id string) (sideA, sideB string, ok bool)
}

// Resolved is a Location ID mapped to the engine address it stands for.
type Resolved struct {
	ID      ID
	Backend string      // "local", the rclone backend type, or the repository's backend
	Remote  string      // rclone remote name; "local" for folders on this device
	Root    string      // absolute folder (local) or path inside Remote for the Location root
	Repo    *Repository // snap only: the repository the snapshot belongs to
}

// Path is the engine path of the entry at ID.Rel. Only local, conn and pair
// Locations have one; a snapshot's files live in its tree, not on a path.
func (r Resolved) Path() string {
	if r.Remote == "local" {
		return filepath.Join(r.Root, filepath.FromSlash(r.ID.Rel))
	}
	return path.Join(r.Root, r.ID.Rel)
}

// Resolve maps a Location ID to its engine address. The ID's path is kept;
// it is not checked against the file system.
func Resolve(raw string, src Sources) (Resolved, error) {
	id, err := Parse(raw)
	if err != nil {
		return Resolved{}, err
	}
	return resolveID(id, src)
}

func resolveID(id ID, src Sources) (Resolved, error) {
	switch id.Kind {
	case KindLocal:
		dir, ok := src.LocalPlaces()[id.Head]
		if !ok {
			return Resolved{}, failf("UNKNOWN_LOCATION", "no local place %q on this device", id.Head)
		}
		return Resolved{ID: id, Backend: "local", Remote: "local", Root: dir}, nil

	case KindConn:
		remote, ok := findRemote(src, id.Head)
		if !ok {
			return Resolved{}, failf("UNKNOWN_LOCATION", "no connection with that ID")
		}
		return Resolved{ID: id, Backend: src.RemoteType(remote), Remote: remote}, nil

	case KindSnap:
		repo, ok := findRepository(src, id.Head)
		if !ok {
			return Resolved{}, failf("REPOSITORY_NOT_CONNECTED", "connect the repository first")
		}
		backend := "local"
		if repo.Remote != "local" {
			backend = src.RemoteType(repo.Remote)
		}
		return Resolved{ID: id, Backend: backend, Remote: repo.Remote, Repo: &repo}, nil

	case KindPair:
		a, b, ok := src.Pair(id.Head)
		if !ok {
			return Resolved{}, failf("UNKNOWN_LOCATION", "no sync pair with that ID")
		}
		sideID := a
		if id.Side == "b" {
			sideID = b
		}
		side, err := Resolve(sideID, src)
		if err != nil {
			return Resolved{}, err
		}
		if side.ID.Kind != KindLocal && side.ID.Kind != KindConn {
			return Resolved{}, failf("INVALID_LOCATION", "a pair side must be a local or connection Location")
		}
		// The side may name a folder inside its Location; the pair's own rel
		// is added below it.
		root := path.Join(side.Root, side.ID.Rel)
		if side.Remote == "local" {
			root = filepath.Join(side.Root, filepath.FromSlash(side.ID.Rel))
		}
		return Resolved{ID: id, Backend: side.Backend, Remote: side.Remote, Root: root}, nil
	}
	return Resolved{}, failf("INVALID_LOCATION", "unknown location kind %q", id.Kind)
}

func findRemote(src Sources, token string) (string, bool) {
	for _, remote := range src.Remotes() {
		if remote == "" || remote == "local" {
			continue
		}
		if ConnectionToken(remote) == token {
			return remote, true
		}
	}
	return "", false
}

func findRepository(src Sources, token string) (Repository, bool) {
	for _, repo := range src.Repositories() {
		if RepositoryToken(repo.Remote, repo.Path) == token {
			return repo, true
		}
	}
	return Repository{}, false
}

// within reports whether child is parent or lies below it. Local paths use
// the OS separator; remote paths use "/".
func within(local bool, child, parent string) bool {
	clean := path.Clean
	sep := "/"
	if local {
		clean = filepath.Clean
		sep = string(filepath.Separator)
	}
	c, p := clean(child), clean(parent)
	if c == p {
		return true
	}
	if !local && p == "." { // the top of a connection
		return c[0] != '/' && c != ".." && !strings.HasPrefix(c, "../")
	}
	if p != "" && p[len(p)-1:] != sep {
		p += sep
	}
	return len(c) >= len(p) && c[:len(p)] == p
}
