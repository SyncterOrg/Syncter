package resticops

import (
	"path"
	"path/filepath"
	"runtime"
	"strings"
)

// snapshotLocation normalises one path to the form the restorer reports
// inside a snapshot: slash-separated without a leading slash, and on
// Windows the drive letter without its colon (the archiver stores "C", not
// "C:" — archiver/tree.go pathComponents), so a native include path matches
// the snapshot location it selects.
func snapshotLocation(p string) string {
	p = filepath.ToSlash(p)
	p = strings.TrimPrefix(p, "/")
	if runtime.GOOS == "windows" && len(p) >= 2 && p[1] == ':' {
		if letter := p[0]; (letter >= 'A' && letter <= 'Z') || (letter >= 'a' && letter <= 'z') {
			p = p[:1] + p[2:]
		}
	}
	clean := strings.TrimPrefix(path.Clean("/"+p), "/")
	if clean == "" {
		return "."
	}
	return clean
}

// SelectionFilter returns a restorer SelectFilter that restores the given
// snapshot paths: each selected file, each selected folder with everything
// inside it, and the folders above them (created, not restored in full).
// Selecting a folder used to restore only the empty folder.
func SelectionFilter(paths []string) func(item string, isDir bool) (selected bool, childMayBeSelected bool) {
	chosen := make(map[string]bool, len(paths))
	above := make(map[string]bool)
	for _, p := range paths {
		clean := snapshotLocation(p)
		if clean == "" {
			clean = "."
		}
		chosen[clean] = true
		for dir := path.Dir(clean); dir != "." && dir != "/"; dir = path.Dir(dir) {
			above[dir] = true
		}
	}
	inChosen := func(item string) bool {
		if chosen["."] {
			return true // the whole snapshot
		}
		for p := item; p != "." && p != "/" && p != ""; p = path.Dir(p) {
			if chosen[p] {
				return true
			}
		}
		return false
	}
	return func(item string, isDir bool) (bool, bool) {
		item = snapshotLocation(item)
		if inChosen(item) {
			return true, isDir
		}
		if isDir && above[item] {
			return false, true
		}
		return false, false
	}
}
