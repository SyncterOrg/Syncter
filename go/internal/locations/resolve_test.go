package locations

import (
	"errors"
	"path/filepath"
	"testing"
)

type fakeSources struct {
	places  map[string]string
	remotes map[string]string // remote name → rclone type
	repos   []Repository
	pairs   map[string][2]string
}

func (f fakeSources) LocalPlaces() map[string]string { return f.places }

func (f fakeSources) Remotes() []string {
	var out []string
	for name := range f.remotes {
		out = append(out, name)
	}
	return out
}

func (f fakeSources) RemoteType(remote string) string { return f.remotes[remote] }
func (f fakeSources) Repositories() []Repository      { return f.repos }

func (f fakeSources) Pair(id string) (string, string, bool) {
	p, ok := f.pairs[id]
	return p[0], p[1], ok
}

func testSources(t *testing.T) fakeSources {
	t.Helper()
	return fakeSources{
		places:  map[string]string{"home": "/Users/me", "app": "/data/Files"},
		remotes: map[string]string{"gdrive_abc": "drive", "wd": "webdav", "bucket": "s3"},
		repos: []Repository{
			{Remote: "local", Path: "/Users/me/backups/restic"},
			{Remote: "bucket", Path: "backups"},
		},
		pairs: map[string][2]string{
			"p1": {"local:home", "conn:" + ConnectionToken("bucket")},
		},
	}
}

func TestResolveLocal(t *testing.T) {
	r, err := Resolve("local:home/Projects/a.txt", testSources(t))
	if err != nil {
		t.Fatal(err)
	}
	if r.Backend != "local" || r.Remote != "local" || r.Root != "/Users/me" {
		t.Errorf("resolved = %+v", r)
	}
	if r.ID.Rel != "Projects/a.txt" {
		t.Errorf("Rel = %q", r.ID.Rel)
	}
}

func TestResolveLocalUnknownPlace(t *testing.T) {
	_, err := Resolve("local:nowhere/x", testSources(t))
	if got := codeOf(err); got != "UNKNOWN_LOCATION" {
		t.Errorf("code = %q", got)
	}
}

func TestResolveConnectionByToken(t *testing.T) {
	src := testSources(t)
	r, err := Resolve("conn:"+ConnectionToken("gdrive_abc")+"/Photos", src)
	if err != nil {
		t.Fatal(err)
	}
	if r.Remote != "gdrive_abc" || r.Backend != "drive" {
		t.Errorf("resolved = %+v", r)
	}
	if got := r.Path(); got != "Photos" {
		t.Errorf("Path = %q", got)
	}
}

func TestResolveConnectionUnknown(t *testing.T) {
	_, err := Resolve("conn:0000000000000000", testSources(t))
	if got := codeOf(err); got != "UNKNOWN_LOCATION" {
		t.Errorf("code = %q", got)
	}
}

func TestResolveSnapshot(t *testing.T) {
	src := testSources(t)
	repo := RepositoryToken("local", "/Users/me/backups/restic")
	r, err := Resolve("snap:"+repo+"/0a1b2c3d/home", src)
	if err != nil {
		t.Fatal(err)
	}
	if r.Backend != "local" || r.Repo == nil || r.Repo.Path != "/Users/me/backups/restic" {
		t.Errorf("resolved = %+v", r)
	}
	if r.ID.Snapshot != "0a1b2c3d" || r.ID.Rel != "home" {
		t.Errorf("ID = %+v", r.ID)
	}
}

func TestResolveSnapshotNotConnected(t *testing.T) {
	_, err := Resolve("snap:0000000000000000/0a1b2c3d", testSources(t))
	if got := codeOf(err); got != "REPOSITORY_NOT_CONNECTED" {
		t.Errorf("code = %q", got)
	}
}

func TestResolvePairSide(t *testing.T) {
	r, err := Resolve("pair:p1/b/Shared/doc.pdf", testSources(t))
	if err != nil {
		t.Fatal(err)
	}
	if r.Remote != "bucket" || r.Backend != "s3" || r.ID.Kind != KindPair {
		t.Errorf("resolved = %+v", r)
	}
	if got := r.ID.Format(); got != "pair:p1/b/Shared/doc.pdf" {
		t.Errorf("canonical = %q", got)
	}
	if got := r.Path(); got != "Shared/doc.pdf" {
		t.Errorf("Path = %q", got)
	}

	a, err := Resolve("pair:p1/a/x", testSources(t))
	if err != nil {
		t.Fatal(err)
	}
	if a.Remote != "local" || a.Root != filepath.FromSlash("/Users/me") {
		t.Errorf("side a = %+v", a)
	}
}

func TestResolvePairUnknown(t *testing.T) {
	_, err := Resolve("pair:none/a", testSources(t))
	if got := codeOf(err); got != "UNKNOWN_LOCATION" {
		t.Errorf("code = %q", got)
	}
}

func TestCapabilityRows(t *testing.T) {
	src := testSources(t)
	cases := []struct {
		raw                          string
		read, write, delete, forever bool
		trash, ownTrash, versioning  bool
	}{
		{raw: "local:home", read: true, write: true, delete: true, trash: true},
		{raw: "conn:" + ConnectionToken("bucket"), read: true, write: true, delete: true, forever: true},
		{raw: "conn:" + ConnectionToken("gdrive_abc"), read: true, write: true, delete: true, ownTrash: true, versioning: true},
		{raw: "conn:" + ConnectionToken("wd"), read: true, write: true, delete: true, forever: true},
	}
	for _, c := range cases {
		r, err := Resolve(c.raw, src)
		if err != nil {
			t.Fatalf("%s: %v", c.raw, err)
		}
		caps := CapabilitiesOf(r)
		if caps.Read != c.read || caps.Write != c.write || caps.Delete != c.delete ||
			caps.DeleteForever != c.forever || caps.SystemTrash != c.trash ||
			caps.OwnTrash != c.ownTrash || caps.Versioning != c.versioning {
			t.Errorf("%s: caps = %+v", c.raw, caps)
		}
	}
}

func TestCapabilityUnknownBackendIsReadOnly(t *testing.T) {
	src := testSources(t)
	src.remotes["vault"] = "crypt"
	r, err := Resolve("conn:"+ConnectionToken("vault"), src)
	if err != nil {
		t.Fatal(err)
	}
	caps := CapabilitiesOf(r)
	if !caps.Read || caps.Write || caps.Delete {
		t.Errorf("unknown backend caps = %+v, want read only", caps)
	}
}

func TestSnapshotIsReadOnly(t *testing.T) {
	src := testSources(t)
	r, err := Resolve("snap:"+RepositoryToken("local", "/Users/me/backups/restic")+"/0a1b2c3d", src)
	if err != nil {
		t.Fatal(err)
	}
	if err := Check(ActionWrite, r); codeOf(err) != "CAPABILITY_DENIED" {
		t.Errorf("write on snapshot: %v", err)
	}
	if err := Check(ActionRead, r); err != nil {
		t.Errorf("read on snapshot: %v", err)
	}
}

func TestCheckPolicyHookCanDeny(t *testing.T) {
	r, err := Resolve("local:home", testSources(t))
	if err != nil {
		t.Fatal(err)
	}
	if err := Check(ActionDelete, r); err != nil {
		t.Fatalf("default policy denied delete: %v", err)
	}
	old := PolicyHook
	PolicyHook = func(Action, Resolved) error { return errors.New("workspace says no") }
	defer func() { PolicyHook = old }()
	if err := Check(ActionDelete, r); err == nil {
		t.Error("policy hook denial was ignored")
	}
}

func TestWithin(t *testing.T) {
	cases := []struct {
		local         bool
		child, parent string
		want          bool
	}{
		{false, "a/b/c", "a/b", true},
		{false, "a/b", "a/b", true},
		{false, "a/bc", "a/b", false},
		{false, "a", "a/b", false},
		{false, "x/y", "a", false},
		{false, "a/b", "", true},
		{false, "", "a", false},
		{false, "/a/b", "", false},
		{false, "../a", "", false},
		{true, "/Users/me/r/data", "/Users/me/r", true},
		{true, "/Users/me/rx", "/Users/me/r", false},
	}
	for _, c := range cases {
		if got := within(c.local, c.child, c.parent); got != c.want {
			t.Errorf("within(%v, %q, %q) = %v", c.local, c.child, c.parent, got)
		}
	}
}
