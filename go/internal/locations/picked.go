package locations

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	io_fs "io/fs"
	"os"
	"path/filepath"
)

// pickedHead is the Location head of a path the person picked. It is a hash,
// so the ID never names the path.
func pickedHead(clean string) string {
	sum := sha256.Sum256([]byte("picked\x00" + clean))
	return "p" + hex.EncodeToString(sum[:6])
}

// PickedAt maps an absolute path the person picked to its Location. A picked
// item is not a known place: its Location root is the folder that holds it,
// and the item is the entry at its own name. The path is not checked here.
func PickedAt(raw string) (Resolved, error) {
	if raw == "" || !filepath.IsAbs(raw) {
		return Resolved{}, failf("INVALID_INPUT", "pick a file or folder with its full path")
	}
	clean := filepath.Clean(raw)
	dir, base := filepath.Dir(clean), filepath.Base(clean)
	if base == string(filepath.Separator) || base == "." {
		return Resolved{}, failf("INVALID_INPUT", "the root of a disk cannot be uploaded")
	}
	id := ID{Kind: KindLocal, Head: pickedHead(clean), Rel: base}
	return Resolved{ID: id, Backend: "local", Remote: "local", Root: dir}, nil
}

// PickedFolder checks a folder the person picked as the place to copy into.
// Its Location is the folder itself. The folder must exist. It must not be
// inside Syncter's own data or inside a backup repository, which includes a
// repository at it or above it. A link is followed to the folder it points to;
// both the given path and the resolved one are checked.
func PickedFolder(ctx context.Context, src Sources, raw string) (Resolved, error) {
	if raw == "" || !filepath.IsAbs(raw) {
		return Resolved{}, failf("INVALID_INPUT", "pick a folder with its full path")
	}
	clean := filepath.Clean(raw)
	resolved, err := filepath.EvalSymlinks(clean)
	switch {
	case errors.Is(err, io_fs.ErrNotExist):
		return Resolved{}, failf("NOT_FOUND", "the folder is not there any more")
	case err != nil:
		return Resolved{}, ioError(err)
	}
	fi, err := os.Stat(resolved)
	switch {
	case err != nil:
		return Resolved{}, ioError(err)
	case !fi.IsDir():
		return Resolved{}, failf("INVALID_INPUT", "pick a folder to copy into")
	}
	for _, protected := range ProtectedFolders() {
		if within(true, clean, protected) || within(true, resolved, protected) {
			return Resolved{}, failf("PLACE_REFUSED", "this folder belongs to Syncter and cannot be used")
		}
	}
	for _, repo := range src.Repositories() {
		if repo.Remote == "local" && (within(true, clean, repo.Path) || within(true, resolved, repo.Path)) {
			return Resolved{}, failf("PLACE_REFUSED", "this is inside a backup repository")
		}
	}
	if repoAboveOrAt(clean) || repoAboveOrAt(resolved) {
		return Resolved{}, failf("PLACE_REFUSED", "this is inside a backup repository")
	}
	id := ID{Kind: KindLocal, Head: pickedHead(clean)}
	return Resolved{ID: id, Backend: "local", Remote: "local", Root: clean}, nil
}

// OwnFolder reports whether a folder inside a picked upload is Syncter's own:
// its data folder, a folder inside that, or a backup repository. An upload
// leaves such folders out and counts them.
func OwnFolder(src Sources, dir string) bool {
	for _, protected := range ProtectedFolders() {
		if within(true, dir, protected) {
			return true
		}
	}
	for _, repo := range src.Repositories() {
		if repo.Remote == "local" && within(true, dir, repo.Path) {
			return true
		}
	}
	return repoLayoutAt(dir)
}

// PickedSource checks a path the person picked before an upload queues. The
// path must exist and must be a file or a folder: a link is refused, not
// followed. It must not be inside Syncter's own data or inside a backup
// repository, which includes a repository at the item or above it.
func PickedSource(ctx context.Context, src Sources, raw string) (Resolved, error) {
	r, err := PickedAt(raw)
	if err != nil {
		return Resolved{}, err
	}
	p := r.Path()
	fi, err := os.Lstat(p)
	switch {
	case errors.Is(err, io_fs.ErrNotExist):
		return Resolved{}, failf("NOT_FOUND", "the item is not there any more")
	case err != nil:
		return Resolved{}, ioError(err)
	case fi.Mode()&os.ModeSymlink != 0:
		return Resolved{}, failf("INVALID_INPUT", "a link cannot be uploaded: pick the file or folder it points to")
	case !fi.IsDir() && !fi.Mode().IsRegular():
		return Resolved{}, failf("INVALID_INPUT", "only files and folders can be uploaded")
	}
	for _, protected := range ProtectedFolders() {
		if within(true, p, protected) {
			return Resolved{}, failf("PLACE_REFUSED", "this folder belongs to Syncter and cannot be uploaded")
		}
	}
	for _, repo := range src.Repositories() {
		if repo.Remote == "local" && within(true, p, repo.Path) {
			return Resolved{}, failf("PLACE_REFUSED", "this is inside a backup repository")
		}
	}
	if repoAboveOrAt(p) {
		return Resolved{}, failf("PLACE_REFUSED", "this is inside a backup repository")
	}
	return r, nil
}

// repoAboveOrAt reports whether p or a folder above it holds a restic
// repository layout.
func repoAboveOrAt(p string) bool {
	for dir := p; ; {
		if repoLayoutAt(dir) {
			return true
		}
		parent := filepath.Dir(dir)
		if parent == dir {
			return false
		}
		dir = parent
	}
}

// repoLayoutAt reports whether the folder dir has a restic repository layout.
func repoLayoutAt(dir string) bool {
	cfg, err := os.Lstat(filepath.Join(dir, "config"))
	if err != nil {
		return false
	}
	keys, err := os.Lstat(filepath.Join(dir, "keys"))
	if err != nil {
		return false
	}
	return IsRepositoryLayout([]Entry{{Name: "config", IsDir: cfg.IsDir()}, {Name: "keys", IsDir: keys.IsDir()}})
}
