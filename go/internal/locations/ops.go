package locations

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	io_fs "io/fs"
	"os"
	"path"
	"path/filepath"
	"runtime"
	"slices"
	"strings"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/rclone"
	"github.com/SyncterOrg/Syncter/go/internal/trash"
	fsx "github.com/rclone/rclone/fs"
	"github.com/rclone/rclone/fs/object"
	"github.com/rclone/rclone/fs/operations"
	"github.com/rclone/rclone/fs/sync"
)

// TrashFunc moves a local item to the system trash. Tests replace it, so the
// real Trash is never touched.
var TrashFunc = trash.MoveToTrash

// Info is what Stat finds at a Location path.
type Info struct {
	IsDir    bool
	IsLink   bool // a symbolic link on this device, not followed
	Size     int64
	Modified time.Time
}

// Split returns the folder that holds r's entry and the entry's base name, in
// the form the engine's file system uses for that Location.
func (r Resolved) Split() (dir, base string) {
	full := r.Path()
	if r.Remote == "local" {
		return filepath.Dir(full), filepath.Base(full)
	}
	dir = path.Dir(full)
	if full == "" || dir == "." {
		dir = ""
	}
	return dir, path.Base(full)
}

// At returns the entry at rel inside the same Location.
func (r Resolved) At(rel string) Resolved {
	r.ID = r.ID.WithRel(rel)
	return r
}

// Parent returns the folder that holds r. A Location root has no parent and
// returns itself.
func (r Resolved) Parent() Resolved {
	if r.ID.Rel == "" {
		return r
	}
	return r.At(parentRel(r.ID.Rel))
}

// Name returns the base name of r ("" at a Location root).
func (r Resolved) Name() string {
	if r.ID.Rel == "" {
		return ""
	}
	return path.Base(r.ID.Rel)
}

// Stat reports what r names. exists is false when nothing is there; an error
// means the storage could not answer. A folder on an object store exists only
// while it holds an item, because the store keeps no empty folders.
func Stat(ctx context.Context, r Resolved) (info Info, exists bool, err error) {
	if r.Remote == "local" {
		// An item is checked as itself, so a broken link is found and a link to a
		// folder is not entered. A Location root is the folder the person chose,
		// so a link there is followed.
		stat := os.Lstat
		if r.ID.Rel == "" {
			stat = os.Stat
		}
		fi, err := stat(r.Path())
		switch {
		case errors.Is(err, io_fs.ErrNotExist):
			return Info{}, false, nil
		case err != nil:
			return Info{}, false, err
		case fi.IsDir():
			return Info{IsDir: true, Modified: fi.ModTime()}, true, nil
		default:
			link := fi.Mode()&os.ModeSymlink != 0
			return Info{IsLink: link, Size: fi.Size(), Modified: fi.ModTime()}, true, nil
		}
	}
	if r.Path() == "" {
		rfs, err := rclone.NewRcloneFS(ctx, r.Remote, "")
		if err != nil {
			return Info{}, false, err
		}
		if _, err := rfs.Fs.List(rfs.OpContext(ctx), ""); errors.Is(err, fsx.ErrorDirNotFound) {
			return Info{}, false, nil
		} else if err != nil {
			return Info{}, false, err
		}
		return Info{IsDir: true}, true, nil
	}
	dir, base := r.Split()
	rfs, err := rclone.NewRcloneFS(ctx, r.Remote, dir)
	if err != nil {
		return Info{}, false, err
	}
	opCtx := rfs.OpContext(ctx)
	if dir == "" && rclone.ObjectStore(r.Backend) {
		// A folder at the top is a bucket. No object can have its name, and a
		// storage refuses the question for one.
		if _, err := rfs.Fs.List(opCtx, base); err != nil {
			return Info{}, false, unlessAbsent(err)
		}
		return Info{IsDir: true}, true, nil
	}
	obj, err := rfs.Fs.NewObject(opCtx, base)
	switch {
	case err == nil:
		return Info{Size: max(obj.Size(), 0), Modified: obj.ModTime(opCtx)}, true, nil // -1: the storage does not say
	case errors.Is(err, fsx.ErrorIsDir):
		return Info{IsDir: true}, true, nil
	case !errors.Is(err, fsx.ErrorObjectNotFound) && !errors.Is(err, fsx.ErrorDirNotFound):
		return Info{}, false, err
	}
	entries, lerr := rfs.Fs.List(opCtx, base)
	switch {
	case lerr == nil && len(entries) > 0:
		return Info{IsDir: true}, true, nil
	case lerr != nil && !errors.Is(lerr, fsx.ErrorDirNotFound) && !errors.Is(lerr, fsx.ErrorObjectNotFound):
		return Info{}, false, lerr
	}
	if lerr != nil && !rclone.ObjectStore(r.Backend) {
		return Info{}, false, nil
	}
	// Empty or missing: an empty folder on an object store exists only as its
	// marker, and some other backends list a missing folder as empty.
	marked, err := emptyFolderExists(opCtx, rfs.Fs, r.Backend, base)
	if err != nil {
		return Info{}, false, err
	}
	return Info{IsDir: marked}, marked, nil
}

// NewFolder creates a folder named name inside parent. It returns the new
// folder's Location.
func NewFolder(ctx context.Context, src Sources, parent Resolved, name string) (Resolved, error) {
	if err := checkName(name, parent.Remote == "local"); err != nil {
		return Resolved{}, err
	}
	if err := Check(ActionWrite, parent); err != nil {
		return Resolved{}, err
	}
	child := parent.At(JoinRel(parent.ID.Rel, name))
	if err := GuardWrite(ctx, src, ActionWrite, child); err != nil {
		return Resolved{}, err
	}
	if _, ok, err := Stat(ctx, child); err != nil {
		return Resolved{}, ioError(err)
	} else if ok {
		return Resolved{}, failf("NAME_EXISTS", "an item with that name already exists")
	}
	if err := CreateFolder(ctx, child); err != nil {
		return Resolved{}, ioError(err)
	}
	return child, nil
}

// CreateFolder makes the folder at to. The caller has checked the capability,
// the write-block and the name. An object store keeps no empty folders, so
// there the folder is its marker object. At the top it is a bucket.
func CreateFolder(ctx context.Context, to Resolved) error {
	dir, base := to.Split()
	if dir != "" && rclone.ObjectStore(to.Backend) {
		return putFolderMarker(ctx, to)
	}
	rfs, err := rclone.NewRcloneFS(ctx, to.Remote, dir)
	if err != nil {
		return err
	}
	return operations.Mkdir(rfs.OpContext(ctx), rfs.Fs, base)
}

// PruneFolder removes the folders under src that hold nothing, deepest first,
// then src itself when it is empty. It cleans up after a folder moved away.
func PruneFolder(ctx context.Context, src Resolved) error {
	rels, err := folderRels(ctx, src)
	if err != nil {
		return err
	}
	slices.Reverse(rels)
	for _, rel := range append(rels, "") {
		if err := removeFolderIfEmpty(ctx, src.At(JoinRel(src.ID.Rel, rel))); err != nil {
			return err
		}
	}
	return nil
}

// folderRels lists the folders below src, by path relative to src, parents first.
func folderRels(ctx context.Context, src Resolved) ([]string, error) {
	if src.Remote == "local" {
		return localFolderRels(src.Path())
	}
	rfs, err := rclone.NewRcloneFS(ctx, src.Remote, src.Path())
	if err != nil {
		return nil, err
	}
	var rels []string
	opt := &operations.ListJSONOpt{Recurse: true, NoModTime: true, NoMimeType: true}
	err = operations.ListJSON(rfs.OpContext(ctx), rfs.Fs, "", opt, func(it *operations.ListJSONItem) error {
		if it.IsDir {
			rels = append(rels, it.Path)
		}
		return nil
	})
	if errors.Is(err, fsx.ErrorDirNotFound) {
		return nil, nil
	}
	slices.Sort(rels)
	return rels, err
}

// localFolderRels lists the folders below root on this device, by path
// relative to root, parents first. Links are not followed.
func localFolderRels(root string) ([]string, error) {
	var rels []string
	err := filepath.WalkDir(root, func(p string, d io_fs.DirEntry, err error) error {
		if p != root && errors.Is(err, io_fs.ErrPermission) {
			return filepath.SkipDir // a closed folder: what is in it stays unknown
		}
		if err != nil {
			return err
		}
		if d.IsDir() && p != root {
			rel, err := filepath.Rel(root, p)
			if err != nil {
				return err
			}
			rels = append(rels, filepath.ToSlash(rel))
		}
		return nil
	})
	if errors.Is(err, io_fs.ErrNotExist) {
		return nil, nil
	}
	slices.Sort(rels)
	return rels, err
}

// removeFolderIfEmpty removes the folder at r when nothing is inside it. An
// object store also loses the folder's marker.
func removeFolderIfEmpty(ctx context.Context, r Resolved) error {
	if r.Remote == "local" {
		// rclone's local listing skips links, so an emptied folder that still
		// holds a link would look empty to it.
		entries, err := os.ReadDir(r.Path())
		if errors.Is(err, io_fs.ErrNotExist) || errors.Is(err, io_fs.ErrPermission) {
			return nil
		}
		if err != nil || len(entries) > 0 {
			return err
		}
		return os.Remove(r.Path())
	}
	dir, base := r.Split()
	rfs, err := rclone.NewRcloneFS(ctx, r.Remote, dir)
	if err != nil {
		return err
	}
	opCtx := rfs.OpContext(ctx)
	entries, err := rfs.Fs.List(opCtx, base)
	if errors.Is(err, fsx.ErrorDirNotFound) {
		return nil
	}
	if err != nil || len(entries) > 0 {
		return err
	}
	if dir != "" && rclone.ObjectStore(r.Backend) {
		return removeFolderMarker(opCtx, rfs.Fs, base)
	}
	return operations.Rmdir(opCtx, rfs.Fs, base)
}

// putFolderMarker writes the empty object "<name>/" that makes a folder on an
// object store. rclone lists it as a folder, so the folder shows and survives
// while it is empty.
func putFolderMarker(ctx context.Context, r Resolved) error {
	dir, base := r.Split()
	rfs, err := rclone.NewRcloneFS(ctx, r.Remote, dir)
	if err != nil {
		return err
	}
	info := object.NewStaticObjectInfo(base+"/", time.Now(), 0, true, nil, rfs.Fs)
	_, err = rfs.Fs.Put(rfs.OpContext(ctx), bytes.NewReader(nil), info)
	return err
}

// emptyFolderExists reports whether parent holds the folder base, which has
// nothing in it. An object store is asked for the folder's marker; elsewhere
// the folder has to be in the parent's listing.
func emptyFolderExists(opCtx context.Context, parent fsx.Fs, backend, base string) (bool, error) {
	if rclone.ObjectStore(backend) {
		_, err := parent.NewObject(opCtx, base+"/")
		if err == nil || errors.Is(err, fsx.ErrorNotAFile) || errors.Is(err, fsx.ErrorIsDir) {
			return true, nil
		}
		return false, unlessAbsent(err)
	}
	entries, err := parent.List(opCtx, "")
	if errors.Is(err, fsx.ErrorDirNotFound) {
		return false, nil
	}
	if err != nil {
		return false, err
	}
	for _, e := range entries {
		if _, isDir := e.(fsx.Directory); isDir && path.Base(e.Remote()) == base {
			return true, nil
		}
	}
	return false, nil
}

// Rename gives target the name newName, in the same folder. It returns the
// renamed entry's Location.
func Rename(ctx context.Context, src Sources, target Resolved, newName string) (Resolved, error) {
	if err := checkName(newName, target.Remote == "local"); err != nil {
		return Resolved{}, err
	}
	if target.ID.Rel == "" {
		return Resolved{}, failf("INVALID_INPUT", "a location's root cannot be renamed")
	}
	if err := Check(ActionRename, target); err != nil {
		return Resolved{}, err
	}
	parent := target.Parent()
	dst := parent.At(JoinRel(parent.ID.Rel, newName))
	if dst.ID.Rel == target.ID.Rel {
		return target, nil
	}
	if err := GuardWrite(ctx, src, ActionRename, target); err != nil {
		return Resolved{}, err
	}
	info, ok, err := Stat(ctx, target)
	if err != nil {
		return Resolved{}, ioError(err)
	}
	if !ok {
		return Resolved{}, failf("NOT_FOUND", "the item is not there any more")
	}
	if _, taken, err := Stat(ctx, dst); err != nil {
		return Resolved{}, ioError(err)
	} else if taken && !(strings.EqualFold(target.Name(), newName) && SameEntry(ctx, target, dst)) {
		// Where letter case is ignored, a case-only rename finds the item itself, which is no clash.
		return Resolved{}, failf("NAME_EXISTS", "an item with that name already exists")
	}
	if err := moveItem(ctx, info.IsDir, target, dst); err != nil {
		return Resolved{}, ioError(err)
	}
	return dst, nil
}

// Move puts from at to, which is a name in the same folder or a place in
// another one, on the same Location or another. It checks the capabilities,
// the write-block and the protected folders, but not whether to is taken: a
// caller that finds an item there refuses the move or calls Replace.
func Move(ctx context.Context, src Sources, from, to Resolved) error {
	if from.ID.Rel != "" && from.Remote == to.Remote && from.Path() == to.Path() {
		return CheckName(to)
	}
	info, err := checkMove(ctx, src, from, to)
	if err != nil {
		return err
	}
	return ioError(moveItem(ctx, info.IsDir, from, to))
}

// checkMove runs every check a move from from to to needs, and returns what is
// being moved.
func checkMove(ctx context.Context, src Sources, from, to Resolved) (Info, error) {
	if from.ID.Rel == "" {
		return Info{}, failf("INVALID_INPUT", "a location's root cannot be moved")
	}
	if err := CheckName(to); err != nil {
		return Info{}, err
	}
	action := ActionMove
	if from.Remote == to.Remote && sameFolder(from, to) {
		action = ActionRename
	}
	if err := Check(action, from); err != nil {
		return Info{}, err
	}
	if err := Check(ActionWrite, to); err != nil {
		return Info{}, err
	}
	if err := GuardWrite(ctx, src, action, from, to); err != nil {
		return Info{}, err
	}
	info, ok, err := Stat(ctx, from)
	if err != nil {
		return Info{}, ioError(err)
	}
	if !ok {
		return Info{}, failf("NOT_FOUND", "the item is not there any more")
	}
	if info.IsDir && insideItself(ctx, from, to) && !SameEntry(ctx, from, to) {
		return Info{}, failf("INVALID_INPUT", "a folder cannot be moved into itself")
	}
	return info, nil
}

// sameFolder reports whether two entries of one Remote sit in the same folder.
func sameFolder(a, b Resolved) bool {
	dirA, _ := a.Split()
	dirB, _ := b.Split()
	return dirA == dirB
}

// moveItem moves a file or a folder from one entry to another. A folder that
// moves to another folder is copied as a tree and its emptied source removed;
// within one folder it is renamed in place.
func moveItem(ctx context.Context, isDir bool, from, to Resolved) error {
	// rclone does not take a link on this device for an item. The link itself
	// moves, never what it points to, and never over another item.
	if from.Remote == "local" && to.Remote == "local" {
		if fi, err := os.Lstat(from.Path()); err == nil && fi.Mode()&os.ModeSymlink != 0 {
			if _, err := os.Lstat(to.Path()); !errors.Is(err, io_fs.ErrNotExist) && !sameLocalEntry(from.Path(), to.Path()) {
				return io_fs.ErrExist
			}
			return os.Rename(from.Path(), to.Path())
		}
	}
	fromDir, fromBase := from.Split()
	toDir, toBase := to.Split()
	srcFs, err := rclone.NewRcloneFS(ctx, from.Remote, fromDir)
	if err != nil {
		return err
	}
	dstFs, err := rclone.NewRcloneFS(ctx, to.Remote, toDir)
	if err != nil {
		return err
	}
	opCtx := srcFs.OpContext(ctx)
	if !isDir {
		// rclone takes a file of the same size and time for the same file: it would leave
		// the old one and delete the one to move.
		opCtx, ci := fsx.AddConfig(opCtx)
		ci.IgnoreTimes = true
		return operations.MoveFile(opCtx, dstFs.Fs, srcFs.Fs, toBase, fromBase)
	}
	// An object store has no folder to rename: the folder's objects and markers
	// move one by one, on the path below.
	if from.Remote == to.Remote && sameFolder(from, to) && !rclone.ObjectStore(to.Backend) {
		return operations.DirMove(opCtx, srcFs.Fs, fromBase, toBase)
	}
	// On this device a folder moves in one rename when the target is free, so
	// its links move with it. Any other case takes the tree-by-tree path below.
	if from.Remote == "local" && to.Remote == "local" {
		if _, err := os.Lstat(to.Path()); errors.Is(err, io_fs.ErrNotExist) && os.Rename(from.Path(), to.Path()) == nil {
			return nil
		}
	}
	// Folders are made first, so that empty ones survive on an object store;
	// MoveDir then moves the files.
	rels, err := folderRels(ctx, from)
	if err != nil {
		return err
	}
	if err := CreateFolder(ctx, to); err != nil {
		return err
	}
	for _, rel := range rels {
		if err := CreateFolder(ctx, to.At(JoinRel(to.ID.Rel, rel))); err != nil {
			return err
		}
	}
	dstRoot, err := rclone.NewRcloneFS(ctx, to.Remote, to.Path())
	if err != nil {
		return err
	}
	srcRoot, err := rclone.NewRcloneFS(ctx, from.Remote, from.Path())
	if err != nil {
		return err
	}
	statsCtx, done := OwnStats(dstRoot.OpContext(ctx))
	defer done()
	if err := sync.MoveDir(statsCtx, dstRoot.Fs, srcRoot.Fs, true, false); err != nil {
		return err
	}
	return PruneFolder(ctx, from)
}

// Delete removes target. A local item goes to the system Trash; a system
// without one refuses. A storage item goes to the storage's own trash when it
// has one (rclone's default for Drive, OneDrive and Dropbox), otherwise it is
// removed.
func Delete(ctx context.Context, src Sources, target Resolved) error {
	if target.ID.Rel == "" {
		return failf("INVALID_INPUT", "a location's root cannot be deleted")
	}
	if err := Check(ActionDelete, target); err != nil {
		return err
	}
	if err := GuardWrite(ctx, src, ActionDelete, target); err != nil {
		return err
	}
	info, ok, err := Stat(ctx, target)
	if err != nil {
		return ioError(err)
	}
	if !ok {
		return failf("NOT_FOUND", "the item is not there any more")
	}
	if target.Remote == "local" {
		err := TrashFunc(ctx, target.Path())
		if errors.Is(err, trash.ErrUnsupported) {
			return failf("CAPABILITY_DENIED", "this system has no Trash to move the item to")
		}
		if err != nil {
			return failf("TRASH_FAILED", "the item could not be moved to the Trash")
		}
		return nil
	}
	dir, base := target.Split()
	rfs, err := rclone.NewRcloneFS(ctx, target.Remote, dir)
	if err != nil {
		return ioError(err)
	}
	opCtx := rfs.OpContext(ctx)
	if info.IsDir {
		if rclone.ObjectStore(target.Backend) {
			return ioError(deleteObjects(ctx, target))
		}
		return ioError(operations.Purge(opCtx, rfs.Fs, base))
	}
	obj, err := rfs.Fs.NewObject(opCtx, base)
	if err != nil {
		return ioError(err)
	}
	return ioError(operations.DeleteFile(opCtx, obj))
}

// deleteObjects deletes a folder of an object store: its objects one by one,
// then its markers. rclone's own folder purge also removes every older version
// of the objects, which a delete in Files must leave to the storage.
func deleteObjects(ctx context.Context, folder Resolved) error {
	rels, err := folderRels(ctx, folder)
	if err != nil {
		return err
	}
	rfs, err := rclone.NewRcloneFS(ctx, folder.Remote, folder.Path())
	if err != nil {
		return err
	}
	if err := operations.Delete(rfs.OpContext(ctx), rfs.Fs); err != nil {
		return err
	}
	dir, base := folder.Split()
	parent, err := rclone.NewRcloneFS(ctx, folder.Remote, dir)
	if err != nil {
		return err
	}
	slices.Reverse(rels)
	for _, rel := range rels {
		if err := removeFolderMarker(parent.OpContext(ctx), parent.Fs, JoinRel(base, rel)); err != nil {
			return err
		}
	}
	if dir == "" {
		return operations.Rmdir(parent.OpContext(ctx), parent.Fs, base) // a bucket has no marker
	}
	return removeFolderMarker(parent.OpContext(ctx), parent.Fs, base)
}

// removeFolderMarker deletes the marker object of a folder on an object store.
// A folder with no marker is not an error.
func removeFolderMarker(opCtx context.Context, parent fsx.Fs, base string) error {
	obj, err := parent.NewObject(opCtx, base+"/")
	if errors.Is(err, fsx.ErrorObjectNotFound) || errors.Is(err, fsx.ErrorIsDir) {
		return nil
	}
	if err != nil {
		return err
	}
	return operations.DeleteFile(opCtx, obj)
}

// ReplaceLosesOld reports whether Replace at r loses the old file for good.
// A local file goes to the system Trash first. A storage with its own trash
// or versions keeps the old file; any other storage overwrites it.
func ReplaceLosesOld(r Resolved) bool {
	if r.Remote == "local" {
		return false
	}
	c := CapabilitiesOf(r)
	return !c.OwnTrash && !c.Versioning
}

// CheckTransfer validates a copy, move, upload or download from one Location
// to a folder in another before any byte moves. kind is one of copy, move,
// upload and download. Upload starts on this device, from a picked item or a
// local place, and goes to any writable folder; download is the reverse.
func CheckTransfer(ctx context.Context, src Sources, kind string, from, to Resolved) error {
	if err := CheckTransferEnds(ctx, src, kind, from, to); err != nil {
		return err
	}
	// The item merges with a folder of its name, so that folder must not be a
	// backup repository either.
	onto := to.At(JoinRel(to.ID.Rel, from.Name()))
	info, ok, err := Stat(ctx, onto)
	if err != nil {
		return ioError(err)
	}
	if !ok || !info.IsDir || SameEntry(ctx, from, onto) {
		return nil
	}
	return GuardWrite(ctx, src, ActionWrite, onto)
}

// CheckTransferEnds is CheckTransfer without the look at an item of the same
// name in the destination. A job that goes on after a stop uses it: the item
// that is there is its own.
func CheckTransferEnds(ctx context.Context, src Sources, kind string, from, to Resolved) error {
	if from.ID.Kind == KindSnap {
		// A backup's files are in its snapshot and not on a path. The path that
		// Resolved gives would name a file of this device.
		return failf("INVALID_INPUT", "a backup item is copied out with Restore")
	}
	fromLocal, toLocal := from.Remote == "local", to.Remote == "local"
	switch kind {
	case "copy", "move":
	case "upload":
		if !fromLocal {
			return failf("INVALID_INPUT", "an upload copies from this device")
		}
	case "download":
		if fromLocal || !toLocal {
			return failf("INVALID_INPUT", "a download copies from another place to this device")
		}
	default:
		return failf("INVALID_INPUT", "unknown transfer kind %q", kind)
	}
	if from.ID.Rel == "" {
		return failf("INVALID_INPUT", "a location's root cannot be copied; choose a folder or file inside it")
	}
	if err := Check(ActionRead, from); err != nil {
		return err
	}
	if _, ok, err := Stat(ctx, from); err != nil {
		return ioError(err)
	} else if !ok {
		return failf("NOT_FOUND", "the item is not there any more")
	}
	if kind == "move" {
		if err := Check(ActionMove, from); err != nil {
			return err
		}
	}
	if err := Check(ActionWrite, to); err != nil {
		return err
	}
	info, ok, err := Stat(ctx, to)
	if err != nil {
		return ioError(err)
	}
	if !ok || !info.IsDir {
		return failf("NOT_FOUND", "the destination is not a folder")
	}
	if insideItself(ctx, from, to) {
		return failf("INVALID_INPUT", "a folder cannot be copied into itself")
	}
	if err := GuardWrite(ctx, src, ActionWrite, to); err != nil {
		return err
	}
	if kind == "move" {
		return GuardWrite(ctx, src, ActionMove, from)
	}
	return nil
}

// TransferMode says how the data of a copy or move travels: "server" when
// one backend copies on its side, "local" when both ends are this device, and
// "stream" when the data passes through this device.
func TransferMode(from, to Resolved) string {
	switch {
	case from.Remote == "local" && to.Remote == "local":
		return "local"
	case from.Remote == to.Remote && CapabilitiesOf(from).ServerCopy:
		return "server"
	default:
		return "stream"
	}
}

// KeepBothName returns the first free name of the form "stem (2).ext", then
// "(3)", inside parent. A file keeps its extension; a folder gets the suffix
// at the end of its name.
func KeepBothName(ctx context.Context, parent Resolved, name string, isDir bool) (string, error) {
	stem, ext := name, ""
	if i := strings.LastIndex(name, "."); i > 0 && !isDir {
		stem, ext = name[:i], name[i:]
	}
	for n := 2; ; n++ {
		candidate := fmt.Sprintf("%s (%d)%s", stem, n, ext)
		_, ok, err := Stat(ctx, parent.At(JoinRel(parent.ID.Rel, candidate)))
		if err != nil {
			return "", ioError(err)
		}
		if !ok {
			return candidate, nil
		}
	}
}

// CheckName refuses the name of r, a new or moved entry, when the name cannot
// be used on this device.
func CheckName(r Resolved) error {
	return checkName(r.Name(), r.Remote == "local")
}

// checkName refuses a name that cannot be one plain file name here. local says
// the name goes on this device, where Windows has its own reserved names.
func checkName(name string, local bool) error {
	bad := name == "" || name == "." || name == ".." || strings.ContainsAny(name, "/\\\x00")
	if runtime.GOOS == "windows" && strings.ContainsAny(name, `:*?"<>|`) {
		bad = true
	}
	if bad {
		return failf("INVALID_NAME", "that name cannot be used")
	}
	if local && runtime.GOOS == "windows" && windowsNameProblem(name) {
		return failf("INVALID_NAME", "Windows does not allow that name: reserved device names, or names ending in a dot or space")
	}
	return nil
}

// windowsReserved are the device names Windows refuses as file names, with or
// without an extension.
var windowsReserved = func() map[string]bool {
	m := map[string]bool{"CON": true, "PRN": true, "AUX": true, "NUL": true}
	for i := 1; i <= 9; i++ {
		m[fmt.Sprintf("COM%d", i)] = true
		m[fmt.Sprintf("LPT%d", i)] = true
	}
	return m
}()

// windowsNameProblem reports whether Windows refuses name: a reserved device
// name (CON, NUL.txt, com1 ...) or a name ending in a dot or space.
func windowsNameProblem(name string) bool {
	if strings.HasSuffix(name, ".") || strings.HasSuffix(name, " ") {
		return true
	}
	stem, _, _ := strings.Cut(name, ".")
	return windowsReserved[strings.ToUpper(stem)]
}

// ioError keeps a Location error and reports anything else as a storage
// failure. The storage's own message can name remotes or paths, so it is not
// sent.
func ioError(err error) error {
	if err == nil {
		return nil
	}
	var le *Error
	if errors.As(err, &le) {
		return le
	}
	return failf("IO_ERROR", "the storage did not complete the operation")
}

// IsNotFound reports whether err is the Location error NOT_FOUND.
func IsNotFound(err error) bool {
	var le *Error
	return errors.As(err, &le) && le.Code == "NOT_FOUND"
}
