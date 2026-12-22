package locations

import (
	"context"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

// A file on this device is its own path; nothing is copied.
func TestLocalFileLocalItemIsItsOwnPath(t *testing.T) {
	src, dir := opsSources(t)
	if err := os.WriteFile(filepath.Join(dir, "doc.txt"), []byte("doc"), 0o644); err != nil {
		t.Fatal(err)
	}
	cache := Cache{Dir: t.TempDir(), Limit: CacheLimit}
	got, err := LocalFile(context.Background(), cache, localRes(src, "doc.txt"), 0)
	if err != nil {
		t.Fatal(err)
	}
	if got.Path != filepath.Join(dir, "doc.txt") || got.Cached || got.Size != 3 {
		t.Fatalf("local copy = %+v", got)
	}
	if entries, _ := os.ReadDir(cache.Dir); len(entries) != 0 {
		t.Fatalf("a local file was copied into the cache: %d entries", len(entries))
	}
}

// A file on a connection is copied once; the next call uses the copy.
func TestLocalFileFetchesConnectionFileOnce(t *testing.T) {
	src, _ := opsSources(t)
	ctx := context.Background()
	putObject(t, ctx, "syncter-ops-mem:open", "song.txt", "first")
	cache := Cache{Dir: t.TempDir(), Limit: CacheLimit}
	r := memRes(t, src, "open/song.txt")

	first, err := LocalFile(ctx, cache, r, 0)
	if err != nil {
		t.Fatal(err)
	}
	if first.Cached || readFile(t, first.Path) != "first" {
		t.Fatalf("first copy = %+v, body %q", first, readFile(t, first.Path))
	}
	// A marker of the same size shows the copy is used, not fetched again.
	if err := os.Chmod(first.Path, 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(first.Path, []byte("MARKR"), 0o644); err != nil {
		t.Fatal(err)
	}
	second, err := LocalFile(ctx, cache, r, 0)
	if err != nil {
		t.Fatal(err)
	}
	if !second.Cached || second.Path != first.Path || readFile(t, second.Path) != "MARKR" {
		t.Fatalf("second call fetched again: %+v", second)
	}
}

// A changed file has a new size or time, so it is copied again.
func TestLocalFileFetchesAgainAfterChange(t *testing.T) {
	src, _ := opsSources(t)
	ctx := context.Background()
	putObject(t, ctx, "syncter-ops-mem:changing", "note.txt", "first")
	cache := Cache{Dir: t.TempDir(), Limit: CacheLimit}
	r := memRes(t, src, "changing/note.txt")
	if _, err := LocalFile(ctx, cache, r, 0); err != nil {
		t.Fatal(err)
	}
	putObject(t, ctx, "syncter-ops-mem:changing", "note.txt", "second version")

	got, err := LocalFile(ctx, cache, r, 0)
	if err != nil {
		t.Fatal(err)
	}
	if got.Cached || readFile(t, got.Path) != "second version" {
		t.Fatalf("changed file not copied again: %+v", got)
	}
}

// The cache keeps at most its limit; the least recently used copy goes first.
func TestCacheTrimsLeastRecentlyUsed(t *testing.T) {
	src, _ := opsSources(t)
	ctx := context.Background()
	for _, name := range []string{"a.bin", "b.bin", "c.bin"} {
		putObject(t, ctx, "syncter-ops-mem:trim", name, strings.Repeat(name[:1], 10))
	}
	cache := Cache{Dir: t.TempDir(), Limit: 25}
	paths := map[string]string{}
	for _, name := range []string{"a.bin", "b.bin", "c.bin"} {
		got, err := LocalFile(ctx, cache, memRes(t, src, "trim/"+name), 0)
		if err != nil {
			t.Fatal(err)
		}
		paths[name] = got.Path
		time.Sleep(20 * time.Millisecond) // distinct last-used times
	}
	if _, err := os.Stat(paths["a.bin"]); !os.IsNotExist(err) {
		t.Fatalf("oldest copy kept: %v", err)
	}
	for _, name := range []string{"b.bin", "c.bin"} {
		if _, err := os.Stat(paths[name]); err != nil {
			t.Fatalf("%s removed: %v", name, err)
		}
	}
	// A copy just made stays even when it alone is above the limit.
	tiny := Cache{Dir: t.TempDir(), Limit: 5}
	got, err := LocalFile(ctx, tiny, memRes(t, src, "trim/a.bin"), 0)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(got.Path); err != nil {
		t.Fatalf("the copy just made was removed: %v", err)
	}
}

// A file above the cap is refused before any byte is copied.
func TestLocalFileRefusesTooLarge(t *testing.T) {
	src, _ := opsSources(t)
	ctx := context.Background()
	putObject(t, ctx, "syncter-ops-mem:big", "huge.bin", strings.Repeat("x", 100))
	cache := Cache{Dir: t.TempDir(), Limit: CacheLimit}
	r := memRes(t, src, "big/huge.bin")
	if _, err := LocalFile(ctx, cache, r, 10); codeOf(err) != "TOO_LARGE" {
		t.Fatalf("LocalFile code = %q, want TOO_LARGE", codeOf(err))
	}
	if entries, _ := os.ReadDir(cache.Dir); len(entries) != 0 {
		t.Fatalf("refused file was copied: %d entries", len(entries))
	}
	if _, err := ReadFile(ctx, r, 10); codeOf(err) != "TOO_LARGE" {
		t.Fatalf("ReadFile code = %q, want TOO_LARGE", codeOf(err))
	}
}

// A cancelled copy stops with CANCELLED and leaves no partial file.
func TestLocalFileCancelled(t *testing.T) {
	src, _ := opsSources(t)
	putObject(t, context.Background(), "syncter-ops-mem:stop", "wait.bin", "data")
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	cache := Cache{Dir: t.TempDir(), Limit: CacheLimit}
	if _, err := LocalFile(ctx, cache, memRes(t, src, "stop/wait.bin"), 0); codeOf(err) != "CANCELLED" {
		t.Fatalf("code = %q, want CANCELLED", codeOf(err))
	}
	if _, err := ReadFile(ctx, memRes(t, src, "stop/wait.bin"), 0); codeOf(err) != "CANCELLED" {
		t.Fatalf("ReadFile code = %q, want CANCELLED", codeOf(err))
	}
	if entries, _ := os.ReadDir(cache.Dir); len(entries) != 0 {
		t.Fatalf("cancelled copy left %d entries", len(entries))
	}
}

// Folders, roots and backup items cannot be opened as files.
func TestLocalFileRefusesNonFiles(t *testing.T) {
	src, dir := opsSources(t)
	ctx := context.Background()
	if err := os.Mkdir(filepath.Join(dir, "folder"), 0o755); err != nil {
		t.Fatal(err)
	}
	cache := Cache{Dir: t.TempDir(), Limit: CacheLimit}
	cases := []struct {
		r    Resolved
		code string
	}{
		{localRes(src, "folder"), "INVALID_INPUT"},
		{localRes(src, ""), "INVALID_INPUT"},
		{localRes(src, "missing.txt"), "NOT_FOUND"},
		{Resolved{ID: ID{Kind: KindSnap, Rel: "a.txt"}}, "INVALID_INPUT"},
	}
	for _, c := range cases {
		if _, err := LocalFile(ctx, cache, c.r, 0); codeOf(err) != c.code {
			t.Errorf("%s: code %q, want %q", c.r.ID.Format(), codeOf(err), c.code)
		}
	}
}

// ReadFile returns the bytes of a file on a connection, for the web.
func TestReadFileReturnsBytes(t *testing.T) {
	src, _ := opsSources(t)
	putObject(t, context.Background(), "syncter-ops-mem:bytes", "hi.txt", "hello")
	got, err := ReadFile(context.Background(), memRes(t, src, "bytes/hi.txt"), 0)
	if err != nil {
		t.Fatal(err)
	}
	if string(got) != "hello" {
		t.Fatalf("bytes = %q", got)
	}
}

func readFile(t *testing.T, path string) string {
	t.Helper()
	b, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	return string(b)
}

// Another app that opens the copy cannot save into it: the next look at the
// file would show that change as the file on the storage.
func TestLocalCopyIsReadOnly(t *testing.T) {
	ctx := context.Background()
	src, _ := opsSources(t)
	putObject(t, ctx, "syncter-ops-mem:readonly", "a.txt", "text")
	cache := Cache{Dir: t.TempDir(), Limit: CacheLimit}
	got, err := LocalFile(ctx, cache, memRes(t, src, "readonly/a.txt"), 0)
	if err != nil {
		t.Fatal(err)
	}
	fi, err := os.Stat(got.Path)
	if err != nil || fi.Mode().Perm()&0o222 != 0 {
		t.Fatalf("mode = %v, %v; want no write permission", fi.Mode(), err)
	}
}

// Files of a copy that stopped go after a while. A copy that is being made
// counts, and is not removed to make room.
func TestCacheTrimPartialFiles(t *testing.T) {
	cache := Cache{Dir: t.TempDir(), Limit: 25}
	old := time.Now().Add(-2 * partialLife)
	write := func(name string, at time.Time) string {
		p := filepath.Join(cache.Dir, filepath.FromSlash(name))
		if err := os.MkdirAll(filepath.Dir(p), 0o755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(p, []byte("1234567890"), 0o600); err != nil {
			t.Fatal(err)
		}
		if err := os.Chtimes(p, at, at); err != nil {
			t.Fatal(err)
		}
		return p
	}
	stopped := write("a/.partial-1", old)
	running := write("b/.partial-2", time.Now().Add(-time.Minute))
	used := write("c/used.txt", time.Now().Add(-time.Second))
	keep := write("d/new.txt", time.Now())
	cache.trim(keep)
	for p, want := range map[string]bool{stopped: false, running: true, used: false, keep: true} {
		if _, err := os.Stat(p); (err == nil) != want {
			t.Errorf("%s: there = %v, want %v", p[len(cache.Dir):], err == nil, want)
		}
	}
}
