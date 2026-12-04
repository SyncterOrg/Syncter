package resticops

import "testing"

func TestSelectionFilterRestoresFolderContents(t *testing.T) {
	filter := SelectionFilter([]string{"/home/me/Photos", "home/me/notes.txt"})
	for _, tc := range []struct {
		item          string
		isDir         bool
		selected      bool
		childSelected bool
	}{
		{"/home", true, false, true},                       // above a selection
		{"/home/me", true, false, true},                    // above a selection
		{"/home/me/Photos", true, true, true},              // the folder itself
		{"/home/me/Photos/2024/a.jpg", false, true, false}, // inside it
		{"/home/me/Photos/2024", true, true, true},         // a folder inside it
		{"/home/me/notes.txt", false, true, false},         // a selected file
		{"/home/me/Photosynth", true, false, false},        // shares a prefix only
		{"/home/me/other.txt", false, false, false},
		{"/etc", true, false, false},
	} {
		selected, child := filter(tc.item, tc.isDir)
		if selected != tc.selected || child != tc.childSelected {
			t.Errorf("%s: got (%v, %v), want (%v, %v)", tc.item, selected, child, tc.selected, tc.childSelected)
		}
	}
}
