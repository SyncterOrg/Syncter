package transfers

import (
	"context"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"

	fsconfig "github.com/rclone/rclone/fs/config"
	"golang.org/x/net/webdav"

	"github.com/SyncterOrg/Syncter/go/internal/locations"
)

// One server folder has many addresses: two names of the host, or the server's own folder
// open on this device. Replace on such a "clash" would write a file over itself, and a
// move would then delete it.
func TestReplaceOnTheSameFolderKeepsTheFile(t *testing.T) {
	f := newFixtureWith(t, map[string]string{"syncter-dav-ip": "webdav", "syncter-dav-name": "webdav"})
	srv := httptest.NewServer(&webdav.Handler{FileSystem: webdav.Dir(f.a), LockSystem: webdav.NewMemLS()})
	t.Cleanup(srv.Close)
	for name, host := range map[string]string{"syncter-dav-ip": "127.0.0.1", "syncter-dav-name": "localhost"} {
		fsconfig.FileSetValue(name, "type", "webdav")
		fsconfig.FileSetValue(name, "vendor", "other")
		fsconfig.FileSetValue(name, "url", strings.Replace(srv.URL, "127.0.0.1", host, 1))
		t.Cleanup(func() { fsconfig.LoadedData().DeleteSection(name) })
	}
	old := locations.TrashFunc
	locations.TrashFunc = func(_ context.Context, p string) error { return os.RemoveAll(p) }
	t.Cleanup(func() { locations.TrashFunc = old })
	at := func(remote, rel string) string { return "conn:" + locations.ConnectionToken(remote) + "/" + rel }
	replace := func(kind, from, to, end string) string {
		id := f.add(kind, from, to)
		j := f.waitState(id, StateNeedsAnswer)
		if err := f.m.Answer(id, "replace", false, j.Clash.Target); err != nil {
			t.Fatal(err)
		}
		return f.waitState(id, end).ErrorCode
	}

	only := filepath.Join(f.a, "docs", "only.txt")
	writeFile(t, only, "the only copy")
	for _, c := range []struct{ name, from, to, copyEnd string }{
		{"two names of one server", at("syncter-dav-ip", "docs/only.txt"), at("syncter-dav-name", "docs"), StateFailed},
		{"the server's folder on this device", "local:a/docs/only.txt", at("syncter-dav-ip", "docs"), StateFailed},
		// On this device the whole copy is there before it takes the old file's place.
		{"from the server to its folder on this device", at("syncter-dav-ip", "docs/only.txt"), "local:a/docs", StateDone},
	} {
		for kind, end := range map[string]string{"move": StateFailed, "copy": c.copyEnd} {
			t.Run(kind+" "+c.name, func(t *testing.T) {
				f.t = t
				want := ""
				if end == StateFailed {
					want = "SAME_PLACE"
				}
				if code := replace(kind, c.from, c.to, end); code != want {
					t.Errorf("error code = %q, want %q", code, want)
				}
				if got := readFile(t, only); got != "the only copy" {
					t.Errorf("the file holds %q", got)
				}
				entries, err := os.ReadDir(filepath.Dir(only))
				if err != nil {
					t.Fatal(err)
				}
				if len(entries) != 1 {
					t.Errorf("the folder holds %v, want the one file", entries)
				}
			})
		}
	}

	// The same file in another folder is still replaced.
	f.t = t
	writeFile(t, filepath.Join(f.a, "other", "only.txt"), "the old  copy")
	replace("move", at("syncter-dav-ip", "docs/only.txt"), at("syncter-dav-name", "other"), StateDone)
	if got := readFile(t, filepath.Join(f.a, "other", "only.txt")); got != "the only copy" {
		t.Errorf("the replaced file holds %q", got)
	}
	if _, err := os.Stat(only); !os.IsNotExist(err) {
		t.Errorf("the moved file is still there: %v", err)
	}
}
