package drive

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestGtkBookmarksAddAndRemoveKeepOtherLines(t *testing.T) {
	path := filepath.Join(t.TempDir(), "bookmarks")
	existing := "file:///home/user/Documents Documents\nsftp://example.test/share Work\n"
	if err := os.WriteFile(path, []byte(existing), 0o600); err != nil {
		t.Fatal(err)
	}
	line := gtkBookmarkLine("s3cret", 49231, "Syncter")
	if err := editGtkBookmarks(path, line); err != nil {
		t.Fatal(err)
	}
	got, _ := os.ReadFile(path)
	want := existing + "dav://syncter:s3cret@127.0.0.1:49231/Syncter/ Syncter\n"
	if string(got) != want {
		t.Fatalf("after add:\n%s\nwant:\n%s", got, want)
	}

	// A new port replaces the old Syncter line and nothing else.
	if err := editGtkBookmarks(path, gtkBookmarkLine("n3w", 50000, "Syncter")); err != nil {
		t.Fatal(err)
	}
	got, _ = os.ReadFile(path)
	if strings.Count(string(got), "Syncter\n") != 1 || !strings.Contains(string(got), "dav://syncter:n3w@127.0.0.1:50000/Syncter/ Syncter") {
		t.Fatalf("replace failed: %s", got)
	}
	if !strings.HasPrefix(string(got), existing) {
		t.Fatalf("other lines changed: %s", got)
	}

	if err := editGtkBookmarks(path, ""); err != nil {
		t.Fatal(err)
	}
	got, _ = os.ReadFile(path)
	if string(got) != existing {
		t.Fatalf("after remove:\n%q\nwant:\n%q", got, existing)
	}
}

func TestGtkBookmarksRemoveKeepsForeignSyncterLikeEntries(t *testing.T) {
	path := filepath.Join(t.TempDir(), "bookmarks")
	mine := "dav://127.0.0.1:9/ Syncter-notes\ndav://syncter:x@example.test:1/ Syncter\n"
	if err := os.WriteFile(path, []byte(mine), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := editGtkBookmarks(path, ""); err != nil {
		t.Fatal(err)
	}
	got, _ := os.ReadFile(path)
	if string(got) != mine {
		t.Fatalf("foreign entries changed: %q", got)
	}
}

func TestGtkBookmarksRemoveDeletesEmptyFile(t *testing.T) {
	path := filepath.Join(t.TempDir(), "bookmarks")
	if err := editGtkBookmarks(path, gtkBookmarkLine("s", 1, "Syncter")); err != nil {
		t.Fatal(err)
	}
	if err := editGtkBookmarks(path, ""); err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(path); !os.IsNotExist(err) {
		t.Fatalf("file should be removed when no entries remain, stat err %v", err)
	}
}

const xbelBefore = `<?xml version="1.0" encoding="UTF-8"?>
<xbel version="1.0">
  <bookmark href="file:///home/user/Music"><title>Music</title></bookmark>
  <bookmark href="sftp://example.test/x"><title>Shared</title></bookmark>
</xbel>
`

func TestXbelAddAndRemoveKeepOtherElements(t *testing.T) {
	path := filepath.Join(t.TempDir(), "user-places.xbel")
	if err := os.WriteFile(path, []byte(xbelBefore), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := editXbel(path, xbelBookmark("s3cret", 49231, "Syncter")); err != nil {
		t.Fatal(err)
	}
	got, _ := os.ReadFile(path)
	text := string(got)
	if !strings.Contains(text, `<bookmark href="webdav://syncter:s3cret@127.0.0.1:49231/Syncter/"><title>Syncter</title></bookmark>`) {
		t.Fatalf("element not added:\n%s", text)
	}
	if !strings.HasSuffix(text, "</xbel>\n") || !strings.Contains(text, xbelBefore[len(`<?xml version="1.0" encoding="UTF-8"?>
<xbel version="1.0">
`):len(xbelBefore)-len("</xbel>\n")]) {
		t.Fatalf("other elements changed:\n%s", text)
	}

	if err := editXbel(path, ""); err != nil {
		t.Fatal(err)
	}
	got, _ = os.ReadFile(path)
	if string(got) != xbelBefore {
		t.Fatalf("after remove:\n%s\nwant:\n%s", got, xbelBefore)
	}
}

func TestXbelCreatesMissingFileAndRejectsDamaged(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "sub", "user-places.xbel")
	if err := editXbel(path, xbelBookmark("s", 2, "Syncter")); err != nil {
		t.Fatal(err)
	}
	got, _ := os.ReadFile(path)
	if !strings.HasPrefix(string(got), "<?xml") || !strings.Contains(string(got), "</xbel>") {
		t.Fatalf("new file malformed: %s", got)
	}
	if err := os.WriteFile(path, []byte("<xbel>not closed"), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := editXbel(path, xbelBookmark("s", 2, "Syncter")); err == nil {
		t.Fatal("damaged file was edited")
	}
	after, _ := os.ReadFile(path)
	if string(after) != "<xbel>not closed" {
		t.Fatalf("damaged file was overwritten: %s", after)
	}
}
