package drive

import (
	"bytes"
	"context"
	"io"
	"os"
	"sort"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/locations"
	"golang.org/x/net/webdav"
)

const (
	testRemote   = "conn-remote-1"
	testPairID   = "pair-1"
	testRepoKey  = "0123456789abcdef"
	testSnapHexA = "aaaaaaaaaaaaaaaa"
	testSnapHexB = "bbbbbbbbbbbbbbbb"
)

func testCatalog() *fakeCatalog {
	base := time.Date(2026, 12, 18, 21, 0, 0, 0, time.Local)
	return &fakeCatalog{
		conns: []Named{{Name: "Photos", Key: testRemote}, {Name: "photos", Key: "conn-remote-2"}},
		pairs: []Named{{Name: "Phone sync", Key: testPairID}},
		sides: map[string][]Named{testPairID: {
			{Name: "Photos (source)", Key: "a0"},
			{Name: "Docs (source)", Key: "a1"},
			{Name: "Photos (destination)", Key: "b0"},
			{Name: "Docs (destination)", Key: "b1"},
		}},
		backups: []Named{{Name: "Laptop", Key: testRepoKey}},
		snaps: map[string][]Snapshot{
			testRepoKey: {
				{ID: testSnapHexA, Time: base},
				{ID: testSnapHexB, Time: base.Add(90 * time.Minute)},
			},
		},
	}
}

// openDir returns the names inside a drive folder, through the same
// OpenFile and Readdir a WebDAV PROPFIND uses.
func openDir(t *testing.T, fsys webdav.FileSystem, name string) []string {
	t.Helper()
	f, err := fsys.OpenFile(context.Background(), name, os.O_RDONLY, 0)
	if err != nil {
		t.Fatalf("open %s: %v", name, err)
	}
	defer f.Close()
	infos, err := f.Readdir(0)
	if err != nil {
		t.Fatalf("readdir %s: %v", name, err)
	}
	var out []string
	for _, info := range infos {
		out = append(out, info.Name())
	}
	sort.Strings(out)
	return out
}

func equalStrings(a, b []string) bool {
	if len(a) != len(b) {
		return false
	}
	for i := range a {
		if a[i] != b[i] {
			return false
		}
	}
	return true
}

func TestTopLevelHasThreeFixedFolders(t *testing.T) {
	d := New(Options{Catalog: testCatalog(), Files: newMemFiles()})
	fsys := &fileSystem{d: d}
	got := openDir(t, fsys, "/")
	want := []string{"Backups", "Connections", "Sync pairs"}
	if !equalStrings(got, want) {
		t.Fatalf("top level = %v, want %v", got, want)
	}
}

func TestConnectionsListByUniqueNameAndWrite(t *testing.T) {
	files := newMemFiles()
	d := New(Options{Catalog: testCatalog(), Files: files})
	fsys := &fileSystem{d: d}

	if got := openDir(t, fsys, "/Connections"); !equalStrings(got, []string{"Photos", "photos (2)"}) {
		t.Fatalf("connections = %v", got)
	}

	ctx := context.Background()
	f, err := fsys.OpenFile(ctx, "/Connections/Photos/2026/new.txt", os.O_WRONLY|os.O_CREATE|os.O_TRUNC, 0o644)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := f.Write([]byte("hello")); err != nil {
		t.Fatal(err)
	}
	if err := f.Close(); err != nil {
		t.Fatalf("upload close: %v", err)
	}
	if files.files[locations.ID{Kind: locations.KindConn, Head: locations.ConnectionToken(testRemote), Rel: ""}.Format()+"#2026/new.txt"] != "hello" {
		t.Fatalf("upload did not reach Files: %v", files.files)
	}

	if err := fsys.Mkdir(ctx, "/Connections/Photos/Trips", 0o755); err != nil {
		t.Fatal(err)
	}
	if err := fsys.Rename(ctx, "/Connections/Photos/2026/new.txt", "/Connections/Photos/Trips/moved.txt"); err != nil {
		t.Fatal(err)
	}
	if err := fsys.RemoveAll(ctx, "/Connections/Photos/Trips/moved.txt"); err != nil {
		t.Fatal(err)
	}
	if _, err := fsys.Stat(ctx, "/Connections/Photos/Trips/moved.txt"); !os.IsNotExist(err) {
		t.Fatalf("deleted file still there: %v", err)
	}
}

func TestTopFoldersAndBackupsAreReadOnly(t *testing.T) {
	files := newMemFiles()
	d := New(Options{Catalog: testCatalog(), Files: files})
	fsys := &fileSystem{d: d}
	ctx := context.Background()

	for _, name := range []string{"/Connections", "/Sync pairs", "/Backups", "/Backups/Laptop"} {
		if err := fsys.Mkdir(ctx, name+"/new", 0o755); err != os.ErrPermission {
			t.Errorf("mkdir in %s = %v, want permission", name, err)
		}
	}
	if _, err := fsys.OpenFile(ctx, "/Backups/Laptop/"+"2026-12-18 21.00"+"/x.txt", os.O_WRONLY|os.O_CREATE, 0o644); err != os.ErrPermission {
		t.Errorf("write into a snapshot = %v, want permission", err)
	}
	if err := fsys.RemoveAll(ctx, "/Backups/Laptop"); err != os.ErrPermission {
		t.Errorf("delete a backup folder = %v, want permission", err)
	}
}

func TestBackupsListSnapshotsLatestAndNames(t *testing.T) {
	d := New(Options{Catalog: testCatalog(), Files: newMemFiles()})
	fsys := &fileSystem{d: d}
	got := openDir(t, fsys, "/Backups/Laptop")
	want := []string{"2026-12-18 21.00", "2026-12-18 22.30", "Latest"}
	if !equalStrings(got, want) {
		t.Fatalf("backup folders = %v, want %v", got, want)
	}
	// Latest opens the newest snapshot: the snap ID of 22.30.
	if id, ok := snapshotForName(testCatalog().snaps[testRepoKey], "Latest"); !ok || id != testSnapHexB {
		t.Fatalf("latest = %q %v", id, ok)
	}
}

func TestBackupWithoutPasswordIsEmpty(t *testing.T) {
	cat := testCatalog()
	cat.snaps = map[string][]Snapshot{}
	d := New(Options{Catalog: cat, Files: newMemFiles()})
	fsys := &fileSystem{d: d}
	if got := openDir(t, fsys, "/Backups/Laptop"); len(got) != 0 {
		t.Fatalf("locked backup should be empty, got %v", got)
	}
}

func TestPairListsEverySideWithItsTag(t *testing.T) {
	files := newMemFiles()
	d := New(Options{Catalog: testCatalog(), Files: files})
	fsys := &fileSystem{d: d}
	want := []string{"Docs (destination)", "Docs (source)", "Photos (destination)", "Photos (source)"}
	if got := openDir(t, fsys, "/Sync pairs/Phone sync"); !equalStrings(got, want) {
		t.Fatalf("pair folders = %v, want %v", got, want)
	}
}

func TestPairSideMapsToItsOwnSideKey(t *testing.T) {
	files := newMemFiles()
	d := New(Options{Catalog: testCatalog(), Files: files})
	fsys := &fileSystem{d: d}
	ctx := context.Background()
	if err := fsys.Mkdir(ctx, "/Sync pairs/Phone sync/Docs (source)/docs", 0o755); err != nil {
		t.Fatal(err)
	}
	wantID := locations.ID{Kind: locations.KindPair, Head: testPairID, Side: "a1", Rel: "docs"}.Format()
	if _, err := files.Stat(ctx, wantID); err != nil {
		t.Fatalf("source side not created at %s: %v", wantID, err)
	}
}

func TestUnknownNamesAreNotFound(t *testing.T) {
	d := New(Options{Catalog: testCatalog(), Files: newMemFiles()})
	fsys := &fileSystem{d: d}
	for _, name := range []string{"/Nope", "/Connections/Missing/x", "/Sync pairs/Nope", "/Backups/Laptop/2001-01-01 00.00"} {
		if _, err := fsys.Stat(context.Background(), name); !os.IsNotExist(err) {
			t.Errorf("stat %s = %v, want not exist", name, err)
		}
	}
}

func TestBlockedRepositoryWriteIsForbidden(t *testing.T) {
	files := newMemFiles()
	conn := locations.ID{Kind: locations.KindConn, Head: locations.ConnectionToken(testRemote)}.Format()
	files.blocked[conn] = true
	d := New(Options{Catalog: testCatalog(), Files: files})
	fsys := &fileSystem{d: d}
	err := fsys.Mkdir(context.Background(), "/Connections/Photos/repo", 0o755)
	if err != os.ErrPermission {
		t.Fatalf("write into a repository = %v, want permission", err)
	}
}

func TestDownloadSeeksAndReads(t *testing.T) {
	files := newMemFiles()
	conn := locations.ID{Kind: locations.KindConn, Head: locations.ConnectionToken(testRemote)}.Format()
	files.files[conn+"#notes/a.txt"] = "0123456789"
	d := New(Options{Catalog: testCatalog(), Files: files})
	fsys := &fileSystem{d: d}
	f, err := fsys.OpenFile(context.Background(), "/Connections/Photos/notes/a.txt", os.O_RDONLY, 0)
	if err != nil {
		t.Fatal(err)
	}
	defer f.Close()
	if _, err := f.Seek(4, io.SeekStart); err != nil {
		t.Fatal(err)
	}
	var buf bytes.Buffer
	if _, err := io.Copy(&buf, f); err != nil {
		t.Fatal(err)
	}
	if buf.String() != "456789" {
		t.Fatalf("ranged read = %q", buf.String())
	}
	info, _ := f.Stat()
	if info.Size() != 10 || info.IsDir() {
		t.Fatalf("stat = %d %v", info.Size(), info.IsDir())
	}
}

func TestStripSecretPath(t *testing.T) {
	cases := []struct {
		in, want string
		ok       bool
	}{
		{"/s3cret/Connections/a", "/Connections/a", true},
		{"/s3cret", "/", true},
		{"/s3cret/", "/", true},
		{"/s3cretx/a", "", false},
		{"/other/a", "", false},
	}
	for _, c := range cases {
		got, ok := stripSecretPath(c.in, "s3cret")
		if ok != c.ok || got != c.want {
			t.Errorf("stripSecretPath(%q) = %q %v, want %q %v", c.in, got, ok, c.want, c.ok)
		}
	}
	strip := func(p string) string { return stripNamePath(p, []string{"Work files"}) }
	if got := rewriteDestination("http://127.0.0.1:9/Work%20files/Connections/b%C3%A9", strip); got != "http://127.0.0.1:9/Connections/b%C3%A9" {
		t.Errorf("destination = %q", got)
	}
}
