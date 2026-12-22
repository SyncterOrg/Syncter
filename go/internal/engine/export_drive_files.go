//go:build !js

package engine

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"io"
	"os"
	"path"
	"path/filepath"
	"regexp"
	"sort"
	"strings"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/drive"
	"github.com/SyncterOrg/Syncter/go/internal/locations"
	"github.com/SyncterOrg/Syncter/go/internal/rclone"
	"github.com/SyncterOrg/Syncter/go/internal/resticwebdav"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	"github.com/rclone/rclone/fs"
	"github.com/rclone/rclone/fs/operations"
	"github.com/restic/restic/pkg/client_adapter"
)

// driveFiles is the drive's view of the Locations. Every method runs the
// Location's capability check, the policy hook and the repository write-block
// before it touches a file, so the drive and the app share one set of rules.
type driveFiles struct{}

var _ drive.Files = driveFiles{}

// resolveDrive maps a Location ID to its address. Backups resolve through the
// app database, not the engine's connected set, so a backup lists without
// being connected first; its password comes from the vault.
func resolveDrive(id string) (locations.Resolved, error) {
	parsed, err := parseDriveID(id)
	if err != nil {
		return locations.Resolved{}, driveLocationError(err)
	}
	if parsed.Kind == locations.KindPair {
		r, err := pairResolved(parsed)
		return r, err
	}
	if parsed.Kind != locations.KindSnap {
		r, err := resolveLocation(parsed.Format())
		return r, driveLocationError(err)
	}
	repo, ok, err := driveRepository(parsed.Head)
	if err != nil {
		return locations.Resolved{}, &drive.Error{Code: "STORE_ERROR", Message: err.Error()}
	}
	if !ok {
		return locations.Resolved{}, &drive.Error{Code: "NOT_FOUND", Message: "backup not found"}
	}
	remote := repo.RemoteName
	if remote == "" {
		remote = "local"
	}
	backend := "local"
	if remote != "local" {
		backend = rclone.RemoteType(remote)
	}
	return locations.Resolved{
		ID:      parsed,
		Backend: backend,
		Remote:  remote,
		Repo:    &locations.Repository{Remote: remote, Path: repo.Path},
	}, nil
}

// driveSideKey matches a pair side key: a or b, then the side's index.
var driveSideKey = regexp.MustCompile(`^[ab][0-9]+$`)

// parseDriveID reads a drive Location ID. locations.Parse takes only the first
// source and destination of a pair, so the drive's side keys ("a1", the second
// source) are read here; the side letter is still checked by Parse.
func parseDriveID(raw string) (locations.ID, error) {
	segs := strings.Split(raw, "/")
	if !strings.HasPrefix(raw, "pair:") || len(segs) < 2 || !driveSideKey.MatchString(segs[1]) {
		id, err := locations.Parse(raw)
		if id.Kind == locations.KindPair && err == nil {
			// A plain "a" or "b" is the first source or destination.
			id.Side += "0"
		}
		return id, err
	}
	key := segs[1]
	segs[1] = key[:1]
	id, err := locations.Parse(strings.Join(segs, "/"))
	if err != nil {
		return id, err
	}
	id.Side = key
	return id, nil
}

// driveLocationError turns a locations error into the drive's error, keeping
// its code.
func driveLocationError(err error) error {
	if err == nil {
		return nil
	}
	if le, ok := err.(*locations.Error); ok {
		return &drive.Error{Code: le.Code, Message: le.Message}
	}
	return &drive.Error{Code: "LIST_ERROR", Message: err.Error()}
}

// driveRepository finds a backup by its key.
func driveRepository(key string) (store.Repository, bool, error) {
	st, err := openDriveStore()
	if err != nil {
		return store.Repository{}, false, err
	}
	defer st.Close()
	repos, err := st.Repositories()
	if err != nil {
		return store.Repository{}, false, err
	}
	for _, r := range repos {
		if drive.RepositoryKey(r) == key {
			return r, true, nil
		}
	}
	return store.Repository{}, false, nil
}

// driveVaultPassword returns a backup's password from the account's keys or the
// open vault.
func driveVaultPassword(repoID string) (string, bool) {
	key, err := BackupKey(currentDriveVault(), repoID)
	return key, err == nil
}

// driveRepoContext runs a snapshot call against the repository it names,
// without touching the engine's connected repository.
func driveRepoContext(ctx context.Context, r locations.Resolved) context.Context {
	return repoTarget{Remote: r.Repo.Remote, Path: r.Repo.Path}.context(ctx)
}

// driveSnapshot loads a backup's snapshot and its tree root.
func driveSnapshot(ctx context.Context, r locations.Resolved) (*client_adapter.Repository, *client_adapter.Snapshot, error) {
	row, ok, err := driveRepository(r.ID.Head)
	if err != nil || !ok {
		return nil, nil, &drive.Error{Code: "NOT_FOUND", Message: "backup not found"}
	}
	pwd, ok := driveVaultPassword(row.ID)
	if !ok {
		return nil, nil, &drive.Error{Code: "REPOSITORY_NOT_CONNECTED", Message: "the backup password is not known"}
	}
	if err := registerRowLogin(currentDriveVault(), row); err != nil {
		return nil, nil, &drive.Error{Code: "REPO_ERROR", Message: err.Error()}
	}
	ctx = driveRepoContext(ctx, r)
	repo, err := initRepo(ctx, pwd)
	if err != nil {
		return nil, nil, &drive.Error{Code: "REPO_ERROR", Message: err.Error()}
	}
	parsedID, err := client_adapter.ParseID(r.ID.Snapshot)
	if err != nil {
		return nil, nil, &drive.Error{Code: "INVALID_LOCATION", Message: "invalid snapshot ID"}
	}
	sn, err := getOrLoadSnapshot(ctx, repo, r.ID.Snapshot, parsedID)
	if err != nil {
		return nil, nil, &drive.Error{Code: "NOT_FOUND", Message: "load snapshot: " + err.Error()}
	}
	return repo, sn, nil
}

// snapshotNode finds the node at rel inside a snapshot tree. The snapshot root
// is the empty rel.
func snapshotNode(ctx context.Context, repo *client_adapter.Repository, r locations.Resolved, sn *client_adapter.Snapshot) (*client_adapter.Node, error) {
	if r.ID.Rel == "" {
		return &client_adapter.Node{Name: r.ID.Snapshot, Type: client_adapter.NodeTypeDir, ModTime: sn.Time}, nil
	}
	parent := path.Dir("/" + r.ID.Rel)
	tree, err := loadTreeAtPath(ctx, repo, r.ID.Snapshot, sn.Tree, parent)
	if err != nil {
		return nil, &drive.Error{Code: "NOT_FOUND", Message: "load folder: " + err.Error()}
	}
	name := path.Base(r.ID.Rel)
	for _, node := range tree.Nodes {
		if node.Name == name {
			return node, nil
		}
	}
	return nil, &drive.Error{Code: "NOT_FOUND", Message: "not in this snapshot"}
}

// nodeEntry converts a snapshot node to a drive entry.
func nodeEntry(node *client_adapter.Node) drive.Entry {
	return drive.Entry{
		Name:    node.Name,
		IsDir:   node.Type == client_adapter.NodeTypeDir,
		Size:    int64(node.Size),
		ModTime: node.ModTime,
	}
}

// Stat reports one entry. A snapshot entry comes from its tree.
func (driveFiles) Stat(ctx context.Context, id string) (drive.Entry, error) {
	r, err := resolveDrive(id)
	if err != nil {
		return drive.Entry{}, err
	}
	if err := locations.Check(locations.ActionRead, r); err != nil {
		return drive.Entry{}, driveLocationError(err)
	}
	if r.ID.Kind == locations.KindSnap {
		repo, sn, err := driveSnapshot(ctx, r)
		if err != nil {
			return drive.Entry{}, err
		}
		node, err := snapshotNode(ctx, repo, r, sn)
		if err != nil {
			return drive.Entry{}, err
		}
		return nodeEntry(node), nil
	}
	return rcloneStat(ctx, r)
}

// List returns the entries of a folder.
func (driveFiles) List(ctx context.Context, id string) ([]drive.Entry, error) {
	r, err := resolveDrive(id)
	if err != nil {
		return nil, err
	}
	if err := locations.Check(locations.ActionRead, r); err != nil {
		return nil, driveLocationError(err)
	}
	if r.ID.Kind == locations.KindSnap {
		repo, sn, err := driveSnapshot(ctx, r)
		if err != nil {
			return nil, err
		}
		tree, err := loadTreeAtPath(driveRepoContext(ctx, r), repo, r.ID.Snapshot, sn.Tree, "/"+r.ID.Rel)
		if err != nil {
			return nil, &drive.Error{Code: "NOT_FOUND", Message: "list folder: " + err.Error()}
		}
		out := make([]drive.Entry, 0, len(tree.Nodes))
		for _, node := range tree.Nodes {
			out = append(out, nodeEntry(node))
		}
		return out, nil
	}
	rfs, err := rclone.NewRcloneFS(ctx, r.Remote, r.Path())
	if err != nil {
		return nil, &drive.Error{Code: "NOT_FOUND", Message: "folder not found"}
	}
	entries, err := rfs.Fs.List(rfs.OpContext(ctx), "")
	if err != nil {
		return nil, &drive.Error{Code: "NOT_FOUND", Message: "folder not found"}
	}
	out := make([]drive.Entry, 0, len(entries))
	for _, e := range entries {
		out = append(out, rcloneEntry(ctx, e))
	}
	return out, nil
}

// Open returns the content of a file from offset on.
func (driveFiles) Open(ctx context.Context, id string, offset int64) (io.ReadCloser, error) {
	r, err := resolveDrive(id)
	if err != nil {
		return nil, err
	}
	if err := locations.Check(locations.ActionRead, r); err != nil {
		return nil, driveLocationError(err)
	}
	if r.ID.Kind == locations.KindSnap {
		repo, sn, err := driveSnapshot(ctx, r)
		if err != nil {
			return nil, err
		}
		node, err := snapshotNode(ctx, repo, r, sn)
		if err != nil {
			return nil, err
		}
		reader := resticwebdav.OpenNode(driveRepoContext(ctx, r), repo, node)
		if _, err := reader.Seek(offset, io.SeekStart); err != nil {
			reader.Close()
			return nil, err
		}
		return reader, nil
	}
	dir, base := rcloneSplit(r)
	rfs, err := rclone.NewRcloneFS(ctx, r.Remote, dir)
	if err != nil {
		return nil, &drive.Error{Code: "NOT_FOUND", Message: "file not found"}
	}
	obj, err := rfs.Fs.NewObject(rfs.OpContext(ctx), base)
	if err != nil {
		return nil, &drive.Error{Code: "NOT_FOUND", Message: "file not found"}
	}
	var opts []fs.OpenOption
	if offset > 0 {
		opts = append(opts, &fs.SeekOption{Offset: offset})
	}
	rc, err := obj.Open(rfs.OpContext(ctx), opts...)
	if err != nil {
		return nil, &drive.Error{Code: "LIST_ERROR", Message: "file could not be opened"}
	}
	return rc, nil
}

// Create writes a file, replacing one that is there.
func (driveFiles) Create(ctx context.Context, id string, body io.Reader) error {
	r, err := resolveDrive(id)
	if err != nil {
		return err
	}
	if err := locations.Check(locations.ActionWrite, r); err != nil {
		return driveLocationError(err)
	}
	if err := locations.GuardWrite(ctx, engineSources{}, locations.ActionWrite, r); err != nil {
		return driveLocationError(err)
	}
	if err := locations.CheckName(r); err != nil {
		return driveLocationError(err)
	}
	dir, base := rcloneSplit(r)
	rfs, err := rclone.NewRcloneFS(ctx, r.Remote, dir)
	if err != nil {
		return &drive.Error{Code: "NOT_FOUND", Message: "folder not found"}
	}
	_, err = operations.Rcat(rfs.OpContext(ctx), rfs.Fs, base, io.NopCloser(body), time.Now(), nil)
	return driveRcloneError(err)
}

// Mkdir creates a folder. The shared Files code checks the name, the
// capability, the write-block and the protected folders.
func (driveFiles) Mkdir(ctx context.Context, id string) error {
	r, err := resolveDrive(id)
	if err != nil {
		return err
	}
	_, err = locations.NewFolder(ctx, engineSources{}, r.Parent(), r.Name())
	return driveLocationError(err)
}

// Remove deletes a file or a folder with everything in it, through the shared
// Files delete. A delete on this device moves the item to the system trash; a
// delete on a connection is permanent where the connection has no trash.
func (driveFiles) Remove(ctx context.Context, id string, isDir bool) error {
	r, err := resolveDrive(id)
	if err != nil {
		return err
	}
	return driveLocationError(locations.Delete(ctx, engineSources{}, r))
}

// Move renames or moves a file or folder through the shared Files move. The
// drive does not clear an existing target: WebDAV removes it first when the
// client asks to overwrite.
func (driveFiles) Move(ctx context.Context, from, to string, isDir bool) error {
	src, err := resolveDrive(from)
	if err != nil {
		return err
	}
	dst, err := resolveDrive(to)
	if err != nil {
		return err
	}
	return driveLocationError(locations.Move(ctx, engineSources{}, src, dst))
}

// rcloneSplit returns the folder that holds a Location path and its base name.
func rcloneSplit(r locations.Resolved) (dir, base string) {
	full := r.Path()
	if r.Remote == "local" {
		dir, base = filepath.Dir(full), filepath.Base(full)
	} else {
		dir, base = path.Dir(full), path.Base(full)
	}
	if dir == "." {
		dir = ""
	}
	return dir, base
}

// rcloneStat looks one path up: an object, then a folder, then not found.
func rcloneStat(ctx context.Context, r locations.Resolved) (drive.Entry, error) {
	if r.Remote == "local" {
		// The shared check looks at a link itself, so a broken link is listed and can be removed.
		info, ok, err := locations.Stat(ctx, r)
		if err != nil || !ok {
			return drive.Entry{}, &drive.Error{Code: "NOT_FOUND", Message: "not found"}
		}
		name := r.Name()
		if r.ID.Rel == "" {
			name = "/"
		}
		return drive.Entry{Name: name, IsDir: info.IsDir, Size: info.Size, ModTime: info.Modified}, nil
	}
	if r.ID.Rel == "" {
		rfs, err := rclone.NewRcloneFS(ctx, r.Remote, r.Path())
		if err != nil {
			return drive.Entry{}, &drive.Error{Code: "NOT_FOUND", Message: "folder not found"}
		}
		if _, err := rfs.Fs.List(rfs.OpContext(ctx), ""); err != nil {
			return drive.Entry{}, &drive.Error{Code: "NOT_FOUND", Message: "folder not found"}
		}
		return drive.Entry{Name: "/", IsDir: true, ModTime: time.Now()}, nil
	}
	dir, base := rcloneSplit(r)
	rfs, err := rclone.NewRcloneFS(ctx, r.Remote, dir)
	if err != nil {
		return drive.Entry{}, &drive.Error{Code: "NOT_FOUND", Message: "folder not found"}
	}
	opCtx := rfs.OpContext(ctx)
	if obj, err := rfs.Fs.NewObject(opCtx, base); err == nil {
		return drive.Entry{Name: base, Size: obj.Size(), ModTime: obj.ModTime(opCtx)}, nil
	}
	// Some backends list a missing folder without error, so the folder must be
	// seen in its parent's listing.
	if entries, err := rfs.Fs.List(opCtx, ""); err == nil {
		for _, e := range entries {
			if _, isDir := e.(fs.Directory); isDir && path.Base(e.Remote()) == base {
				return drive.Entry{Name: base, IsDir: true, ModTime: e.ModTime(opCtx)}, nil
			}
		}
	}
	return drive.Entry{}, &drive.Error{Code: "NOT_FOUND", Message: "not found"}
}

// rcloneEntry converts one rclone listing entry.
func rcloneEntry(ctx context.Context, e fs.DirEntry) drive.Entry {
	name := path.Base(e.Remote())
	if _, ok := e.(fs.Directory); ok {
		return drive.Entry{Name: name, IsDir: true, ModTime: e.ModTime(ctx)}
	}
	size := e.Size()
	if size < 0 {
		size = 0
	}
	return drive.Entry{Name: name, Size: size, ModTime: e.ModTime(ctx)}
}

// driveRcloneError maps an rclone error to the drive's error.
func driveRcloneError(err error) error {
	if err == nil {
		return nil
	}
	if os.IsNotExist(err) || err == fs.ErrorObjectNotFound || err == fs.ErrorDirNotFound {
		return &drive.Error{Code: "NOT_FOUND", Message: "not found"}
	}
	return &drive.Error{Code: "LIST_ERROR", Message: "the change failed: " + err.Error()}
}

// driveSnapshotList lists one repository's snapshots, oldest first, with the
// repository password from the vault. The caller passes the stored row.
func driveSnapshotList(ctx context.Context, repo store.Repository, password string) ([]drive.Snapshot, error) {
	if err := registerRowLogin(currentDriveVault(), repo); err != nil {
		return nil, err
	}
	ctx = repoTarget{Remote: repo.RemoteName, Path: repo.Path}.context(ctx)
	r, err := initRepo(ctx, password)
	if err != nil {
		return nil, err
	}
	var out []drive.Snapshot
	err = client_adapter.ForAllSnapshots(ctx, r, nil, func(id client_adapter.ID, sn *client_adapter.Snapshot, err error) error {
		if err != nil || sn == nil {
			return nil
		}
		out = append(out, drive.Snapshot{ID: id.String(), Time: sn.Time})
		return nil
	})
	if err != nil {
		return nil, err
	}
	sort.Slice(out, func(i, j int) bool {
		if out[i].Time.Equal(out[j].Time) {
			return out[i].ID < out[j].ID
		}
		return out[i].Time.Before(out[j].Time)
	})
	return out, nil
}

// pairSideIDs returns the Location IDs of a pair's two sides, for the generic
// Location resolver.
func pairSideIDs(pairID string) (string, string, bool) {
	st, err := openDriveStore()
	if err != nil {
		return "", "", false
	}
	defer st.Close()
	p, err := st.SyncPair(pairID)
	if err != nil {
		return "", "", false
	}
	a, okA := pairSideLocation(p, "a0")
	b, okB := pairSideLocation(p, "b0")
	return a, b, okA && okB
}

// pairSideLocation is the Location ID of one side with no path inside it.
// A remote side keeps its path in the ID; a local side uses its pair key.
func pairSideLocation(p store.SyncPair, key string) (string, bool) {
	ep, ok := drive.PairSide(p, key)
	if !ok {
		return "", false
	}
	if ep.Kind == "remote" {
		remote := drive.PairRemote(ep)
		if remote == "" {
			return "", false
		}
		return locations.ID{Kind: locations.KindConn, Head: locations.ConnectionToken(remote), Rel: strings.Trim(ep.Path, "/")}.Format(), true
	}
	return locations.ID{Kind: locations.KindLocal, Head: pairLocalKey(p.ID, key)}.Format(), true
}

// pairResolved resolves a pair Location for the drive, from the database.
func pairResolved(id locations.ID) (locations.Resolved, error) {
	st, err := openDriveStore()
	if err != nil {
		return locations.Resolved{}, &drive.Error{Code: "STORE_ERROR", Message: err.Error()}
	}
	defer st.Close()
	p, err := st.SyncPair(id.Head)
	if err != nil {
		return locations.Resolved{}, &drive.Error{Code: "UNKNOWN_LOCATION", Message: "no sync pair with that ID"}
	}
	ep, ok := drive.PairSide(p, id.Side)
	if !ok {
		return locations.Resolved{}, &drive.Error{Code: "UNKNOWN_LOCATION", Message: "this sync pair has no such side"}
	}
	if ep.Kind == "remote" {
		remote := drive.PairRemote(ep)
		if remote == "" {
			return locations.Resolved{}, &drive.Error{Code: "UNKNOWN_LOCATION", Message: "the side's connection is missing"}
		}
		return locations.Resolved{
			ID:      id,
			Backend: rclone.RemoteType(remote),
			Remote:  remote,
			Root:    strings.Trim(ep.Path, "/"),
		}, nil
	}
	folder := ep.LocalPath
	if folder == "" {
		folder = ep.Path
	}
	if folder == "" {
		return locations.Resolved{}, &drive.Error{Code: "UNKNOWN_LOCATION", Message: "the side has no folder"}
	}
	return locations.Resolved{ID: id, Backend: "local", Remote: "local", Root: folder}, nil
}

// pairLocalKey is the Location key of a pair's local side. It is opaque, so
// the folder path does not show in an ID.
func pairLocalKey(pairID, key string) string {
	sum := sha256.Sum256([]byte(pairID + "\x00" + key))
	return "pair-" + hex.EncodeToString(sum[:8])
}
