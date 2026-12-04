package resticops

import (
	"path"
	"strings"
)

// SelectionFilter returns a restorer SelectFilter that restores the given
// snapshot paths: each selected file, each selected folder with everything
// inside it, and the folders above them (created, not restored in full).
// Selecting a folder used to restore only the empty folder.
func SelectionFilter(paths []string) func(item string, isDir bool) (selected bool, childMayBeSelected bool) {
	chosen := make(map[string]bool, len(paths))
	above := make(map[string]bool)
	for _, p := range paths {
		clean := strings.TrimPrefix(path.Clean("/"+strings.TrimPrefix(p, "/")), "/")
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
		item = strings.TrimPrefix(path.Clean("/"+strings.TrimPrefix(item, "/")), "/")
		if inChosen(item) {
			return true, isDir
		}
		if isDir && above[item] {
			return false, true
		}
		return false, false
	}
}
