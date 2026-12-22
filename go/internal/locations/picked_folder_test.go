package locations

import (
	"context"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// A folder picked as the place to copy into is refused inside Syncter's own
// data and inside a backup repository, and its ID never names the path.
func TestPickedFolderRefusals(t *testing.T) {
	src, dir := opsSources(t)
	ctx := context.Background()
	app := filepath.Join(dir, "app", "SyncterData")
	mkdirs(t, filepath.Join(app, "inner"))
	repo := filepath.Join(dir, "repo")
	mkdirs(t, filepath.Join(repo, "keys"), filepath.Join(repo, "data"))
	writeTestFile(t, filepath.Join(repo, "config"))
	connected := filepath.Join(dir, "connected")
	mkdirs(t, filepath.Join(connected, "sub"))
	src.repos = []Repository{{Remote: "local", Path: connected}}
	file := filepath.Join(dir, "file.txt")
	writeTestFile(t, file)
	good := filepath.Join(dir, "good")
	mkdirs(t, good)

	old := ProtectedFolders
	ProtectedFolders = func() []string { return []string{app} }
	t.Cleanup(func() { ProtectedFolders = old })

	cases := []struct {
		path, code string
	}{
		{filepath.Join(dir, "missing"), "NOT_FOUND"},
		{file, "INVALID_INPUT"},
		{"relative", "INVALID_INPUT"},
		{app, "PLACE_REFUSED"},
		{filepath.Join(app, "inner"), "PLACE_REFUSED"},
		{repo, "PLACE_REFUSED"},
		{filepath.Join(repo, "data"), "PLACE_REFUSED"},
		{connected, "PLACE_REFUSED"},
		{filepath.Join(connected, "sub"), "PLACE_REFUSED"},
	}
	for _, c := range cases {
		_, err := PickedFolder(ctx, src, c.path)
		if codeOf(err) != c.code {
			t.Errorf("%s: code %q, want %q (%v)", c.path, codeOf(err), c.code, err)
		}
	}
	r, err := PickedFolder(ctx, src, good)
	if err != nil {
		t.Fatal(err)
	}
	if r.Path() != good || r.ID.Rel != "" || strings.Contains(r.ID.Format(), dir) {
		t.Fatalf("picked folder = %q at %q", r.ID.Format(), r.Path())
	}
}

// An upload leaves out Syncter's own folders: the data folder, a folder inside
// it, a backup repository and a connected repository.
func TestOwnFolderFindsSyncterFolders(t *testing.T) {
	src, dir := opsSources(t)
	app := filepath.Join(dir, "app")
	mkdirs(t, app)
	repo := filepath.Join(dir, "repo")
	mkdirs(t, filepath.Join(repo, "keys"))
	writeTestFile(t, filepath.Join(repo, "config"))
	connected := filepath.Join(dir, "connected")
	mkdirs(t, connected)
	src.repos = []Repository{{Remote: "local", Path: connected}}
	plain := filepath.Join(dir, "plain")
	mkdirs(t, plain)

	old := ProtectedFolders
	ProtectedFolders = func() []string { return []string{app} }
	t.Cleanup(func() { ProtectedFolders = old })

	for _, dir := range []string{app, filepath.Join(app, "x"), repo, connected} {
		if !OwnFolder(src, dir) {
			t.Errorf("%s not an own folder", dir)
		}
	}
	if OwnFolder(src, plain) {
		t.Error("a plain folder counted as own")
	}
}

func mkdirs(t *testing.T, paths ...string) {
	t.Helper()
	for _, p := range paths {
		if err := os.MkdirAll(p, 0o755); err != nil {
			t.Fatal(err)
		}
	}
}

func writeTestFile(t *testing.T, path string) {
	t.Helper()
	if err := os.WriteFile(path, []byte("x"), 0o644); err != nil {
		t.Fatal(err)
	}
}
