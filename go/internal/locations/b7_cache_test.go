package locations

import (
	"context"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"sync/atomic"
	"testing"
	"time"
)

// A listing needs no request for each file, and still gives a type.
func TestListingAsksOncePerFolder(t *testing.T) {
	fake := &fakeS3{objects: map[string][]byte{}}
	for i := range 50 {
		fake.objects[fmt.Sprintf("bkt/dir/f%03d.png", i)] = []byte("x")
	}
	var heads atomic.Int64
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method == http.MethodHead {
			heads.Add(1)
		}
		fake.ServeHTTP(w, r)
	}))
	defer srv.Close()
	fakeS3Remote(t, "syncter-list-once", srv.URL)
	r, err := Resolve("conn:"+ConnectionToken("syncter-list-once")+"/bkt/dir", fakeSources{remotes: map[string]string{"syncter-list-once": "s3"}})
	if err != nil {
		t.Fatal(err)
	}
	var items []Item
	if err := ListFolder(r, false)(context.Background(), func(it Item) { items = append(items, it) }); err != nil {
		t.Fatal(err)
	}
	if len(items) != 50 || items[0].MIME != "image/png" || items[0].Modified == "" {
		t.Fatalf("%d items, first %+v", len(items), items[0])
	}
	if n := heads.Load(); n > 2 {
		t.Errorf("a folder of 50 files cost %d HEAD requests", n)
	}
}

func TestMergePairWithinPrecision(t *testing.T) {
	file := func(size int64, modified string) []Item {
		return []Item{{Name: "a", Path: "a", Size: size, Modified: modified}}
	}
	for _, tc := range []struct {
		name   string
		a, b   []Item
		window time.Duration
		want   SideStatus
	}{
		{"same time", file(5, "2026-05-01T10:00:00Z"), file(5, "2026-05-01T10:00:00Z"), time.Second, StatusSynced},
		{"rounded up", file(5, "2026-05-01T10:00:00Z"), file(5, "2026-05-01T10:00:01Z"), time.Second, StatusSynced},
		{"two seconds of FAT", file(5, "2026-05-01T10:00:00Z"), file(5, "2026-05-01T10:00:02Z"), 2 * time.Second, StatusSynced},
		{"changed later", file(5, "2026-05-01T10:00:00Z"), file(5, "2026-05-01T10:00:09Z"), time.Second, StatusPending},
		{"no times kept", file(5, "2026-05-01T10:00:00Z"), file(5, "2026-08-01T00:00:00Z"), SizeOnly, StatusSynced},
		{"no times kept, other size", file(5, ""), file(6, ""), SizeOnly, StatusPending},
		{"time not read", file(5, ""), file(5, ""), time.Second, StatusPending},
	} {
		if got := MergePairWithin(tc.a, tc.b, nil, nil, false, tc.window)[0].Status; got != string(tc.want) {
			t.Errorf("%s: %s, want %s", tc.name, got, tc.want)
		}
	}
}

func TestTreeCacheForgetsOneBackupAndKeepsItsLimit(t *testing.T) {
	c := TreeCache{Dir: t.TempDir(), Limit: 100}
	if err := os.WriteFile(filepath.Join(c.Dir, "0abc.json"), []byte("from an older version"), 0o600); err != nil {
		t.Fatal(err)
	}
	store := func(repo, id string, size int) {
		t.Helper()
		if err := c.Store(repo, id, make([]byte, size)); err != nil {
			t.Fatal(err)
		}
	}
	has := func(repo, id string) bool { _, ok := c.Load(repo, id); return ok }
	store("aa", "01", 40)
	store("bb", "02", 40)
	if _, err := os.Stat(filepath.Join(c.Dir, "0abc.json")); !os.IsNotExist(err) {
		t.Error("a tree that belongs to no backup folder stays for ever")
	}
	past := time.Now().Add(-time.Hour)
	if err := os.Chtimes(filepath.Join(c.Dir, "aa", "01.json"), past, past); err != nil {
		t.Fatal(err)
	}
	store("bb", "03", 40) // over the limit
	if has("aa", "01") || !has("bb", "02") || !has("bb", "03") {
		t.Errorf("after eviction: %v %v %v, want the oldest gone", has("aa", "01"), has("bb", "02"), has("bb", "03"))
	}
	store("aa", "04", 10)
	if err := c.Forget("bb"); err != nil {
		t.Fatal(err)
	}
	if has("bb", "02") || has("bb", "03") || !has("aa", "04") {
		t.Error("forgetting one backup must remove its trees and no others")
	}
	if err := c.Store("../x", "05", nil); err == nil {
		t.Error("a repository token that is a path was accepted")
	}
}

func TestVersionIndexesAreLimitedAndForgotten(t *testing.T) {
	dir := t.TempDir()
	for i := range VersionIndexLimit + 3 {
		if err := SaveVersionIndex(VersionIndexPath(dir, "aa", fmt.Sprint(i)), VersionIndex{Path: fmt.Sprint(i)}); err != nil {
			t.Fatal(err)
		}
	}
	if err := SaveVersionIndex(VersionIndexPath(dir, "bb", "x"), VersionIndex{Path: "x"}); err != nil {
		t.Fatal(err)
	}
	if entries, _ := os.ReadDir(dir); len(entries) != VersionIndexLimit {
		t.Errorf("%d indexes, want %d", len(entries), VersionIndexLimit)
	}
	if err := ForgetVersionIndexes(dir, "aa"); err != nil {
		t.Fatal(err)
	}
	if entries, _ := os.ReadDir(dir); len(entries) != 1 {
		t.Errorf("%d indexes left, want the one of the other backup", len(entries))
	}
}
