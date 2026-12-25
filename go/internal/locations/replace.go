package locations

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"errors"
	"io"
	io_fs "io/fs"
	"os"
	"path"
	"path/filepath"
	"strings"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/debuglog"
	"github.com/SyncterOrg/Syncter/go/internal/rclone"
	fsx "github.com/rclone/rclone/fs"
	"github.com/rclone/rclone/fs/accounting"
	fsconfig "github.com/rclone/rclone/fs/config"
	"github.com/rclone/rclone/fs/operations"
	"github.com/rclone/rclone/fs/rc"
)

// tempName is a hidden name for an item that is not in place yet. It does not
// carry the item's own name, so it never passes a name length limit.
func tempName() string {
	var b [6]byte
	if _, err := rand.Read(b[:]); err != nil {
		panic(err) // no entropy: nothing a write could do
	}
	return ".syncter-" + hex.EncodeToString(b[:]) + ".partial"
}

// TempIn is a hidden entry with a free name inside folder, for an item that is
// not in place yet.
func TempIn(folder Resolved) Resolved {
	return folder.At(JoinRel(folder.ID.Rel, tempName()))
}

// RemoveTemp removes an entry of TempIn that did not get its place.
func RemoveTemp(ctx context.Context, tmp Resolved) {
	dir, base := tmp.Split()
	if rfs, err := rclone.NewRcloneFS(ctx, tmp.Remote, dir); err == nil {
		removeObject(rfs.OpContext(ctx), rfs.Fs, base)
	}
}

// OwnStats gives the rclone calls made with the returned context their own
// counters, which done releases. Without it they count in the process's shared
// ones, where the error of any earlier operation makes rclone refuse to remove
// a moved folder.
func OwnStats(ctx context.Context) (own context.Context, done func()) {
	group := "files" + tempName()
	return accounting.WithStatsGroup(ctx, group), func() {
		if call := rc.Calls.Get("core/stats-delete"); call != nil {
			_, _ = call.Fn(context.Background(), rc.Params{"group": group})
		}
	}
}

// WriteFile writes body to the file to and replaces a file that is there. The
// old file stays as it is until the whole body has arrived: a storage that
// writes in place gets the new content under a temporary name first. It checks
// the name, the capability and the write-block.
func WriteFile(ctx context.Context, src Sources, to Resolved, body io.Reader) error {
	if err := Check(ActionWrite, to); err != nil {
		return err
	}
	if err := GuardWrite(ctx, src, ActionWrite, to); err != nil {
		return err
	}
	if err := CheckName(to); err != nil {
		return err
	}
	dir, base := to.Split()
	mode := os.FileMode(0)
	if to.Remote == "local" {
		real, err := linkTarget(ctx, src, to)
		if err != nil {
			return err
		}
		dir, base = filepath.Split(real)
		if fi, err := os.Stat(real); err == nil {
			mode = fi.Mode().Perm()
		}
	}
	rfs, err := rclone.NewRcloneFS(ctx, to.Remote, dir)
	if err != nil {
		return ioError(err)
	}
	opCtx := rfs.OpContext(ctx)
	name := base
	inPlace := rfs.Fs.Features().PartialUploads && rfs.Fs.Features().Move != nil
	if inPlace {
		name = tempName()
	}
	obj, err := operations.Rcat(opCtx, rfs.Fs, name, io.NopCloser(body), time.Now(), nil)
	if !inPlace {
		return ioError(err)
	}
	if err == nil && mode != 0 {
		_ = os.Chmod(filepath.Join(dir, name), mode) // the new file keeps the old one's rights
	}
	if err == nil {
		err = swapIn(opCtx, rfs.Fs, obj, base)
	} else {
		removeObject(opCtx, rfs.Fs, name)
	}
	return ioError(err)
}

// linkTarget is the file a write at to reaches: a link is followed, and the
// file behind it passes the write-block too.
func linkTarget(ctx context.Context, src Sources, to Resolved) (string, error) {
	p := to.Path()
	if fi, err := os.Lstat(p); err != nil || fi.Mode()&os.ModeSymlink == 0 {
		return p, nil
	}
	real, err := filepath.EvalSymlinks(p)
	if err != nil {
		return "", ioError(err)
	}
	at, err := PickedAt(real)
	if err != nil {
		return "", err
	}
	return real, GuardWrite(ctx, src, ActionWrite, at)
}

// swapIn gives obj the name base, over a file that has that name. A server that
// does not rename onto a file has the old one moved aside first, and moved back
// if the rename still fails.
func swapIn(opCtx context.Context, f fsx.Fs, obj fsx.Object, base string) error {
	opCtx = context.WithoutCancel(opCtx) // the content is complete: do not stop between two renames
	move := f.Features().Move
	_, err := move(opCtx, obj, base)
	if err == nil {
		return nil
	}
	old, findErr := f.NewObject(opCtx, base)
	if findErr != nil {
		if errors.Is(findErr, fsx.ErrorObjectNotFound) {
			_, err = move(opCtx, obj, base)
		}
		if err != nil {
			removeObject(opCtx, f, obj.Remote())
		}
		return err
	}
	aside, asideErr := move(opCtx, old, tempName())
	if asideErr != nil {
		removeObject(opCtx, f, obj.Remote())
		return err
	}
	if _, err := move(opCtx, obj, base); err != nil {
		_, _ = move(opCtx, aside, base)
		removeObject(opCtx, f, obj.Remote())
		return err
	}
	_ = aside.Remove(opCtx)
	return nil
}

// removeObject deletes a temporary file; one that is not there is fine.
func removeObject(opCtx context.Context, f fsx.Fs, name string) {
	ctx := context.WithoutCancel(opCtx)
	if obj, err := f.NewObject(ctx, name); err == nil {
		_ = obj.Remove(ctx)
	}
}

// Replace moves from to to and takes the place of the item that is there. The
// moved item first gets a temporary name beside to, so a move that cannot
// finish leaves the old item in place and the moved one where it came from.
func Replace(ctx context.Context, src Sources, from, to Resolved) error {
	info, err := checkMove(ctx, src, from, to)
	if err != nil {
		return err
	}
	old, exists, err := Stat(ctx, to)
	if err != nil {
		return ioError(err)
	}
	if !exists {
		return ioError(moveItem(ctx, info.IsDir, from, to))
	}
	if SameEntry(ctx, from, to) {
		return failf("INVALID_INPUT", "an item cannot replace itself")
	}
	if !info.IsDir && !old.IsDir && info.Size == old.Size && strings.EqualFold(from.Name(), to.Name()) {
		if err := CheckOtherFolder(ctx, from.Parent(), to.Parent()); err != nil {
			return err
		}
	}
	if err := Check(ActionDelete, to); err != nil {
		return err
	}
	if err := GuardWrite(ctx, src, ActionDelete, to); err != nil {
		return err
	}
	if !info.IsDir && !old.IsDir && rclone.ObjectStore(to.Backend) {
		return ioError(moveItem(ctx, false, from, to)) // one object replaces the other in one step
	}
	tmp := TempIn(to.Parent())
	back := func(err error) error {
		_ = moveItem(context.WithoutCancel(ctx), info.IsDir, tmp, from)
		return ioError(err)
	}
	if err := moveItem(ctx, info.IsDir, from, tmp); err != nil {
		return back(err)
	}
	if CapabilitiesOf(to).DeleteForever && !rclone.ObjectStore(to.Backend) {
		// No trash needs the old name, so the old item steps aside and is deleted last. To
		// delete a folder takes many requests, and a connection lost between them must not
		// cost the old folder or keep the new one from its name.
		aside := TempIn(to.Parent())
		if err := moveItem(ctx, old.IsDir, to, aside); err != nil {
			return back(err)
		}
		if err := moveItem(context.WithoutCancel(ctx), info.IsDir, tmp, to); err != nil {
			if undo := moveItem(context.WithoutCancel(ctx), old.IsDir, aside, to); undo != nil {
				debuglog.Printf("[Locations] the item to replace stays as %s: %v", aside.Name(), undo)
			}
			return back(err)
		}
		if err := Delete(context.WithoutCancel(ctx), src, aside); err != nil {
			debuglog.Printf("[Locations] the replaced item stays as %s: %v", aside.Name(), err)
		}
		return nil
	}
	if err := Delete(ctx, src, to); err != nil {
		return back(err)
	}
	if err := moveItem(context.WithoutCancel(ctx), info.IsDir, tmp, to); err != nil {
		return back(err)
	}
	return nil
}

// PutInPlace gives item, a finished copy on the disk that holds to, its place
// at to. An item that is there goes to the Trash first when replace is set;
// otherwise the answer is NAME_EXISTS and item stays where it is.
func PutInPlace(ctx context.Context, src Sources, item string, to Resolved, replace bool) error {
	if err := CheckName(to); err != nil {
		return err
	}
	if err := Check(ActionWrite, to); err != nil {
		return err
	}
	if err := GuardWrite(ctx, src, ActionWrite, to); err != nil {
		return err
	}
	if _, exists, err := Stat(ctx, to); err != nil {
		return ioError(err)
	} else if exists {
		if !replace {
			return failf("NAME_EXISTS", "an item with that name already exists")
		}
		if err := Delete(ctx, src, to); err != nil {
			return err
		}
	}
	fi, err := os.Lstat(item)
	if err != nil {
		return ioError(err)
	}
	// A folder without the write right cannot change its parent folder.
	if mode := fi.Mode().Perm(); fi.IsDir() && mode&0o200 == 0 {
		if err := os.Chmod(item, mode|0o700); err != nil {
			return ioError(err)
		}
		defer func() {
			for _, p := range []string{item, to.Path()} {
				_ = os.Chmod(p, mode)
			}
		}()
	}
	return ioError(os.Rename(item, to.Path()))
}

// SameEntry reports whether a and b are one item: the same place and path, two
// routes to it (a link to a folder, a second connection to the same storage),
// or two spellings of its name on a storage that ignores letter case.
func SameEntry(ctx context.Context, a, b Resolved) bool {
	if a.ID.Kind == KindSnap || b.ID.Kind == KindSnap {
		return a.ID.Format() == b.ID.Format()
	}
	if (a.Remote == "local") != (b.Remote == "local") {
		return false
	}
	if a.Remote == "local" {
		return sameLocalEntry(a.Path(), b.Path())
	}
	if sameStorage(a, b) {
		if a.Path() == b.Path() {
			return true
		}
		return strings.EqualFold(a.Path(), b.Path()) && ignoresCase(ctx, a)
	}
	return a.Backend == b.Backend && strings.EqualFold(a.Name(), b.Name()) && sameItemID(ctx, a, b)
}

// CheckOtherFolder refuses two folders that are one and the same although SameEntry sees
// two places, such as a server saved under its name and under its address. A file that
// replaces a file of its name and size there would replace itself, and a move would then
// delete it.
func CheckOtherFolder(ctx context.Context, a, b Resolved) error {
	fsA, err := rclone.NewRcloneFS(ctx, a.Remote, a.Path())
	if err != nil {
		return ioError(err)
	}
	fsB, err := rclone.NewRcloneFS(ctx, b.Remote, b.Path())
	if err != nil {
		return ioError(err)
	}
	same, err := rclone.SameFolder(fsB.OpContext(ctx), fsA.Fs, fsB.Fs)
	if err != nil {
		return ioError(err)
	}
	if same {
		return failf("SAME_PLACE", "both places are the same folder")
	}
	return nil
}

// sameLocalEntry compares two paths on this device. Two hard links in
// different folders are two items.
func sameLocalEntry(a, b string) bool {
	if a == b {
		return true
	}
	dirA, errA := os.Stat(filepath.Dir(a))
	dirB, errB := os.Stat(filepath.Dir(b))
	if errA != nil || errB != nil || !os.SameFile(dirA, dirB) {
		return false
	}
	if filepath.Base(a) == filepath.Base(b) {
		return true
	}
	fa, errA := os.Lstat(a)
	fb, errB := os.Lstat(b)
	return errA == nil && errB == nil && os.SameFile(fa, fb)
}

// storageKeys are the login values that name the storage behind a connection.
// A bucket name is unique on its service, so the account does not count there.
var storageKeys = map[string][]string{
	"s3":     {"provider", "endpoint"},
	"b2":     {"endpoint"},
	"sftp":   {"host", "port", "user"},
	"ftp":    {"host", "port", "user"},
	"smb":    {"host", "port", "user"},
	"webdav": {"url", "user"},
}

// sameStorage reports whether two connections reach the same storage.
func sameStorage(a, b Resolved) bool {
	if a.Remote == b.Remote {
		return true
	}
	keys, known := storageKeys[a.Backend]
	if a.Backend != b.Backend || !known {
		return false
	}
	for _, key := range keys {
		va, _ := fsconfig.FileGetValue(a.Remote, key)
		vb, _ := fsconfig.FileGetValue(b.Remote, key)
		if !strings.EqualFold(strings.TrimRight(va, "/"), strings.TrimRight(vb, "/")) {
			return false
		}
	}
	return true
}

// ignoresCase reports whether the storage of r takes two spellings of a name
// as one item.
func ignoresCase(ctx context.Context, r Resolved) bool {
	rfs, err := rclone.NewRcloneFS(ctx, r.Remote, "")
	return err == nil && rfs.Fs.Features().CaseInsensitive
}

// sameItemID compares the IDs a cloud drive gives its items, for two
// connections that may be signed in to one account.
func sameItemID(ctx context.Context, a, b Resolved) bool {
	switch a.Backend {
	case "drive", "onedrive", "dropbox":
	default:
		return false
	}
	id := itemID(ctx, a)
	return id != "" && id == itemID(ctx, b)
}

func itemID(ctx context.Context, r Resolved) string {
	dir, base := r.Split()
	rfs, err := rclone.NewRcloneFS(ctx, r.Remote, dir)
	if err != nil {
		return ""
	}
	opCtx := rfs.OpContext(ctx)
	if obj, err := rfs.Fs.NewObject(opCtx, base); err == nil {
		if o, ok := obj.(fsx.IDer); ok {
			return o.ID()
		}
		return ""
	}
	entries, err := rfs.Fs.List(opCtx, "")
	if err != nil {
		return ""
	}
	for _, e := range entries {
		if d, ok := e.(fsx.Directory); ok && path.Base(d.Remote()) == base {
			return d.ID()
		}
	}
	return ""
}

// insideItself reports whether to is the folder from or lies below it, also
// when a link, another letter case or a second connection leads there.
func insideItself(ctx context.Context, from, to Resolved) bool {
	if (from.Remote == "local") != (to.Remote == "local") {
		return false
	}
	if from.Remote != "local" {
		if !sameStorage(from, to) {
			return false
		}
		return within(false, to.Path(), from.Path()) ||
			(within(false, strings.ToLower(to.Path()), strings.ToLower(from.Path())) && ignoresCase(ctx, from))
	}
	folder, err := os.Lstat(from.Path())
	if err != nil {
		return false
	}
	for dir := realPath(to.Path()); ; dir = filepath.Dir(dir) {
		if fi, err := os.Stat(dir); err == nil && os.SameFile(folder, fi) {
			return true
		}
		if filepath.Dir(dir) == dir {
			return false
		}
	}
}

// realPath follows the links in p. The part that does not exist yet stays as it is.
func realPath(p string) string {
	real, err := filepath.EvalSymlinks(p)
	if err == nil {
		return real
	}
	if dir := filepath.Dir(p); errors.Is(err, io_fs.ErrNotExist) && dir != p {
		return filepath.Join(realPath(dir), filepath.Base(p))
	}
	return p
}
