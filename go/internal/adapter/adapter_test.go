package adapter

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"io"
	"net"
	"net/url"
	"os"
	"path/filepath"
	"runtime"
	"slices"
	"strings"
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
	// The storage gave no answer: nothing is known about the file.
	dns := &net.DNSError{Err: "no such host", Name: "storage.example", IsNotFound: true}
	for _, unreachable := range []error{
		dns,
		&net.OpError{Op: "dial", Net: "tcp", Err: dns},
		&net.OpError{Op: "dial", Net: "unix", Err: os.ErrNotExist},
		&url.Error{Op: "Post", URL: "https://token.example", Err: errors.New("the OAuth client was not found")},
		errors.New("dial tcp: lookup storage.example: no such host"),
		errors.New(`CreateFile \\nas\backup: The network path was not found.`),
		errors.New("oauth2: \"invalid_client\" \"The OAuth client was not found.\""),
	} {
		if IsNotFound(fmt.Errorf("list: %w", unreachable)) {
			t.Errorf("IsNotFound(%q) = true for a connection error", unreachable)
		}
	}
}

// A folder that exists but may not be read must not look empty: a clean-up
// would take every version and data file for gone.
func TestUnreadableFolderIsNotEmpty(t *testing.T) {
	if runtime.GOOS == "windows" || os.Getuid() == 0 {
		t.Skip("needs a folder this user may not read")
	}
	ctx := context.Background()
	dir := t.TempDir()
	a := newLocalAdapter(t, dir)
	if err := a.SaveBlob(ctx, "", "snapshots", "abc", strings.NewReader("x")); err != nil {
		t.Fatal(err)
	}
	if err := a.SaveBlob(ctx, "", "data/ab", "abcd", strings.NewReader("x")); err != nil {
		t.Fatal(err)
	}
	for _, sub := range []string{"snapshots", "data/ab"} {
		name := filepath.Join(dir, sub)
		if err := os.Chmod(name, 0); err != nil {
			t.Fatal(err)
		}
		t.Cleanup(func() { _ = os.Chmod(name, 0o700) })
	}
	if found, err := a.ListBlobs(ctx, "", "snapshots"); err == nil {
		t.Errorf("listing an unreadable folder = %v without an error", found)
	}
	if _, _, err := a.ListEntries(ctx, "", "snapshots"); err == nil {
		t.Error("listing the entries of an unreadable folder gave no error")
	}
	if found, err := a.ListBlobsRecursive(ctx, "", "data"); err == nil {
		t.Errorf("listing with an unreadable folder below = %v without an error", found)
	}
	if found, err := a.ListBlobsRecursive(ctx, "", "nothing"); err != nil || len(found) != 0 {
		t.Errorf("listing a missing folder = %v, %v; want empty", found, err)
	}
}

// A folder can answer with its names while the files in it cannot be looked at, as on a
// network share that drops for a moment. Those files are not gone.
func TestFilesThatCannotBeLookedAtAreNotLeftOut(t *testing.T) {
	if runtime.GOOS == "windows" || os.Getuid() == 0 {
		t.Skip("needs a folder whose files this user may not look at")
	}
	ctx := context.Background()
	dir := t.TempDir()
	a := newLocalAdapter(t, dir)
	for _, sub := range []string{"snapshots", "index", "locks", "data/ab"} {
		if err := a.SaveBlob(ctx, "", sub, "abcd", strings.NewReader("x")); err != nil {
			t.Fatal(err)
		}
		if names, err := a.ListBlobs(ctx, "", sub); err != nil || !slices.Equal(names, []string{"abcd"}) {
			t.Fatalf("%s: %v, %v", sub, names, err)
		}
		name := filepath.Join(dir, sub)
		if err := os.Chmod(name, 0o400); err != nil {
			t.Fatal(err)
		}
		t.Cleanup(func() { _ = os.Chmod(name, 0o700) })
		if found, err := a.ListBlobs(ctx, "", sub); err == nil {
			t.Errorf("%s: listing = %v without an error", sub, found)
		}
		if found, _, err := a.ListEntries(ctx, "", sub); err == nil {
			t.Errorf("%s: entries = %v without an error", sub, found)
		}
	}
	if names, err := a.ListBlobs(ctx, "", "nothing"); err != nil || len(names) != 0 {
		t.Errorf("a missing folder = %v, %v; want empty", names, err)
	}
}

type failingReader struct{ sent bool }

func (r *failingReader) Read(p []byte) (int, error) {
	if r.sent {
		return 0, errors.New("connection lost")
	}
	r.sent = true
	return copy(p, "half"), nil
}

// An upload that stops half way must not leave a file under the final name:
// a cut-off index or snapshot file makes every later backup fail.
func TestSaveBlobNeverShowsHalfAFile(t *testing.T) {
	ctx := context.Background()
	dir := t.TempDir()
	a := newLocalAdapter(t, dir)
	for _, blobType := range []string{"index", "snapshots", "keys", "locks"} {
		if err := a.SaveBlob(ctx, "", blobType, "abc", &failingReader{}); err == nil {
			t.Fatal("the failed upload reported success")
		}
		if entries, _ := os.ReadDir(filepath.Join(dir, blobType)); len(entries) != 0 {
			t.Errorf("%s holds %v after a failed upload", blobType, entries)
		}
		if err := a.SaveBlob(ctx, "", blobType, "abc", strings.NewReader("whole")); err != nil {
			t.Fatal(err)
		}
		if got, err := os.ReadFile(filepath.Join(dir, blobType, "abc")); err != nil || string(got) != "whole" {
			t.Errorf("%s/abc = %q, %v", blobType, got, err)
		}
		if entries, _ := os.ReadDir(filepath.Join(dir, blobType)); len(entries) != 1 {
			t.Errorf("%s holds %v, want the one file", blobType, entries)
		}
	}
	// What a killed app leaves behind is not a repository file.
	if err := os.WriteFile(filepath.Join(dir, "snapshots", tempName("def")), []byte("ha"), 0o600); err != nil {
		t.Fatal(err)
	}
	if names, err := a.ListBlobs(ctx, "", "snapshots"); err != nil || len(names) != 1 {
		t.Errorf("listing = %v, %v; want only abc", names, err)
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
