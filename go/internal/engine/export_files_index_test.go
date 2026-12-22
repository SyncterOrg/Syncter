//go:build !js

package engine

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/locations"
	fsconfig "github.com/rclone/rclone/fs/config"
)

func indexedPlaces(t *testing.T) []string {
	t.Helper()
	var out struct {
		Places []struct {
			Place   string `json:"place"`
			Indexed bool   `json:"indexed"`
		} `json:"places"`
	}
	if err := json.Unmarshal(decodeLocations(t, FilesIndexPlaces()).Data, &out); err != nil {
		t.Fatal(err)
	}
	var names []string
	for _, p := range out.Places {
		if p.Indexed {
			names = append(names, p.Place)
		}
	}
	return names
}

func indexCall(t *testing.T, call func(string) string, id string) locationsEnvelope {
	t.Helper()
	return decodeLocations(t, call(filesJSON(t, map[string]any{"id": id, "request_id": "r"})))
}

// Settings names a backup without a snapshot. Its index follows the newest
// snapshot; opening an old one changes nothing.
func TestBackupIndexFollowsTheNewestSnapshot(t *testing.T) {
	filesEnv(t)
	root := b7Repo(t)
	place := "snap:" + locations.RepositoryToken("local", root)
	src := filepath.Join(t.TempDir(), "docs")
	writeTestFile(t, filepath.Join(src, "early.txt"), "1")
	b7Backup(t, src)
	env := indexCall(t, FilesIndexOn, place)
	if !env.Success {
		t.Fatalf("index a backup: %s (%s)", env.Error, env.Code)
	}
	if got := indexedPlaces(t); len(got) != 1 || got[0] != place {
		t.Fatalf("places = %v, want %s", got, place)
	}
	old := b7Snapshots(t, root)[0].id.String()
	if hits := searchNames(t, "early"); len(hits) != 1 || hits[0].Place != place {
		t.Fatalf("search = %+v", hits)
	}

	if err := os.Remove(filepath.Join(src, "early.txt")); err != nil {
		t.Fatal(err)
	}
	writeTestFile(t, filepath.Join(src, "late.txt"), "2")
	b7Backup(t, src)
	newest := b7Snapshots(t, root)[0].id.String()
	b7Items(t, b7SnapLocation(root, newest, b7SnapPath(src, "")), true)
	waitFor(t, "the new names", func() bool { return len(searchNames(t, "late")) == 1 && len(searchNames(t, "early")) == 0 })

	b7Items(t, b7SnapLocation(root, old, b7SnapPath(src, "")), true)
	if len(searchNames(t, "late")) != 1 || len(searchNames(t, "early")) != 0 {
		t.Error("opening an old version put its names in the index")
	}

	if env := indexCall(t, FilesIndexRebuild, place); !strings.Contains(string(env.Data), `"indexed":`) {
		t.Errorf("rebuild = %s (%s)", env.Data, env.Code)
	}
	if env := indexCall(t, FilesIndexOff, place); !env.Success || len(indexedPlaces(t)) != 0 {
		t.Errorf("index off: %s (%s)", env.Error, env.Code)
	}
}

// A first build that fails does not leave an empty index that says "nothing
// matches". The index of a connection that is gone can be turned off.
func TestIndexIsOnOnlyAfterItsBuild(t *testing.T) {
	filesEnv(t)
	srv := httptest.NewServer(http.NotFoundHandler())
	srv.Close()
	fsconfig.FileSetValue("syncter-index-down", "type", "webdav")
	fsconfig.FileSetValue("syncter-index-down", "url", srv.URL)
	t.Cleanup(func() { fsconfig.LoadedData().DeleteSection("syncter-index-down") })
	env := indexCall(t, FilesIndexOn, "conn:"+locations.ConnectionToken("syncter-index-down"))
	if env.Success || strings.Contains(env.Error, srv.URL[len("http://"):]) {
		t.Errorf("a storage that is down: %+v", env)
	}
	if got := indexedPlaces(t); len(got) != 0 {
		t.Errorf("places after a failed build = %v", got)
	}

	base := memoryConnection(t, "syncter-index-gone", "a.txt", "a")
	if env := indexCall(t, FilesIndexOn, base); !env.Success {
		t.Fatal(env.Error)
	}
	fsconfig.LoadedData().DeleteSection("syncter-index-gone")
	if env := indexCall(t, FilesIndexOff, base); !env.Success || len(indexedPlaces(t)) != 0 {
		t.Errorf("index off without the connection: %s (%s)", env.Error, env.Code)
	}
}

// Names below a folder that is gone leave the index with it.
func TestIndexDropsWhatWasInARemovedFolder(t *testing.T) {
	filesEnv(t)
	base, root, _ := webdavConnection(t, "syncter-index-sub")
	writeTestFile(t, filepath.Join(root, "work", "old", "deep", "lost.txt"), "x")
	writeTestFile(t, filepath.Join(root, "work", "old2", "kept.txt"), "x")
	if env := indexCall(t, FilesIndexOn, base); !env.Success {
		t.Fatal(env.Error)
	}
	if err := os.RemoveAll(filepath.Join(root, "work", "old")); err != nil {
		t.Fatal(err)
	}
	b7Items(t, base+"/work", true)
	if hits := searchNames(t, "lost"); len(hits) != 0 {
		t.Errorf("names of a removed folder: %+v", hits)
	}
	if hits := searchNames(t, "kept"); len(hits) != 1 {
		t.Errorf("names of the folder beside it: %+v", hits)
	}
}
