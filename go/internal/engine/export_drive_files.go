//go:build !js

package engine

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"io"
	"os"
	"path"
	"path/filepath"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/debuglog"
	"github.com/SyncterOrg/Syncter/go/internal/drive"
	"github.com/SyncterOrg/Syncter/go/internal/locations"
	"github.com/SyncterOrg/Syncter/go/internal/rclone"
	"github.com/SyncterOrg/Syncter/go/internal/resticwebdav"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	"github.com/SyncterOrg/Syncter/go/internal/vault"
	"github.com/rclone/rclone/fs"
	fsconfig "github.com/rclone/rclone/fs/config"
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
		return locations.Resolved{}, &drive.Error{Code: "STORE_ERROR", Message: "the database could not be read"}
	}
	if !ok {
		return locations.Resolved{}, &drive.Error{Code: "NOT_FOUND", Message: "backup not found"}
	}
	r, err := savedBackup(parsed, repo)
	if err != nil {
		return locations.Resolved{}, &drive.Error{Code: "REPOSITORY_NOT_CONNECTED", Message: "the backup's storage is not connected"}
	}
	return r, nil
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
	le := locations.ReadError(err)
	return &drive.Error{Code: le.Code, Message: le.Message}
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

// driveVaultPassword returns a backup's password from the open vault.
func driveVaultPassword(repoID string) (string, bool) {
	v := currentDriveVault()
	if v == nil {
		return "", false
	}
	return v.BackupKey(repoID)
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
	ctx = driveRepoContext(ctx, r)
	repo, err := initRepo(ctx, pwd)
	if err != nil {
		return nil, nil, driveBackupError("open", err)
	}
	parsedID, err := client_adapter.ParseID(r.ID.Snapshot)
	if err != nil {
		return nil, nil, &drive.Error{Code: "INVALID_LOCATION", Message: "invalid snapshot ID"}
	}
	sn, err := getOrLoadSnapshot(ctx, repo, r.ID.Snapshot, parsedID)
	if err != nil {
		return nil, nil, driveBackupError("load snapshot", err)
	}
	return repo, sn, nil
}

// driveBackupError maps an error of a backup's repository. The raw text can
// name hosts and paths, so it goes only to the debug log.
func driveBackupError(step string, err error) error {
	if errors.Is(err, errNotInSnapshot) {
		return &drive.Error{Code: "NOT_FOUND", Message: "not in this snapshot"}
	}
	debuglog.Printf("[drive] backup: %s: %v", step, err)
	return &drive.Error{Code: "REPO_ERROR", Message: "the backup could not be read"}
}

// snapshotNode finds the node at rel inside a snapshot tree. The snapshot root
// is the empty rel.
func snapshotNode(ctx context.Context, repo *client_adapter.Repository, r locations.Resolved, sn *client_adapter.Snapshot) (*client_adapter.Node, error) {
	if r.ID.Rel == "" {
		return &client_adapter.Node{Name: r.ID.Snapshot, Type: client_adapter.NodeTypeDir, ModTime: sn.Time}, nil
	}
	parent := path.Dir("/" + r.ID.Rel)
	tree, err := snapshotTree(ctx, repo, sn, parent)
	if err != nil {
		return nil, driveBackupError("load folder", err)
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
		tree, err := snapshotTree(driveRepoContext(ctx, r), repo, sn, "/"+r.ID.Rel)
		if err != nil {
			return nil, driveBackupError("list folder", err)
		}
		out := make([]drive.Entry, 0, len(tree.Nodes))
		for _, node := range tree.Nodes {
			out = append(out, nodeEntry(node))
		}
		return out, nil
	}
	if kept := keptIn(r); len(kept) > 0 && !reachable(ctx, r) && ctx.Err() == nil {
		out := make([]drive.Entry, 0, len(kept))
		for _, k := range kept {
			out = append(out, drive.Entry{Name: k.name, IsDir: k.info.IsDir, Size: k.info.Size, ModTime: driveTime(r, k.info.Modified)})
		}
		return out, nil
	}
	ctx = locations.ServerTimes(ctx)
	rfs, err := rclone.NewRcloneFS(ctx, r.Remote, r.Path())
	if err != nil {
		return nil, driveRcloneError(err)
	}
	entries, err := rfs.Fs.List(rfs.OpContext(ctx), "")
	if err != nil {
		return nil, driveRcloneError(err)
	}
	out := make([]drive.Entry, 0, len(entries))
	for _, e := range entries {
		out = append(out, rcloneEntry(ctx, r, e))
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
	if kept, ok := freshKeptFile(ctx, r); ok {
		f, err := os.Open(kept)
		if err != nil {
			return nil, driveRcloneError(err)
		}
		if _, err := f.Seek(offset, io.SeekStart); err != nil {
			f.Close()
			return nil, driveRcloneError(err)
		}
		return f, nil
	}
	dir, base := r.Split()
	rfs, err := rclone.NewRcloneFS(ctx, r.Remote, dir)
	if err != nil {
		return nil, driveRcloneError(err)
	}
	obj, err := rfs.Fs.NewObject(rfs.OpContext(ctx), base)
	if err != nil {
		return nil, driveRcloneError(err)
	}
	var opts []fs.OpenOption
	if offset > 0 {
		opts = append(opts, &fs.SeekOption{Offset: offset})
	}
	rc, err := obj.Open(rfs.OpContext(ctx), opts...)
	if err != nil {
		return nil, driveRcloneError(err)
	}
	return rc, nil
}

// Create writes a file, replacing one that is there. The old file stays when
// body ends with an error.
func (driveFiles) Create(ctx context.Context, id string, body io.Reader) error {
	r, err := resolveDrive(id)
	if err != nil {
		return err
	}
	return driveLocationError(locations.WriteFile(ctx, engineSources{}, r, body))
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

// Replace moves an item onto another one, which goes once the moved item is there.
func (driveFiles) Replace(ctx context.Context, from, to string) error {
	src, err := resolveDrive(from)
	if err != nil {
		return err
	}
	dst, err := resolveDrive(to)
	if err != nil {
		return err
	}
	return driveLocationError(locations.Replace(ctx, engineSources{}, src, dst))
}

// Same reports whether two IDs name one item.
func (driveFiles) Same(ctx context.Context, a, b string) bool {
	ra, errA := resolveDrive(a)
	rb, errB := resolveDrive(b)
	return errA == nil && errB == nil && locations.SameEntry(ctx, ra, rb)
}

// rcloneStat looks one path up. The storage's own time is used, as in a
// listing, so that both describe a file in the same way.
func rcloneStat(ctx context.Context, r locations.Resolved) (drive.Entry, error) {
	// The shared check looks at a link itself, so a broken link is listed and can be removed.
	info, ok, err := statOrKept(locations.ServerTimes(ctx), r)
	if err != nil {
		return drive.Entry{}, driveRcloneError(err)
	}
	if !ok {
		return drive.Entry{}, &drive.Error{Code: "NOT_FOUND", Message: "not found"}
	}
	name := r.Name()
	if r.ID.Rel == "" {
		name = "/"
	}
	return drive.Entry{Name: name, IsDir: info.IsDir, Size: info.Size, ModTime: driveTime(r, info.Modified)}, nil
}

// driveTime is the change time the drive reports. A storage gives its listing
// and its lookups in different precision, so both are cut to seconds; an item
// with no time counts as changed now.
func driveTime(r locations.Resolved, t time.Time) time.Time {
	if t.IsZero() {
		return time.Now()
	}
	if r.Remote == "local" {
		return t
	}
	return t.Truncate(time.Second)
}

// rcloneEntry converts one rclone listing entry of r's Location.
func rcloneEntry(ctx context.Context, r locations.Resolved, e fs.DirEntry) drive.Entry {
	name, modified := path.Base(e.Remote()), driveTime(r, e.ModTime(ctx))
	if _, ok := e.(fs.Directory); ok {
		return drive.Entry{Name: name, IsDir: true, ModTime: modified}
	}
	size := e.Size()
	if size < 0 {
		size = 0
	}
	return drive.Entry{Name: name, Size: size, ModTime: modified}
}

// driveRcloneError maps an rclone error to the drive's error. Only a storage
// that says the item is not there gives NOT_FOUND: the drive's clients create
// a file they are told is missing.
func driveRcloneError(err error) error {
	for _, absent := range []error{os.ErrNotExist, fs.ErrorObjectNotFound, fs.ErrorDirNotFound, fs.ErrorIsDir, fs.ErrorIsFile, fs.ErrorNotAFile} {
		if errors.Is(err, absent) {
			return &drive.Error{Code: "NOT_FOUND", Message: "not found"}
		}
	}
	if locations.AccessRefused(err) {
		return &drive.Error{Code: "CAPABILITY_DENIED", Message: "the storage does not allow this"}
	}
	return &drive.Error{Code: "IO_ERROR", Message: "the storage did not complete the operation"}
}

// driveSnapshotList lists one repository's snapshots, oldest first, with the
// repository password from the vault. The caller passes the stored row.
func driveSnapshotList(ctx context.Context, repo store.Repository, password string) ([]drive.Snapshot, error) {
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

// pairResolved resolves a pair Location for the drive, from the database. The
// destination of an encrypted pair opens decrypted.
func pairResolved(id locations.ID) (locations.Resolved, error) {
	return resolvePairSide(id, false)
}

// resolvePairSide is pairResolved. With level, the first destination opens in
// the folder that a run fills from the first source, so that both sides of the
// pair view show the same files. The drive opens the destination itself: that
// folder is not there before the first run, and each source has its own.
func resolvePairSide(id locations.ID, level bool) (locations.Resolved, error) {
	st, err := openDriveStore()
	if err != nil {
		return locations.Resolved{}, &drive.Error{Code: "STORE_ERROR", Message: "the database could not be read"}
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
	source := "" // the source whose folder name the run adds
	if level && id.Side[0] == 'b' && p.IncludeSourceFolder && p.Mode != "twoWay" {
		if a, ok := drive.PairSide(p, "a0"); ok {
			source = pairEndpointPath(a)
		}
	}
	folder := pairEndpointPath(ep)
	if ep.Kind != "remote" {
		if folder == "" {
			return locations.Resolved{}, &drive.Error{Code: "UNKNOWN_LOCATION", Message: "the side has no folder"}
		}
		root := filepath.FromSlash(combineSyncDestinationPath(folder, source, source != ""))
		return locations.Resolved{ID: id, Backend: "local", Remote: "local", Root: root}, nil
	}
	remote := drive.PairRemote(ep)
	if remote == "" {
		return locations.Resolved{}, &drive.Error{Code: "UNKNOWN_LOCATION", Message: "the side's connection is missing"}
	}
	if known, err := connectionRemote(locations.ConnectionToken(remote)); err == nil {
		remote = known // registered from its login when this process has not done it yet
	}
	if id.Side[0] == 'b' && p.EncryptionMode != "" && p.EncryptionMode != "none" {
		index, _ := strconv.Atoi(id.Side[1:]) // PairSide has checked it
		v := currentDriveVault()
		if remote, err = pairCryptRemote(v, p.ID, index, remote, folder); err != nil {
			debuglog.Printf("[Files] encrypted side of a pair not opened: %v", err)
			if v == nil || !v.Unlocked() {
				return locations.Resolved{}, &drive.Error{Code: "VAULT_LOCKED", Message: "unlock the vault to open the encrypted side of this pair"}
			}
			return locations.Resolved{}, &drive.Error{Code: "ENCRYPTION_SETUP_FAILED", Message: "the encrypted side of this pair could not be opened"}
		}
		folder = ""
	}
	return locations.Resolved{
		ID:      id,
		Backend: rclone.RemoteType(remote),
		Remote:  remote,
		Root:    strings.TrimSuffix(combineSyncDestinationPath(folder, source, source != ""), "/"),
	}, nil
}

// pairEndpointPath is the folder of one side as a run reads it.
func pairEndpointPath(ep drive.PairEndpoint) string {
	if folder := strings.TrimSpace(ep.LocalPath); folder != "" && ep.Kind != "remote" {
		return folder
	}
	return strings.TrimSpace(ep.Path)
}

// pairCryptRemote returns the encryption remote of one destination of a pair.
// Until the engine can register it, this is the one that a run of the pair
// registered in this process.
var pairCryptRemote = func(_ *vault.Vault, pairID string, index int, remote, folder string) (string, error) {
	name := pairCryptName(pairID, index)
	inner, _ := fsconfig.FileGetValue(name, "remote")
	if rclone.RemoteType(name) != "crypt" || inner != remote+":"+folder {
		return "", errors.New("no encryption remote for this destination yet")
	}
	return name, nil
}

// pairCryptName is the name a run gives the encryption remote of a destination.
func pairCryptName(pairID string, index int) string {
	return "syncter_" + notRemoteName.ReplaceAllString(pairID, "_") + "_" + strconv.Itoa(index) + "_crypt"
}

var notRemoteName = regexp.MustCompile(`[^A-Za-z0-9_]`)

// pairLocalKey is the Location key of a pair's local side. It is opaque, so
// the folder path does not show in an ID.
func pairLocalKey(pairID, key string) string {
	sum := sha256.Sum256([]byte(pairID + "\x00" + key))
	return "pair-" + hex.EncodeToString(sum[:8])
}
