package transfers

import (
	"context"
	"encoding/json"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
	"time"

	"github.com/rclone/rclone/fs"
	fsconfig "github.com/rclone/rclone/fs/config"
	"github.com/rclone/rclone/fs/operations"

	"github.com/SyncterOrg/Syncter/go/internal/locations"
	"github.com/SyncterOrg/Syncter/go/internal/store"
)

// storageRemote is a remote that stores in memory. Its backend type is sftp,
// which the Location rules read as a storage that can write but cannot hold
// links.
const storageRemote = "syncter-transfers-mem"

// storageFixture is a queue with the places a and b and a storage remote.
type storageFixture struct {
	*fixture
	storage string // the storage's root Location ID
}

func newStorageFixture(t *testing.T) *storageFixture {
	t.Helper()
	// The in-memory backend keeps its files for the whole process, by top-level
	// folder, so each test starts by emptying the remote.
	fsconfig.FileSetValue(storageRemote, "type", "memory")
	t.Cleanup(func() { fsconfig.LoadedData().DeleteSection(storageRemote) })
	emptyStorage(t, storageRemote)
	t.Cleanup(func() { emptyStorage(t, storageRemote) })
	f := newFixtureWith(t, map[string]string{storageRemote: "sftp"})
	return &storageFixture{fixture: f, storage: "conn:" + locations.ConnectionToken(storageRemote)}
}

// emptyStorage removes every file and folder in an in-memory remote.
func emptyStorage(t *testing.T, remote string) {
	t.Helper()
	ctx := context.Background()
	f, err := fs.NewFs(ctx, remote+":")
	if err != nil {
		t.Fatal(err)
	}
	entries, err := f.List(ctx, "")
	if err != nil {
		t.Fatal(err)
	}
	for _, e := range entries {
		switch e := e.(type) {
		case fs.Directory:
			if err := operations.Purge(ctx, f, e.Remote()); err != nil {
				t.Fatal(err)
			}
		case fs.Object:
			if err := e.Remove(ctx); err != nil {
				t.Fatal(err)
			}
		}
	}
}

// body returns what the storage holds at rel.
func (s *storageFixture) body(rel string) string {
	s.t.Helper()
	copied, err := locations.LocalFile(context.Background(), locations.Cache{Dir: s.t.TempDir(), Limit: locations.CacheLimit}, s.resolve(rel), 0)
	if err != nil {
		s.t.Fatal(err)
	}
	b, err := os.ReadFile(copied.Path)
	if err != nil {
		s.t.Fatal(err)
	}
	return string(b)
}

func (s *storageFixture) resolve(rel string) locations.Resolved {
	s.t.Helper()
	r, err := locations.Resolve(s.storage+"/"+rel, s.src)
	if err != nil {
		s.t.Fatal(err)
	}
	return r
}

func (s *storageFixture) assertStored(rel string) {
	s.t.Helper()
	if _, ok, err := locations.Stat(context.Background(), s.resolve(rel)); err != nil || !ok {
		s.t.Fatalf("%s not in storage: ok=%v err=%v", rel, ok, err)
	}
}

func (s *storageFixture) assertNotStored(rel string) {
	s.t.Helper()
	if _, ok, _ := locations.Stat(context.Background(), s.resolve(rel)); ok {
		s.t.Fatalf("%s is in storage, want it left out", rel)
	}
}

// An upload copies a picked file and a picked folder tree into storage.
func TestUploadPickedFileAndFolder(t *testing.T) {
	s := newStorageFixture(t)
	writeFile(t, filepath.Join(s.a, "one.txt"), "one")
	writeFile(t, filepath.Join(s.a, "tree", "sub", "two.txt"), "two")

	jobs, err := s.m.AddPicked(context.Background(),
		[]string{filepath.Join(s.a, "one.txt"), filepath.Join(s.a, "tree")}, s.storage)
	if err != nil {
		t.Fatal(err)
	}
	if len(jobs) != 2 {
		t.Fatalf("jobs = %d, want one per picked item", len(jobs))
	}
	for _, j := range jobs {
		s.waitState(j.ID, StateDone)
	}
	s.assertStored("one.txt")
	s.assertStored("tree/sub/two.txt")
	if got := jobs[0].Mode; got != "stream" {
		t.Fatalf("mode = %q, want stream", got)
	}
}

// Replace writes the new file also when its size and time are those of the old
// one, for a copy and for a move, which removes the file here.
func TestReplaceAFileOfTheSameSizeAndTime(t *testing.T) {
	for _, kind := range []string{"copy", "move"} {
		t.Run(kind, func(t *testing.T) {
			s := newStorageFixture(t)
			// The memory storage keeps files in a top-level folder only.
			file, at := filepath.Join(s.a, "box", "x.txt"), time.Unix(1_700_000_000, 0)
			put := func(text string) {
				writeFile(t, file, text)
				if err := os.Chtimes(file, at, at); err != nil {
					t.Fatal(err)
				}
			}
			put("old")
			s.waitState(s.add("copy", "local:a/box", s.storage), StateDone)
			put("new")
			id := s.add(kind, "local:a/box/x.txt", s.storage+"/box")
			s.waitState(id, StateNeedsAnswer)
			if err := s.m.Answer(id, "replace", false, ""); err != nil {
				t.Fatal(err)
			}
			s.waitState(id, StateDone)
			if got := s.body("box/x.txt"); got != "new" {
				t.Errorf("the storage holds %q, want the new file", got)
			}
		})
	}
}

// Any writable place takes an upload, this device included.
func TestUploadToLocalPlace(t *testing.T) {
	f := newFixture(t)
	writeFile(t, filepath.Join(f.a, "pick", "x.txt"), "x")

	jobs, err := f.m.AddPicked(context.Background(), []string{filepath.Join(f.a, "pick")}, "local:b")
	if err != nil {
		t.Fatal(err)
	}
	j := f.waitState(jobs[0].ID, StateDone)
	if j.Mode != "local" {
		t.Fatalf("mode = %q, want local", j.Mode)
	}
	if got := readFile(t, filepath.Join(f.b, "pick", "x.txt")); got != "x" {
		t.Fatalf("uploaded file = %q", got)
	}
}

// A refused path queues nothing, and each refusal has its own code.
func TestUploadRefusesPaths(t *testing.T) {
	s := newStorageFixture(t)
	app := filepath.Join(s.a, "app")
	writeFile(t, filepath.Join(app, "vault.db"), "secret")
	repo := filepath.Join(s.a, "repo")
	writeFile(t, filepath.Join(repo, "config"), "x")
	if err := os.MkdirAll(filepath.Join(repo, "keys"), 0o755); err != nil {
		t.Fatal(err)
	}
	writeFile(t, filepath.Join(repo, "data", "p.bin"), "p")
	connected := filepath.Join(s.a, "connected")
	writeFile(t, filepath.Join(connected, "x.txt"), "x")
	s.src.repos = []locations.Repository{{Remote: "local", Path: connected}}
	good := filepath.Join(s.a, "good.txt")
	writeFile(t, good, "g")

	old := locations.ProtectedFolders
	locations.ProtectedFolders = func() []string { return []string{app} }
	t.Cleanup(func() { locations.ProtectedFolders = old })

	cases := []struct {
		path, code string
	}{
		{filepath.Join(s.a, "missing.txt"), "NOT_FOUND"},
		{filepath.Join(app, "vault.db"), "PLACE_REFUSED"},
		{filepath.Join(repo, "data", "p.bin"), "PLACE_REFUSED"},
		{repo, "PLACE_REFUSED"},
		{filepath.Join(connected, "x.txt"), "PLACE_REFUSED"},
		{"one.txt", "INVALID_INPUT"},
	}
	for _, c := range cases {
		_, err := s.m.AddPicked(context.Background(), []string{c.path}, s.storage)
		if codeOf(err) != c.code {
			t.Errorf("%s: code %q, want %q (%v)", c.path, codeOf(err), c.code, err)
		}
	}
	if _, err := s.m.AddPicked(context.Background(), []string{good, filepath.Join(s.a, "missing.txt")}, s.storage); codeOf(err) != "NOT_FOUND" {
		t.Fatalf("mixed batch code = %q, want NOT_FOUND", codeOf(err))
	}
	if _, err := s.m.AddPicked(context.Background(), nil, s.storage); codeOf(err) != "INVALID_INPUT" {
		t.Fatalf("empty batch code = %q, want INVALID_INPUT", codeOf(err))
	}
	jobs, err := s.m.List()
	if err != nil {
		t.Fatal(err)
	}
	if len(jobs) != 0 {
		t.Fatalf("refused batches queued %d jobs", len(jobs))
	}
}

// A link the person picked is refused, not followed.
func TestUploadRefusesPickedLink(t *testing.T) {
	if runtime.GOOS == "windows" {
		t.Skip("symbolic links need Windows privileges")
	}
	s := newStorageFixture(t)
	writeFile(t, filepath.Join(s.a, "one.txt"), "one")
	link := filepath.Join(s.a, "link.txt")
	if err := os.Symlink("one.txt", link); err != nil {
		t.Fatal(err)
	}
	if _, err := s.m.AddPicked(context.Background(), []string{link}, s.storage); codeOf(err) != "INVALID_INPUT" {
		t.Fatalf("picked link code = %q, want INVALID_INPUT", codeOf(err))
	}
}

// A clash in an upload stops the job, and the answer after a restart finishes it.
func TestUploadClashAndRestart(t *testing.T) {
	s := newStorageFixture(t)
	writeFile(t, filepath.Join(s.a, "old", "tree", "b.txt"), "old")
	writeFile(t, filepath.Join(s.a, "tree", "a.txt"), "a")
	writeFile(t, filepath.Join(s.a, "tree", "b.txt"), "b")
	writeFile(t, filepath.Join(s.a, "tree", "c.txt"), "c")
	first, err := s.m.AddPicked(context.Background(), []string{filepath.Join(s.a, "old", "tree")}, s.storage)
	if err != nil {
		t.Fatal(err)
	}
	s.waitState(first[0].ID, StateDone)

	jobs, err := s.m.AddPicked(context.Background(), []string{filepath.Join(s.a, "tree")}, s.storage)
	if err != nil {
		t.Fatal(err)
	}
	id := jobs[0].ID
	j := s.waitState(id, StateNeedsAnswer)
	if j.Clash == nil || j.Clash.Name != "b.txt" {
		t.Fatalf("clash = %+v, want b.txt", j.Clash)
	}

	s.m.Stop()
	second := New(func() (*store.Store, error) { return store.OpenOrCreate(s.dbPath, "") }, s.src)
	if err := second.Start(); err != nil {
		t.Fatal(err)
	}
	defer second.Stop()
	s.m = second
	s.waitState(id, StateNeedsAnswer)
	if err := s.m.Answer(id, "replace", false, ""); err != nil {
		t.Fatal(err)
	}
	s.waitState(id, StateDone)
	s.assertStored("tree/a.txt")
	s.assertStored("tree/c.txt")
	if _, ok, _ := locations.Stat(context.Background(), s.resolve("tree/b.txt")); !ok {
		t.Fatal("replace left tree/b.txt out")
	}
}

// An upload that stops after some files resumes from the picked path that
// the job keeps, with nothing copied twice.
func TestUploadSurvivesRestart(t *testing.T) {
	s := newStorageFixture(t)
	for _, name := range []string{"1", "2", "3"} {
		writeFile(t, filepath.Join(s.a, "rs", name), name)
	}

	reached := make(chan struct{})
	calls := 0
	beforeStep = func(ctx context.Context, id string) {
		calls++
		if calls == 3 {
			close(reached)
			<-ctx.Done()
		}
	}
	t.Cleanup(func() { beforeStep = func(context.Context, string) {} })

	jobs, err := s.m.AddPicked(context.Background(), []string{filepath.Join(s.a, "rs")}, s.storage)
	if err != nil {
		t.Fatal(err)
	}
	<-reached
	s.m.Stop()
	beforeStep = func(context.Context, string) {}

	second := New(func() (*store.Store, error) { return store.OpenOrCreate(s.dbPath, "") }, s.src)
	if err := second.Start(); err != nil {
		t.Fatal(err)
	}
	defer second.Stop()
	s.m = second
	s.waitState(jobs[0].ID, StateDone)
	for _, name := range []string{"1", "2", "3"} {
		s.assertStored("rs/" + name)
	}
}

// The picked path lives in the job only; no job output names it.
func TestUploadPathStaysOutOfJobOutput(t *testing.T) {
	s := newStorageFixture(t)
	writeFile(t, filepath.Join(s.a, "pick", "x.txt"), "x")
	jobs, err := s.m.AddPicked(context.Background(), []string{filepath.Join(s.a, "pick")}, s.storage)
	if err != nil {
		t.Fatal(err)
	}
	s.waitState(jobs[0].ID, StateDone)
	listed, err := s.m.List()
	if err != nil {
		t.Fatal(err)
	}
	for _, j := range listed {
		out, err := json.Marshal(j)
		if err != nil {
			t.Fatal(err)
		}
		if strings.Contains(string(out), s.a) {
			t.Fatalf("job output names the picked path: %s", out)
		}
	}
}
