//go:build linux

package trash

import (
	"errors"
	"fmt"
	"io/fs"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"syscall"
	"time"
)

// moveToTrash follows the FreeDesktop.org Trash specification 1.0 with the
// user's data folder as the home trash.
func moveToTrash(path string) error {
	return moveToTrashIn(path, dataHome())
}

// dataHome is $XDG_DATA_HOME, or ~/.local/share when it is unset or relative.
func dataHome() string {
	if d := os.Getenv("XDG_DATA_HOME"); filepath.IsAbs(d) {
		return d
	}
	home, err := os.UserHomeDir()
	if err != nil {
		return ""
	}
	return filepath.Join(home, ".local", "share")
}

// moveToTrashIn moves path into the trash of the file system it lies on. A
// file on the home file system goes to <dataHome>/Trash; any other file system
// goes to <top>/.Trash-<uid>, with paths in its .trashinfo relative to <top>.
func moveToTrashIn(path, dataDir string) error {
	if dataDir == "" {
		return ErrUnsupported
	}
	info, err := os.Lstat(path)
	if err != nil {
		return err
	}
	dev := deviceOf(info)
	home := filepath.Join(dataDir, "Trash")
	if err := os.MkdirAll(home, 0o700); err != nil {
		return ErrUnsupported
	}
	root, origin := home, path
	if homeInfo, err := os.Stat(home); err != nil || deviceOf(homeInfo) != dev {
		top := mountPointOf(path, dev)
		root = filepath.Join(top, fmt.Sprintf(".Trash-%d", os.Getuid()))
		rel, err := filepath.Rel(top, path)
		if err != nil {
			return ErrUnsupported
		}
		origin = rel
		if err := os.MkdirAll(root, 0o700); err != nil {
			return ErrUnsupported
		}
	}
	return trashInto(root, origin, path)
}

// trashInto moves path into root/files and writes root/info/<name>.trashinfo.
// The info file is created first, with O_EXCL, so two items never share a name.
func trashInto(root, origin, path string) error {
	files := filepath.Join(root, "files")
	infos := filepath.Join(root, "info")
	if err := os.MkdirAll(files, 0o700); err != nil {
		return err
	}
	if err := os.MkdirAll(infos, 0o700); err != nil {
		return err
	}
	base := filepath.Base(path)
	deleted := time.Now().Format("2006-01-02T15:04:05")
	body := fmt.Sprintf("[Trash Info]\nPath=%s\nDeletionDate=%s\n", escapePath(origin), deleted)
	for n := 1; ; n++ {
		name := base
		if n > 1 {
			name = fmt.Sprintf("%s (%d)", base, n)
		}
		if _, err := os.Lstat(filepath.Join(files, name)); err == nil {
			continue
		} else if !errors.Is(err, fs.ErrNotExist) {
			return err
		}
		f, err := os.OpenFile(filepath.Join(infos, name+".trashinfo"), os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0o600)
		if errors.Is(err, fs.ErrExist) {
			continue
		}
		if err != nil {
			return err
		}
		_, werr := f.WriteString(body)
		cerr := f.Close()
		infoPath := filepath.Join(infos, name+".trashinfo")
		if err := firstErr(werr, cerr); err != nil {
			_ = os.Remove(infoPath)
			return err
		}
		if err := os.Rename(path, filepath.Join(files, name)); err != nil {
			_ = os.Remove(infoPath)
			return err
		}
		return nil
	}
}

// mountPointOf climbs from path to the highest folder that shares its device.
func mountPointOf(path string, dev uint64) string {
	dir := filepath.Dir(path)
	for {
		parent := filepath.Dir(dir)
		if parent == dir {
			return dir
		}
		st, err := os.Stat(parent)
		if err != nil || deviceOf(st) != dev {
			return dir
		}
		dir = parent
	}
}

// escapePath percent-encodes each segment of an absolute or top-relative path,
// as the spec requires, and keeps the "/" separators.
func escapePath(p string) string {
	parts := strings.Split(p, "/")
	for i, s := range parts {
		parts[i] = url.PathEscape(s)
	}
	return strings.Join(parts, "/")
}

func deviceOf(info fs.FileInfo) uint64 {
	if st, ok := info.Sys().(*syscall.Stat_t); ok {
		return uint64(st.Dev)
	}
	return 0
}

func firstErr(errs ...error) error {
	for _, err := range errs {
		if err != nil {
			return err
		}
	}
	return nil
}
