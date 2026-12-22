package transfers

import (
	"context"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/locations"
	"github.com/SyncterOrg/Syncter/go/internal/store"
)

// stored puts files into the storage fixture by uploading them from place a.
func (s *storageFixture) stored(t *testing.T, rel string, files map[string]string) {
	t.Helper()
	for name, body := range files {
		writeFile(t, filepath.Join(s.a, rel, name), body)
	}
	jobs, err := s.m.AddPicked(context.Background(), []string{filepath.Join(s.a, rel)}, s.storage)
	if err != nil {
		t.Fatal(err)
	}
	s.waitState(jobs[0].ID, StateDone)
}

// A download copies a file and a folder tree from storage into a folder picked
// on this device.
func TestDownloadFileAndFolderIntoPickedFolder(t *testing.T) {
	s := newStorageFixture(t)
	s.stored(t, "tree", map[string]string{"a.txt": "a", "sub/two.txt": "two"})
	s.stored(t, "one", map[string]string{"one.txt": "one"})
	dl := t.TempDir()

	jobs, err := s.m.AddDownload(context.Background(),
		[]string{s.storage + "/one/one.txt", s.storage + "/tree"}, dl)
	if err != nil {
		t.Fatal(err)
	}
	if len(jobs) != 2 {
		t.Fatalf("jobs = %d, want one per item", len(jobs))
	}
	for _, j := range jobs {
		s.waitState(j.ID, StateDone)
	}
	if got := readFile(t, filepath.Join(dl, "one.txt")); got != "one" {
		t.Fatalf("downloaded file = %q", got)
	}
	if got := readFile(t, filepath.Join(dl, "tree", "a.txt")); got != "a" {
		t.Fatalf("downloaded tree file = %q", got)
	}
	if got := readFile(t, filepath.Join(dl, "tree", "sub", "two.txt")); got != "two" {
		t.Fatalf("downloaded nested file = %q", got)
	}
	if jobs[0].Mode != "stream" {
		t.Fatalf("mode = %q, want stream", jobs[0].Mode)
	}
}

// A clash in a download stops the job; Keep both gives the copy the next name.
func TestDownloadClashKeepBoth(t *testing.T) {
	s := newStorageFixture(t)
	s.stored(t, "clash", map[string]string{"note.txt": "remote"})
	dl := t.TempDir()
	writeFile(t, filepath.Join(dl, "note.txt"), "local")

	jobs, err := s.m.AddDownload(context.Background(), []string{s.storage + "/clash/note.txt"}, dl)
	if err != nil {
		t.Fatal(err)
	}
	id := jobs[0].ID
	j := s.waitState(id, StateNeedsAnswer)
	if j.Clash == nil || j.Clash.Name != "note.txt" {
		t.Fatalf("clash = %+v", j.Clash)
	}
	if err := s.m.Answer(id, "keep", false, ""); err != nil {
		t.Fatal(err)
	}
	s.waitState(id, StateDone)
	if got := readFile(t, filepath.Join(dl, "note.txt")); got != "local" {
		t.Fatalf("existing file changed to %q", got)
	}
	if got := readFile(t, filepath.Join(dl, "note (2).txt")); got != "remote" {
		t.Fatalf("kept copy = %q", got)
	}
}

// A download that stops after some files resumes from the folder the job keeps.
func TestDownloadSurvivesRestart(t *testing.T) {
	s := newStorageFixture(t)
	s.stored(t, "rs", map[string]string{"1": "1", "2": "2", "3": "3"})
	dl := t.TempDir()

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

	jobs, err := s.m.AddDownload(context.Background(), []string{s.storage + "/rs"}, dl)
	if err != nil {
		t.Fatal(err)
	}
	select {
	case <-reached:
	case <-time.After(10 * time.Second):
		t.Fatal("the download never reached its third step")
	}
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
		if got := readFile(t, filepath.Join(dl, "rs", name)); got != name {
			t.Fatalf("rs/%s = %q", name, got)
		}
	}
}

// Refused targets and sources queue nothing, each with its own code.
func TestDownloadRefusesTargets(t *testing.T) {
	s := newStorageFixture(t)
	s.stored(t, "src", map[string]string{"x.txt": "x"})
	app := filepath.Join(s.a, "app")
	writeFile(t, filepath.Join(app, "vault.db"), "secret")
	repo := filepath.Join(s.a, "repo")
	writeFile(t, filepath.Join(repo, "config"), "x")
	if err := os.MkdirAll(filepath.Join(repo, "keys"), 0o755); err != nil {
		t.Fatal(err)
	}
	connected := filepath.Join(s.a, "connected")
	if err := os.MkdirAll(filepath.Join(connected, "in"), 0o755); err != nil {
		t.Fatal(err)
	}
	s.src.repos = []locations.Repository{{Remote: "local", Path: connected}}

	old := locations.ProtectedFolders
	locations.ProtectedFolders = func() []string { return []string{app} }
	t.Cleanup(func() { locations.ProtectedFolders = old })

	src := s.storage + "/src/x.txt"
	cases := []struct {
		name    string
		sources []string
		folder  string
		code    string
	}{
		{"app data", []string{src}, filepath.Join(app), "PLACE_REFUSED"},
		{"inside app data", []string{src}, filepath.Join(app, "x"), "NOT_FOUND"},
		{"repository", []string{src}, repo, "PLACE_REFUSED"},
		{"connected repository", []string{src}, filepath.Join(connected, "in"), "PLACE_REFUSED"},
		{"relative", []string{src}, "downloads", "INVALID_INPUT"},
		{"missing", []string{src}, filepath.Join(s.a, "nowhere"), "NOT_FOUND"},
		{"from this device", []string{"local:a/x"}, t.TempDir(), "INVALID_INPUT"},
		{"no items", nil, t.TempDir(), "INVALID_INPUT"},
	}
	for _, c := range cases {
		_, err := s.m.AddDownload(context.Background(), c.sources, c.folder)
		if codeOf(err) != c.code {
			t.Errorf("%s: code %q, want %q (%v)", c.name, codeOf(err), c.code, err)
		}
	}
	jobs, err := s.m.List()
	if err != nil {
		t.Fatal(err)
	}
	if len(jobs) != 1 { // the upload that stored src
		t.Fatalf("refused downloads queued jobs: %d", len(jobs))
	}
}

// The picked folder lives in the job only; no job output names it.
func TestDownloadPathStaysOutOfJobOutput(t *testing.T) {
	s := newStorageFixture(t)
	s.stored(t, "out", map[string]string{"y.txt": "y"})
	dl := t.TempDir()
	jobs, err := s.m.AddDownload(context.Background(), []string{s.storage + "/out/y.txt"}, dl)
	if err != nil {
		t.Fatal(err)
	}
	j := s.waitState(jobs[0].ID, StateDone)
	if !strings.HasPrefix(j.Dest, "local:p") {
		t.Fatalf("dest = %q, want an opaque local ID", j.Dest)
	}
	listed, err := s.m.List()
	if err != nil {
		t.Fatal(err)
	}
	for _, l := range listed {
		out, err := json.Marshal(l)
		if err != nil {
			t.Fatal(err)
		}
		if strings.Contains(string(out), dl) {
			t.Fatalf("job output names the picked folder: %s", out)
		}
	}
}

// An upload of a picked folder leaves out Syncter's own folders and counts them.
func TestUploadSkipsOwnFolders(t *testing.T) {
	s := newStorageFixture(t)
	tree := filepath.Join(s.a, "tree")
	writeFile(t, filepath.Join(tree, "keep.txt"), "keep")
	writeFile(t, filepath.Join(tree, "sub", "x.txt"), "x")
	writeFile(t, filepath.Join(tree, "app", "vault.db"), "secret")
	writeFile(t, filepath.Join(tree, "repo", "config"), "r")
	if err := os.MkdirAll(filepath.Join(tree, "repo", "keys"), 0o755); err != nil {
		t.Fatal(err)
	}
	writeFile(t, filepath.Join(tree, "repo", "data", "p.bin"), "p")

	old := locations.ProtectedFolders
	locations.ProtectedFolders = func() []string { return []string{filepath.Join(tree, "app")} }
	t.Cleanup(func() { locations.ProtectedFolders = old })

	jobs, err := s.m.AddPicked(context.Background(), []string{tree}, s.storage)
	if err != nil {
		t.Fatal(err)
	}
	j := s.waitState(jobs[0].ID, StateDone)
	s.assertStored("tree/keep.txt")
	s.assertStored("tree/sub/x.txt")
	s.assertNotStored("tree/app/vault.db")
	s.assertNotStored("tree/repo/config")
	if got := SkippedOwnFolders(j); got != 2 {
		t.Fatalf("skipped own folders = %d, want 2", got)
	}
	if got := SkippedLinks(j); got != 0 {
		t.Fatalf("skipped links = %d, want 0", got)
	}
}
