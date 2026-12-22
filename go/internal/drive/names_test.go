package drive

import (
	"testing"
	"time"
)

func TestSanitizeForWindows(t *testing.T) {
	cases := map[string]string{
		"Photos":       "Photos",
		"a/b\\c:d*e?f": "a_b_c_d_e_f",
		"trailing. ":   "trailing",
		"..":           "_",
		"":             "_",
		"tab\there":    "tab_here",
		"Drive: 2026":  "Drive_ 2026",
	}
	for in, want := range cases {
		if got := sanitize(in); got != want {
			t.Errorf("sanitize(%q) = %q, want %q", in, got, want)
		}
	}
}

func TestUniqueNamesSuffixesDuplicatesIgnoringCase(t *testing.T) {
	got := uniqueNames([]string{"Photos", "photos", "PHOTOS", "Work"})
	want := []string{"Photos", "photos (2)", "PHOTOS (3)", "Work"}
	for i := range want {
		if got[i] != want[i] {
			t.Fatalf("uniqueNames = %v, want %v", got, want)
		}
	}
}

func TestUniqueNamesDoesNotReuseASuffix(t *testing.T) {
	got := uniqueNames([]string{"Notes (2)", "Notes", "Notes"})
	want := []string{"Notes (2)", "Notes", "Notes (3)"}
	for i := range want {
		if got[i] != want[i] {
			t.Fatalf("uniqueNames = %v, want %v", got, want)
		}
	}
}

func TestSnapshotNamesUseLocalMinuteAndSuffixLaterSameMinute(t *testing.T) {
	base := time.Date(2026, 12, 18, 21, 0, 0, 0, time.Local)
	snaps := []Snapshot{
		{ID: "a", Time: base.Add(5 * time.Second)},
		{ID: "b", Time: base.Add(40 * time.Second)},
		{ID: "c", Time: base.Add(40*time.Second + 90*time.Minute)},
	}
	got := snapshotNames(snaps)
	want := []string{"2026-12-18 21.00", "2026-12-18 21.00 (2)", "2026-12-18 22.30"}
	for i := range want {
		if got[i] != want[i] {
			t.Fatalf("snapshotNames = %v, want %v", got, want)
		}
	}
}
