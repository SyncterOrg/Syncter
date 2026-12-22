package locations

import (
	"context"
	"slices"
	"strings"
	"testing"
)

// A folder on an object store is its marker object, so it survives empty and
// shows in the listing of its parent as a folder, never as a file.
func TestFolderMarkerOnObjectStore(t *testing.T) {
	fake, srv := newFakeS3(t)
	const remote = "syncter-marker-s3"
	fakeS3Remote(t, remote, srv.URL)
	src := fakeSources{remotes: map[string]string{remote: "s3"}}
	ctx := context.Background()
	bucket, err := Resolve("conn:"+ConnectionToken(remote)+"/bkt", src)
	if err != nil {
		t.Fatal(err)
	}

	folder, err := NewFolder(ctx, src, bucket, "empty")
	if err != nil {
		t.Fatalf("new folder: %v", err)
	}
	if !slices.Contains(fake.keys("bkt"), "empty/") {
		t.Fatalf("no marker object, keys = %v", fake.keys("bkt"))
	}
	if _, ok, err := Stat(ctx, folder); err != nil || !ok {
		t.Fatalf("empty folder not found: ok=%v err=%v", ok, err)
	}

	entries, err := ListEntries(ctx, bucket)
	if err != nil {
		t.Fatal(err)
	}
	if !slices.Contains(entries, Entry{Name: "empty", IsDir: true}) {
		t.Fatalf("listing = %+v, want folder empty", entries)
	}
	for _, e := range entries {
		if strings.HasSuffix(e.Name, "/") || (e.Name == "empty" && !e.IsDir) {
			t.Fatalf("marker listed as a file: %+v", e)
		}
	}

	if _, err := NewFolder(ctx, src, bucket, "empty"); codeOf(err) != "NAME_EXISTS" {
		t.Fatalf("second create = %v, want NAME_EXISTS", err)
	}

	if err := Delete(ctx, src, folder); err != nil {
		t.Fatalf("delete folder: %v", err)
	}
	if _, ok, _ := Stat(ctx, folder); ok {
		t.Fatal("folder still there after delete")
	}
	if len(fake.keys("bkt")) != 0 {
		t.Fatalf("objects left after delete: %v", fake.keys("bkt"))
	}
}

// A folder with files in it still lists as a folder after its marker is gone.
func TestFolderOnObjectStoreWithFilesNeedsNoMarker(t *testing.T) {
	fake, srv := newFakeS3(t)
	const remote = "syncter-marker-files"
	fakeS3Remote(t, remote, srv.URL)
	src := fakeSources{remotes: map[string]string{remote: "s3"}}
	ctx := context.Background()
	bucket, err := Resolve("conn:"+ConnectionToken(remote)+"/bkt", src)
	if err != nil {
		t.Fatal(err)
	}
	fake.objects["bkt/full/a.txt"] = []byte("a")

	folder := bucket.At("bkt/full")
	if _, ok, err := Stat(ctx, folder); err != nil || !ok {
		t.Fatalf("folder with a file not found: ok=%v err=%v", ok, err)
	}
	if _, ok, _ := Stat(ctx, bucket.At("bkt/missing")); ok {
		t.Fatal("missing folder reported as there")
	}
}
