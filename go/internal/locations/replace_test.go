package locations

import (
	"context"
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"runtime"
	"slices"
	"strings"
	"sync"
	"testing"

	"github.com/rclone/rclone/fs/accounting"
	fsconfig "github.com/rclone/rclone/fs/config"
)

// countingS3 is a fakeS3 that counts its requests by method, and answers fail
// with a status for the keys the test names.
type countingS3 struct {
	*fakeS3
	mu   sync.Mutex
	n    map[string]int
	fail func(r *http.Request) int
}

func (c *countingS3) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	c.mu.Lock()
	c.n[r.Method]++
	fail := c.fail
	c.mu.Unlock()
	if fail != nil {
		if status := fail(r); status != 0 {
			writeS3Error(w, status, "Broken")
			return
		}
	}
	c.fakeS3.ServeHTTP(w, r)
}

// s3Bucket registers a fake S3 connection and returns it with its bucket "bkt".
func s3Bucket(t *testing.T, remote string) (*countingS3, fakeSources, Resolved) {
	t.Helper()
	fake := &countingS3{fakeS3: &fakeS3{objects: map[string][]byte{}}, n: map[string]int{}}
	srv := httptest.NewServer(fake)
	t.Cleanup(srv.Close)
	fakeS3Remote(t, remote, srv.URL)
	fsconfig.FileSetValue(remote, "max_retries", "1")
	src := fakeSources{remotes: map[string]string{remote: "s3"}}
	bucket, err := Resolve("conn:"+ConnectionToken(remote)+"/bkt", src)
	if err != nil {
		t.Fatal(err)
	}
	return fake, src, bucket
}

// halfBody ends with an error after some bytes, as a save that is cut off does.
func halfBody(n int) io.Reader {
	return io.MultiReader(strings.NewReader(strings.Repeat("n", n)), errReader{})
}

type errReader struct{}

func (errReader) Read([]byte) (int, error) { return 0, errors.New("the client went away") }

// A write that is cut off leaves the old file whole and no temporary file.
func TestWriteFileCutOffKeepsOldFile(t *testing.T) {
	src, dir := opsSources(t)
	file := filepath.Join(dir, "a.txt")
	for _, size := range []int{10, 600 << 10} {
		if err := os.WriteFile(file, []byte("the old text"), 0o644); err != nil {
			t.Fatal(err)
		}
		if err := WriteFile(context.Background(), src, localRes(src, "a.txt"), halfBody(size)); err == nil {
			t.Errorf("a body cut off after %d bytes was accepted", size)
		}
		if got, _ := os.ReadFile(file); string(got) != "the old text" {
			t.Errorf("after %d bytes the file holds %d bytes of something else", size, len(got))
		}
		if entries, _ := os.ReadDir(dir); len(entries) != 1 {
			t.Errorf("after %d bytes the folder holds %v", size, entries)
		}
	}
}

func TestWriteFileReplacesAndKeepsRights(t *testing.T) {
	src, dir := opsSources(t)
	file := filepath.Join(dir, "run.sh")
	if err := os.WriteFile(file, []byte("old"), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := WriteFile(context.Background(), src, localRes(src, "run.sh"), strings.NewReader("new")); err != nil {
		t.Fatal(err)
	}
	if got, _ := os.ReadFile(file); string(got) != "new" {
		t.Fatalf("file holds %q", got)
	}
	if fi, _ := os.Stat(file); runtime.GOOS != "windows" && fi.Mode().Perm() != 0o755 {
		t.Fatalf("rights are now %v", fi.Mode().Perm())
	}
	if entries, _ := os.ReadDir(dir); len(entries) != 1 {
		t.Fatalf("folder holds %v", entries)
	}
}

// Saving over a link writes the file it points to and leaves the link.
func TestWriteFileFollowsLink(t *testing.T) {
	skipWithoutSymlinks(t)
	src, dir := opsSources(t)
	target := filepath.Join(t.TempDir(), "real.txt")
	if err := os.WriteFile(target, []byte("old"), 0o644); err != nil {
		t.Fatal(err)
	}
	link := filepath.Join(dir, "link.txt")
	if err := os.Symlink(target, link); err != nil {
		t.Fatal(err)
	}
	if err := WriteFile(context.Background(), src, localRes(src, "link.txt"), strings.NewReader("new")); err != nil {
		t.Fatal(err)
	}
	if got, _ := os.ReadFile(target); string(got) != "new" {
		t.Fatalf("the linked file holds %q", got)
	}
	if fi, err := os.Lstat(link); err != nil || fi.Mode()&os.ModeSymlink == 0 {
		t.Fatalf("the link was replaced: %v %v", fi, err)
	}
}

func TestReplaceSwapsOnlyWhenTheMoveWorks(t *testing.T) {
	src, dir := opsSources(t)
	ctx := context.Background()
	write := func(name, text string) {
		t.Helper()
		if err := os.WriteFile(filepath.Join(dir, name), []byte(text), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	read := func(name string) string {
		b, _ := os.ReadFile(filepath.Join(dir, name))
		return string(b)
	}
	write("new.txt", "new")
	write("old.txt", "old")

	// The Trash refuses: nothing may change.
	withTrash(t, func(string) error { return errors.New("no room") })
	if err := Replace(ctx, src, localRes(src, "new.txt"), localRes(src, "old.txt")); codeOf(err) != "TRASH_FAILED" {
		t.Fatalf("replace without a working Trash = %v", err)
	}
	if read("new.txt") != "new" || read("old.txt") != "old" {
		t.Fatalf("a failed replace left new.txt=%q old.txt=%q", read("new.txt"), read("old.txt"))
	}

	trashed := ""
	withTrash(t, func(p string) error { trashed = filepath.Base(p); return os.Remove(p) })
	if err := Replace(ctx, src, localRes(src, "new.txt"), localRes(src, "old.txt")); err != nil {
		t.Fatal(err)
	}
	if trashed != "old.txt" || read("old.txt") != "new" {
		t.Fatalf("trashed %q, old.txt holds %q", trashed, read("old.txt"))
	}
	if entries, _ := os.ReadDir(dir); len(entries) != 1 {
		t.Fatalf("folder holds %v", entries)
	}
	if err := Replace(ctx, src, localRes(src, "old.txt"), localRes(src, "old.txt")); codeOf(err) != "INVALID_INPUT" {
		t.Fatalf("an item replaced itself: %v", err)
	}
	if read("old.txt") != "new" {
		t.Fatal("replacing an item with itself removed it")
	}
}

// Two addresses of one server are two places by name, but a file must not replace itself.
func TestReplaceBetweenTwoAddressesOfOneServer(t *testing.T) {
	ctx := context.Background()
	fake, src, bucket := s3Bucket(t, "syncter-address-ip")
	endpoint, _ := fsconfig.FileGetValue("syncter-address-ip", "endpoint")
	fakeS3Remote(t, "syncter-address-name", strings.Replace(endpoint, "127.0.0.1", "localhost", 1))
	src.remotes["syncter-address-name"] = "s3"
	other, err := Resolve("conn:"+ConnectionToken("syncter-address-name")+"/bkt", src)
	if err != nil {
		t.Fatal(err)
	}
	fake.objects["bkt/docs/only.txt"] = []byte("the only copy")
	fake.objects["bkt/more/only.txt"] = []byte("the old  copy")
	from := bucket.At("bkt/docs/only.txt")
	if err := Replace(ctx, src, from, other.At("bkt/docs/only.txt")); codeOf(err) != "SAME_PLACE" {
		t.Fatalf("replace with itself = %v, want SAME_PLACE", err)
	}
	if got := fake.keys("bkt"); !slices.Equal(got, []string{"docs/only.txt", "more/only.txt"}) {
		t.Fatalf("the storage holds %v", got)
	}
	if err := Replace(ctx, src, from, other.At("bkt/more/only.txt")); err != nil {
		t.Fatal(err)
	}
	if got := fake.objects["bkt/more/only.txt"]; string(got) != "the only copy" {
		t.Fatalf("the replaced file holds %q", got)
	}
}

func TestSameEntrySeesOtherRoutes(t *testing.T) {
	src, dir := opsSources(t)
	ctx := context.Background()
	if err := os.Mkdir(filepath.Join(dir, "real"), 0o755); err != nil {
		t.Fatal(err)
	}
	for _, name := range []string{"a.txt", "b.txt"} {
		if err := os.WriteFile(filepath.Join(dir, "real", name), []byte("x"), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	if runtime.GOOS != "windows" {
		if err := os.Symlink(filepath.Join(dir, "real"), filepath.Join(dir, "route")); err != nil {
			t.Fatal(err)
		}
		if !SameEntry(ctx, localRes(src, "real/a.txt"), localRes(src, "route/a.txt")) {
			t.Error("a file behind a linked folder is not seen as the same file")
		}
		src.places["b"] = filepath.Join(dir, "route")
		route, err := Resolve("local:b", src)
		if err != nil {
			t.Fatal(err)
		}
		err = CheckTransfer(ctx, src, "copy", localRes(src, "real"), route)
		if codeOf(err) != "INVALID_INPUT" {
			t.Errorf("a folder may be copied into itself through a link: %v", err)
		}
	}
	if SameEntry(ctx, localRes(src, "real/a.txt"), localRes(src, "real/b.txt")) {
		t.Error("two files are seen as one")
	}

	for i, name := range []string{"syncter-same-1", "syncter-same-2", "syncter-other"} {
		host := "files.example.test"
		if i == 2 {
			host = "other.example.test"
		}
		fsconfig.FileSetValue(name, "type", "sftp")
		fsconfig.FileSetValue(name, "host", host)
		fsconfig.FileSetValue(name, "user", "me")
		t.Cleanup(func() { fsconfig.LoadedData().DeleteSection(name) })
	}
	at := func(remote string) Resolved {
		return Resolved{ID: ID{Kind: KindConn, Head: ConnectionToken(remote), Rel: "docs/a.txt"}, Backend: "sftp", Remote: remote}
	}
	if !SameEntry(ctx, at("syncter-same-1"), at("syncter-same-2")) {
		t.Error("two connections with one login are seen as two places")
	}
	if SameEntry(ctx, at("syncter-same-1"), at("syncter-other")) {
		t.Error("two servers are seen as one place")
	}
}

// The storage tells letter case apart, so the other file is a clash.
func TestRenameCaseOnlyKeepsOtherFile(t *testing.T) {
	fake, src, bucket := s3Bucket(t, "syncter-rename-case")
	fake.objects["bkt/report.txt"] = []byte("draft")
	fake.objects["bkt/Report.txt"] = []byte("the final report")
	_, err := Rename(context.Background(), src, bucket.At("bkt/report.txt"), "Report.txt")
	if codeOf(err) != "NAME_EXISTS" || string(fake.objects["bkt/Report.txt"]) != "the final report" {
		t.Fatalf("rename answered %v; Report.txt now holds %q", err, fake.objects["bkt/Report.txt"])
	}
}

func TestRenameFolderOnObjectStoreLeavesNoOldFolder(t *testing.T) {
	fake, src, bucket := s3Bucket(t, "syncter-rename-folder")
	ctx := context.Background()
	// An earlier operation of the process failed; that must not stop this one.
	accounting.GlobalStats().Error(errors.New("some other transfer failed"))
	t.Cleanup(accounting.GlobalStats().ResetErrors)
	folder, err := NewFolder(ctx, src, bucket, "old")
	if err != nil {
		t.Fatal(err)
	}
	fake.objects["bkt/old/a.txt"] = []byte("a")
	if _, err := NewFolder(ctx, src, folder, "emptysub"); err != nil {
		t.Fatal(err)
	}
	if _, err := Rename(ctx, src, folder, "new"); err != nil {
		t.Fatal(err)
	}
	want := []string{"new/", "new/a.txt", "new/emptysub/"}
	if keys := fake.keys("bkt"); !slices.Equal(keys, want) {
		t.Fatalf("after renaming old to new the bucket holds %v, want %v", keys, want)
	}
}

// A folder delete uses the storage's normal delete for each object, so a
// storage with versions keeps them, and leaves no marker behind.
func TestDeleteFolderOnObjectStoreDeletesOneByOne(t *testing.T) {
	fake, src, bucket := s3Bucket(t, "syncter-delete-folder")
	ctx := context.Background()
	for _, key := range []string{"bkt/old/", "bkt/old/a.txt", "bkt/old/sub/", "bkt/old/sub/b.txt", "bkt/older/c.txt"} {
		fake.objects[key] = []byte("x")
	}
	if err := Delete(ctx, src, bucket.At("bkt/old")); err != nil {
		t.Fatal(err)
	}
	if keys := fake.keys("bkt"); !slices.Equal(keys, []string{"older/c.txt"}) {
		t.Fatalf("bucket holds %v", keys)
	}
	if fake.n[http.MethodPost] != 0 || fake.n[http.MethodDelete] == 0 {
		t.Fatalf("the folder was purged in bulk: %v", fake.n)
	}
}

// A folder at the top of an object store is a bucket: it is found, also when it
// is empty, and takes files.
func TestBucketIsAFolder(t *testing.T) {
	fake, src, bucket := s3Bucket(t, "syncter-bucket")
	fake.objects["bkt/a.txt"] = []byte("x")
	fake.fail = func(r *http.Request) int {
		if strings.HasPrefix(r.URL.Path, "/missing") {
			return http.StatusNotFound
		}
		return 0
	}
	ctx := context.Background()
	for name, want := range map[string]bool{"bkt": true, "empty": true, "missing": false} {
		if info, ok, err := Stat(ctx, bucket.At(name)); err != nil || ok != want || info.IsDir != want {
			t.Errorf("%s: folder %v, exists %v, %v", name, info.IsDir, ok, err)
		}
	}
	src.places = map[string]string{"a": t.TempDir()}
	if err := os.WriteFile(filepath.Join(src.places["a"], "new.txt"), []byte("new"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := CheckTransfer(ctx, src, "copy", localRes(src, "new.txt"), bucket); err != nil {
		t.Errorf("a file cannot be copied into the bucket: %v", err)
	}
}

// A bucket can be made, and one that is deleted is gone, not left behind empty.
func TestMakeAndDeleteBucket(t *testing.T) {
	fake, src, bucket := s3Bucket(t, "syncter-make-bucket")
	fsconfig.FileSetValue("syncter-make-bucket", "no_check_bucket", "false")
	for _, key := range []string{"bkt/a.txt", "bkt/sub/", "bkt/sub/b.txt", "other/c.txt"} {
		fake.objects[key] = []byte("x")
	}
	var asked []string // what was asked of the bucket itself, and what it held then
	fake.fail = func(r *http.Request) int {
		name := strings.Trim(r.URL.Path, "/")
		if (r.Method == http.MethodDelete || r.Method == http.MethodPut) && !strings.Contains(name, "/") {
			asked = append(asked, r.Method+" "+name+" "+strings.Join(fake.keys(name), ","))
		}
		if r.Method == http.MethodGet && name == "new" && len(asked) == 0 {
			return http.StatusNotFound
		}
		return 0
	}
	ctx := context.Background()
	if err := Delete(ctx, src, bucket); err != nil {
		t.Fatal(err)
	}
	if want := []string{"DELETE bkt "}; !slices.Equal(asked, want) {
		t.Fatalf("delete asked %q, want %q", asked, want)
	}
	asked = nil
	if err := CreateFolder(ctx, bucket.At("new")); err != nil {
		t.Fatal(err)
	}
	if want := []string{"PUT new "}; !slices.Equal(asked, want) {
		t.Fatalf("a new folder asked %q, want %q", asked, want)
	}
	if keys := fake.keys("other"); len(keys) != 1 {
		t.Fatalf("the other bucket holds %v", keys)
	}
}

// Looking up a name that is not there does not list the folder it would be in.
func TestStatOfMissingNameOnObjectStoreDoesNotListTheFolder(t *testing.T) {
	fake, _, bucket := s3Bucket(t, "syncter-stat-missing")
	listed := false
	fake.fail = func(r *http.Request) int {
		if r.Method == http.MethodGet && r.URL.Query().Get("prefix") == "dir/" {
			listed = true
		}
		return 0
	}
	if _, ok, err := Stat(context.Background(), bucket.At("bkt/dir/new.bin")); err != nil || ok {
		t.Fatal(ok, err)
	}
	if listed {
		t.Fatal("one lookup listed the whole folder")
	}
}

// When the storage cannot say whether a folder is a backup repository, the
// write waits; when it says the login may not look there, the write goes on.
func TestGuardWriteWhenTheStorageDoesNotAnswer(t *testing.T) {
	fake, src, bucket := s3Bucket(t, "syncter-guard-error")
	status := http.StatusBadRequest // an error rclone does not retry
	fake.fail = func(r *http.Request) int {
		if strings.HasSuffix(r.URL.Path, "/config") {
			return status
		}
		return 0
	}
	ctx := context.Background()
	if err := GuardWrite(ctx, src, ActionWrite, bucket.At("bkt/dir")); codeOf(err) != "IO_ERROR" {
		t.Fatalf("write allowed while the storage fails: %v", err)
	}
	status = http.StatusForbidden
	if err := GuardWrite(ctx, src, ActionWrite, bucket.At("bkt/dir")); err != nil {
		t.Fatalf("a login that may not read there cannot write: %v", err)
	}
	fake.fail = nil
	fake.objects["bkt/dir/config"] = []byte("{}")
	fake.objects["bkt/dir/keys/k"] = []byte("{}")
	if err := GuardWrite(ctx, src, ActionWrite, bucket.At("bkt/dir/data")); codeOf(err) != "REPOSITORY_WRITE_BLOCKED" {
		t.Fatalf("write inside an unknown repository: %v", err)
	}
}
