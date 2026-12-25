package resticops

import (
	"context"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"runtime"
	"slices"
	"sync"
	"testing"

	"github.com/restic/restic/pkg/client_adapter"
)

func TestWriteErrorCode(t *testing.T) {
	perm := &errnoError{err: errors.New("denied")}
	if !IsPermissionError(errnoPermission()) {
		t.Skip("platform permission error unavailable")
	}
	_ = perm
	if got := WriteErrorCode(errnoPermission(), "IO_ERROR", "EXPORT_PERMISSION_DENIED"); got != "EXPORT_PERMISSION_DENIED" {
		t.Fatalf("permission code = %q", got)
	}
	if got := WriteErrorCode(errnoDiskFull(), "RESTORE_ERROR", "RESTORE_PERMISSION_DENIED"); got != "DISK_FULL" {
		t.Fatalf("disk full code = %q", got)
	}
	if got := WriteErrorCode(errors.New("other"), "RESTORE_ERROR", "RESTORE_PERMISSION_DENIED"); got != "RESTORE_ERROR" {
		t.Fatalf("fallback code = %q", got)
	}
}

type errnoError struct{ err error }

func (e *errnoError) Error() string { return e.err.Error() }

func TestSkippedListCapsEntriesButKeepsExactCount(t *testing.T) {
	list := NewSkippedList()
	for i := 0; i < 650; i++ {
		list.AddError(fmt.Sprintf("/file-%d", i), errnoPermission())
	}
	list.Add("/file-1", SourceReasonOther) // duplicate does not change count
	if list.Count() != 650 {
		t.Fatalf("count = %d, want 650", list.Count())
	}
	if got := len(list.List()); got != MaxReportedSkippedFiles {
		t.Fatalf("listed = %d, want %d", got, MaxReportedSkippedFiles)
	}
}

func TestClassifySourceError(t *testing.T) {
	if got := ClassifySourceError(errnoPermission()); got != SourceReasonPermission {
		t.Fatalf("permission = %q", got)
	}
	if got := ClassifySourceError(errnoDiskFull()); got != SourceReasonOther {
		t.Fatalf("disk full = %q, want other", got)
	}
	if got := ClassifySourceError(errors.New("generic")); got != SourceReasonOther {
		t.Fatalf("generic = %q", got)
	}
}

func TestAppendSourceReport(t *testing.T) {
	data := map[string]interface{}{}
	skipped := NewSkippedList()
	skipped.Add("/a", SourceReasonPermission)
	AppendSourceReport(data, SourcePreflight{
		EmptySources: []string{"/empty"},
		AllExcluded:  true,
	}, skipped)
	if data["skipped_count"] != 1 || data["all_excluded"] != true {
		t.Fatalf("data = %#v", data)
	}
	list, _ := data["skipped"].([]SourceIssue)
	if len(list) != 1 || list[0].Path != "/a" || list[0].Reason != SourceReasonPermission {
		t.Fatalf("skipped = %#v", data["skipped"])
	}
	empty, _ := data["empty_sources"].([]string)
	if len(empty) != 1 || empty[0] != "/empty" {
		t.Fatalf("empty_sources = %#v", data["empty_sources"])
	}
}

type countingFS struct {
	client_adapter.FileSystem
	mu     sync.Mutex
	lstat  map[string]int
	opened map[string]int
}

func (c *countingFS) Lstat(name string) (*client_adapter.ExtendedFileInfo, error) {
	c.mu.Lock()
	c.lstat[name]++
	c.mu.Unlock()
	return c.FileSystem.Lstat(name)
}

func (c *countingFS) OpenFile(name string, flag int, metadataOnly bool) (client_adapter.File, error) {
	c.mu.Lock()
	c.opened[name]++
	c.mu.Unlock()
	return c.FileSystem.OpenFile(name, flag, metadataOnly)
}

func TestInspectBackupSourcesAllExcludedWalksOnce(t *testing.T) {
	dir := t.TempDir()
	if err := os.WriteFile(filepath.Join(dir, "only.tmp"), []byte("x"), 0o600); err != nil {
		t.Fatal(err)
	}
	fsys := &countingFS{
		FileSystem: client_adapter.NewLocalFS(),
		lstat:      map[string]int{},
		opened:     map[string]int{},
	}
	pre, err := InspectBackupSources(context.Background(), fsys, []string{dir}, func(item string) bool {
		return filepath.Ext(item) != ".tmp"
	}, nil)
	if err != nil {
		t.Fatal(err)
	}
	if !pre.AllExcluded || len(pre.EmptySources) != 0 {
		t.Fatalf("preflight = %+v, want all excluded", pre)
	}
	for path, count := range fsys.lstat {
		if count > 1 {
			t.Fatalf("%s lstat %d times, want once (all=%v)", path, count, fsys.lstat)
		}
	}
	for path, count := range fsys.opened {
		if count > 1 {
			t.Fatalf("%s opened %d times, want once (all=%v)", path, count, fsys.opened)
		}
	}
	stop, msg, stopped := pre.EmptyStop([]string{dir})
	if !stopped || stop["all_excluded"] != true || stop["skipped_count"] != 0 {
		t.Fatalf("EmptyStop = %#v, %q, %v", stop, msg, stopped)
	}
}

func TestInspectBackupSourcesReportsUnreadableFileRoot(t *testing.T) {
	if runtime.GOOS == "windows" || os.Geteuid() == 0 {
		t.Skip("POSIX permissions are not available")
	}
	dir := t.TempDir()
	file := filepath.Join(dir, "secret.txt")
	if err := os.WriteFile(file, []byte("x"), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.Chmod(file, 0); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = os.Chmod(file, 0o600) })
	pre, err := InspectBackupSources(context.Background(), client_adapter.NewLocalFS(), []string{file}, nil, nil)
	if err != nil {
		t.Fatal(err)
	}
	if len(pre.Unreadable) != 1 || pre.Unreadable[0].Reason != SourceReasonPermission {
		t.Fatalf("preflight = %+v, want one permission issue", pre)
	}
}

func TestInspectBackupSourcesCountsSymlinkAsFile(t *testing.T) {
	if runtime.GOOS == "windows" {
		t.Skip("symlink creation needs extra privileges on Windows")
	}
	dir := t.TempDir()
	if err := os.Symlink("target.txt", filepath.Join(dir, "link.txt")); err != nil {
		t.Fatal(err)
	}
	pre, err := InspectBackupSources(context.Background(), client_adapter.NewLocalFS(), []string{dir}, nil, nil)
	if err != nil {
		t.Fatal(err)
	}
	if len(pre.EmptySources) != 0 || pre.AllExcluded {
		t.Fatalf("preflight = %+v, want a folder with a symlink treated as non-empty", pre)
	}
}

// A chosen link says so, with the folder to choose instead.
func TestCheckSourceReadableNamesTheTargetOfALink(t *testing.T) {
	if runtime.GOOS == "windows" {
		t.Skip("symlink creation needs extra privileges on Windows")
	}
	dir, err := filepath.EvalSymlinks(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	real, link, broken := filepath.Join(dir, "photos"), filepath.Join(dir, "link"), filepath.Join(dir, "broken")
	if err := os.Mkdir(real, 0o700); err != nil {
		t.Fatal(err)
	}
	for name, target := range map[string]string{link: "photos", broken: "gone"} {
		if err := os.Symlink(target, name); err != nil {
			t.Fatal(err)
		}
	}
	issues := CheckSourcesReadable(context.Background(), nil, []string{real, link, broken})
	want := []SourceIssue{{Path: link, Reason: SourceReasonLink, Target: real}, {Path: broken, Reason: SourceReasonLink}}
	if !slices.Equal(issues, want) {
		t.Fatalf("issues = %+v, want %+v", issues, want)
	}
	text := link + " (a link; choose " + real + " instead), " + broken + " (a link to something that does not exist)"
	if got := DescribeUnreadable(issues); got != text {
		t.Fatalf("text = %q, want %q", got, text)
	}
}
