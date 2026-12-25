package locations

import (
	"context"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"sync/atomic"
	"testing"

	fsconfig "github.com/rclone/rclone/fs/config"
	"golang.org/x/net/webdav"
)

// The connection to a WebDAV server is lost after any number of changes and does not
// come back. The replaced folder or file is never lost before the new one has its name,
// and the new one is never lost.
func TestReplaceWhenTheConnectionIsLost(t *testing.T) {
	const remote = "syncter-replace-dav"
	files := func(dir string) (n int) {
		_ = filepath.WalkDir(dir, func(_ string, d os.DirEntry, err error) error {
			if err == nil && !d.IsDir() {
				n++
			}
			return nil
		})
		return n
	}
	for _, folder := range []bool{true, false} {
		// want is how many files one item holds.
		want := 1
		if folder {
			want = 3
		}
		for allowed := int32(0); ; allowed++ {
			root := t.TempDir()
			for _, item := range []string{"new", "old"} {
				if !folder {
					writeText(t, filepath.Join(root, item), item)
					continue
				}
				for _, name := range []string{"1", "2", "sub/3"} {
					writeText(t, filepath.Join(root, item, item+"-"+filepath.Base(name)), item)
				}
			}
			var changes atomic.Int32
			dav := &webdav.Handler{FileSystem: webdav.Dir(root), LockSystem: webdav.NewMemLS()}
			srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				switch r.Method {
				case "MOVE", "DELETE", "PUT", "MKCOL":
					changes.Add(1)
				}
				if changes.Load() > allowed {
					// Not a server error: rclone would try each of those for seconds.
					http.Error(w, "the line is cut", http.StatusForbidden)
					return
				}
				dav.ServeHTTP(w, r)
			}))
			fsconfig.FileSetValue(remote, "type", "webdav")
			fsconfig.FileSetValue(remote, "url", srv.URL)
			fsconfig.FileSetValue(remote, "vendor", "other")
			src := fakeSources{remotes: map[string]string{remote: "webdav"}}
			at := func(name string) Resolved {
				r, err := Resolve("conn:"+ConnectionToken(remote)+"/"+name, src)
				if err != nil {
					t.Fatal(err)
				}
				return r
			}
			err := Replace(context.Background(), src, at("new"), at("old"))
			srv.Close()
			fsconfig.LoadedData().DeleteSection(remote)

			// Where the whole items are now, by the text their files hold.
			whole := map[string]string{}
			entries, _ := os.ReadDir(root)
			for _, e := range entries {
				p := filepath.Join(root, e.Name())
				if files(p) == want {
					whole[textBelow(t, p)] = e.Name()
				}
			}
			if whole["new"] == "" {
				t.Fatalf("folder %v, cut after %d changes: the new item is not whole: %v", folder, allowed, entries)
			}
			if whole["new"] != "old" && whole["old"] == "" {
				t.Fatalf("folder %v, cut after %d changes: the old item is gone before the new one has its name: %v", folder, allowed, entries)
			}
			if err == nil && whole["new"] != "old" {
				t.Fatalf("folder %v, cut after %d changes: success, but the new item is at %q", folder, allowed, whole["new"])
			}
			if changes.Load() <= allowed {
				if err != nil || len(entries) != 1 {
					t.Fatalf("folder %v, without a cut: %v, left %v", folder, err, entries)
				}
				break // nothing was cut any more
			}
		}
	}
}

func writeText(t *testing.T, path, text string) {
	t.Helper()
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, []byte(text), 0o644); err != nil {
		t.Fatal(err)
	}
}

// textBelow is the text of the first file at or below path.
func textBelow(t *testing.T, path string) (text string) {
	t.Helper()
	err := filepath.WalkDir(path, func(p string, d os.DirEntry, err error) error {
		if err != nil || d.IsDir() {
			return err
		}
		b, err := os.ReadFile(p)
		text = string(b)
		if err != nil {
			return err
		}
		return filepath.SkipAll
	})
	if err != nil {
		t.Fatal(err)
	}
	return text
}
