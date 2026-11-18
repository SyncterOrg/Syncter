package resticops

import (
	"path/filepath"
	"strings"
	"sync"
	"testing"
)

func TestBuildBackupFilters(t *testing.T) {
	root := t.TempDir()
	excluded := filepath.Join(root, "skip")
	warnings := &Warnings{}
	filters, err := BuildBackupFilters(BackupFilterRequest{
		IncludePatterns:  []string{"*.txt", " *.txt "},
		ExcludePatterns:  []string{"*.tmp"},
		ExcludePaths:     []string{excluded},
		ExcludeIfPresent: []string{".nobackup"},
	}, []string{root}, BackupFilterEnv{Warnings: warnings})
	if err != nil {
		t.Fatal(err)
	}

	for item, want := range map[string]bool{
		filepath.Join(root, "a.txt"):            true,
		filepath.Join(root, "a.tmp"):            false,
		filepath.Join(excluded, "b.txt"):        false,
		filepath.Join(root, "skipped", "c.txt"): true,
	} {
		if got := filters.SelectByName(item); got != want {
			t.Errorf("SelectByName(%s) = %v, want %v", item, got, want)
		}
	}
	want := []string{"*.tmp", "path:" + excluded, "exclude-if-present:.nobackup"}
	if strings.Join(filters.SnapshotExcludes, "|") != strings.Join(want, "|") {
		t.Errorf("SnapshotExcludes = %v, want %v", filters.SnapshotExcludes, want)
	}
}

// Invalid patterns are reported while the backup walks files, after the
// filters were built; those warnings must still reach the caller.
func TestBackupFilterWarningsRaisedDuringWalkAreKept(t *testing.T) {
	warnings := &Warnings{}
	filters, err := BuildBackupFilters(BackupFilterRequest{ExcludePatterns: []string{"[unclosed"}}, nil, BackupFilterEnv{Warnings: warnings})
	if err != nil {
		t.Fatal(err)
	}
	if len(warnings.List()) != 0 {
		t.Fatalf("unexpected warnings before the walk: %v", warnings.List())
	}
	var wg sync.WaitGroup
	for i := range 50 {
		wg.Add(1)
		go func() {
			defer wg.Done()
			filters.SelectByName("/data/file" + strings.Repeat("x", i%3))
		}()
	}
	wg.Wait()
	got := warnings.List()
	if len(got) != 1 || !strings.Contains(got[0], "exclude pattern") {
		t.Fatalf("warnings = %v, want one deduplicated pattern warning", got)
	}
}
