package locations

import (
	"context"
	"errors"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/trash"
	"github.com/rclone/rclone/fs"
	fsconfig "github.com/rclone/rclone/fs/config"
	"github.com/rclone/rclone/fs/object"
	"time"
)

// opsSources has a local place "a" in a temporary folder, a connection "mem"
// that is an in-memory rclone remote reported as sftp (so it can write; an
// object store needs a bucket, see fakes3_test.go), and a
// connection "ro" typed as a backend with no write support.
func opsSources(t *testing.T) (fakeSources, string) {
	t.Helper()
	dir := t.TempDir()
	const mem = "syncter-ops-mem"
	fsconfig.FileSetValue(mem, "type", "memory")
	t.Cleanup(func() { fsconfig.LoadedData().DeleteSection(mem) })
	src := fakeSources{
		places:  map[string]string{"a": dir},
		remotes: map[string]string{mem: "sftp", "ro": "mega"},
	}
	return src, dir
}

func localRes(src fakeSources, rel string) Resolved {
	r, err := Resolve("local:a/"+rel, src)
	if err != nil {
		panic(err)
	}
	return r
}

func memRes(t *testing.T, src fakeSources, rel string) Resolved {
	t.Helper()
	r, err := Resolve("conn:"+ConnectionToken("syncter-ops-mem")+"/"+rel, src)
	if err != nil {
		t.Fatal(err)
	}
	return r
}

// withTrash swaps the trash function for the test and restores it.
func withTrash(t *testing.T, fn func(path string) error) {
	t.Helper()
	old := TrashFunc
	TrashFunc = func(_ context.Context, path string) error { return fn(path) }
	t.Cleanup(func() { TrashFunc = old })
}

func TestNewFolderLocalNameRules(t *testing.T) {
	src, dir := opsSources(t)
	ctx := context.Background()
	parent := localRes(src, "")
	created, err := NewFolder(ctx, src, parent, "Trips")
	if err != nil {
		t.Fatal(err)
	}
	if fi, err := os.Stat(filepath.Join(dir, "Trips")); err != nil || !fi.IsDir() {
		t.Fatalf("folder not created: %v", err)
	}
	if created.Name() != "Trips" || created.ID.Rel != "Trips" {
		t.Fatalf("created = %+v", created.ID)
	}
	if _, err := NewFolder(ctx, src, parent, "Trips"); codeOf(err) != "NAME_EXISTS" {
		t.Fatalf("second create = %v", err)
	}
	for _, bad := range []string{"", ".", "..", "a/b", `a\b`} {
		if _, err := NewFolder(ctx, src, parent, bad); codeOf(err) != "INVALID_NAME" {
			t.Errorf("name %q: %v", bad, err)
		}
	}
}

func TestRenameLocal(t *testing.T) {
	src, dir := opsSources(t)
	ctx := context.Background()
	if err := os.WriteFile(filepath.Join(dir, "old.txt"), []byte("x"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "taken.txt"), []byte("y"), 0o644); err != nil {
		t.Fatal(err)
	}
	renamed, err := Rename(ctx, src, localRes(src, "old.txt"), "new.txt")
	if err != nil {
		t.Fatal(err)
	}
	if renamed.ID.Rel != "new.txt" {
		t.Fatalf("renamed to %q", renamed.ID.Rel)
	}
	if _, err := os.Stat(filepath.Join(dir, "new.txt")); err != nil {
		t.Fatalf("rename did not happen: %v", err)
	}
	if _, err := Rename(ctx, src, localRes(src, "new.txt"), "taken.txt"); codeOf(err) != "NAME_EXISTS" {
		t.Fatalf("rename onto a name in use = %v", err)
	}
	if _, err := Rename(ctx, src, localRes(src, ""), "root"); codeOf(err) != "INVALID_INPUT" {
		t.Fatalf("rename of a root = %v", err)
	}
	if err := os.Mkdir(filepath.Join(dir, "box"), 0o755); err != nil {
		t.Fatal(err)
	}
	if _, err := Rename(ctx, src, localRes(src, "box"), "crate"); err != nil {
		t.Fatalf("rename folder: %v", err)
	}
	if fi, err := os.Stat(filepath.Join(dir, "crate")); err != nil || !fi.IsDir() {
		t.Fatalf("folder rename: %v", err)
	}
}

func TestDeleteLocalGoesToTrash(t *testing.T) {
	src, dir := opsSources(t)
	ctx := context.Background()
	if err := os.WriteFile(filepath.Join(dir, "gone.txt"), []byte("x"), 0o644); err != nil {
		t.Fatal(err)
	}
	var trashed []string
	withTrash(t, func(path string) error {
		trashed = append(trashed, path)
		return nil
	})
	if err := Delete(ctx, src, localRes(src, "gone.txt")); err != nil {
		t.Fatal(err)
	}
	if len(trashed) != 1 || trashed[0] != filepath.Join(dir, "gone.txt") {
		t.Fatalf("trashed %v", trashed)
	}
	// The item is still there: only the Trash function may move it.
	if _, err := os.Stat(filepath.Join(dir, "gone.txt")); err != nil {
		t.Fatalf("delete removed the item without the Trash: %v", err)
	}
}

func TestDeleteLocalRefusesWithoutTrash(t *testing.T) {
	src, dir := opsSources(t)
	ctx := context.Background()
	if err := os.WriteFile(filepath.Join(dir, "keep.txt"), []byte("x"), 0o644); err != nil {
		t.Fatal(err)
	}
	withTrash(t, func(string) error { return trash.ErrUnsupported })
	if err := Delete(ctx, src, localRes(src, "keep.txt")); codeOf(err) != "CAPABILITY_DENIED" {
		t.Fatalf("no trash: %v", err)
	}
	withTrash(t, func(string) error { return errors.New("boom") })
	if err := Delete(ctx, src, localRes(src, "keep.txt")); codeOf(err) != "TRASH_FAILED" {
		t.Fatalf("trash failure: %v", err)
	}
	if _, err := os.Stat(filepath.Join(dir, "keep.txt")); err != nil {
		t.Fatalf("refused delete removed the file: %v", err)
	}
}

func TestDeleteStorageRemovesFileAndFolder(t *testing.T) {
	src, _ := opsSources(t)
	ctx := context.Background()
	root := memRes(t, src, "")
	folder, err := NewFolder(ctx, src, root, "pics")
	if err != nil {
		t.Fatal(err)
	}
	putObject(t, ctx, "syncter-ops-mem:pics", "one.txt", "hi")
	if err := Delete(ctx, src, folder.At("pics/one.txt")); err != nil {
		t.Fatalf("delete file: %v", err)
	}
	if _, ok, _ := Stat(ctx, folder.At("pics/one.txt")); ok {
		t.Fatal("file still there")
	}
	// An object store keeps no empty folders, so the folder holds a file
	// when it is deleted.
	putObject(t, ctx, "syncter-ops-mem:pics", "two.txt", "t")
	if err := Delete(ctx, src, folder); err != nil {
		t.Fatalf("delete folder: %v", err)
	}
	if _, ok, _ := Stat(ctx, folder); ok {
		t.Fatal("folder still there")
	}
}

func TestReadOnlyBackendRefusesWrites(t *testing.T) {
	src, _ := opsSources(t)
	ctx := context.Background()
	ro, err := Resolve("conn:"+ConnectionToken("ro"), src)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := NewFolder(ctx, src, ro, "x"); codeOf(err) != "CAPABILITY_DENIED" {
		t.Fatalf("new folder on read-only backend = %v", err)
	}
	if err := Delete(ctx, src, ro.At("x")); codeOf(err) != "CAPABILITY_DENIED" {
		t.Fatalf("delete on read-only backend = %v", err)
	}
}

func TestRepositoryWriteBlockedForActions(t *testing.T) {
	src, dir := opsSources(t)
	ctx := context.Background()
	repo := filepath.Join(dir, "backups")
	makeRepo(t, repo)
	if _, err := NewFolder(ctx, src, localRes(src, "backups"), "x"); codeOf(err) != "REPOSITORY_WRITE_BLOCKED" {
		t.Fatalf("new folder inside repository = %v", err)
	}
	withTrash(t, func(string) error { t.Fatal("trash called for a repository"); return nil })
	if err := Delete(ctx, src, localRes(src, "backups")); codeOf(err) != "REPOSITORY_WRITE_BLOCKED" {
		t.Fatalf("delete of repository = %v", err)
	}
}

func TestProtectedFolderRefused(t *testing.T) {
	src, dir := opsSources(t)
	ctx := context.Background()
	app := filepath.Join(dir, "box", "SyncterData")
	if err := os.MkdirAll(app, 0o755); err != nil {
		t.Fatal(err)
	}
	old := ProtectedFolders
	ProtectedFolders = func() []string { return []string{app} }
	t.Cleanup(func() { ProtectedFolders = old })

	if _, err := NewFolder(ctx, src, localRes(src, "box/SyncterData"), "x"); codeOf(err) != "PROTECTED_FOLDER" {
		t.Fatalf("write inside app data = %v", err)
	}
	withTrash(t, func(string) error { t.Fatal("trash called for the app data"); return nil })
	// A folder that holds the app data cannot be deleted either.
	if err := Delete(ctx, src, localRes(src, "box")); codeOf(err) != "PROTECTED_FOLDER" {
		t.Fatalf("delete of a folder holding app data = %v", err)
	}
	if err := Delete(ctx, src, localRes(src, "")); codeOf(err) != "INVALID_INPUT" {
		t.Fatalf("delete of root = %v", err)
	}
}

func TestCheckTransferKindsAndDestinations(t *testing.T) {
	src, dir := opsSources(t)
	ctx := context.Background()
	if err := os.Mkdir(filepath.Join(dir, "out"), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "file.bin"), []byte("x"), 0o644); err != nil {
		t.Fatal(err)
	}
	mem := memRes(t, src, "")
	// An object store keeps no empty folders: the folder exists once it holds a file.
	putObject(t, ctx, "syncter-ops-mem:dest", "keep.txt", "k")
	dest := mem.At("dest")
	local := localRes(src, "file.bin")
	if err := CheckTransfer(ctx, src, "upload", local, dest); err != nil {
		t.Fatalf("upload: %v", err)
	}
	if err := CheckTransfer(ctx, src, "download", dest.At("dest/x"), localRes(src, "out")); codeOf(err) == "" {
		t.Fatal("download from a missing remote file was allowed")
	}
	if err := CheckTransfer(ctx, src, "upload", dest, dest); codeOf(err) != "INVALID_INPUT" {
		t.Fatalf("upload from storage = %v", err)
	}
	if err := CheckTransfer(ctx, src, "download", local, localRes(src, "out")); codeOf(err) != "INVALID_INPUT" {
		t.Fatalf("download from this device = %v", err)
	}
	if err := CheckTransfer(ctx, src, "copy", local, localRes(src, "file.bin")); codeOf(err) != "NOT_FOUND" {
		t.Fatalf("copy onto a file = %v", err)
	}
	if err := CheckTransfer(ctx, src, "copy", local, localRes(src, "out")); err != nil {
		t.Fatalf("copy into a folder: %v", err)
	}
	if err := CheckTransfer(ctx, src, "bogus", local, localRes(src, "out")); codeOf(err) != "INVALID_INPUT" {
		t.Fatalf("unknown kind = %v", err)
	}
	ro, _ := Resolve("conn:"+ConnectionToken("ro"), src)
	if err := CheckTransfer(ctx, src, "copy", local, ro); codeOf(err) != "CAPABILITY_DENIED" {
		t.Fatalf("copy to read-only backend = %v", err)
	}
}

func TestStatLocal(t *testing.T) {
	src, dir := opsSources(t)
	ctx := context.Background()
	if err := os.WriteFile(filepath.Join(dir, "s.txt"), []byte("abc"), 0o644); err != nil {
		t.Fatal(err)
	}
	info, ok, err := Stat(ctx, localRes(src, "s.txt"))
	if err != nil || !ok || info.IsDir || info.Size != 3 {
		t.Fatalf("file stat = %+v %v %v", info, ok, err)
	}
	if info, ok, _ := Stat(ctx, localRes(src, "")); !ok || !info.IsDir {
		t.Fatalf("root stat = %+v %v", info, ok)
	}
	if _, ok, err := Stat(ctx, localRes(src, "missing")); ok || err != nil {
		t.Fatalf("missing stat = %v %v", ok, err)
	}
}

// putObject writes one object into an in-memory remote through rclone.
func putObject(t *testing.T, ctx context.Context, fsPath, name, body string) {
	t.Helper()
	f, err := fs.NewFs(ctx, fsPath)
	if err != nil {
		t.Fatal(err)
	}
	info := object.NewStaticObjectInfo(name, time.Now(), int64(len(body)), true, nil, nil)
	if _, err := f.Put(ctx, strings.NewReader(body), info); err != nil {
		t.Fatal(err)
	}
}

// A folder moved to another folder on this device keeps the links inside it.
func TestMoveFolderKeepsLocalLinks(t *testing.T) {
	if runtime.GOOS == "windows" {
		t.Skip("symbolic links need Windows privileges")
	}
	ctx := context.Background()
	src, dir := opsSources(t)
	if err := os.MkdirAll(filepath.Join(dir, "tree"), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "tree", "f.txt"), []byte("f"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink("f.txt", filepath.Join(dir, "tree", "link")); err != nil {
		t.Fatal(err)
	}
	if err := os.Mkdir(filepath.Join(dir, "other"), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := Move(ctx, src, localRes(src, "tree"), localRes(src, "other/tree")); err != nil {
		t.Fatal(err)
	}
	if got, err := os.Readlink(filepath.Join(dir, "other", "tree", "link")); err != nil || got != "f.txt" {
		t.Fatalf("moved link = %q, %v", got, err)
	}
	if _, err := os.Lstat(filepath.Join(dir, "tree")); !os.IsNotExist(err) {
		t.Fatalf("source folder left behind: %v", err)
	}
}
