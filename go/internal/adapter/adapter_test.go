package adapter

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"io"
	"os"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/rclone"
	"github.com/rclone/rclone/fs"
	"github.com/rclone/rclone/fstest/mockobject"
)

func newLocalAdapter(t *testing.T, dir string) *RESTAdapter {
	t.Helper()
	rfs, err := rclone.NewRcloneFS(context.Background(), "", dir)
	if err != nil {
		t.Fatal(err)
	}
	return NewRESTAdapter(rfs)
}

func TestGetBlobRangeZeroLengthReadsToEOF(t *testing.T) {
	ctx := context.Background()
	a := newLocalAdapter(t, t.TempDir())
	if err := a.SaveBlob(ctx, "", "data", "blob", bytes.NewReader([]byte("0123456789"))); err != nil {
		t.Fatal(err)
	}

	for _, tc := range []struct {
		offset, length int64
		want           string
	}{
		{0, 0, "0123456789"},
		{4, 0, "456789"}, // restic: length 0 means "to the end"
		{2, 3, "234"},
	} {
		rc, err := a.GetBlobRange(ctx, "", "data", "blob", tc.offset, tc.length)
		if err != nil {
			t.Fatal(err)
		}
		got, err := io.ReadAll(rc)
		_ = rc.Close()
		if err != nil {
			t.Fatal(err)
		}
		if string(got) != tc.want {
			t.Fatalf("range(%d,%d) = %q, want %q", tc.offset, tc.length, got, tc.want)
		}
	}
}

// Listings must not be cached: restic needs to see snapshots, locks and
// indexes written by other devices (here: another adapter instance).
func TestListSeesWritesFromOtherClients(t *testing.T) {
	ctx := context.Background()
	dir := t.TempDir()
	deviceA := newLocalAdapter(t, dir)
	deviceB := newLocalAdapter(t, dir)

	names, err := deviceA.ListBlobs(ctx, "", "snapshot")
	if err != nil {
		t.Fatal(err)
	}
	if len(names) != 0 {
		t.Fatalf("initial listing = %v", names)
	}
	if err := deviceB.SaveBlob(ctx, "", "snapshot", "abc", bytes.NewReader([]byte("x"))); err != nil {
		t.Fatal(err)
	}
	names, err = deviceA.ListBlobs(ctx, "", "snapshot")
	if err != nil {
		t.Fatal(err)
	}
	if len(names) != 1 || names[0] != "abc" {
		t.Fatalf("listing after another client's write = %v, want [abc]", names)
	}
}

func TestOperationsHonourCancellation(t *testing.T) {
	a := newLocalAdapter(t, t.TempDir())
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	err := a.SaveBlob(ctx, "", "data", "blob", bytes.NewReader([]byte("x")))
	if !errors.Is(err, context.Canceled) {
		t.Fatalf("SaveBlob with cancelled context: err = %v, want context.Canceled", err)
	}
}

func TestDeleteMissingBlobSucceeds(t *testing.T) {
	a := newLocalAdapter(t, t.TempDir())
	if err := a.DeleteBlob(context.Background(), "", "data", "missing"); err != nil {
		t.Fatalf("DeleteBlob(missing) = %v", err)
	}
}

func TestIsNotFound(t *testing.T) {
	a := newLocalAdapter(t, t.TempDir())
	_, err := a.GetBlob(context.Background(), "", "data", "missing")
	if !IsNotFound(err) {
		t.Fatalf("IsNotFound(%v) = false", err)
	}
	if IsNotFound(errors.New("permission denied")) {
		t.Fatal("permission errors must not count as not-found")
	}
	// What GETs of deleted files return when a cached object skips the HEAD.
	for _, provider := range []string{
		"itemNotFound: The resource could not be found.", // OneDrive
		"path/not_found/..",                            // Dropbox
		"NoSuchKey: The specified key does not exist.", // S3
		"googleapi: Error 404: File not found: x., notFound",
	} {
		if !IsNotFound(fmt.Errorf("failed to open blob locks/x: %w", errors.New(provider))) {
			t.Errorf("IsNotFound(%q) = false", provider)
		}
	}
	if !IsNotFound(fmt.Errorf("open: %w", os.ErrNotExist)) {
		t.Error("os.ErrNotExist is not-found")
	}
}

type vanishedObject struct{ *mockobject.ContentMockObject }

func (vanishedObject) Open(context.Context, ...fs.OpenOption) (io.ReadCloser, error) {
	return nil, errors.New("HTTP 410: resource gone") // wording nobody matches
}

// A read of a remembered object that was deleted since (a lock released
// between listing and reading it) must report not-found whatever the
// provider calls it: restic retries any other error for minutes.
func TestReadOfDeletedCachedObjectIsNotFound(t *testing.T) {
	ctx := context.Background()
	a := newLocalAdapter(t, t.TempDir())
	a.objects.put(vanishedObject{mockobject.New("locks/abc").WithContent([]byte("{}"), mockobject.SeekModeNone)})

	_, err := a.GetBlob(ctx, "", "locks", "abc")
	if !IsNotFound(err) {
		t.Fatalf("GetBlob = %v, want not-found", err)
	}
	if a.objects.get("locks/abc") != nil {
		t.Fatal("the deleted object is still remembered")
	}

	// Recognised wording: no extra lookup, but forgotten all the same, so a
	// retry does not read the stale handle again.
	a.objects.put(missingObject{mockobject.New("locks/def").WithContent([]byte("{}"), mockobject.SeekModeNone)})
	if _, err := a.GetBlob(ctx, "", "locks", "def"); !IsNotFound(err) {
		t.Fatalf("GetBlob = %v, want not-found", err)
	}
	if a.objects.get("locks/def") != nil {
		t.Fatal("an object reported missing is still remembered")
	}
}

type missingObject struct{ *mockobject.ContentMockObject }

func (missingObject) Open(context.Context, ...fs.OpenOption) (io.ReadCloser, error) {
	return nil, errors.New("itemNotFound: The resource could not be found.")
}

// A pack read once is not looked up again for the next range of it (a file's
// blobs often lie in several ranges of one pack), uploads of packs are not
// remembered, and a deleted pack is forgotten.
func TestReadPacksAreRememberedUntilDeleted(t *testing.T) {
	ctx := context.Background()
	a := newLocalAdapter(t, t.TempDir())
	if err := a.SaveBlob(ctx, "", "data/ab", "abcd", bytes.NewReader([]byte("0123456789"))); err != nil {
		t.Fatal(err)
	}
	if a.packs.get("data/ab/abcd") != nil {
		t.Fatal("an uploaded pack was remembered")
	}
	rc, err := a.GetBlobRange(ctx, "", "data/ab", "abcd", 2, 3)
	if err != nil {
		t.Fatal(err)
	}
	_ = rc.Close()
	first := a.packs.get("data/ab/abcd")
	if first == nil {
		t.Fatal("a read pack was not remembered")
	}
	if a.objects.get("data/ab/abcd") != nil {
		t.Fatal("a pack went into the cache for index, snapshot and lock files")
	}
	rc, err = a.GetBlobRange(ctx, "", "data/ab", "abcd", 5, 2)
	if err != nil {
		t.Fatal(err)
	}
	got, _ := io.ReadAll(rc)
	_ = rc.Close()
	if string(got) != "56" || a.packs.get("data/ab/abcd") != first {
		t.Fatalf("second read: got %q, cached object replaced: %v", got, a.packs.get("data/ab/abcd") != first)
	}
	if err := a.DeleteBlob(ctx, "", "data/ab", "abcd"); err != nil {
		t.Fatal(err)
	}
	if a.packs.get("data/ab/abcd") != nil {
		t.Fatal("a deleted pack is still remembered")
	}
}
