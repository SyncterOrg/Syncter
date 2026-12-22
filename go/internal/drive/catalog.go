package drive

import (
	"context"
	"encoding/json"
	"errors"
	"path"
	"path/filepath"
	"strconv"
	"strings"

	"github.com/SyncterOrg/Syncter/go/internal/locations"
	"github.com/SyncterOrg/Syncter/go/internal/store"
)

// storeCatalog reads the drive's folder names from the app database, and
// snapshot lists through the engine with the repository password from the
// vault.
type storeCatalog struct{ d *Drive }

// RepositoryKey is the token the engine uses for a repository. A local
// repository has no remote name, so it uses "local", as the engine does.
func RepositoryKey(r store.Repository) string {
	remote := r.RemoteName
	if remote == "" {
		remote = "local"
	}
	return locations.RepositoryToken(remote, r.Path)
}

func (c *storeCatalog) Connections(ctx context.Context) ([]Named, error) {
	var out []Named
	err := c.d.withStore(func(st *store.Store) error {
		conns, err := st.Connections()
		if err != nil {
			return err
		}
		for _, conn := range conns {
			// The rclone remote of a connection is named by its ID.
			out = append(out, Named{Name: conn.DisplayName, Key: conn.ID})
		}
		return nil
	})
	return out, err
}

func (c *storeCatalog) SyncPairs(ctx context.Context) ([]Named, error) {
	var out []Named
	err := c.d.withStore(func(st *store.Store) error {
		pairs, err := st.SyncPairs()
		if err != nil {
			return err
		}
		for _, p := range pairs {
			out = append(out, Named{Name: p.Name, Key: p.ID})
		}
		return nil
	})
	return out, err
}

// PairSides lists the folders of one sync pair: each source, then each
// destination. A name is the side's last folder name with a tag, "(source)"
// or "(destination)"; a side at a connection's root takes the connection's name.
func (c *storeCatalog) PairSides(ctx context.Context, key string) ([]Named, error) {
	var out []Named
	err := c.d.withStore(func(st *store.Store) error {
		p, err := st.SyncPair(key)
		if err != nil {
			return err
		}
		var conns []store.Connection
		for _, letter := range []byte{'a', 'b'} {
			tag := " (source)"
			if letter == 'b' {
				tag = " (destination)"
			}
			for i := 0; ; i++ {
				ep, ok := PairSide(p, SideKey(letter, i))
				if !ok {
					break
				}
				base := sideBaseName(ep)
				if base == "" && ep.Kind == "remote" {
					if conns == nil {
						if conns, err = st.Connections(); err != nil {
							return err
						}
					}
					base = connectionName(conns, PairRemote(ep))
				}
				out = append(out, Named{Name: base + tag, Key: SideKey(letter, i)})
			}
		}
		return nil
	})
	return out, err
}

// sideBaseName is the last folder name of a side, "" at a connection root,
// or "This device" for a local side at a disk root.
func sideBaseName(ep PairEndpoint) string {
	if ep.Kind == "remote" {
		if p := strings.Trim(ep.Path, "/"); p != "" {
			return path.Base(p)
		}
		return ""
	}
	folder := ep.LocalPath
	if folder == "" {
		folder = ep.Path
	}
	// A local side at a disk root has no folder name to show.
	base := filepath.Base(folder)
	if folder == "" || base == "." || base == "/" || base == string(filepath.Separator) || strings.HasSuffix(base, ":") {
		return "This device"
	}
	return base
}

// connectionName is the display name of the connection with a remote name.
func connectionName(conns []store.Connection, remote string) string {
	for _, conn := range conns {
		if conn.ID == remote {
			return conn.DisplayName
		}
	}
	return ""
}

func (c *storeCatalog) Backups(ctx context.Context) ([]Named, error) {
	var out []Named
	err := c.d.withStore(func(st *store.Store) error {
		repos, err := st.Repositories()
		if err != nil {
			return err
		}
		for _, r := range repos {
			if c.d.opts.WorkspaceBackup != nil && c.d.opts.WorkspaceBackup(r.ID) {
				continue
			}
			out = append(out, Named{Name: r.Name, Key: RepositoryKey(r)})
		}
		return nil
	})
	return out, err
}

func (c *storeCatalog) Snapshots(ctx context.Context, key string) ([]Snapshot, error) {
	repo, ok, err := findRepository(c.d, key)
	if err != nil || !ok {
		return nil, err
	}
	password, ok := c.password(repo)
	if !ok {
		return nil, nil
	}
	if c.d.opts.List == nil {
		return nil, errors.New("snapshot listing is not wired")
	}
	snaps, unreadable, err := c.d.opts.List(ctx, repo, password)
	if err == nil {
		c.d.mu.Lock()
		if c.d.unreadable == nil {
			c.d.unreadable = map[string]int{}
		}
		c.d.unreadable[repo.ID] = unreadable
		c.d.mu.Unlock()
	}
	return snaps, err
}

// password returns the repository password from the vault. An absent or
// locked vault gives none, and the backup then lists as empty.
func (c *storeCatalog) password(repo store.Repository) (string, bool) {
	if c.d.opts.Vault == nil {
		return "", false
	}
	v := c.d.opts.Vault()
	if v == nil {
		return "", false
	}
	return v.BackupKey(repo.ID)
}

// findRepository returns the repository with a key, when it exists.
func findRepository(d *Drive, key string) (store.Repository, bool, error) {
	var found store.Repository
	ok := false
	err := d.withStore(func(st *store.Store) error {
		repos, err := st.Repositories()
		if err != nil {
			return err
		}
		for _, r := range repos {
			if RepositoryKey(r) == key {
				found, ok = r, true
				return nil
			}
		}
		return nil
	})
	return found, ok, err
}

// PairEndpoint is one source or destination of a sync pair as the app stores
// it. A remote side names its connection; a local side names a folder.
type PairEndpoint struct {
	Kind         string `json:"kind"`
	ConnectionID string `json:"connectionId"`
	RemoteName   string `json:"remoteName"`
	Path         string `json:"path"`
	LocalPath    string `json:"localPath"`
}

// PairRemote is the rclone remote name of a remote side: its connection ID.
func PairRemote(ep PairEndpoint) string {
	if ep.RemoteName != "" {
		return ep.RemoteName
	}
	return ep.ConnectionID
}

// SideKey is the key of one side of a pair: "a" for a source, "b" for a
// destination, then the side's index in the pair's list, as in "a0" or "b1".
func SideKey(letter byte, index int) string {
	return string(letter) + strconv.Itoa(index)
}

// PairSide returns the endpoint of a side key, or false when the pair has no
// such side.
func PairSide(p store.SyncPair, key string) (PairEndpoint, bool) {
	if len(key) < 2 || (key[0] != 'a' && key[0] != 'b') {
		return PairEndpoint{}, false
	}
	idx, err := strconv.Atoi(key[1:])
	if err != nil || idx < 0 || strings.TrimLeft(key[1:], "0123456789") != "" {
		return PairEndpoint{}, false
	}
	raw := p.Sources
	if key[0] == 'b' {
		raw = p.Destinations
	}
	var list []PairEndpoint
	if err := json.Unmarshal(raw, &list); err != nil || idx >= len(list) {
		return PairEndpoint{}, false
	}
	return list[idx], true
}
