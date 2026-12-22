package resticops

import (
	"context"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/ignore"
	"github.com/restic/restic/pkg/client_adapter"
)

func selectItem(t *testing.T, filters BackupFilters, fsys client_adapter.FileSystem, item string, isDir bool, size int64) bool {
	t.Helper()
	if filters.SelectByName != nil && !filters.SelectByName(item) {
		return false
	}
	if filters.Select != nil {
		mode := os.FileMode(0o644)
		if isDir {
			mode = os.ModeDir | 0o755
		}
		fi := &client_adapter.ExtendedFileInfo{Name: filepath.Base(item), Mode: mode, Size: size}
		return filters.Select(item, fi, fsys)
	}
	return true
}

func writeTempFile(t *testing.T, path, content string) {
	t.Helper()
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, []byte(content), 0o600); err != nil {
		t.Fatal(err)
	}
}

func TestBuildBackupFiltersExcludeRules(t *testing.T) {
	root := t.TempDir()
	writeTempFile(t, filepath.Join(root, ".gitignore"), "*.log\n")
	writeTempFile(t, filepath.Join(root, ".stignore"), "*.sttmp\n")
	writeTempFile(t, filepath.Join(root, ".syncterignore"), "*.bak\n!keep.bak\nbuild/**\n!build/README.md\n")
	writeTempFile(t, filepath.Join(root, "sub", ".syncterignore"), "!important.log\n")
	writeTempFile(t, filepath.Join(root, "picked", "secret.txt"), "s")
	warnings := &Warnings{}
	picked := filepath.Join(root, "picked")
	filters, err := BuildBackupFilters(BackupFilterRequest{
		ExcludeRules: ignore.Rules{
			Entries: []ignore.Entry{
				{Kind: ignore.KindPath, Value: picked},
				{Kind: ignore.KindPattern, Value: "*.typed"},
				{Kind: ignore.KindPattern, Value: "!keep.typed"},
			},
			FollowGitignore: ignore.BoolPtr(true),
			FollowStignore:  ignore.BoolPtr(true),
		},
	}, []string{root}, BackupFilterEnv{Warnings: warnings})
	if err != nil {
		t.Fatal(err)
	}
	fsys := client_adapter.NewLocalFS()
	cases := map[string]bool{
		filepath.Join(root, "a.log"):                false,
		filepath.Join(root, "sub", "important.log"): true,
		filepath.Join(root, "a.sttmp"):              false,
		filepath.Join(root, "a.bak"):                false,
		filepath.Join(root, "keep.bak"):             true,
		filepath.Join(root, "build", "x.txt"):       false,
		filepath.Join(root, "build", "README.md"):   true,
		filepath.Join(root, "a.typed"):              false,
		filepath.Join(root, "keep.typed"):           true,
		filepath.Join(root, "picked", "secret.txt"): false,
		filepath.Join(root, "other", "secret.txt"):  true,
		filepath.Join(root, "plain.txt"):            true,
	}
	for item, want := range cases {
		if got := selectItem(t, filters, fsys, item, false, 1); got != want {
			t.Errorf("selected(%s) = %v, want %v", item, got, want)
		}
	}
	// Root chosen folder itself is never excluded.
	if !selectItem(t, filters, fsys, root, true, 0) {
		t.Error("chosen root should stay selected")
	}

	static := strings.Join(filters.SnapshotExcludes, "|")
	for _, want := range []string{
		"never:path:" + picked,
		"never:pattern:*.typed",
		"never:pattern:!keep.typed",
	} {
		if !strings.Contains(static, want) {
			t.Errorf("SnapshotExcludes = %v, want %q", filters.SnapshotExcludes, want)
		}
	}
	if strings.Contains(static, "ignore:") {
		t.Errorf("static snapshot excludes must not include lazy ignore descriptors: %v", filters.SnapshotExcludes)
	}
	full := strings.Join(filters.Excludes(), "|")
	for _, want := range []string{
		"ignore:" + filepath.Join(root, ".gitignore"),
		"ignore:" + filepath.Join(root, ".stignore"),
		"ignore:" + filepath.Join(root, ".syncterignore"),
	} {
		if !strings.Contains(full, want) {
			t.Errorf("full excludes = %v, want %q", filters.Excludes(), want)
		}
	}
	if strings.Contains(full, "*.log") {
		t.Errorf("descriptor must not leak ignore file contents: %v", filters.Excludes())
	}
}

func TestBuildBackupFiltersIgnoreFileFollowOff(t *testing.T) {
	root := t.TempDir()
	writeTempFile(t, filepath.Join(root, ".gitignore"), "*.log\n")
	writeTempFile(t, filepath.Join(root, ".stignore"), "*.sttmp\n")
	writeTempFile(t, filepath.Join(root, ".syncterignore"), "*.bak\n")
	filters, err := BuildBackupFilters(BackupFilterRequest{
		ExcludeRules: ignore.EmptyRules(),
	}, []string{root}, BackupFilterEnv{Warnings: &Warnings{}})
	if err != nil {
		t.Fatal(err)
	}
	fsys := client_adapter.NewLocalFS()
	if !selectItem(t, filters, fsys, filepath.Join(root, "a.log"), false, 1) {
		t.Error(".gitignore must not apply when unanswered/false")
	}
	if !selectItem(t, filters, fsys, filepath.Join(root, "a.sttmp"), false, 1) {
		t.Error(".stignore must not apply when unanswered/false")
	}
	if selectItem(t, filters, fsys, filepath.Join(root, "a.bak"), false, 1) {
		t.Error(".syncterignore is always followed")
	}
	if desc := filters.Excludes(); len(desc) != 1 || !strings.HasPrefix(desc[0], "ignore:") {
		t.Errorf("descriptors = %v, want only the .syncterignore", desc)
	}
}

func TestBuildBackupFiltersAllExcludedEmptyStop(t *testing.T) {
	root := t.TempDir()
	writeTempFile(t, filepath.Join(root, ".syncterignore"), "*\n")
	writeTempFile(t, filepath.Join(root, "a.tmp"), "a")
	writeTempFile(t, filepath.Join(root, "nested", "b.tmp"), "b")
	filters, err := BuildBackupFilters(BackupFilterRequest{
		ExcludeRules: ignore.EmptyRules(),
	}, []string{root}, BackupFilterEnv{Warnings: &Warnings{}})
	if err != nil {
		t.Fatal(err)
	}
	preflight, err := InspectBackupSources(context.Background(), nil, []string{root}, filters.SelectByName, filters.Select)
	if err != nil {
		t.Fatal(err)
	}
	if !preflight.AllExcluded {
		t.Fatalf("preflight = %+v, want AllExcluded", preflight)
	}
	data, _, stop := preflight.EmptyStop([]string{root})
	if !stop || data["all_excluded"] != true {
		t.Fatalf("EmptyStop = %v stop=%v, want all_excluded stop", data, stop)
	}
}

func TestBuildBackupFiltersMalformedIgnoreProblem(t *testing.T) {
	root := t.TempDir()
	writeTempFile(t, filepath.Join(root, ".gitignore"), "[bad\n*.log\n")
	writeTempFile(t, filepath.Join(root, "a.log"), "a")
	warnings := &Warnings{}
	filters, err := BuildBackupFilters(BackupFilterRequest{
		ExcludeRules: ignore.Rules{Entries: []ignore.Entry{}, FollowGitignore: ignore.BoolPtr(true)},
	}, []string{root}, BackupFilterEnv{Warnings: warnings})
	if err != nil {
		t.Fatal(err)
	}
	fsys := client_adapter.NewLocalFS()
	if selectItem(t, filters, fsys, filepath.Join(root, "a.log"), false, 1) {
		t.Error("valid line after malformed line should still apply")
	}
	problems := warnings.Problems()
	if len(problems) != 1 {
		t.Fatalf("problems = %+v, want one", problems)
	}
	got := problems[0]
	if got.Kind != ignore.ProblemInvalidLine || got.Line != 1 || !strings.HasSuffix(got.File, ".gitignore") {
		t.Fatalf("problem = %+v, want invalid_line at .gitignore line 1", got)
	}
	if len(warnings.List()) != 0 {
		t.Fatalf("warnings = %v, want ignore problems kept out of generic warnings", warnings.List())
	}
}

func TestWarningsProblemsCapAndCount(t *testing.T) {
	w := &Warnings{}
	for i := 1; i <= 205; i++ {
		w.AddProblem(ignore.Problem{File: "/a/.stignore", Line: i, Kind: ignore.ProblemInvalidLine})
	}
	w.AddProblem(ignore.Problem{File: "/a/.stignore", Line: 1, Kind: ignore.ProblemInvalidLine})
	problems := w.Problems()
	if len(problems) != 200 {
		t.Fatalf("len(Problems()) = %d, want 200", len(problems))
	}
	if problems[199].Line != 200 {
		t.Fatalf("last listed line = %d, want 200", problems[199].Line)
	}
	if got := w.ProblemCount(); got != 205 {
		t.Fatalf("ProblemCount() = %d, want 205", got)
	}
}

func TestBuildBackupFiltersDescriptorCap(t *testing.T) {
	root := t.TempDir()
	for i := 0; i < 205; i++ {
		dir := filepath.Join(root, "d"+strings.Repeat("x", 3)+string(rune('a'+i%26))+string(rune('a'+i/26)))
		writeTempFile(t, filepath.Join(dir, ".syncterignore"), "*.tmp\n")
	}
	filters, err := BuildBackupFilters(BackupFilterRequest{
		ExcludeRules: ignore.EmptyRules(),
	}, []string{root}, BackupFilterEnv{Warnings: &Warnings{}})
	if err != nil {
		t.Fatal(err)
	}
	fsys := client_adapter.NewLocalFS()
	entries, err := os.ReadDir(root)
	if err != nil {
		t.Fatal(err)
	}
	for _, entry := range entries {
		selectItem(t, filters, fsys, filepath.Join(root, entry.Name(), "keep.txt"), false, 1)
	}
	got := filters.Excludes()
	if len(got) != 201 {
		t.Fatalf("len(excludes) = %d, want 200 descriptors + more line", len(got))
	}
	if got[200] != "ignore:+5 more" {
		t.Fatalf("last descriptor = %q, want ignore:+5 more", got[200])
	}
}
